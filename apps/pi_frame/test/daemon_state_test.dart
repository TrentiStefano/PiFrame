import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

class _AttachClient extends PcpClient {
  _AttachClient() : super(port: 0, token: 'test');
  final history = StreamController<PcpSnapshot>.broadcast();
  bool rejected = false;

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => history.stream;

  @override
  Future<Map<String, dynamic>> sendCommand(PcpCommand command) async {
    if (!rejected) {
      rejected = true;
      throw PcpException('session unavailable', code: 'SESSION_NOT_FOUND');
    }
    return {};
  }

  @override
  void dispose() {
    unawaited(history.close());
    super.dispose();
  }
}

class PromptClient extends PcpClient {
  final bool reject;
  final prompts = <String>[];

  PromptClient({this.reject = false}) : super(port: 0, token: 'test');

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  @override
  Future<Map<String, dynamic>> sendPrompt(
    String sessionId,
    String text, {
    String? streamingBehavior,
    List<dynamic>? images,
  }) async {
    prompts.add(text);
    if (reject) throw StateError('Model unavailable');
    return {'state': 'completed'};
  }
}

class ListClient extends PcpClient {
  int calls = 0;
  ListClient() : super(port: 0, token: 'test');
  @override
  Future<Map<String, dynamic>> listSessions({String? query, int? limit}) async {
    calls++;
    return {
      'state': 'completed',
      'data': {
        'sessions': [
          {'id': 'visible'},
        ],
      },
    };
  }
}

class IndexEventClient extends StartupRaceClient {
  final indexEvents = StreamController<PcpEvent>.broadcast(sync: true);

  @override
  Stream<PcpEvent> events(String sessionId) => indexEvents.stream;

  @override
  void dispose() {
    unawaited(indexEvents.close());
    super.dispose();
  }
}

class FailingListClient extends PcpClient {
  FailingListClient() : super(port: 0, token: 'test');

  @override
  Future<Map<String, dynamic>> listSessions({String? query, int? limit}) async {
    throw StateError('session list unavailable');
  }
}

class StartupRaceClient extends ListClient {
  DaemonConnectionState current = DaemonConnectionState.authenticating;
  final changes = StreamController<DaemonConnectionState>.broadcast(sync: true);

  @override
  DaemonConnectionState get state => current;

  @override
  Stream<DaemonConnectionState> get connectionStateStream => changes.stream;

  void setConnectionState(DaemonConnectionState next) {
    current = next;
    changes.add(next);
  }

  @override
  void dispose() {
    unawaited(changes.close());
    super.dispose();
  }
}

