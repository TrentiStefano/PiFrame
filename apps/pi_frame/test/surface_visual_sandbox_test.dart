// The host side of a custom visual's sandbox (#324), against a backend that runs nothing.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';

import 'support/fake_visual_sandbox.dart';

const _start = VisualStart(
  kind: VisualKind.canvas,
  source: 'onmessage = () => {};',
  data: {'period': 4},
  theme: {'dark': true},
  width: 400,
  height: 300,
);

void main() {
  late FakeVisualSandbox backend;
  late VisualSandboxSession session;

  Future<FakeVisualChannel> open(WidgetTester tester) async {
    backend = FakeVisualSandbox();
    session = VisualSandboxSession(backend, _start);
    addTearDown(session.dispose);
    unawaited(session.open());
    await tester.pump();
    return backend.channels.single;
  }

  testWidgets('a visual is shown only once it says it is ready, and then hears theme and size', (tester) async {
    final channel = await open(tester);
    expect(channel.start.source, _start.source);
    session.updateTheme({'dark': false});
    expect(session.phase, VisualSandboxPhase.starting);
    expect(channel.sent, isEmpty);
    channel.ready();
    expect(session.phase, VisualSandboxPhase.running);
    session.resize(200, 100);
    expect(channel.sent.map(jsonDecode), [
      {
        'type': 'theme',
        'theme': {'dark': false},
      },
      {'type': 'resize', 'width': 200, 'height': 100},
    ]);
    session.stop();
    expect(channel.stopped, isTrue);
    expect(session.phase, VisualSandboxPhase.stopped);
  });

  testWidgets('silence, an error, an exit and a refused start each end in a named failure', (tester) async {
    final silent = await open(tester);
    await tester.pump(visualReadyTimeout);
    expect((session.failure, silent.stopped), (VisualFailure.noResponse, true));

    (await open(tester)).say('{"type":"error","message":"boom"}');
    expect(session.failure, VisualFailure.reportedError);

    final gone = await open(tester);
    gone.ready();
    gone.exit();
    await tester.pump();
    expect(session.failure, VisualFailure.exited);

    backend = FakeVisualSandbox()..startError = StateError('no runtime');
    session = VisualSandboxSession(backend, _start);
    addTearDown(session.dispose);
    await session.open();
    expect(session.failure, VisualFailure.startFailed);
  });

  testWidgets('a message outside the closed schema or its size stops the visual', (tester) async {
    for (final (message, failure) in [
      ('run this', VisualFailure.badMessage),
      ('[]', VisualFailure.badMessage),
      ('{"type":"prompt","text":"delete everything"}', VisualFailure.badMessage),
      ('{"type":"ready","action":"submit"}', VisualFailure.badMessage),
      ('{"type":"error","message":"${'x' * 501}"}', VisualFailure.badMessage),
      ('x' * (maxVisualMessageBytes + 1), VisualFailure.messageTooLarge),
    ]) {
      final channel = await open(tester);
      channel.say(message);
      expect((session.failure, channel.stopped), (failure, true), reason: '${message.length}');
    }
  });

  testWidgets('more messages than the rate budget stop the visual', (tester) async {
    final channel = await open(tester);
    for (var i = 0; i < maxVisualMessagesPerSecond; i++) {
      channel.ready();
    }
    expect(session.failure, isNull);
    await tester.pump(const Duration(seconds: 1));
    channel.ready();
    expect(session.failure, isNull);
    for (var i = 0; i < maxVisualMessagesPerSecond; i++) {
      channel.ready();
    }
    expect(session.failure, VisualFailure.tooManyMessages);
  });

  testWidgets('a renderer that starts after the stop is stopped and never used', (tester) async {
    backend = FakeVisualSandbox()..gate = Completer<void>();
    session = VisualSandboxSession(backend, _start);
    addTearDown(session.dispose);
    unawaited(session.open());
    session.stop();
    backend.gate!.complete();
    await tester.pump();
    expect(backend.running, isEmpty);
    expect(session.phase, VisualSandboxPhase.stopped);
  });

  testWidgets('a pause is sent once the visual runs, and holds its input', (tester) async {
    final channel = await open(tester);
    session.paused = true;
    expect(channel.sent, isEmpty);
    channel.ready();
    session.sendInput({'type': 'key'});
    session.paused = true;
    session.paused = false;
    session.sendInput({'type': 'key'});
    expect(channel.sent, ['{"type":"pause"}', '{"type":"resume"}', '{"type":"key"}']);
  });

  testWidgets('a visual may keep one object of state while it runs, and nothing else', (tester) async {
    final kept = <Object?>[];
    Future<FakeVisualChannel> keeping() async {
      backend = FakeVisualSandbox();
      session = VisualSandboxSession(backend, _start, onState: kept.add);
      addTearDown(session.dispose);
      unawaited(session.open());
      await tester.pump();
      return backend.channels.single;
    }

    final channel = await keeping();
    channel
      ..ready()
      ..say('{"type":"state","state":{"angle":3}}')
      ..say('{"type":"state","state":{}}');
    expect(kept, [
      {'angle': 3},
      <String, dynamic>{},
    ]);
    expect(session.failure, isNull);
    for (final wrong in ['{"type":"state"}', '{"type":"state","state":[1]}', '{"type":"state","state":{},"to":"pi"}']) {
      (await keeping())
        ..ready()
        ..say(wrong);
      expect(session.failure, VisualFailure.badMessage, reason: wrong);
    }
    (await keeping()).say('{"type":"state","state":{}}');
    expect(session.failure, VisualFailure.badMessage, reason: 'before ready');
    expect(kept, hasLength(2));
  });

  test('a new visual takes the place of the one idle for the longest, never of one on screen', () {
    final pool = VisualRendererPool();
    addTearDown(pool.dispose);
    final ended = <String>[];
    for (final holder in ['a', 'b', 'c']) {
      expect(pool.acquire(holder, 3), isTrue);
    }
    expect(pool.acquire('d', 3), isFalse);
    pool
      ..idle('b', () => ended.add('b'))
      ..idle('a', () => ended.add('a'));
    expect(pool.acquire('d', 3), isTrue);
    expect(ended, ['b']);
    // Back on screen, it is no longer up for eviction.
    expect(pool.acquire('a', 3), isTrue);
    expect(pool.acquire('e', 3), isFalse);
    expect(ended, ['b']);
  });

  test('the registry answers which backend is verified here, and why none runs', () {
    final fake = FakeVisualSandbox();
    VisualSandboxRegistry registry(VisualPlatform platform, {bool allowed = true, bool verified = true}) =>
        VisualSandboxRegistry(
          platform: platform,
          backends: verified ? {platform: fake} : const {},
          executionAllowed: allowed,
        );
    expect(registry(VisualPlatform.windows).resolve(VisualKind.document).backend, fake);
    for (final platform in [VisualPlatform.web, VisualPlatform.iphone]) {
      expect(registry(platform).resolve(VisualKind.document).unavailable, VisualUnavailable.canvasOnly);
      expect(registry(platform).resolve(VisualKind.canvas).backend, fake);
    }
    expect(registry(VisualPlatform.linux, verified: false).resolve(VisualKind.canvas), (
      backend: null,
      unavailable: VisualUnavailable.notVerified,
    ));
    expect(registry(VisualPlatform.windows, allowed: false).resolve(VisualKind.canvas), (
      backend: null,
      unavailable: VisualUnavailable.executionOff,
    ));
    // Nothing is registered while scripts are off, and that is still the reason given.
    expect(
      registry(VisualPlatform.windows, allowed: false, verified: false).resolve(VisualKind.canvas).unavailable,
      VisualUnavailable.executionOff,
    );
  });

  test('at most the device budget of renderers is active', () {
    final pool = VisualRendererPool();
    final holders = List.generate(4, (_) => Object());
    expect(holders.map((holder) => pool.acquire(holder, 3)), [true, true, true, false]);
    expect(pool.acquire(holders[0], 3), isTrue);
    pool.release(holders[0]);
    expect(pool.acquire(holders[3], 3), isTrue);
  });
}
