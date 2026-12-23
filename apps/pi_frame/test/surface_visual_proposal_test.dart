// What a custom visual may propose over the bridge (#327): bounded and validated by PiFrame, bound to the running
// instance, and limited in how often it changes.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';

import 'support/fake_visual_sandbox.dart';

const _start = VisualStart(
  kind: VisualKind.canvas,
  source: 'onmessage = () => {};',
  data: {},
  theme: {},
  width: 400,
  height: 300,
);

String _propose({Object? label = 'Scale up', Object? message = 'Run 4 workers.', Object? values = const {}}) =>
    jsonEncode({'type': 'propose', 'label': label, 'message': message, 'values': values});

void main() {
  late VisualSandboxSession session;

  Future<FakeVisualChannel> open(WidgetTester tester, {bool ready = true}) async {
    final backend = FakeVisualSandbox();
    session = VisualSandboxSession(backend, _start);
    addTearDown(session.dispose);
    unawaited(session.open());
    await tester.pump();
    final channel = backend.channels.single;
    if (ready) channel.ready();
    return channel;
  }

  testWidgets('a running visual proposes a label, a message and values, and hears nothing back', (tester) async {
    final channel = await open(tester);
    channel.say(
      _propose(
        values: {
          'workers': 4,
          'ratio': 0.5,
          'drain': true,
          'zone': 'eu',
          'queues': ['a', 'b'],
        },
      ),
    );
    final proposal = session.proposal!;
    expect((proposal.label, proposal.message), ('Scale up', 'Run 4 workers.'));
    expect(proposal.values, {
      'workers': 4,
      'ratio': 0.5,
      'drain': true,
      'zone': 'eu',
      'queues': ['a', 'b'],
    });
    expect(() => proposal.values['workers'] = 9, throwsUnsupportedError);
    expect(channel.sent, isEmpty);
    await tester.pump(visualProposalInterval);
  });

  testWidgets('anything outside the bounds stops the visual and leaves no proposal', (tester) async {
    for (final message in [
      _propose(label: ''),
      _propose(label: '  '),
      _propose(label: 'a' * 61),
      _propose(label: 'two\nlines'),
      _propose(label: 'Send \u202Eesrever'),
      _propose(label: 3),
      _propose(message: ''),
      _propose(message: 'a' * 501),
      _propose(message: List.filled(9, 'x').join('\n')),
      _propose(message: 'tab\there'),
      _propose(message: 'bell\u0007'),
      _propose(message: 'zero\u200Bwidth'),
      _propose(message: 'filler\u3164'),
      _propose(message: 'tag\u{E0041}'),
      _propose(message: 'z${'\u0301' * 6}'),
      _propose(values: null),
      _propose(values: [1]),
      _propose(values: {'bad key': 1}),
      _propose(
        values: {
          'nested': {'a': 1},
        },
      ),
      _propose(
        values: {
          'mixed': ['a', 1],
        },
      ),
      _propose(values: {'none': null}),
      _propose(values: {'huge': 1e300}),
      _propose(values: {'hidden': 'a\u202Eb'}),
      _propose(values: {'long': 'a' * 501}),
      _propose(values: {for (var i = 0; i < 17; i++) 'k$i': i}),
      _propose(values: {for (var i = 0; i < 16; i++) 'k$i': 'x' * 200}),
      '{"type":"propose","label":"a","message":"b"}',
      '{"type":"propose","label":"a","message":"b","values":{},"send":true}',
      '{"type":"submit"}',
    ]) {
      final channel = await open(tester);
      channel.say(message);
      expect((session.failure, session.proposal), (VisualFailure.badMessage, null), reason: message);
    }
  });

  testWidgets('nothing is proposed before ready, or after the visual is stopped or failed', (tester) async {
    (await open(tester, ready: false)).say(_propose());
    expect((session.failure, session.proposal), (VisualFailure.badMessage, null));

    final stopped = await open(tester);
    stopped.say(_propose());
    session.stop();
    expect(session.proposal, isNull);
    stopped.say(_propose(label: 'Late'));
    expect(session.proposal, isNull);

    final failed = await open(tester);
    failed.say(_propose());
    failed.say('nonsense');
    expect(session.proposal, isNull);
  });

  testWidgets('a flood changes the proposal at most once an interval, to the newest', (tester) async {
    final channel = await open(tester);
    var changes = 0;
    session.addListener(() => changes++);
    for (var i = 0; i < 20; i++) {
      channel.say(_propose(label: 'number $i'));
    }
    expect((session.proposal!.label, changes), ('number 0', 1));
    await tester.pump(visualProposalInterval);
    expect((session.proposal!.label, changes), ('number 19', 2));
    // The same proposal again is no change.
    await tester.pump(visualProposalInterval);
    channel.say(_propose(label: 'number 19'));
    await tester.pump(visualProposalInterval);
    expect(changes, 2);
  });

  testWidgets('the wheel is the visual\'s only if its first ready asked for it', (tester) async {
    (await open(tester, ready: false)).say('{"type":"ready"}');
    expect(session.wantsWheel, isFalse);

    final asked = await open(tester, ready: false);
    asked.say('{"type":"ready","wheel":true}');
    expect((session.phase, session.wantsWheel), (VisualSandboxPhase.running, true));

    final late_ = await open(tester);
    late_.say('{"type":"ready","wheel":true}');
    expect(session.wantsWheel, isFalse);

    (await open(tester, ready: false)).say('{"type":"ready","wheel":1}');
    expect(session.failure, VisualFailure.badMessage);
  });

  testWidgets('input reaches only a running visual', (tester) async {
    final channel = await open(tester, ready: false);
    session.sendInput({'type': 'pointer', 'phase': 'down', 'x': 1, 'y': 2, 'button': 0});
    expect(channel.sent, isEmpty);
    channel.ready();
    session.sendInput({'type': 'pointer', 'phase': 'down', 'x': 1, 'y': 2, 'button': 0});
    expect(jsonDecode(channel.sent.single), {'type': 'pointer', 'phase': 'down', 'x': 1, 'y': 2, 'button': 0});
  });
}
