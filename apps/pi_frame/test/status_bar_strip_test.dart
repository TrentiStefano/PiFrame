// The home-screen app's status bar is translucent, so iOS shows what the app paints under it, and a theme change
// recolours it at once. The app paints that strip itself in the theme's background and starts its own layout
// below it, so every element sits where it sat under the old opaque bar.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/status_bar_strip.dart';

Widget _app({
  required double inset,
  Color color = const Color(0xFF2E3440),
  EdgeInsets safeArea = EdgeInsets.zero,
  ValueChanged<MediaQueryData>? seen,
}) => MediaQuery(
  data: MediaQueryData(size: const Size(390, 844), padding: safeArea, viewPadding: safeArea),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: StatusBarStrip(
      inset: inset,
      color: color,
      child: Builder(
        builder: (context) {
          seen?.call(MediaQuery.of(context));
          return SizedBox.expand(key: const Key('app'), child: Text('${MediaQuery.sizeOf(context).height}'));
        },
      ),
    ),
  ),
);

void main() {
  testWidgets('the app starts below the status bar, which shows the theme colour', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(inset: 47));

    expect(tester.getTopLeft(find.byKey(const Key('app'))).dy, 47);
    expect(tester.getSize(find.byKey(const Key('app'))).height, 844 - 47);
    expect(find.text('${844.0 - 47}'), findsOneWidget, reason: 'the app sees the height it is given');
    final strip = tester.widget<ColoredBox>(find.byKey(StatusBarStrip.stripKey));
    expect(strip.color, const Color(0xFF2E3440));
    expect(tester.getSize(find.byKey(StatusBarStrip.stripKey)).height, 47);

    await tester.pumpWidget(_app(inset: 47, color: const Color(0xFFF1F3F7)));
    expect(tester.widget<ColoredBox>(find.byKey(StatusBarStrip.stripKey)).color, const Color(0xFFF1F3F7));
  });

  testWidgets('the app gets no safe area above or below, as under the opaque bar, so nothing gains a margin', (
    tester,
  ) async {
    // viewport-fit=cover makes iOS report the status bar and the home indicator; the shell and the composer
    // would add that much space, and the bottom of the app would gain an empty band.
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late MediaQueryData media;
    await tester.pumpWidget(
      _app(inset: 47, safeArea: const EdgeInsets.only(top: 47, bottom: 34), seen: (value) => media = value),
    );

    expect(tester.getBottomLeft(find.byKey(const Key('app'))).dy, 844, reason: 'the app reaches the bottom edge');
    expect(media.padding, EdgeInsets.zero);
    expect(media.viewPadding, EdgeInsets.zero);
  });

  testWidgets('without a status bar inset (a browser tab, the desktop) nothing is added', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(inset: 0));

    expect(tester.getTopLeft(find.byKey(const Key('app'))).dy, 0);
    expect(find.byKey(StatusBarStrip.stripKey), findsNothing);
  });
}
