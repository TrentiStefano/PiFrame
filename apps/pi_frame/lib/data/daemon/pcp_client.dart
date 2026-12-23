import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../runtime/app_version.dart';
import '../agents/agents_config_model.dart';

enum DaemonConnectionState { disconnected, connecting, authenticating, connected, reconnecting }

/// Only one contiguous transfer can be in flight on an ordered WebSocket.
class _Transfer {
  _Transfer(this.id, this.count);
  final String id;
  final int count;
  final bytes = BytesBuilder(copy: false);
  int next = 0;
}

class PcpClient {
  final String host;
  int port;
  String token;
  final Future<({int port, String token})?> Function()? rediscover;

  static int _commandCounter = 0;
  static String newCommandId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_commandCounter++}';

  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _subscription;
  DaemonConnectionState _state = DaemonConnectionState.disconnected;

  final _connectionStateController = StreamController<DaemonConnectionState>.broadcast();
  Stream<DaemonConnectionState> get connectionStateStream => _connectionStateController.stream;
  DaemonConnectionState get state => _state;

  final _attachFailures = StreamController<String>.broadcast();
  Stream<String> get attachFailures => _attachFailures.stream;

  // Session event streams
  final _eventControllers = <String, StreamController<PcpEvent>>{};
  final _snapshotControllers = <String, StreamController<PcpSnapshot>>{};

  // Correlated pending commands: commandId -> Completer
  final _pendingCommands = <String, Completer<Map<String, dynamic>>>{};
  final _inFlightCommands = <String, PcpCommand>{};

  // Reconnect management
  bool _disposed = false;
  int _reconnectDelaySeconds = 1;
  Timer? _reconnectTimer;

  final bool isSecure;

  // Attached sessions with lastSeq
  final _attachedSessions = <String, int?>{};

  Map<String, dynamic>? _welcomePayload;
  Map<String, dynamic>? get welcomePayload => _welcomePayload;

  List<String> get capabilities {
    final caps = _welcomePayload?['capabilities'];
    if (caps is List) {
      return caps.map((e) => e.toString()).toList();
    }
    return const [];
  }

  bool hasCapability(String capability) => capabilities.contains(capability);

  RemoteAccessMode _remoteMode = RemoteAccessMode.local;
  final _remoteModeController = StreamController<RemoteAccessMode>.broadcast();

  /// This connection's remote-access mode, from the welcome and each `remote.modeChanged` (PCP spec 3.1, 5.4).
  RemoteAccessMode get remoteMode => _remoteMode;

  /// Each change of [remoteMode].
  Stream<RemoteAccessMode> get remoteModeStream => _remoteModeController.stream;

  void _setRemoteMode(RemoteAccessMode mode) {
    if (mode == _remoteMode) return;
    _remoteMode = mode;
    if (!_remoteModeController.isClosed) _remoteModeController.add(mode);
  }

  PcpClient({this.host = '127.0.0.1', required this.port, required this.token, this.isSecure = false, this.rediscover});

  void connect() {
    if (_disposed) return;
    _setConnectionState(DaemonConnectionState.connecting);

    try {
      final scheme = isSecure ? 'wss' : 'ws';
      final portSuffix = (isSecure && port == 443) || (!isSecure && port == 80) ? '' : ':$port';
      final uri = Uri.parse('$scheme://$host$portSuffix');
      _channel = WebSocketChannel.connect(uri);

      _subscription = _channel!.stream.listen(_onMessage, onError: _onError, onDone: _onDone);

      _sendHello();
    } catch (e) {
      _onError(e);
    }
  }

  void _sendHello() {
    _setConnectionState(DaemonConnectionState.authenticating);
    final hello = {
      'protocol': 1,
      'kind': 'hello',
      'id': 'hl_${DateTime.now().millisecondsSinceEpoch}',
      'ts': DateTime.now().millisecondsSinceEpoch,
      'type': 'connection.hello',
      'payload': {
        'token': token,
        'client': {'name': 'pi_frame_flutter', 'version': piFrameVersion, 'platform': defaultTargetPlatform.name},
        'encoding': 'json',
        'capabilities': ['replay.v1', 'ui.claim.v1', 'workspace.v1', 'chunks.v1', 'surfaces.deferred.v1'],
      },
    };
    _sendRaw(jsonEncode(hello));
  }

  _Transfer? _transfer;

  Map<String, dynamic>? _readFrame(String text) {
    final frame = jsonDecode(text) as Map<String, dynamic>;
    final pending = _transfer;
    _transfer = null;
    if (frame['kind'] != 'chunk') return frame;
    if (frame['type'] != 'connection.chunk') return null;
    final payload = frame['payload'] as Map<String, dynamic>;
    final id = payload['transferId'] as String;
    final index = payload['index'] as int;
    final count = payload['count'] as int;
    final data = payload['data'] as String;
    if (id.isEmpty || count < 2 || count > 24 || data.isEmpty || data.length > 2796204) return null;
    final current = index == 0 ? _Transfer(id, count) : pending;
    if (current == null || current.id != id || current.count != count || current.next != index) return null;
    final part = base64Decode(data);
    if (part.length > 2 * 1024 * 1024) return null;
    current.bytes.add(part);
    if (++current.next < count) {
      _transfer = current;
      return null;
    }
    return jsonDecode(utf8.decode(current.bytes.takeBytes())) as Map<String, dynamic>;
  }

  void _onMessage(dynamic raw) {
    try {
      final String text = raw is String ? raw : (raw is List<int> ? utf8.decode(raw) : raw.toString());
      final map = _readFrame(text);
      if (map == null) return;
      final kind = map['kind'] as String?;

      if (kind == 'welcome') {
        _welcomePayload = map['payload'] as Map<String, dynamic>?;
        _setRemoteMode(RemoteAccessMode.parse(_welcomePayload?['remoteMode']));
        _setConnectionState(DaemonConnectionState.connected);
        _reconnectDelaySeconds = 1;

        // Re-attach all active sessions
        for (final entry in _attachedSessions.entries) {
          attach(entry.key, lastSeq: entry.value);
        }

        // Re-send in-flight commands with identical commandId (excluding attaches)
        for (final cmd in _inFlightCommands.values) {
          if (cmd.type != 'session.attach') {
            _sendRaw(PcpCodec.encodeMessage(cmd));
          }
        }
        return;
      }

      if (kind == 'ping') {
        final pong = {
          'protocol': 1,
          'kind': 'pong',
          'id': 'png_${DateTime.now().millisecondsSinceEpoch}',
          'ts': DateTime.now().millisecondsSinceEpoch,
          'type': 'heartbeat.pong',
          'payload': <String, dynamic>{},
        };
        _sendRaw(jsonEncode(pong));
        return;
      }

      if (kind == 'ack') {
        // Ack received
        return;
      }

      if (kind == 'result') {
        final commandId = map['commandId'] as String?;
        if (commandId != null && _pendingCommands.containsKey(commandId)) {
          final completer = _pendingCommands.remove(commandId)!;
          _inFlightCommands.remove(commandId);
          final payload = map['payload'] as Map<String, dynamic>? ?? {};
          if (payload['state'] == 'failed' || payload['state'] == 'rejected') {
            final code = payload['code']?.toString() ?? '';
            final details = payload['details'];
            completer.completeError(
              PcpException(
                payload['error']?.toString() ?? 'Command failed',
                code: code,
                details: details ?? const <String, dynamic>{},
              ),
            );
          } else {
            completer.complete(payload);
          }
        }
        return;
      }

      if (kind == 'error') {
        final commandId = map['commandId'] as String?;
        if (commandId != null && _pendingCommands.containsKey(commandId)) {
          final completer = _pendingCommands.remove(commandId)!;
          _inFlightCommands.remove(commandId);
          final payload = map['payload'] as Map<String, dynamic>? ?? {};
          completer.completeError(
            PcpException(
              payload['message']?.toString() ?? 'PCP Error',
              code: payload['code']?.toString() ?? '',
              details: payload['details'] ?? const <String, dynamic>{},
            ),
          );
        }
        return;
      }

      if (kind == 'snapshot') {
        final snapshot = PcpSnapshot.fromJson(map);
        final sessionId = snapshot.sessionId;
        _attachedSessions[sessionId] = snapshot.seq;
        if (_snapshotControllers.containsKey(sessionId)) {
          _snapshotControllers[sessionId]!.add(snapshot);
        }
        return;
      }

      if (kind == 'event') {
        final event = PcpCodec.decodeEvent(map);
        final sessionId = event.sessionId;
        if (sessionId != '@daemon') {
          final lastSeq = _attachedSessions[sessionId];
          if (event.seq > 0) {
            if (event.type != 'journal.gap' && lastSeq != null && event.seq <= lastSeq) {
              return;
            }
            _attachedSessions[sessionId] = event.seq;
          }
        }
        if (event is RemoteModeChangedEvent) _setRemoteMode(RemoteAccessMode.parse(event.mode));
        if (event.type == 'journal.gap') {
          // Re-sync by attaching without lastSeq to obtain a fresh full snapshot
          attach(sessionId, lastSeq: null);
        }
        if (_eventControllers.containsKey(sessionId)) {
          _eventControllers[sessionId]!.add(event);
        }
        return;
      }
    } catch (e) {
      if (kDebugMode) print('Error parsing PCP frame: $e');
    }
  }

  void _onError(dynamic err) {
    if (kDebugMode) {
      debugPrint('PCP WebSocket error: $err, closeCode=${_channel?.closeCode}, closeReason=${_channel?.closeReason}');
    }
    _cleanupChannel();
    _scheduleReconnect();
  }

  void _onDone() {
    if (kDebugMode) {
      debugPrint('PCP WebSocket closed. closeCode=${_channel?.closeCode}, closeReason=${_channel?.closeReason}');
    }
    _cleanupChannel();
    _scheduleReconnect();
  }

  void _cleanupChannel() {
    _transfer = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_channel?.sink.close());
    _channel = null;
    _welcomePayload = null;
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _setConnectionState(DaemonConnectionState.reconnecting);

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: _reconnectDelaySeconds), () async {
      _reconnectDelaySeconds = (_reconnectDelaySeconds * 2).clamp(1, 15);
      try {
        final endpoint = await rediscover?.call();
        if (_disposed) return;
        if (endpoint != null && (endpoint.port != port || endpoint.token != token)) {
          // A new daemon cannot deduplicate uncertain commands from the old daemon.
          for (final pending in _pendingCommands.values) {
            pending.completeError(StateError('Daemon restarted. Check session state before retrying the command.'));
          }
          _pendingCommands.clear();
          _inFlightCommands.clear();
          port = endpoint.port;
          token = endpoint.token;
        }
      } catch (_) {
        /* A later reconnect will retry discovery. */
      }
      if (!_disposed) connect();
    });
  }

  void _setConnectionState(DaemonConnectionState newState) {
    if (_state != newState) {
      _state = newState;
      _connectionStateController.add(newState);
    }
  }

  void _sendRaw(String text) {
    try {
      _channel?.sink.add(text);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> sendCommand(PcpCommand command) {
    if (_disposed) return Future.error(StateError('PCP client is disposed'));
    final pending = _pendingCommands[command.commandId];
    if (pending != null) return pending.future;
    final completer = Completer<Map<String, dynamic>>();
    _pendingCommands[command.commandId] = completer;
    _inFlightCommands[command.commandId] = command;

    if (_state == DaemonConnectionState.connected) {
      _sendRaw(PcpCodec.encodeMessage(command));
    }
    return completer.future;
  }

  void attach(String sessionId, {int? lastSeq}) {
    _attachedSessions[sessionId] = lastSeq;
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('att'),
      type: 'session.attach',
      payload: {'lastSeq': lastSeq},
    );
    unawaited(
      sendCommand(cmd).catchError((Object error) {
        if (!_disposed && error is PcpException) _attachFailures.add(sessionId);
        if (kDebugMode) debugPrint('Session attach failed: $error');
        return <String, dynamic>{};
      }),
    );
  }

  Future<Map<String, dynamic>> getHistory(
    String sessionId, {
    String? beforeId,
    int limit = 50,
    bool byMessage = false,
  }) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('gh'),
      type: 'session.getHistory',
      payload: {'sessionId': sessionId, 'beforeId': ?beforeId, 'limit': limit, if (byMessage) 'unit': 'message'},
    );
    return sendCommand(cmd);
  }

  /// Every surface of the session's current branch, without definitions.
  Future<Map<String, dynamic>> listSurfaces(String sessionId) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('surfaces'),
      type: 'session.listSurfaces',
      payload: const {},
    ),
  );

  /// The definition one listed revision published.
  Future<Map<String, dynamic>> getSurface(String sessionId, {required String toolCallId, required int revision}) =>
      sendCommand(
        PcpCommand(
          protocol: 1,
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          ts: DateTime.now().millisecondsSinceEpoch,
          sessionId: sessionId,
          commandId: newCommandId('surface'),
          type: 'session.getSurface',
          payload: {'toolCallId': toolCallId, 'revision': revision},
        ),
      );

  /// Saves [definition] as the revision after [baseRevision] (PCP spec, "Saving an edited surface").
  Future<Map<String, dynamic>> saveSurface(
    String sessionId, {
    required String surfaceId,
    required int baseRevision,
    required Map<String, dynamic> definition,
  }) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('save'),
      type: 'session.saveSurface',
      payload: {'surfaceId': surfaceId, 'baseRevision': baseRevision, 'definition': definition},
    ),
  );

  /// What keeps [definition] from being published, or null. It changes nothing.
  Future<String?> validateSurface(Map<String, dynamic> definition) async {
    final response = await sendCommand(
      PcpCommand(
        protocol: 1,
        id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
        ts: DateTime.now().millisecondsSinceEpoch,
        commandId: newCommandId('validate'),
        type: 'surface.validate',
        payload: {'definition': definition},
      ),
    );
    final data = response['data'] as Map<String, dynamic>? ?? response;
    return data['error'] as String?;
  }

  /// Tells the daemon that a custom visual failed to run here (PCP spec, "Repair").
  Future<Map<String, dynamic>> reportSurfaceFailure(String sessionId, Map<String, dynamic> failure) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('failure'),
      type: 'surface.reportFailure',
      payload: failure,
    ),
  );

  /// The pin rail of the session's current branch (PCP spec 4.7).
  Future<Map<String, dynamic>> getPins(String sessionId) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('pins'),
      type: 'session.getPins',
      payload: const {},
    ),
  );

  /// Pins or unpins the message with [entryId]; the result is the new pin rail.
  Future<Map<String, dynamic>> setMessagePinned(String sessionId, String entryId, {required bool pinned}) =>
      sendCommand(
        PcpCommand(
          protocol: 1,
          id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
          ts: DateTime.now().millisecondsSinceEpoch,
          sessionId: sessionId,
          commandId: newCommandId(pinned ? 'pin' : 'unpin'),
          type: pinned ? 'session.pin' : 'session.unpin',
          payload: {'entryId': entryId},
        ),
      );

  Future<Map<String, dynamic>> sendPrompt(
    String sessionId,
    String text, {
    String? streamingBehavior,
    List<dynamic>? images,
  }) => _agentPrompt(sessionId, {'text': text, 'streamingBehavior': ?streamingBehavior, 'images': ?images});

  /// The same prompt, with the structured values of a generated form beside its readable [text].
  Future<Map<String, dynamic>> submitSurface(
    String sessionId,
    String text,
    Map<String, Object> surface, {
    String? streamingBehavior,
  }) => _agentPrompt(sessionId, {'text': text, 'streamingBehavior': ?streamingBehavior, 'surface': surface});

  /// The same prompt, carrying references to views. [submissionId] makes the daemon accept it once.
  Future<Map<String, dynamic>> sendReferences(
    String sessionId,
    String text, {
    required String submissionId,
    String? streamingBehavior,
  }) => _agentPrompt(sessionId, {
    'text': text,
    'streamingBehavior': ?streamingBehavior,
    'referenceSubmissionId': submissionId,
  });

  Future<Map<String, dynamic>> _agentPrompt(String sessionId, Map<String, dynamic> payload) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('prm'),
      type: 'agent.prompt',
      payload: payload,
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> interruptAgent(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('int'),
      type: 'agent.interrupt',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> clearQueue(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('cq'),
      type: 'agent.clearQueue',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> compactContext(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('cmp'),
      type: 'agent.compact',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setContextWindowOverride(String sessionId, int? limit) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('scw'),
      type: 'agent.setContextWindowOverride',
      payload: {'limit': limit},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setCompactionReservePercent(String sessionId, double percent) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('scr'),
      type: 'agent.setCompactionReservePercent',
      payload: {'percent': percent},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setModel(String sessionId, String provider, String modelId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('sm'),
      type: 'agent.setModel',
      payload: {'provider': provider, 'modelId': modelId},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setThinkingLevel(String sessionId, String level) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('stl'),
      type: 'agent.setThinkingLevel',
      payload: {'level': level},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> piAuthLogin(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('pal'),
      type: 'agent.authLogin',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> piAuthLogout(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('pao'),
      type: 'agent.authLogout',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> getCommands(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('gc'),
      type: 'agent.getCommands',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> getAvailableModels(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('gm'),
      type: 'agent.getModels',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> getAvailableThinkingLevels(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('gtl'),
      type: 'agent.getThinkingLevels',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> getSessionStats(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('gss'),
      type: 'session.getStats',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> listPiPackages({bool checkUpdates = false}) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      commandId: newCommandId('pkgl'),
      type: 'pi.packages.list',
      payload: checkUpdates ? const {'checkUpdates': true} : const {},
    ),
  );

  Future<Map<String, dynamic>> updatePiPackage(String source) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      commandId: newCommandId('pkgu'),
      type: 'pi.packages.update',
      payload: {'source': source},
    ),
  );

  Future<Map<String, dynamic>> removePiPackage(String source) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      commandId: newCommandId('pkgr'),
      type: 'pi.packages.remove',
      payload: {'source': source},
    ),
  );

  Future<Map<String, dynamic>> pinPiPackage(String source, String version) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      commandId: newCommandId('pkgp'),
      type: 'pi.packages.pin',
      payload: {'source': source, 'version': version},
    ),
  );

  Future<PiAgentsConfig> getAgentsConfig({String? cwd}) async {
    final cmd = PcpCommand.piAgentsGet(commandId: newCommandId('ag_get'), cwd: cwd);
    final res = await sendCommand(cmd);
    final map = (res['data'] as Map<String, dynamic>?) ?? res;
    return PiAgentsConfig.fromJson(map);
  }

  Future<PiAgentsConfig> updateAgentsConfig(List<Map<String, dynamic>> changes) async {
    final typedChanges = changes.map((c) => c.map((k, v) => MapEntry(k.toString(), v))).toList();
    final cmd = PcpCommand.piAgentsUpdate(commandId: newCommandId('ag_upd'), changes: typedChanges);
    final res = await sendCommand(cmd);
    final map = (res['data'] as Map<String, dynamic>?) ?? res;
    return PiAgentsConfig.fromJson(map);
  }

  Future<Map<String, dynamic>> claimUiRequest(String sessionId, String requestId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('clr'),
      type: 'ui.claim',
      payload: {'requestId': requestId},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> respondUiRequest(
    String sessionId,
    String requestId, {
    dynamic value,
    bool? confirmed,
    bool? cancelled,
  }) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('rsr'),
      type: 'ui.respond',
      payload: {'requestId': requestId, 'value': ?value, 'confirmed': ?confirmed, 'cancelled': ?cancelled},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> recoverSession(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('rcs'),
      type: 'session.open',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> continueSession(String sessionId, {bool confirmed = false}) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('continue'),
      type: 'session.open',
      payload: {'continue': true, 'confirmed': confirmed},
    );
    return sendCommand(cmd);
  }

  /// The raw transcript entries of one of [sessionId]'s agents, read fresh
  /// from its child session [childSessionId].
  Future<List<Map<String, dynamic>>> getSubagentEntries(String sessionId, String childSessionId) async {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('sube'),
      type: 'session.getSubagentEntries',
      payload: {'childSessionId': childSessionId},
    );
    final res = await sendCommand(cmd);
    final data = res['data'] as Map<String, dynamic>? ?? res;
    final list = data['entries'];
    if (list is! List) throw const FormatException('Missing entries in daemon response');
    return list.whereType<Map<Object?, Object?>>().map(Map<String, dynamic>.from).toList();
  }

  Future<List<Map<String, dynamic>>> getSubagents(String sessionId) async =>
      (await getSubagentsWithLive(sessionId)).subagents;

  /// The session's subagents plus what the daemon knows of the worker they run
  /// in (`live`: `anyRunning`, `idleSince`, `workerAlive`, `workerGone`).
  Future<({List<Map<String, dynamic>> subagents, Map<String, dynamic> live})> getSubagentsWithLive(
    String sessionId,
  ) async {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('sub'),
      type: 'session.subagents',
      payload: {},
    );
    final res = await sendCommand(cmd);
    final data = res['data'] as Map<String, dynamic>? ?? res;
    final list = data['subagents'];
    if (list is! List) {
      throw const FormatException('Missing subagents in daemon response');
    }
    final live = data['live'];
    return (
      subagents: list.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
      live: live is Map ? Map<String, dynamic>.from(live) : <String, dynamic>{},
    );
  }

  Future<Map<String, dynamic>> steerSubagent(String sessionId, String subagentId, String message) {
    return sendPrompt(sessionId, 'Steer subagent $subagentId: $message', streamingBehavior: 'steer');
  }

  /// Stops a background subagent through pi-subagents' own stop (the one
  /// `/agents` uses), via PiFrame's bridge in the worker. Asking the main agent
  /// in chat could not work: it has no tool that stops an agent.
  /// Returns `{stopped: bool, reason?: String}`.
  Future<Map<String, dynamic>> stopSubagent(String sessionId, String subagentId) async {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('stopsub'),
      type: 'session.stopSubagent',
      payload: {'agentId': subagentId},
    );
    final res = await sendCommand(cmd);
    final data = res['data'] as Map<String, dynamic>? ?? res;
    return Map<String, dynamic>.from(data);
  }

  /// The generated-surface preferences every client shares (PCP spec 4.8).
  Future<Map<String, dynamic>> getSurfacePreferences() => _surfacePreferences('surface.getPreferences', const {});

  Future<Map<String, dynamic>> setSurfacePreferences({String? generation, bool? automaticRepair}) =>
      _surfacePreferences('surface.setPreferences', {'generation': ?generation, 'automaticRepair': ?automaticRepair});

  Future<Map<String, dynamic>> _surfacePreferences(String type, Map<String, dynamic> payload) => sendCommand(
    PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('surfpref'),
      type: type,
      payload: payload,
    ),
  );

  Future<Map<String, dynamic>> getDaemonConfig() {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('gdc'),
      type: 'daemon.getConfig',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setDaemonConfig(Map<String, dynamic> config) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('sdc'),
      type: 'daemon.setConfig',
      payload: config,
    );
    return sendCommand(cmd);
  }

  // ---------------------------------------------------------------------------
  // Remote Connection Management
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> getRemoteStatus() {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_stat'),
      type: 'remote.getStatus',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> startRemoteTunnel({String? tunnelProvider, String? customCommand, String? customUrl}) {
    final payload = <String, dynamic>{};
    if (tunnelProvider != null) payload['tunnelProvider'] = tunnelProvider;
    if (customCommand != null) payload['customCommand'] = customCommand;
    if (customUrl != null) payload['customUrl'] = customUrl;

    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_start'),
      type: 'remote.start',
      payload: payload,
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> installCloudflared() {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_inst_cf'),
      type: 'remote.installCloudflared',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> installTailscale() {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_inst_ts'),
      type: 'remote.installTailscale',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setTailscaleHostname(String hostname) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_set_ts_host'),
      type: 'remote.setTailscaleHostname',
      payload: {'hostname': hostname},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> stopRemoteTunnel() {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_stop'),
      type: 'remote.stop',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> generateRemotePairing({int? ttlMs}) {
    final payload = <String, dynamic>{};
    if (ttlMs != null) payload['ttlMs'] = ttlMs;

    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_pair'),
      type: 'remote.generatePairing',
      payload: payload,
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> revokeRemoteDevice(String deviceId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_rev'),
      type: 'remote.revokeDevice',
      payload: {'deviceId': deviceId},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> revokeAllRemoteDevices() {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_rev_all'),
      type: 'remote.revokeAll',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setRemoteDeviceMode({required String deviceId, required String mode}) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_dev_mode'),
      type: 'remote.setDeviceMode',
      payload: {'deviceId': deviceId, 'mode': mode},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> setRemoteOptions({String? defaultMode}) {
    final payload = <String, dynamic>{};
    if (defaultMode != null) payload['defaultMode'] = defaultMode;

    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('rem_opt'),
      type: 'remote.setOptions',
      payload: payload,
    );
    return sendCommand(cmd);
  }

  // Every workspace call takes an optional `folder`: another worktree of the session's repository to act on
  // instead of the session folder (#176).

  Future<Map<String, dynamic>> listWorkspaceFiles(String sessionId, {String? folder}) =>
      _workspaceCommand(sessionId, 'workspace.listFiles', {'folder': ?folder});

  Future<Map<String, dynamic>> readWorkspaceFile(String sessionId, String path, {String? folder}) =>
      _workspaceCommand(sessionId, 'workspace.readFile', {'path': path, 'folder': ?folder});

  Future<Map<String, dynamic>> saveWorkspaceFile(String sessionId, Map<String, dynamic> payload, {String? folder}) =>
      _workspaceCommand(sessionId, 'workspace.saveFile', {...payload, 'folder': ?folder});

  Future<Map<String, dynamic>> workspaceGitAction(String sessionId, Map<String, dynamic> payload, {String? folder}) =>
      _workspaceCommand(sessionId, 'workspace.gitAction', {...payload, 'folder': ?folder});

  /// The session folder and the other worktrees of its repository, session folder first.
  Future<List<WorkspaceFolderInfo>> listWorktrees(String sessionId) async {
    final cmd = PcpCommand.workspaceListWorktrees(commandId: newCommandId('wlw'), sessionId: sessionId);
    final response = await sendCommand(cmd);
    final data = (response['data'] as Map<String, dynamic>?) ?? response;
    final folders = data['folders'];
    if (folders is! List) return const [];
    return [for (final folder in folders) ?WorkspaceFolderInfo.fromJson(folder)];
  }

  Future<Map<String, dynamic>> _workspaceCommand(String sessionId, String type, Map<String, dynamic> payload) {
    final command = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('ws'),
      type: type,
      payload: payload,
    );
    return sendCommand(command);
  }

  Future<Map<String, dynamic>> refreshWorkspace(String sessionId, {String? folder}) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('wkr'),
      type: 'workspace.refresh',
      payload: {'folder': ?folder},
    );
    return sendCommand(cmd);
  }

  Future<WorkspaceListBranchesResult> listBranches(String sessionId, {String? folder}) async {
    final cmd = PcpCommand.workspaceListBranches(commandId: newCommandId('wlb'), sessionId: sessionId, folder: folder);
    final response = await sendCommand(cmd);
    final data = (response['data'] as Map<String, dynamic>?) ?? response;
    return WorkspaceListBranchesResult.fromJson(data);
  }

  Future<WorkspaceSwitchBranchResult> switchBranch(
    String sessionId,
    String branch, {
    String onDirty = 'block',
    bool pruneMissingWorktree = false,
    String? folder,
  }) async {
    final cmd = PcpCommand.workspaceSwitchBranch(
      commandId: newCommandId('wsb'),
      sessionId: sessionId,
      branch: branch,
      onDirty: onDirty,
      pruneMissingWorktree: pruneMissingWorktree,
      folder: folder,
    );
    final response = await sendCommand(cmd);
    final data = (response['data'] as Map<String, dynamic>?) ?? response;
    return WorkspaceSwitchBranchResult.fromJson(data);
  }

  /// Repairs the Git links of another worktree of the session's repository.
  Future<WorkspaceWorktreeInfo> repairWorktree(String sessionId, String path) async {
    final cmd = PcpCommand.workspaceRepairWorktree(commandId: newCommandId('wrw'), sessionId: sessionId, path: path);
    final response = await sendCommand(cmd);
    final data = (response['data'] as Map<String, dynamic>?) ?? response;
    return WorkspaceWorktreeInfo.fromJson(data) ?? WorkspaceWorktreeInfo(path: path, state: WorktreeState.missing);
  }

  Future<Map<String, dynamic>> getWorkspaceDiff(String sessionId, {String? filePath, String? folder}) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('wkd'),
      type: 'workspace.getDiff',
      payload: {'filePath': ?filePath, 'folder': ?folder},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> listSessions({String? query, int? limit}) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: '@daemon',
      commandId: newCommandId('lss'),
      type: 'session.list',
      payload: {'query': ?query, 'limit': ?limit, 'waitForInitialIndex': true},
    );
    return sendCommand(cmd).timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        // Expired reads must not be replayed alongside a fresh list on reconnect.
        _pendingCommands.remove(cmd.commandId);
        _inFlightCommands.remove(cmd.commandId);
        throw TimeoutException('session.list');
      },
    );
  }

  Future<Map<String, dynamic>> renameSession(String sessionId, String name) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('rns'),
      type: 'session.rename',
      payload: {'name': name},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> deleteSession(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('del'),
      type: 'session.delete',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> forkSession(String sessionId, {String? entryId}) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('frk'),
      type: 'session.fork',
      payload: {'entryId': ?entryId},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> cloneSession(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('cln'),
      type: 'session.clone',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> getSessionTree(String sessionId) {
    final cmd = PcpCommand(
      protocol: 1,
      id: 'cmd_${DateTime.now().millisecondsSinceEpoch}',
      ts: DateTime.now().millisecondsSinceEpoch,
      sessionId: sessionId,
      commandId: newCommandId('gtr'),
      type: 'session.getTree',
      payload: {},
    );
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> subscribeSystemMetrics() {
    return sendCommand(PcpCommand.systemMetricsSubscribe(commandId: newCommandId('cmd_metrics_sub')));
  }

  Future<Map<String, dynamic>> unsubscribeSystemMetrics() {
    return sendCommand(PcpCommand.systemMetricsUnsubscribe(commandId: newCommandId('cmd_metrics_unsub')));
  }

  Future<Map<String, dynamic>> openSide(String sessionId, {String? question}) {
    final cmd = PcpCommand.sideOpen(commandId: newCommandId('side_open'), sessionId: sessionId, question: question);
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> sidePrompt(String sideId, String text) {
    final cmd = PcpCommand.sidePrompt(commandId: newCommandId('side_prompt'), sideId: sideId, text: text);
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> sideAbort(String sideId) {
    final cmd = PcpCommand.sideAbort(commandId: newCommandId('side_abort'), sideId: sideId);
    return sendCommand(cmd);
  }

  Future<Map<String, dynamic>> sideClose(String sideId) {
    final cmd = PcpCommand.sideClose(commandId: newCommandId('side_close'), sideId: sideId);
    return sendCommand(cmd);
  }

  Stream<PcpEvent> events(String sessionId) {
    return _eventControllers.putIfAbsent(sessionId, () => StreamController<PcpEvent>.broadcast()).stream;
  }

  Stream<PcpSnapshot> snapshots(String sessionId) {
    return _snapshotControllers.putIfAbsent(sessionId, () => StreamController<PcpSnapshot>.broadcast()).stream;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reconnectTimer?.cancel();
    _cleanupChannel();
    for (final pending in _pendingCommands.values) {
      pending.completeError(StateError('PCP client is disposed'));
    }
    _pendingCommands.clear();
    _inFlightCommands.clear();
    unawaited(_attachFailures.close());
    unawaited(_connectionStateController.close());
    unawaited(_remoteModeController.close());
    for (final c in _eventControllers.values) {
      unawaited(c.close());
    }
    for (final c in _snapshotControllers.values) {
      unawaited(c.close());
    }
  }
}

/// The remote-access mode of a connection (PCP spec 3.1): [local] for the desktop app's own connection, [view] or
/// [control] for a paired device.
enum RemoteAccessMode {
  local,
  view,
  control;

  /// The mode a welcome or `remote.modeChanged` names; anything else is the desktop app's own connection.
  static RemoteAccessMode parse(Object? mode) => switch (mode) {
    'view' => view,
    'control' => control,
    _ => local,
  };

  /// Whether the daemon accepts control actions, such as pinning, from this connection. View mode refuses them
  /// with `REMOTE_FORBIDDEN`.
  bool get canControl => this != view;
}

class PcpException extends StateError implements Exception {
  final String code;
  final dynamic details;

  PcpException(super.message, {this.code = '', this.details = const <String, dynamic>{}});

  Map<String, dynamic> get detailsMap => details is Map<String, dynamic>
      ? details as Map<String, dynamic>
      : (details is Map ? Map<String, dynamic>.from(details as Map) : const {});

  List<Map<String, dynamic>> get validationErrors {
    if (details is List) {
      return (details as List)
          .whereType<Map<Object?, Object?>>()
          .map((m) => m.map<String, dynamic>((k, v) => MapEntry(k.toString(), v)))
          .toList();
    }
    return const [];
  }

  int get changedFiles => (detailsMap['changedFiles'] as num?)?.toInt() ?? 0;
  int get untrackedFiles => (detailsMap['untrackedFiles'] as num?)?.toInt() ?? 0;
  String? get stderr => detailsMap['stderr']?.toString();
  // BRANCH_IN_WORKTREE: the other worktree that has the branch checked out.
  String? get worktreePath => detailsMap['worktreePath']?.toString();
  WorktreeState get worktreeState => WorktreeState.parse(detailsMap['worktreeState']);
  bool get stashRetained => detailsMap['stashRetained'] == true;
  String? get stashMessage => detailsMap['stashMessage']?.toString();

  @override
  String toString() => 'Bad state: $message';
}

/// How usable another worktree is: [brokenLinks] when its folder exists but Git cannot follow its links,
/// [missing] when its folder is gone.
enum WorktreeState {
  ok,
  brokenLinks,
  missing;

  static WorktreeState parse(Object? value) => switch (value) {
    'brokenLinks' => brokenLinks,
    'missing' => missing,
    _ => ok,
  };
}

/// Another worktree of the repository, holding a branch.
class WorkspaceWorktreeInfo {
  final String path;
  final WorktreeState state;

  const WorkspaceWorktreeInfo({required this.path, this.state = WorktreeState.ok});

  static WorkspaceWorktreeInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'];
    if (path is! String || path.isEmpty) return null;
    return WorkspaceWorktreeInfo(path: path, state: WorktreeState.parse(json['state']));
  }

  Map<String, dynamic> toJson() => {'path': path, 'state': state.name};
}

/// A folder the workspace panes can show (#176): the session folder, or another worktree of its repository.
class WorkspaceFolderInfo {
  final String path;

  /// The checked-out branch, or null for a detached HEAD.
  final String? branch;
  final WorktreeState state;
  final bool isSessionFolder;

  const WorkspaceFolderInfo({
    required this.path,
    this.branch,
    this.state = WorktreeState.ok,
    this.isSessionFolder = false,
  });

  static WorkspaceFolderInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'];
    if (path is! String || path.isEmpty) return null;
    final branch = json['branch'];
    return WorkspaceFolderInfo(
      path: path,
      branch: branch is String && branch.isNotEmpty ? branch : null,
      state: WorktreeState.parse(json['state']),
      isSessionFolder: json['isSessionFolder'] == true,
    );
  }
}

class WorkspaceBranchInfo {
  final String name;
  final bool isCurrent;
  final String? upstream;
  final int? ahead;
  final int? behind;
  final int? lastCommitUnix;

  /// The other worktree that has this branch checked out, if any.
  final WorkspaceWorktreeInfo? worktree;

  const WorkspaceBranchInfo({
    required this.name,
    required this.isCurrent,
    this.upstream,
    this.ahead,
    this.behind,
    this.lastCommitUnix,
    this.worktree,
  });

  factory WorkspaceBranchInfo.fromJson(Map<String, dynamic> json) {
    return WorkspaceBranchInfo(
      name: json['name'] as String? ?? '',
      isCurrent: json['isCurrent'] as bool? ?? false,
      upstream: json['upstream'] as String?,
      ahead: (json['ahead'] as num?)?.toInt(),
      behind: (json['behind'] as num?)?.toInt(),
      lastCommitUnix: (json['lastCommitUnix'] as num?)?.toInt(),
      worktree: WorkspaceWorktreeInfo.fromJson(json['worktree']),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'isCurrent': isCurrent,
    if (upstream != null) 'upstream': upstream,
    if (ahead != null) 'ahead': ahead,
    if (behind != null) 'behind': behind,
    if (lastCommitUnix != null) 'lastCommitUnix': lastCommitUnix,
    if (worktree != null) 'worktree': worktree!.toJson(),
  };
}

class WorkspaceListBranchesResult {
  final List<WorkspaceBranchInfo> branches;
  final String? currentBranch;
  final bool detached;
  final String? headShortSha;

  const WorkspaceListBranchesResult({
    required this.branches,
    this.currentBranch,
    this.detached = false,
    this.headShortSha,
  });

  factory WorkspaceListBranchesResult.fromJson(Map<String, dynamic> json) {
    final rawBranches = (json['branches'] as List?) ?? const [];
    final branches = rawBranches.map((b) {
      if (b is Map<String, dynamic>) {
        return WorkspaceBranchInfo.fromJson(b);
      }
      return WorkspaceBranchInfo.fromJson(Map<String, dynamic>.from(b as Map));
    }).toList();

    return WorkspaceListBranchesResult(
      branches: branches,
      currentBranch: json['currentBranch'] as String?,
      detached: json['detached'] as bool? ?? false,
      headShortSha: json['headShortSha'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'branches': branches.map((b) => b.toJson()).toList(),
    if (currentBranch != null) 'currentBranch': currentBranch,
    'detached': detached,
    if (headShortSha != null) 'headShortSha': headShortSha,
  };
}

class WorkspaceSwitchBranchResult {
  final String currentBranch;
  final bool stashed;
  final String? stashMessage;

  const WorkspaceSwitchBranchResult({required this.currentBranch, required this.stashed, this.stashMessage});

  factory WorkspaceSwitchBranchResult.fromJson(Map<String, dynamic> json) {
    return WorkspaceSwitchBranchResult(
      currentBranch: json['currentBranch'] as String? ?? '',
      stashed: json['stashed'] as bool? ?? false,
      stashMessage: json['stashMessage'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'currentBranch': currentBranch,
    'stashed': stashed,
    if (stashMessage != null) 'stashMessage': stashMessage,
  };
}
