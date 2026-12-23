import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';

/// A backend that runs nothing: it records what the host asked and says what a test tells it to.
class FakeVisualSandbox implements VisualSandboxBackend {
  final channels = <FakeVisualChannel>[];
  Object? startError;

  /// Holds back every start until [release], to stop a visual while it is still starting.
  Completer<void>? gate;

  Iterable<FakeVisualChannel> get running => channels.where((channel) => !channel.stopped);

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    final error = startError;
    if (error != null) throw error;
    await gate?.future;
    final channel = FakeVisualChannel(start);
    channels.add(channel);
    return channel;
  }
}

/// Like [FakeVisualSandbox], for a renderer that exists only once it is painted, as a frame in a browser does.
class FakePaintedSandbox extends FakeVisualSandbox {
  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    final channel = FakePaintedChannel(start);
    channels.add(channel);
    return channel;
  }
}

class FakePaintedChannel extends FakeVisualChannel implements PaintedWhileStarting {
  FakePaintedChannel(super.start);
}

class FakeVisualChannel implements VisualSandboxChannel {
  FakeVisualChannel(this.start);

  final VisualStart start;
  final sent = <String>[];
  var stopped = false;
  final _messages = StreamController<String>(sync: true);

  void say(String message) => _messages.add(message);
  void ready() => say('{"type":"ready"}');
  void exit() => unawaited(_messages.close());

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) => sent.add(message);

  @override
  Widget get view => const Text('fake renderer');

  @override
  Future<void> stop() async => stopped = true;
}
