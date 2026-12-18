// The pin rail lays its marks out as a compact column centred in the track, one tick every pitch in branch order,
// and merges consecutive marks only when there are more marks than room, bright if any of them is pinned (#249).
// A tick's place never depends on message lengths, so it does not move while the transcript scrolls.
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/pin_rail.dart';

PinRailMark _mark(String id, int position, {bool pinned = false, String role = 'user'}) =>
    PinRailMark(entryId: id, role: role, position: position, excerpt: id, pinned: pinned);

void main() {
  test('marks form a compact column centred in the track, one pitch apart', () {
    final rail = PinRail(
      messageCount: 400,
      marks: [
        _mark('u0', 0),
        _mark('a5', 5, pinned: true, role: 'assistant'),
        _mark('u300', 300),
      ],
    );
    final ticks = layoutPinRail(rail, trackHeight: 1000, pitch: 8);
    expect(ticks.map((tick) => tick.offset), [492, 500, 508]);
    expect(ticks.map((tick) => tick.pinned), [false, true, false]);
  });

  test('a long branch merges consecutive marks so the column fits, bright if any is pinned', () {
    final rail = PinRail(
      messageCount: 200,
      marks: [
        for (var i = 0; i < 100; i++) _mark('u$i', i * 2),
        _mark('a1', 1, pinned: true, role: 'assistant'),
      ],
    );
    final ticks = layoutPinRail(rail, trackHeight: 400, pitch: 8);
    expect(ticks, hasLength(50));
    expect(ticks.first.offset, 4);
    expect(ticks.last.offset, 396);
    expect([for (final tick in ticks) ...tick.marks].map((mark) => mark.entryId), hasLength(101), reason: 'none lost');
    expect(ticks.first.marks.map((mark) => mark.entryId), ['u0', 'a1']);
    expect(ticks.first.pinned, isTrue);
    expect(ticks.first.primary.entryId, 'a1', reason: 'a merged tick jumps to its pinned message');
    expect(ticks.first.holds('u0'), isTrue);
    expect(ticks.last.pinned, isFalse);
  });

  test('marks arrive in any order and come out top to bottom', () {
    final rail = PinRail(messageCount: 4, marks: [_mark('u3', 3), _mark('u0', 0)]);
    expect(layoutPinRail(rail, trackHeight: 400, pitch: 8).map((tick) => tick.primary.entryId), ['u0', 'u3']);
  });

  test('an empty rail or track has no ticks', () {
    expect(layoutPinRail(PinRail.empty, trackHeight: 400, pitch: 8), isEmpty);
    expect(layoutPinRail(PinRail(messageCount: 2, marks: [_mark('u0', 0)]), trackHeight: 0, pitch: 8), isEmpty);
  });
}
