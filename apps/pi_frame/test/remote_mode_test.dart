// A paired device learns its remote-access mode from the welcome and follows remote.modeChanged, so the app can
// hide what view mode refuses (PCP spec 3.1 and 5.4).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/remote_mode_provider.dart';

/// A loopback daemon that welcomes the client with [welcomeMode] and can push a mode change.
class _Daemon {
  late final HttpServer server;
  WebSocket? socket;
  final Map<String, dynamic> welcome;

  _Daemon(String? welcomeMode)
    : welcome = {
        'protocol': 1,
        'kind': 'welcome',
        'id': 'w',
        'ts': 0,
        'type': 'connection.welcome',
        'payload': {'clientId': 'c1', 'remoteMode': ?welcomeMode},
      };

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final socket = this.socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        if (frame['kind'] == 'hello') socket.add(jsonEncode(welcome));
      });
    });
  }

  void changeMode(String mode) => socket!.add(
    jsonEncode({
      'protocol': 1,
      'kind': 'event',
      'id': 'ev',
      'ts': 0,
      'sessionId': '@daemon',
      'seq': 0,
      'type': 'remote.modeChanged',
      'payload': {'mode': mode},
    }),
  );

  Future<void> stop() async {
    await socket?.close();
    await server.close(force: true);
  }
}

Future<PcpClient> _connect(_Daemon daemon) async {
  final client = PcpClient(port: daemon.server.port, token: 'test');
  final ready = Completer<void>();
  client.connectionStateStream.listen((state) {
    if (state == DaemonConnectionState.connected && !ready.isCompleted) ready.complete();
  });
  client.connect();
  await ready.future.timeout(const Duration(seconds: 3));
  return client;
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('the desktop app has no remote mode and can control', () async {
    final daemon = _Daemon(null);
    await daemon.start();
    addTearDown(daemon.stop);
    final client = await _connect(daemon);
    addTearDown(client.dispose);
    expect(client.remoteMode, RemoteAccessMode.local);
    expect(client.remoteMode.canControl, isTrue);
  });

  test('a view-mode device learns its mode and follows a switch to control mode', () async {
    final daemon = _Daemon('view');
    await daemon.start();
    addTearDown(daemon.stop);
    final client = await _connect(daemon);
    addTearDown(client.dispose);
    final container = ProviderContainer(overrides: [pcpClientProvider.overrideWithValue(client)]);
    addTearDown(container.dispose);

    expect(container.read(remoteModeProvider), RemoteAccessMode.view);
    expect(container.read(remoteModeProvider).canControl, isFalse);

    daemon.changeMode('control');
    await _until(() => container.read(remoteModeProvider) == RemoteAccessMode.control);
    expect(container.read(remoteModeProvider), RemoteAccessMode.control);
  });
}
