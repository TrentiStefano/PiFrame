import 'dart:ui' show SemanticsRole, Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show OpacityLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/ui/frame_icon_action.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _anchor = ValueKey<String>('anchor');
const _disabled = ValueKey<String>('disabled');
const _first = ValueKey<String>('first');
const _last = ValueKey<String>('last');
const _menuName = 'Actions';

const _entries = [
  FrameMenuItem(key: _first, value: 'first', label: 'First', icon: Icons.copy_outlined),
  FrameMenuItem(key: _disabled, value: 'disabled', label: 'Unavailable', icon: Icons.copy_outlined, enabled: false),
  FrameMenuDivider<String>(),
  FrameMenuItem(key: _last, value: 'last', label: 'Last', icon: Icons.copy_outlined),
];

Widget _host({
  Alignment alignment = Alignment.center,
  List<FrameMenuEntry<String>> entries = _entries,
  String? initialValue,
  ValueChanged<String>? onSelected,
  VoidCallback? onCanceled,
  Widget Function(Widget)? wrapTrigger,
  bool reduceMotion = false,
}) {
  final trigger = FrameIconMenu<String>(
    key: _anchor,
    tooltip: _menuName,
    icon: FrameIcons.more,
    itemBuilder: (_) => entries,
    initialValue: initialValue,
    onSelected: onSelected,
    onCanceled: onCanceled,
  );
  return MaterialApp(
    theme: ThemeData(extensions: const [FrameTokens.dark]),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: child!,
    ),
    home: Scaffold(
      body: Align(alignment: alignment, child: wrapTrigger?.call(trigger) ?? trigger),
    ),
  );
}

Finder get _button => find.byKey(_anchor);
Finder get _firstRow => find.byKey(_first);
Finder get _lastRow => find.byKey(_last);
Finder get _card => find.ancestor(of: _firstRow, matching: find.byType(Material)).first;

Future<void> _open(WidgetTester tester) async {
  await tester.tap(_button);
  await tester.pumpAndSettle();
}

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

bool _triggerHasFocus(WidgetTester tester) {
  final button = find.descendant(of: _button, matching: find.byType(IconButton));
  return tester.widget<IconButton>(button).focusNode!.hasPrimaryFocus;
}

void _expectOpacity(WidgetTester tester, double expected) {
  final layers = tester.layers.whereType<OpacityLayer>();
  expect(layers.map((layer) => layer.alpha), contains(closeTo(expected * 255, 1)));
}

