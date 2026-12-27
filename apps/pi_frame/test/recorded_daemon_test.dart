import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/recorded_daemon.dart';

const _pid = 4242;
const _otherPid = 4343;
const _daemonCommand = r'"C:\Program Files\PiFrame\node.exe" "C:\Program Files\PiFrame\pi-agentd.cjs"';
const _unrelatedCommand = r'"C:\flutter\bin\cache\dart-sdk\bin\dart.exe" build';

/// The files outlive a crashed daemon, and the system can give its process id to any other program: "Restart daemon"
/// ended that program.
void main() {
  late Directory dir;
  late List<int> killed;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('piframe-recorded-daemon-');
    killed = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void write(String name, String content) => File('${dir.path}/$name').writeAsStringSync(content);
  void record({int? port}) {
    if (port != null) write('daemon.json', jsonEncode({'pid': _pid, 'port': port}));
    write('daemon.pid', '$_pid');
    write('daemon.lock', '$_pid');
    write('daemon.token', 'token');
  }

  Future<int> serve(FutureOr<void> Function(HttpRequest request) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen(handler);
    return server.port;
  }

  Future<int> serveHealth(int pid) => serve((request) async {
    request.response.write(jsonEncode({'ok': true, 'version': '1.7.0', 'pid': pid}));
    await request.response.close();
  });

  Future<int> closedPort() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    return port;
  }

  Future<bool> stop(Map<int, String?> commands) => HttpOverrides.runWithHttpOverrides(
    () => stopRecordedDaemon(
      dir.path,
      commandLineOf: (pid) async => commands[pid],
      kill: (pid) {
        killed.add(pid);
        return true;
      },
    ),
    _RealHttp(),
  );

  test('a daemon that answers with the recorded pid is stopped', () async {
    record(port: await serveHealth(_pid));
    expect(await stop({}), isTrue);
    expect(killed, [_pid]);
    expect(dir.listSync(), isEmpty);
  });

  test('an unrelated program that got the pid is not stopped, and the stale files go', () async {
    record(port: await closedPort());
    expect(await stop({_pid: _unrelatedCommand}), isTrue);
    expect(killed, isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('an unrelated program named only by daemon.pid and daemon.lock is not stopped', () async {
    record();
    expect(await stop({_pid: _unrelatedCommand}), isTrue);
    expect(killed, isEmpty);
  });

  test('another daemon on the recorded port does not vouch for the recorded pid', () async {
    record(port: await serveHealth(_otherPid));
    expect(await stop({_pid: _unrelatedCommand}), isTrue);
    expect(killed, isEmpty);
  });

  test('a hung daemon is recognised by its command line and stopped', () async {
    record(port: await serve((_) {}));
    expect(await stop({_pid: _daemonCommand}), isTrue);
    expect(killed, [_pid]);
  });

  test('a daemon that is still starting is stopped, not the program with the crashed daemon pid', () async {
    record(port: await closedPort());
    write('daemon.lock', '$_otherPid');
    expect(await stop({_pid: _unrelatedCommand, _otherPid: _daemonCommand}), isTrue);
    expect(killed, [_otherPid]);
  });

  test('when the process cannot be identified nothing is stopped and the files stay', () async {
    record(port: await closedPort());
    expect(await stop({_pid: null}), isFalse);
    expect(killed, isEmpty);
    expect(dir.listSync(), hasLength(4));
  });

  // `pnpm run run:daemon` runs `node --watch dist/main.js`: the path does not say whose dist/main.js it is.
  test('a hung development daemon with a relative path is not taken for an unrelated program', () async {
    final port = await serve((_) {});
    for (final command in [
      'node --watch dist/main.js',
      // The process that --watch starts, which is the daemon itself (Windows, Node 25; flags shortened).
      r'"C:\Program Files\nodejs\node.exe" --use-largepages=off --tls-cipher-list=HIGH:!aNULL --inspect-port=127.0.0.1:9229 dist/main.js',
      r'"C:\Program Files\nodejs\node.exe" .\dist\main.js --port 4100',
    ]) {
      record(port: port);
      expect(await stop({_pid: command}), isFalse, reason: command);
      expect(killed, isEmpty, reason: command);
      expect(dir.listSync(), hasLength(4), reason: command);
    }
  });

  test('daemon command lines are told from other programs', () async {
    record();
    Future<bool> isDaemon(String command) async {
      killed.clear();
      record();
      await stop({_pid: command});
      return killed.isNotEmpty;
    }

    for (final command in [
      _daemonCommand,
      r'node C:\Repos\PiFrame\apps\agentd\dist\main.js',
      r'C:\PiFrame\pi-agentd.exe --port 4100',
      '/opt/pi-frame/node /opt/pi-frame/pi-agentd.cjs',
      '/Applications/Pi Frame.app/Contents/MacOS/pi-agentd',
    ]) {
      expect(await isDaemon(command), isTrue, reason: command);
    }
    for (final command in [
      '',
      _unrelatedCommand,
      r'"C:\Program Files\nodejs\node.exe" server.js',
      r'node C:\work\shop\dist\main.js',
      'tail -f /home/me/pi-agentd.log',
      r'"C:\Windows\notepad.exe" C:\PiFrame\pi-agentd.cjs',
    ]) {
      expect(await isDaemon(command), isFalse, reason: command);
    }
  });

  test('the command line of a live process is read, and is empty for a missing one', () async {
    expect(await processCommandLine(pid), contains('flutter_tester'));
    // Process ids are at most 2^22 on Linux, 99999 on macOS and multiples of 4 on Windows.
    expect(await processCommandLine(99999999), isEmpty);
  });
}

/// `flutter test` answers every HTTP request with 400; these tests talk to a real loopback server.
class _RealHttp extends HttpOverrides {}
