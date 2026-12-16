import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _PickerSession extends SessionStateNotifier {
  _PickerSession({this.unavailable = false, String model = 'GPT-6 Luna'}) : super('picker', null) {
    state = SessionState(sessionId: 'picker', cwd: '/fixture', currentModel: model, contextWindowOverride: 272000);
  }
  final bool unavailable;
  int modelLoads = 0;
  Completer<List<Map<String, dynamic>>>? initialModels;
  final applied = <int?>[];
  @override
  Future<List<Map<String, dynamic>>> getAvailableModels() async {
    modelLoads++;
    // The composer can mount before the daemon is connected.
    if (modelLoads == 1 && initialModels != null) return initialModels!.future;
    if (modelLoads == 1 || unavailable) return [];
    return <Map<String, dynamic>>[
      {
        'provider': 'fixture',
        'id': 'gpt-6-luna',
        'name': 'GPT-6 Luna',
        'contextWindow': 1000000,
        'cost': {
          'tiers': [
            {'inputTokensAbove': 272000},
          ],
        },
      },
    ];
  }

  @override
  Future<void> setContextWindow(int? size) async {
    applied.add(size);
    state = state.copyWith(contextWindowOverride: size, clearContextWindowOverride: size == null);
  }

  @override
  Future<List<Map<String, dynamic>>> getCommands() async => [];
}

void main() {
  Future<void> mount(WidgetTester tester, _PickerSession session) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily('picker').overrideWith((ref) => session),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Composer(sessionId: 'picker'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final supported in [true, false]) {
    testWidgets('pending context slot resolves for supported=$supported', (tester) async {
      final catalog = Completer<List<Map<String, dynamic>>>();
      final session = _PickerSession(model: 'Fixture')..initialModels = catalog;
      await mount(tester, session);
      final chip = find.byKey(const ValueKey('composer-context-size-picker-btn'));
      expect(chip, findsOneWidget);
      expect(tester.widget<InkWell>(chip).onTap, isNull);
      catalog.complete([
        {
          'name': 'Fixture',
          'id': 'fixture',
          'contextWindow': 272000,
          if (supported)
            'cost': {
              'tiers': [
                {'inputTokensAbove': 100000},
              ],
            },
        },
      ]);
      await tester.pumpAndSettle();
      expect(chip, supported ? findsOneWidget : findsNothing);
      if (supported) expect(tester.widget<InkWell>(chip).onTap, isNotNull);
    });
  }

  testWidgets('chat context picker recovers catalog loaded before daemon connection and selects tier', (tester) async {
    final session = _PickerSession();
    await mount(tester, session);
    final chip = find.byKey(const ValueKey('composer-context-size-picker-btn'));
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(tester.element(find.byKey(const ValueKey('composer-context-size-dialog'))))?.transitionDuration,
      FrameMotionTokens.anchoredMenu,
    );
    expect(find.byKey(const ValueKey('composer-context-size-dialog')), findsOneWidget);
    expect(session.modelLoads, greaterThan(1));
    await tester.tap(find.byKey(const ValueKey('context-window-preset-dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('Custom').last, findsOneWidget);
    expect(ModalRoute.of(tester.element(find.text('Custom').last))?.transitionDuration, FrameMotionTokens.anchoredMenu);
    expect(find.text('272k (Base tier)').last, findsOneWidget);
    await tester.tap(find.text('1M (Max / extended tier)').last);
    await tester.pumpAndSettle();
    expect(session.applied.last, 1000000);
    expect(find.byKey(const ValueKey('context-window-custom-slider')), findsNothing);
    Navigator.of(tester.element(find.byKey(const ValueKey('composer-context-size-dialog')))).pop();
    await tester.pumpAndSettle();
    expect(find.descendant(of: chip, matching: find.text('1M')), findsOneWidget);

    // Custom at the model maximum must remain Custom when the shared selector reopens.
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('context-window-preset-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('context-window-custom-slider')), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const ValueKey('composer-context-size-dialog')))).pop();
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('context-window-custom-slider')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('context-window-preset-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('272k (Base tier)').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('context-window-custom-slider')), findsNothing);
    expect(session.applied.last, 272000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late initial catalog cannot overwrite the successful click retry', (tester) async {
    final session = _PickerSession()..initialModels = Completer<List<Map<String, dynamic>>>();
    await mount(tester, session);
    final chip = find.byKey(const ValueKey('composer-context-size-picker-btn'));
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(tester.element(find.byKey(const ValueKey('composer-context-size-dialog'))))?.transitionDuration,
      FrameMotionTokens.anchoredMenu,
    );
    expect(find.byKey(const ValueKey('composer-context-size-dialog')), findsOneWidget);
    session.initialModels!.complete([]);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const ValueKey('composer-context-size-dialog')))).pop();
    await tester.pumpAndSettle();
    await session.setContextWindow(null);
    await tester.pumpAndSettle();
    expect(find.descendant(of: chip, matching: find.text('1M')), findsOneWidget);
  });

  testWidgets('chat context picker reports unavailable metadata instead of silently ignoring taps', (tester) async {
    await mount(tester, _PickerSession(unavailable: true));
    await tester.tap(find.byKey(const ValueKey('composer-context-size-picker-btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Model context not available'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-context-size-dialog')), findsNothing);
  });
}
