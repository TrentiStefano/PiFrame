// macOS draws the window buttons (traffic lights) above everything Flutter paints. Only the title bar left them
// room, so a long menu, the sessions drawer and a covering view slid underneath them.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/data/language/strings_shell.dart';
import 'package:pi_frame/features/sessions_sidebar/sessions_sidebar.dart';
import 'package:pi_frame/main.dart';
import 'package:pi_frame/ui/frame_anchored_menu.dart';
import 'package:pi_frame/ui/frame_dialog.dart';

/// The three 14 px buttons, 20 px apart, where the native window puts them.
Rect _windowButtons() {
  final window = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
  double constant(String name) => double.parse(RegExp('$name: CGFloat = (\\d+)').firstMatch(window)!.group(1)!);
  final left = constant('trafficLightLeading');
  return Rect.fromLTRB(left, constant('trafficLightCenterY') - 7, left + 54, constant('trafficLightCenterY') + 7);
}

Future<void> _open(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        desktopChromeProvider.overrideWithValue(true),
        desktopWindowLifecycleProvider.overrideWithValue(false),
        daemonEndpointProvider.overrideWith((ref) async => null),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionListProvider.overrideWith((ref) async => const []),
      ],
      child: const PiFrameApp(),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  const macOS = TargetPlatformVariant({TargetPlatform.macOS});
  final strings = ProviderContainer().read(appStringsProvider);

  testWidgets('a menu taller than the window stops below the window buttons', (tester) async {
    await _open(tester, const Size(1000, 700));
    showFrameMenu<int>(
      context: tester.element(find.byKey(const ValueKey('shell-settings-button'))),
      name: 'Models',
      anchor: const Rect.fromLTWH(30, 640, 120, 24),
      entries: [for (var i = 0; i < 40; i++) FrameMenuItem(value: i, label: 'Model $i', icon: Icons.memory)],
    ).ignore();
    await _settle(tester);

    final card = find.ancestor(of: find.text('Model 0'), matching: find.byType(SingleChildScrollView)).first;
    final top = tester.getTopLeft(card).dy;
    expect(top, greaterThan(_windowButtons().bottom));
    expect(top, lessThan(80), reason: 'it still uses the height below the title bar');
  }, variant: macOS);

  for (final width in [900.0, 1000.0]) {
    testWidgets('the sessions drawer puts its title beside the window buttons at $width px', (tester) async {
      await _open(tester, Size(width, 700));
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await _settle(tester);

      final sidebar = find.byType(SessionsSidebar);
      expect(tester.getTopLeft(sidebar), Offset.zero, reason: 'the drawer still fills the window height');
      final title = tester.getRect(find.descendant(of: sidebar, matching: find.text(strings.sidebarTitle)));
      final buttons = _windowButtons();
      expect(title.left, greaterThan(buttons.right));
      expect(title.center.dy, closeTo(buttons.center.dy, 2), reason: 'title and buttons share one line');
    }, variant: macOS);
  }

  testWidgets('a dialog that fills the window stays clear of the window buttons', (tester) async {
    await _open(tester, const Size(680, 560));
    final context = tester.element(find.byKey(const ValueKey('shell-settings-button')));
    showDialog<void>(
      context: context,
      builder: (_) => const Dialog(
        insetPadding: EdgeInsets.zero,
        child: SizedBox.expand(key: ValueKey('filling-dialog')),
      ),
    ).ignore();
    await _settle(tester);
    expect(tester.getTopLeft(find.byKey(const ValueKey('filling-dialog'))).dy, greaterThan(_windowButtons().bottom));
  }, variant: macOS);

  testWidgets('a list in a frame dialog gains no extra space on top', (tester) async {
    await _open(tester, const Size(1000, 700));
    final context = tester.element(find.byKey(const ValueKey('shell-settings-button')));
    showFrameDialogBuilder<void>(
      context: context,
      builder: (_) => FrameDialog<void>(
        title: 'Tree',
        body: SizedBox(
          key: const ValueKey('list-box'),
          height: 200,
          child: ListView(children: const [Text('First row')]),
        ),
      ),
    ).ignore();
    await _settle(tester);
    expect(tester.getTopLeft(find.text('First row')).dy, tester.getTopLeft(find.byKey(const ValueKey('list-box'))).dy);
  }, variant: macOS);

  testWidgets('the title bar keeps its place at the top of the window', (tester) async {
    await _open(tester, const Size(1000, 700));
    expect(tester.getCenter(find.byKey(const ValueKey('shell-settings-button'))).dy, _windowButtons().center.dy);
    expect(find.byType(AppShell), findsOneWidget);
  }, variant: macOS);

  testWidgets('Windows, whose caption buttons Flutter draws, reserves nothing', (tester) async {
    await _open(tester, const Size(1000, 700));
    expect(MediaQuery.paddingOf(tester.element(find.byType(AppShell))).top, 0);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
}
