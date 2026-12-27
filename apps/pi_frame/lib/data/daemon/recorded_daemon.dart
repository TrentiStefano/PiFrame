import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A busy daemon can answer late; a short timeout made the app think it was dead and spawn a duplicate.
const daemonHealthTimeout = Duration(seconds: 3);
const _commandLineTimeout = Duration(seconds: 10);

const _runtimeFileNames = ['daemon.json', 'daemon.token', 'daemon.pid', 'daemon.lock'];

/// The executable is the daemon, or Node running the daemon's bundle or its development build.
final _daemonCommandLine = RegExp(
  r'^"?([^"]*[\\/])?(pi-agentd(\.exe)?"?(\s|$)|node(\.exe)?"?\s+"?[^"]*(pi-agentd\.cjs|agentd[\\/]dist[\\/]main\.js)"?(\s|$))',
  caseSensitive: false,
);

/// Node running a relative `dist/main.js`, as the daemon's `dev` script does (`--watch` puts many flags before it).
/// Any other project can have the same command line, so it neither proves nor excludes a daemon.
final _ambiguousCommandLine = RegExp(
  r'^"?([^"]*[\\/])?node(\.exe)?"?\s(.*\s)?"?(\.[\\/])?dist[\\/]main\.js"?(\s|$)',
  caseSensitive: false,
);

/// Stops the daemon that the files in [runtimeDir] name and deletes those files.
///
/// The files outlive a crash, and the system can give the crashed daemon's process id to any other program: a process
/// is stopped only when it is a PiFrame daemon. Returns false, with the files left in place, when that could not be
/// found out: a second daemon must not start next to one that may still run.
Future<bool> stopRecordedDaemon(
  String runtimeDir, {
  Future<String?> Function(int pid) commandLineOf = processCommandLine,
  bool Function(int pid) kill = Process.killPid,
}) async {
  final info = await _readDaemonJson(File('$runtimeDir/daemon.json'));
  final infoPid = info?['pid'];
  final port = info?['port'];
  final pids = <int>{
    if (infoPid is int) infoPid,
    ?await _readPid(File('$runtimeDir/daemon.pid')),
    ?await _readPid(File('$runtimeDir/daemon.lock')),
  }.where((pid) => pid > 0);

  final daemons = <int>[];
  for (final pid in pids) {
    final isDaemon =
        (pid == infoPid && port is int ? await _answersAsDaemon(port, pid) : null) ??
        await _runsDaemonCommand(pid, commandLineOf);
    if (isDaemon == null) return false;
    if (isDaemon) daemons.add(pid);
  }

  for (final pid in daemons) {
    try {
      kill(pid);
    } catch (_) {}
  }
  await deleteRuntimeFiles(runtimeDir);
  return true;
}

Future<void> deleteRuntimeFiles(String runtimeDir) async {
  for (final name in _runtimeFileNames) {
    final file = File('$runtimeDir/$name');
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// The daemon's health answer when it comes from the process [pid], otherwise null.
Map<String, dynamic>? healthOfDaemon(http.Response response, Object? pid) {
  if (response.statusCode != 200 || pid is! int) return null;
  try {
    final health = jsonDecode(response.body);
    return health is Map<String, dynamic> && health['pid'] == pid ? health : null;
  } on FormatException {
    return null;
  }
}

/// Whether the process [pid] answers on [port] as a daemon; null when nobody answers, as with a hung daemon.
Future<bool?> _answersAsDaemon(int port, int pid) async {
  try {
    final response = await http.get(Uri.parse('http://127.0.0.1:$port/api/health')).timeout(daemonHealthTimeout);
    return healthOfDaemon(response, pid) != null;
  } catch (_) {
    return null;
  }
}

/// Whether the process [pid] was started as a daemon; null when its command line cannot tell.
Future<bool?> _runsDaemonCommand(int pid, Future<String?> Function(int pid) commandLineOf) async {
  final commandLine = (await commandLineOf(pid))?.trim();
  if (commandLine == null) return null;
  if (_daemonCommandLine.hasMatch(commandLine)) return true;
  return _ambiguousCommandLine.hasMatch(commandLine) ? null : false;
}

/// The command line of the process [pid]: empty when there is no such process, null when the lookup failed.
Future<String?> processCommandLine(int pid) async {
  try {
    if (Platform.isWindows) {
      final script = "(Get-CimInstance Win32_Process -Filter 'ProcessId=$pid' -ErrorAction Stop).CommandLine";
      final result = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(_commandLineTimeout);
      return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
    }
    // `ps` exits with 1 and prints nothing when there is no such process.
    final result = await Process.run('ps', ['-ww', '-p', '$pid', '-o', 'command=']).timeout(_commandLineTimeout);
    return '${result.stderr}'.trim().isEmpty ? '${result.stdout}'.trim() : null;
  } catch (_) {
    return null;
  }
}

Future<Map<String, dynamic>?> _readDaemonJson(File file) async {
  try {
    final data = jsonDecode(await file.readAsString());
    return data is Map<String, dynamic> ? data : null;
  } catch (_) {
    return null;
  }
}

Future<int?> _readPid(File file) async {
  try {
    return int.tryParse((await file.readAsString()).trim());
  } catch (_) {
    return null;
  }
}
