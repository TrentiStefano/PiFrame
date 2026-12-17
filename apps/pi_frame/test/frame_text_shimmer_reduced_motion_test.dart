// Under reduced motion the text shimmer holds still and asks for no frames
// (#300): its loop used to keep ticking behind the static text, so a running
// steps group drew the window at display rate with Reduce motion on.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/ui/frame_text_shimmer.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

Widget _shimmer({required bool reduced}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduced),
  child: Theme(
    data: ThemeData(extensions: [FrameTokens.dark]),
    child: const Directionality(
      textDirection: TextDirection.ltr,
      child: FrameTextShimmer(text: 'Running 3 steps', style: TextStyle(fontSize: 12)),
    ),
  ),
);

void main() {
  testWidgets('under reduced motion the shimmer schedules no frames', (tester) async {
    await tester.pumpWidget(_shimmer(reduced: true));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('turning reduced motion on stops a running shimmer, and off starts it again', (tester) async {
    await tester.pumpWidget(_shimmer(reduced: false));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isTrue, reason: 'the shimmer sweeps with motion on');

    await tester.pumpWidget(_shimmer(reduced: true));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(_shimmer(reduced: false));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isTrue);
  });
}