void main() {
  testWidgets('the popup opens above its trigger with the anchored card width and gap', (tester) async {
    await tester.pumpWidget(_host());
    final anchor = tester.getRect(_button);

    await _open(tester);
    final card = tester.getRect(_card);

    expect(card.left, closeTo(anchor.left, 4));
    expect(card.width, 248);
    expect(anchor.top - card.bottom, 20);

    final material = tester.widget<Material>(_card);
    final shape = material.shape! as RoundedRectangleBorder;
    expect(material.color, FrameTokens.dark.surfaceElevated);
    expect(shape.borderRadius, BorderRadius.circular(24));
    expect(shape.side.width, 1);
    expect(shape.side.color, FrameTokens.dark.borderStrong.withValues(alpha: 0.4));
    expect(material.elevation, 12);
    expect(material.shadowColor, Colors.black.withValues(alpha: 0.3));
    expect(material.clipBehavior, Clip.antiAlias);
    final row = tester.getRect(_firstRow);
    expect(row.width, 232);
    expect(row.height, lessThanOrEqualTo(40));
    expect(row.topLeft, card.topLeft + const Offset(8, 8));
    final ink = tester.widget<InkWell>(find.descendant(of: _firstRow, matching: find.byType(InkWell)));
    expect(ink.borderRadius, BorderRadius.circular(16));
  });

  testWidgets('mouse hover leaves no keyboard outline', (tester) async {
    await tester.pumpWidget(_host());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final point = tester.getCenter(_button);
    await mouse.down(point);
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(_firstRow));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('frame-focus-ring')), findsNothing);
  });

  testWidgets('flips below near the top and clamps to the right margin', (tester) async {
    _size(tester, const Size(420, 400));
    await tester.pumpWidget(_host(alignment: Alignment.topRight));

    await _open(tester);
    final card = tester.getRect(_card);

    expect(card.top - tester.getBottomRight(_button).dy, 20);
    expect(card.right, 412);
    expect(card.width, 248);
  });

  testWidgets('remains anchored and narrows to preserve both margins on resize', (tester) async {
    _size(tester, const Size(420, 500));
    await tester.pumpWidget(_host(alignment: Alignment.bottomRight));
    await _open(tester);

    tester.view.physicalSize = const Size(174, 350);
    await tester.pumpAndSettle();
    final card = tester.getRect(_card);

    expect(card.left, 8);
    expect(card.right, 166);
    expect(tester.getTopLeft(_button).dy - card.bottom, 20);
  });

  testWidgets('scrolls to the remaining actions when there is too little space', (tester) async {
    _size(tester, const Size(420, 140));
    String? selected;
    await tester.pumpWidget(_host(alignment: Alignment.topCenter, onSelected: (value) => selected = value));

    await _open(tester);
    expect(_firstRow.hitTestable(), findsOneWidget);
    expect(_lastRow.hitTestable(), findsNothing);
    final scroll = find.descendant(of: _card, matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(_lastRow, 60, scrollable: scroll);
    await tester.tap(_lastRow);
    await tester.pump();
    expect(selected, 'last');
  });

  testWidgets('scrolls the selected action into view when the menu opens by keyboard', (tester) async {
    _size(tester, const Size(420, 140));
    final choices = <String>[];
    await tester.pumpWidget(_host(alignment: Alignment.topCenter, initialValue: 'last', onSelected: choices.add));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_lastRow.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(choices, ['last']);
  });

  testWidgets('removing the trigger closes the menu without selecting', (tester) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    final choices = <String>[];
    await tester.pumpWidget(
      _host(
        onSelected: choices.add,
        wrapTrigger: (trigger) => ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (_, visible, _) => visible ? trigger : const SizedBox.shrink(),
        ),
      ),
    );
    await _open(tester);

    show.value = false;
    await tester.pumpAndSettle();
    expect(_firstRow, findsNothing);
    expect(choices, isEmpty);
  });

  final hidingWidgets = <String, Widget Function(Widget, bool)>{
    'IndexedStack': (trigger, visible) =>
        IndexedStack(index: visible ? 0 : 1, children: [trigger, const SizedBox.shrink()]),
    'Offstage': (trigger, visible) => Offstage(offstage: !visible, child: trigger),
  };
  for (final entry in hidingWidgets.entries) {
    testWidgets('closes the menu when ${entry.key} hides the mounted trigger', (tester) async {
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      var canceled = 0;
      await tester.pumpWidget(
        _host(
          onCanceled: () => canceled++,
          wrapTrigger: (trigger) => ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, visible, _) => entry.value(trigger, visible),
          ),
        ),
      );
      await _open(tester);
      expect(_firstRow, findsOneWidget);

      show.value = false;
      await tester.pumpAndSettle();
      expect(find.byKey(_anchor, skipOffstage: false), findsOneWidget);
      expect(_firstRow, findsNothing);
      expect(canceled, 1);
    });
  }

  testWidgets('keeps the menu open for a painted trigger excluded from semantics', (tester) async {
    await tester.pumpWidget(_host(wrapTrigger: (trigger) => ExcludeSemantics(child: trigger)));
    await _open(tester);
    expect(_firstRow, findsOneWidget);
  });

  testWidgets('backdrop and Escape cancel; the trigger can reopen by keyboard', (tester) async {
    final choices = <String>[];
    var canceled = 0;
    await tester.pumpWidget(_host(onSelected: choices.add, onCanceled: () => canceled++));
    await _open(tester);

    final barrier = find.byWidgetPredicate((widget) => widget is ModalBarrier && widget.semanticsLabel == 'Dismiss');
    expect(tester.widget<ModalBarrier>(barrier).color, Colors.black.withValues(alpha: 0.12));
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(canceled, 1);
    expect(_firstRow, findsNothing);
    expect(_triggerHasFocus(tester), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_firstRow, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(canceled, 2);
    expect(choices, isEmpty);
    expect(_firstRow, findsNothing);
    expect(_triggerHasFocus(tester), isTrue);
  });

  // #276: closing a menu with the mouse gave its trigger focus back, and the
  // trigger then kept the focus ring and the focus tint (a double border).
  testWidgets('a mouse dismissal keeps focus on the trigger without the ring or the focus tint', (tester) async {
    await tester.pumpWidget(_host());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final ring = find.descendant(of: _button, matching: find.byKey(const ValueKey<String>('frame-focus-ring')));
    final iconButton = find.descendant(of: _button, matching: find.byType(IconButton));
    Color? focusTint() => tester.widget<IconButton>(iconButton).style!.overlayColor!.resolve({WidgetState.focused});

    await mouse.down(tester.getCenter(_button));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_firstRow, findsOneWidget);
    await mouse.down(const Offset(2, 2));
    await mouse.up();
    await mouse.moveTo(const Offset(2, 2));
    await tester.pumpAndSettle();

    expect(_firstRow, findsNothing);
    expect(_triggerHasFocus(tester), isTrue);
    expect(ring, findsNothing);
    expect(focusTint()!.a, 0);

    // The keyboard still reopens the menu, and closing it by keyboard shows the ring.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_firstRow, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_triggerHasFocus(tester), isTrue);
    expect(ring, findsOneWidget);
    expect(focusTint()!.a, greaterThan(0));
    // One outline only: the button itself draws no focused side inside the ring.
    expect(tester.widget<IconButton>(iconButton).style!.side!.resolve({WidgetState.focused}), BorderSide.none);
  });

  testWidgets('names the menu and items and supports selected focus and arrow navigation', (tester) async {
    final choices = <String>[];
    await tester.pumpWidget(_host(initialValue: 'last', onSelected: choices.add));
    await _open(tester);

    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      final menuNode = find.ancestor(
        of: _firstRow,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.role == SemanticsRole.menu,
        ),
      );
      final menu = tester.getSemantics(menuNode).getSemanticsData();
      final disabled = tester.getSemantics(find.byKey(_disabled)).getSemanticsData();
      final last = tester.getSemantics(_lastRow).getSemanticsData();
      expect(menu.role, SemanticsRole.menu);
      expect(menu.label, _menuName);
      expect(disabled.role, SemanticsRole.menuItem);
      expect(disabled.label, 'Unavailable');
      expect(disabled.flagsCollection.isEnabled, Tristate.isFalse);
      expect(last.label, 'Last');
      expect(last.flagsCollection.isFocused, Tristate.isTrue);
      expect(last.flagsCollection.isSelected, Tristate.isTrue);
    } finally {
      semantics.dispose();
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(choices, ['first']);
    expect(_card, findsOneWidget); // The action ran before the exit finished.
    await tester.pumpAndSettle();
    expect(_triggerHasFocus(tester), isTrue);
  });

  testWidgets('shows a 2 px focus ring on the action reached by keyboard', (tester) async {
    await tester.pumpWidget(_host());
    await _open(tester);

    Finder rowRing(Finder row) =>
        find.descendant(of: row, matching: find.byKey(const ValueKey<String>('frame-focus-ring')));
    expect(rowRing(_firstRow), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(rowRing(_firstRow), findsNothing);
    final decoration = tester.widget<DecoratedBox>(rowRing(_lastRow)).decoration as BoxDecoration;
    final border = decoration.border! as Border;
    expect(border.top.width, 2);
    expect(border.top.color, FrameTokens.dark.focusRing);
  });

  testWidgets('uses the first enabled action when the selected item is disabled', (tester) async {
    final choices = <String>[];
    await tester.pumpWidget(_host(initialValue: 'disabled', onSelected: choices.add));
    await _open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(choices, ['first']);
  });

  testWidgets('opens in 200ms on the standard enter curve without overshoot, then reverses', (tester) async {
    await tester.pumpWidget(_host());
    final anchor = tester.getRect(_button);
    await tester.tap(_button);
    await tester.pump();

    expect(tester.getRect(_card).bottomLeft, Offset(anchor.left, anchor.top - 20));
    expect(tester.getRect(_card).width, closeTo(248 * 0.6, 0.01));

    expect(FrameMotionTokens.anchoredMenu, const Duration(milliseconds: 200));
    expect(FrameMotionTokens.anchoredMenuEnterCurve, FrameMotionTokens.enterCurve);
    await tester.pump(const Duration(milliseconds: 50));
    _expectOpacity(tester, Curves.easeOut.transform(0.5));
    expect(
      tester.getRect(_card).width,
      closeTo(248 * (0.6 + 0.4 * FrameMotionTokens.enterCurve.transform(0.25)), 0.01),
    );
    for (var elapsed = 60; elapsed <= 190; elapsed += 10) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(tester.getRect(_card).width, lessThanOrEqualTo(248), reason: 'overshoot at ${elapsed}ms');
    }
    expect(tester.layers.whereType<OpacityLayer>().every((layer) => layer.alpha == 255), isTrue);
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.getRect(_card).width, 248);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final half = Curves.easeIn.transform(0.5);
    expect(tester.getRect(_card).width, closeTo(248 * (0.6 + 0.4 * half), 0.01));
    _expectOpacity(tester, half);
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.layers.whereType<OpacityLayer>().every((layer) => layer.alpha == 0 || layer.alpha == 255), isTrue);
    await tester.pumpAndSettle();
    expect(_firstRow, findsNothing);
  });

  for (final openingMilliseconds in [50, 200]) {
    testWidgets('dismissing at ${openingMilliseconds}ms closes from the painted state over 160ms', (tester) async {
      await tester.pumpWidget(_host());
      await tester.tap(_button);
      await tester.pump();
      await tester.pump(Duration(milliseconds: openingMilliseconds));
      final openingWidth = tester.getRect(_card).width;
      final openingOpacity = openingMilliseconds == 50 ? Curves.easeOut.transform(0.5) : 1.0;

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(tester.getRect(_card).width, closeTo(openingWidth, 0.01));
      if (openingOpacity < 1) _expectOpacity(tester, openingOpacity);

      await tester.pump(const Duration(milliseconds: 80));
      final half = Curves.easeIn.transform(0.5);
      const closedWidth = 248 * 0.6;
      expect(tester.getRect(_card).width, closeTo(closedWidth + (openingWidth - closedWidth) * half, 0.01));
      _expectOpacity(tester, openingOpacity * half);
      await tester.pump(const Duration(milliseconds: 79));
      expect(_firstRow, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(tester.layers.whereType<OpacityLayer>().every((layer) => layer.alpha == 0 || layer.alpha == 255), isTrue);
      await tester.pumpAndSettle();
      expect(_firstRow, findsNothing);
    });
  }

  testWidgets('reduced motion keeps the fade and holds the card at full size', (tester) async {
    await tester.pumpWidget(_host(reduceMotion: true));
    await tester.tap(_button);
    await tester.pump();
    expect(tester.getRect(_card).width, 248);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getRect(_card).width, 248);
    _expectOpacity(tester, Curves.easeOut.transform(0.5));

    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    _expectOpacity(tester, Curves.easeIn.transform(0.5));
    expect(tester.getRect(_card).width, 248);
    await tester.pumpAndSettle();
  });
}
