import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/layout_breakpoints.dart';
import 'package:pi_frame/app/startup_intro.dart';
import 'package:pi_frame/ui/startup_assemble_animation.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

void main() {
  Future<void> pumpIntro(WidgetTester tester, {required double width, required bool plays}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: StartupIntro(plays: plays, skipIntro: true, child: const Text('app')),
      ),
    );
  }

  group('Startup intro in the single-pane layout (#230)', () {
    testWidgets('does not play on a phone-width screen, even when this launch would play it', (tester) async {
      // `plays` is true on the first run and on every launch with the setting on.
      await pumpIntro(tester, width: 390, plays: true);

      expect(find.byType(StartupAssembleOverlay), findsNothing);
      expect(find.text('app'), findsOneWidget);
    });

    testWidgets('does not play just below the single-pane breakpoint', (tester) async {
      await pumpIntro(tester, width: kSinglePaneLayoutMaxWidth - 1, plays: true);

      expect(find.byType(StartupAssembleOverlay), findsNothing);
    });

    testWidgets('still plays in the multi-pane layout', (tester) async {
      await pumpIntro(tester, width: kSinglePaneLayoutMaxWidth, plays: true);

      expect(find.byType(StartupAssembleOverlay), findsOneWidget);
    });

    testWidgets('keeps its launch decision when the window is resized', (tester) async {
      await pumpIntro(tester, width: 1200, plays: true);
      tester.view.physicalSize = const Size(390, 800);
      await tester.pump();

      expect(find.byType(StartupAssembleOverlay), findsOneWidget);
    });

    testWidgets('does not play on a wide screen when this launch does not play it', (tester) async {
      await pumpIntro(tester, width: 1200, plays: false);

      expect(find.byType(StartupAssembleOverlay), findsNothing);
    });
  });
}