void main() {
  test('a rejected initial attach can be retried and an empty snapshot finishes loading', () async {
    final client = _AttachClient();
    final container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWithValue(client),
        // No widgets here, so no frame is drawn: what waits for one runs at once.
        afterFrameProvider.overrideWithValue((action) => action()),
      ],
    );
    addTearDown(() {
      container.dispose();
      client.dispose();
    });
    final provider = sessionStateFamily('saved');
    expect(container.read(provider).historyLoad, HistoryLoad.pending);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(provider).historyLoad, HistoryLoad.failed);
    container.read(provider.notifier).retryHistory();
    expect(container.read(provider).historyLoad, HistoryLoad.pending);
    client.history.add(
      const PcpSnapshot(
        protocol: 1,
        id: 'snapshot',
        ts: 1,
        sessionId: 'saved',
        seq: 0,
        payload: {
          'session': {'readOnly': true},
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(container.read(provider).historyLoad, HistoryLoad.ready);
    expect(container.read(provider).entries, isEmpty);
  });

  group('a prompt that failed while the daemon restarted', () {
    Future<List<SessionEntry>> entriesAfterSnapshot({required List<Map<String, dynamic>> recorded}) async {
      final client = _AttachClient();
      final notifier = SessionStateNotifier('saved', client, afterFrame: (action) => action());
      addTearDown(() {
        notifier.dispose();
        client.dispose();
      });
      notifier.state = notifier.state.copyWith(
        entries: const [
          SessionEntry(id: 'old', role: 'user', text: 'Earlier question', timestamp: 100),
          SessionEntry(
            id: 'usr_500',
            role: 'user',
            text: 'Show the orbit',
            timestamp: 500,
            metadata: {'sendError': 'Daemon restarted'},
          ),
        ],
      );
      client.history.add(
        PcpSnapshot(
          protocol: 1,
          id: 'snapshot',
          ts: 1,
          sessionId: 'saved',
          seq: 0,
          payload: {
            'transcript': {'entries': recorded},
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);
      return notifier.state.entries;
    }

    Map<String, dynamic> user(String id, String text, int timestamp) => {
      'id': id,
      'message': {'role': 'user', 'content': text, 'timestamp': timestamp},
    };

    test('stays in the chat, to be sent again, when the new daemon does not know it', () async {
      // The same words sent before do not stand for this one.
      final entries = await entriesAfterSnapshot(recorded: [user('a', 'Show the orbit', 100)]);
      expect(entries.map((entry) => entry.id), ['a', 'usr_500']);
      expect(entries.last.metadata?['sendError'], 'Daemon restarted');
    });

    test('gives way to the recorded message when it had arrived after all', () async {
      final entries = await entriesAfterSnapshot(recorded: [user('b', 'Show the orbit', 520)]);
      expect(entries.map((entry) => entry.id), ['b']);
    });
  });

  test('session list loads when handshake completes during initial state delivery', () async {
    final client = StartupRaceClient();
    final container = ProviderContainer(overrides: [pcpClientProvider.overrideWithValue(client)]);
    var connected = false;
    final connectionListener = container.listen(connectionStateProvider, (_, next) {
      if (!connected && next.value == DaemonConnectionState.authenticating) {
        connected = true;
        client.setConnectionState(DaemonConnectionState.connected);
      }
    });
    final listListener = container.listen(sessionListProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(connectionStateProvider).value, DaemonConnectionState.connected);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    expect(client.calls, 1);
    connectionListener.close();
    listListener.close();
    container.dispose();
    client.dispose();
  });

  test('session list loads if connected before subscription and after reconnect', () async {
    final client = StartupRaceClient()..current = DaemonConnectionState.connected;
    final container = ProviderContainer(overrides: [pcpClientProvider.overrideWithValue(client)]);
    final listener = container.listen(sessionListProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    expect(client.calls, 1);

    client.setConnectionState(DaemonConnectionState.reconnecting);
    await Future<void>.delayed(Duration.zero);
    client.setConnectionState(DaemonConnectionState.connected);
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    expect(client.calls, 2);
    listener.close();
    container.dispose();
    client.dispose();
  });

  test('session list refreshes when handshake completes', () async {
    final changes = StreamController<DaemonConnectionState>();
    final client = ListClient();
    final container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWithValue(client),
        connectionStateProvider.overrideWith((ref) => changes.stream),
      ],
    );
    final listener = container.listen(sessionListProvider, (_, _) {});
    changes.add(DaemonConnectionState.disconnected);
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), isEmpty);
    changes.add(DaemonConnectionState.connected);
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    expect(client.calls, 1);
    changes.add(DaemonConnectionState.reconnecting);
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    changes.add(DaemonConnectionState.connected);
    await Future<void>.delayed(Duration.zero);
    await container.read(sessionListProvider.future);
    expect(client.calls, 2);
    listener.close();
    container.dispose();
    client.dispose();
    await changes.close();
  });

  test('real handshake requests sessions without a manual refresh', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requested = Completer<void>();
    final serverSubscription = server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        if (message['kind'] == 'hello') {
          socket.add(jsonEncode({'kind': 'welcome'}));
        } else if (message['type'] == 'session.list') {
          expect(message['payload'], containsPair('waitForInitialIndex', true));
          socket.add(
            jsonEncode({
              'kind': 'result',
              'commandId': message['commandId'],
              'payload': {
                'state': 'completed',
                'data': {
                  'sessions': [
                    {'id': 'visible'},
                  ],
                },
              },
            }),
          );
          if (!requested.isCompleted) requested.complete();
        }
      });
    });
    final client = PcpClient(port: server.port, token: 'test');
    final container = ProviderContainer(overrides: [pcpClientProvider.overrideWithValue(client)]);
    final listener = container.listen(sessionListProvider, (_, _) {});
    addTearDown(() async {
      listener.close();
      container.dispose();
      client.dispose();
      await serverSubscription.cancel();
      await server.close(force: true);
    });

    client.connect();
    await requested.future.timeout(const Duration(seconds: 3));
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
  });

  test('session list ignores progress events but reloads completed index updates', () async {
    final client = IndexEventClient()..current = DaemonConnectionState.connected;
    final container = ProviderContainer(overrides: [pcpClientProvider.overrideWithValue(client)]);
    final listener = container.listen(sessionListProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    expect(client.calls, 1);

    client.indexEvents.add(
      const SessionIndexChangedEvent(
        protocol: 1,
        id: 'progress',
        ts: 1,
        sessionId: '@daemon',
        seq: 0,
        payload: {'refreshing': true},
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(client.calls, 1);

    client.indexEvents.add(
      const SessionIndexChangedEvent(
        protocol: 1,
        id: 'updated',
        ts: 2,
        sessionId: '@daemon',
        seq: 0,
        payload: {
          'updated': [
            {'id': 'visible'},
          ],
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(await container.read(sessionListProvider.future), [
      {'id': 'visible'},
    ]);
    expect(client.calls, 2);
    listener.close();
    container.dispose();
    client.dispose();
  });

  test('session list errors are not mistaken for an empty list', () async {
    final client = FailingListClient();
    final container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWithValue(client),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
      ],
    );
    await container.read(connectionStateProvider.future);
    await expectLater(container.read(sessionListProvider.future), throwsA(isA<StateError>()));
    container.dispose();
    client.dispose();
  });

  test('failed prompt remains on transcript and retry reuses its bubble', () async {
    final client = PromptClient();
    final notifier = SessionStateNotifier('prompt', client)
      ..state = const SessionState(
        sessionId: 'prompt',
        cwd: '/test',
        entries: [
          SessionEntry(
            id: 'user_failed',
            role: 'user',
            text: 'hello',
            timestamp: 1000,
            metadata: {'sendError': 'previous error'},
          ),
        ],
      );

    await notifier.retryFailedPrompt('user_failed');

    expect(client.prompts, ['hello']);
    expect(notifier.state.entries, hasLength(1));
    expect(notifier.state.entries.single.id, startsWith('usr_'));
    expect(notifier.state.entries.single.metadata?['sendError'], isNull);

    notifier.dispose();
    client.dispose();
  });

  test('failed send retains optimistic bubble with its error', () async {
    final client = PromptClient(reject: true);
    final notifier = SessionStateNotifier('prompt', client);

    await expectLater(notifier.sendPrompt('hello'), throwsA(isA<StateError>()));

    expect(notifier.state.entries, hasLength(1));
    expect(notifier.state.entries.single.text, 'hello');
    expect(notifier.state.entries.single.metadata?['sendError'], 'Model unavailable');

    notifier.dispose();
    client.dispose();
  });

  test('full snapshot restores runtime and nested Pi messages atomically', () {
    final state = applySessionSnapshot('test', 42, {
      'session': {'cwd': '/project', 'readOnly': true},
      'runtime': {
        'status': 'awaiting_user',
        'queue': {
          'steering': ['later'],
        },
      },
      'transcript': {
        'entries': [
          {
            'type': 'message',
            'id': 'entry',
            'timestamp': '2026-01-01T00:00:00Z',
            'message': {'role': 'user', 'content': 'History'},
          },
        ],
      },
      'liveMessage': {
        'content': [
          {'type': 'text', 'text': 'Streaming'},
          {'type': 'thinking', 'thinking': 'Reasoning'},
        ],
      },
      'activeTools': [
        {'toolCallId': 'call1', 'toolName': 'read', 'isRunning': true},
      ],
      'pendingUiRequests': [
        {
          'requestId': 'ui1',
          'options': ['Yes'],
        },
      ],
    });
    expect(state.entries.single.text, 'History');
    expect(state.entries.single.id, 'entry');
    expect(state.entries.single.timestamp, greaterThan(0));
    expect(state.agentStatus, AgentStatus.awaitingUser);
    expect(state.readOnly, true);
    expect(state.currentStreamingText, 'Streaming');
    expect(state.currentStreamingThinking, 'Reasoning');
    expect(state.activeToolCalls['call1']!.isRunning, true);
    expect(state.steeringQueue, ['later']);
    expect(state.pendingUiRequests.single['options'], ['Yes']);
    expect(state.lastAppliedSeq, 42);
    final empty = applySessionSnapshot('test', 0, {
      'transcript': {'entries': <dynamic>[]},
    });
    expect(empty.entries, isEmpty);
    expect(empty.currentStreamingText, isEmpty);
    expect(empty.agentStatus, AgentStatus.settled);
  });
}
