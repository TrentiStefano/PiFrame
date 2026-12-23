// The page's side of the web sandbox (#324): the handshake with the frame and the deadlines the page owns. The frame is
// faked here; its script is tested in apps/agentd/src/server/test/visualFrame.test.ts.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/visual_frame_link.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';

const _start = VisualStart(
  kind: VisualKind.canvas,
  source: 'onmessage = () => {};',
  data: {'period': 4},
  theme: {'dark': true},
  width: 400,
  height: 300,
);

class _Frame implements VisualSandboxBackend {
  _Frame([this.libraries = const []]);

  final List<String> libraries;
  final posted = <Map<String, dynamic>>[];
  var terminated = 0;
  late VisualFrameLink link;

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async => link = VisualFrameLink(
    start,
    libraries: libraries,
    post: (wire) => posted.add(jsonDecode(wire) as Map<String, dynamic>),
    terminate: () async => terminated++,
    view: const SizedBox(),
  );

  void say(Map<String, Object?> message) => link.receive(jsonEncode(message));
  void worker(Map<String, Object?> bridge) => say({'k': 'msg', 'data': jsonEncode(bridge)});
  Iterable<Map<String, dynamic>> get pings => posted.where((message) => message['k'] == 'ping');
  void pong() => say({'k': 'pong', 'n': pings.last['n']});
}

void main() {
  late _Frame frame;
  late VisualSandboxSession session;

  Future<void> open(WidgetTester tester, {bool ready = true}) async {
    frame = _Frame();
    session = VisualSandboxSession(frame, _start);
    addTearDown(session.dispose);
    unawaited(session.open());
    await tester.pump();
    frame.say({'k': 'hello'});
    if (ready) frame.worker({'type': 'ready'});
    await tester.pump();
  }

  testWidgets('the frame is given the text of the libraries with the program', (tester) async {
    frame = _Frame(['// d3']);
    session = VisualSandboxSession(frame, _start);
    addTearDown(session.dispose);
    unawaited(session.open());
    await tester.pump();
    frame.say({'k': 'hello'});

    expect(frame.posted.single['libraries'], ['// d3']);
    frame.worker({'type': 'ready'});
  });

  testWidgets('the frame is given the visual once it says hello, and then theme and size', (tester) async {
    await open(tester);

    expect(frame.posted.first, {
      'k': 'start',
      'source': _start.source,
      'data': '{"period":4}',
      'theme': {'dark': true},
      'width': 400,
      'height': 300,
    });
    expect(session.phase, VisualSandboxPhase.running);
    session.resize(200, 300);
    expect(frame.posted.last, {'k': 'msg', 'data': '{"type":"resize","width":200.0,"height":300.0}'});
  });

  testWidgets('a worker that keeps answering the page stays', (tester) async {
    await open(tester);

    for (var beat = 0; beat < 20; beat++) {
      await tester.pump(visualHeartbeat);
      frame.pong();
    }

    expect(frame.pings.length, greaterThan(10));
    expect(session.phase, VisualSandboxPhase.running);
  });

  for (final ready in [true, false]) {
    testWidgets('a worker that stops answering is terminated by the page, ready $ready', (tester) async {
      await open(tester, ready: ready);

      await tester.pump(visualHeartbeat);
      await tester.pump(visualHeartbeatDeadline);

      expect((session.failure, frame.terminated), (VisualFailure.noResponse, 1));
      expect(frame.posted.last, {'k': 'stop'});
      await tester.pump(visualHeartbeatDeadline);
      expect(frame.pings.length, 1, reason: 'no timer outlives the frame');
    });
  }

  testWidgets('a pong for another ping does not count', (tester) async {
    await open(tester);

    await tester.pump(visualHeartbeat);
    frame.say({'k': 'pong', 'n': -1});
    await tester.pump(visualHeartbeatDeadline);

    expect(session.failure, VisualFailure.noResponse);
  });

  for (final (report, failure) in [
    ({'k': 'flood'}, VisualFailure.tooManyMessages),
    ({'k': 'oversize'}, VisualFailure.messageTooLarge),
    ({'k': 'bad'}, VisualFailure.badMessage),
    ({'k': 'hello'}, VisualFailure.badMessage),
    ({'k': 'msg', 'data': 4}, VisualFailure.badMessage),
  ]) {
    testWidgets('$report ends the visual as ${failure.name}', (tester) async {
      await open(tester);

      frame.say(report);
      await tester.pump();

      expect((session.failure, frame.terminated), (failure, 1));
    });
  }

  testWidgets('a frame that loads another document is gone', (tester) async {
    await open(tester);

    frame.link.exited();
    await tester.pump();

    expect((session.failure, frame.terminated), (VisualFailure.exited, 1));
  });

  testWidgets('stopping terminates the frame and ignores whatever it still says', (tester) async {
    await open(tester);

    session.stop();
    await tester.pump();
    frame.say({'k': 'bad'});

    expect((session.phase, frame.terminated), (VisualSandboxPhase.stopped, 1));
    await tester.pump(visualHeartbeatDeadline);
    expect(frame.pings, isEmpty);
  });
}
