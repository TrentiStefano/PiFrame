import 'dart:convert';
import 'dart:io';

// The preview is a Dart parent, and Dart hands its child an overlapped pipe, which the
// .NET console reader never receives from. Only a Dart parent can show that.
const _startDeadline = Duration(seconds: 20);
const _replyDeadline = Duration(seconds: 8);

Future<void> main(List<String> args) async {
  final helper = await Process.start(args.single, ['--hold']);
  final lines = helper.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .asBroadcastStream();
  helper.stderr.drain<void>().ignore();
  try {
    final seen = <String>[];
    await lines
        .firstWhere((l) {
          seen.add(l);
          return l == 'status=ready';
        })
        .timeout(
          _startDeadline,
          onTimeout: () => throw StateError('No surface after: $seen'),
        );
    final applied = lines.firstWhere((l) => l == 'bounds=300x200');
    helper.stdin.writeln('bounds 1 2 300 200');
    await applied.timeout(_replyDeadline);
    await helper.stdin.close();
    final code = await helper.exitCode.timeout(_replyDeadline);
    if (code != 0) throw StateError('The helper exited with $code.');
    stdout.writeln('pipe=delivered');
  } finally {
    helper.kill();
  }
}
