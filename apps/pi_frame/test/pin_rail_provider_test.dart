// A session's pinned messages live on the daemon (ADR 0031). The client holds the pin rail per session: it loads
// it once the session's first messages are drawn (#233), follows the session.pinsChanged broadcast another client causes, and reloads after a snapshot or
// a reconnect (#248).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/pin_rail_provider.dart';

Map<String, dynamic> _rail(List<String> pinned) => {
  'messageCount': 4,
  'marks': [
    {
      'entryId': 'u1',
      'role': 'user',
      'position': 0,
      'excerpt': 'Make a plan',
      'timestamp': 1,
      'pinned': pinned.contains('u1'),
    },
    if (pinned.contains('a1'))
      {'entryId': 'a1', 'role': 'assistant', 'position': 1, 'excerpt': 'The plan', 'timestamp': 2, 'pinned': true},
    {
      'entryId': 'u2',
      'role': 'user',
      'position': 2,
      'excerpt': 'Ship it',
      'timestamp': 3,
      'pinned': pinned.contains('u2'),
    },
  ],
};

/// A daemon that keeps the pins in memory and lets the test push events and snapshots.
class _PinsClient extends PcpClient {
  _PinsClient() : super(port: 1, token: 'test');

  final pinned = <String>[];
  final calls = <String>[];
  final _events = StreamController<PcpEvent>.broadcast();
  final _snapshots = StreamController<PcpSnapshot>.broadcast();
  bool refuse = false;

  @override
  Stream<PcpEvent> events(String sessionId) => _events.stream.where((event) => event.sessionId == sessionId);

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => _snapshots.stream;

  @override
  Future<Map<String, dynamic>> getPins(String sessionId) async {
    calls.add('getPins');
    return {'data': _rail(pinned)};
  }

  @override
  Future<Map<String, dynamic>> setMessagePinned(String sessionId, String entryId, {required bool pinned}) async {
    calls.add('${pinned ? 'pin' : 'unpin'} $entryId');
    if (refuse) throw PcpException('blocked', code: 'REMOTE_FORBIDDEN');
    pinned ? this.pinned.add(entryId) : this.pinned.remove(entryId);
    return {'data': _rail(this.pinned)};
  }

  void broadcast(List<String> pins) => _events.add(
    SessionPinsChangedEvent(protocol: 1, id: 'evt', ts: 0, sessionId: 's1', seq: 0, payload: _rail(pins)),
  );

  void snapshot() => _snapshots.add(
    const PcpSnapshot(protocol: 1, id: 'snap', ts: 0, sessionId: 's1', seq: 5, payload: <String, dynamic>{}),
  );
}

void main() {
  late _PinsClient client;
  late ProviderContainer container;

  setUp(() {
    client = _PinsClient();
    container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWithValue(client),
        // No widgets here, so no frame is drawn: what waits for one runs at once.
        afterFrameProvider.overrideWithValue((action) => action()),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  /// Opens the session: the pin rail is read, then the session's first snapshot arrives and is drawn.
  Future<void> open() async {
    container.read(pinRailFamily('s1'));
    await settle();
    client.snapshot();
    await settle();
  }

  test('the pin rail loads once the session is opened, not before its first messages', () async {
    client.pinned.add('a1');
    container.read(pinRailFamily('s1'));
    await settle();
    expect(client.calls, isEmpty, reason: 'the first read waits for the first snapshot to be drawn');
    client.snapshot();
    await settle();
    expect(client.calls, ['getPins']);
    final rail = container.read(pinRailFamily('s1'));
    expect(rail.messageCount, 4);
    expect(rail.marks.map((mark) => mark.entryId), ['u1', 'a1', 'u2']);
    expect(rail.isPinned('a1'), isTrue);
    expect(rail.isPinned('u1'), isFalse);
  });

  test('pinning and unpinning send the command and show the daemon answer', () async {
    await open();
    final notifier = container.read(pinRailFamily('s1').notifier);
    await notifier.setPinned('u2', pinned: true);
    expect(container.read(pinRailFamily('s1')).isPinned('u2'), isTrue);
    await notifier.setPinned('u2', pinned: false);
    expect(container.read(pinRailFamily('s1')).isPinned('u2'), isFalse);
    expect(client.calls, ['getPins', 'pin u2', 'unpin u2']);
  });

  test('a pin made by another client arrives with the broadcast', () async {
    container.read(pinRailFamily('s1'));
    await settle();
    client.broadcast(['u1']);
    await settle();
    expect(container.read(pinRailFamily('s1')).isPinned('u1'), isTrue);
  });

  test('a snapshot, as after a reconnect, reloads the pins', () async {
    await open();
    client.pinned.add('u2');
    client.snapshot();
    await settle();
    expect(client.calls, ['getPins', 'getPins']);
    expect(container.read(pinRailFamily('s1')).isPinned('u2'), isTrue);
  });

  test('a refused pin keeps the rail and tells the caller that control mode is needed', () async {
    final notifier = container.read(pinRailFamily('s1').notifier);
    await settle();
    client.refuse = true;
    await expectLater(notifier.setPinned('u1', pinned: true), throwsA(isA<PinRequiresControlMode>()));
    expect(container.read(pinRailFamily('s1')).isPinned('u1'), isFalse);
  });
}
