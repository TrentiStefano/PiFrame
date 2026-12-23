import 'dart:async';

import 'package:pi_frame/data/surfaces/windows_visual_sandbox.dart';

/// The helper process without a process: it records its commands and says what a test tells it to.
class FakeHostProcess implements SurfaceHostProcess {
  FakeHostProcess(this.args);

  final List<String> args;
  final sent = <String>[];
  var closed = false;
  final _lines = StreamController<String>(sync: true);

  void say(String line) => _lines.add(line);
  void exit() => unawaited(_lines.close());

  @override
  Stream<String> get lines => _lines.stream;

  @override
  void send(String line) => sent.add(line);

  @override
  Future<void> close() async {
    closed = true;
    unawaited(_lines.close());
  }
}

/// Starts [FakeHostProcess]es. A mode that answers by itself (`--identity`, `--self-test`) says [answers] at once.
class FakeSurfaceHost {
  final processes = <FakeHostProcess>[];
  final answers = <String, List<String>>{
    '--identity': ['runtime=1.0', 'build=abc'],
    '--self-test': ['runtime=1.0', 'selftest=pass'],
  };
  Object? error;

  List<String> get modes => [for (final process in processes) process.args.first];

  Future<SurfaceHostProcess> call(List<String> args) async {
    final failure = error;
    if (failure != null) throw failure;
    final process = FakeHostProcess(args);
    processes.add(process);
    final said = answers[args.first];
    if (said != null) {
      scheduleMicrotask(() {
        said.forEach(process.say);
        process.exit();
      });
    }
    return process;
  }
}
