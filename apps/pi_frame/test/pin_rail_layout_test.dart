// The pin rail places each mark at its message's position in the branch, as a share of the track, and merges marks
// that sit closer than the minimum spacing into one tick, bright if any of them is pinned (#249).
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/pin_rail.dart';

PinRailMark _mark(String id, int position, {bool pinned = false, String role = 'user'}) =>
    PinRailMark(entryId: id, role: role, position: position, excerpt: id, pinned: pinned);

void main() {
  test('each mark sits at the middle of its message share of the track', () {
    final rail = PinRail(
      messageCount: 10,
      marks: [
        _mark('u0', 0),
        _mark('a5', 5, pinned: true, role: 'assistant'),
      ],
    );
    final ticks = layoutPinRail(rail, trackHeight: 1000, minSpacing: 8);
    expect(ticks.map((tick) => tick.offset), [50, 550]);
    expect(ticks.map((tick) => tick.pinned), [false, true]);
  });

  test('marks closer than the minimum spacing merge, bright if any is pinned', () {
    final rail = PinRail(
      messageCount: 200,
      marks: [
        _mark('u0', 0),
        _mark('a1', 1, pinned: true, role: 'assistant'),
        _mark('u2', 2),
        _mark('u100', 100),
      ],
    );
    final ticks = layoutPinRail(rail, trackHeight: 400, minSpacing: 8);
    expect(ticks, hasLength(2));
    expect(ticks.first.marks.map((mark) => mark.entryId), ['u0', 'a1', 'u2']);
    expect(ticks.first.pinned, isTrue);
    expect(ticks.first.primary.entryId, 'a1', reason: 'a merged tick jumps to its pinned message');
    expect(ticks.last.pinned, isFalse);
  });

  test('marks arrive in any order and come out top to bottom', () {
    final rail = PinRail(messageCount: 4, marks: [_mark('u3', 3), _mark('u0', 0)]);
    expect(layoutPinRail(rail, trackHeight: 400, minSpacing: 8).map((tick) => tick.primary.entryId), ['u0', 'u3']);
  });

  test('an empty rail or track has no ticks', () {
    expect(layoutPinRail(PinRail.empty, trackHeight: 400, minSpacing: 8), isEmpty);
    expect(layoutPinRail(PinRail(messageCount: 2, marks: [_mark('u0', 0)]), trackHeight: 0, minSpacing: 8), isEmpty);
  });
}
