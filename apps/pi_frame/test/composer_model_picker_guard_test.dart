import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _DuplicateNamePickerSession extends SessionStateNotifier {
  _DuplicateNamePickerSession() : super('slow-picker', null) {
    state = const SessionState(
      sessionId: 'slow-picker',
      cwd: '/fixture',
      currentModel: 'Shared',
      currentModelProvider: 'anthropic',
      currentModelId: 'shared-id',
    );
  }

  final selected = <String>[];

  @override
  Future<List<Map<String, dynamic>>> getAvailableModels() async => [
    {'provider': 'github-copilot', 'id': 'shared-id', 'name': 'Shared'},
    {'provider': 'anthropic', 'id': 'shared-id', 'name': 'Shared'},
  ];

  @override
  Future<void> setModel(String provider, String modelId) async {
    selected.add('$provider/$modelId');
  }
}

class _SlowPickerSession extends SessionStateNotifier {
  _SlowPickerSession() : super('slow-picker', null) {
    state = const SessionState(sessionId: 'slow-picker', cwd: '/fixture', currentModel: 'Model A');
  }

  /// When set, every model catalogue request waits for it (simulates a slow daemon).
  Completer<void>? gate;
  int modelLoads = 0;
  final selected = <String>[];

  @override
  Future<List<Map<String, dynamic>>> getAvailableModels() async {
    modelLoads++;
    await gate?.future;
    return [
      {'provider': 'fixture', 'id': 'a', 'name': 'Model A', 'contextWindow': 1000},
      {'provider': 'fixture', 'id': 'b', 'name': 'Model B', 'contextWindow': 1000},
    ];
  }

  @override
  Future<void> setModel(String provider, String modelId) async {
    selected.add('$provider/$modelId');
  }

  @override
  Future<List<Map<String, dynamic>>> getCommands() async => [];
}

void main() {
  Future<void> mount(WidgetTester tester, SessionStateNotifier session) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily('slow-picker').overrideWith((ref) => session),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Composer(sessionId: 'slow-picker'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final modelRows = find.byWidgetPredicate(
    (w) => w.key == const ValueKey('model-option-0') || w.key == const ValueKey('model-option-1'),
  );
  testWidgets('effort choices use the anchored menu transition', (tester) async {
    await mount(tester, _SlowPickerSession());
    await tester.tap(find.byKey(const ValueKey('composer-thinking-picker-btn')));
    await tester.pumpAndSettle();
    final option = find.byKey(const ValueKey('thinking-level-option-low'));
    expect(ModalRoute.of(tester.element(option))?.transitionDuration, FrameMotionTokens.anchoredMenu);
  });

  final chip = find.byKey(const ValueKey('composer-model-picker-btn'));

  testWidgets('repeated taps while the model list loads open a single menu', (tester) async {
    final session = _SlowPickerSession();
    await mount(tester, session);
    final loadsAfterMount = session.modelLoads;

    session.gate = Completer<void>();
    await tester.tap(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    // Only the first tap started a catalogue request.
    expect(session.modelLoads, loadsAfterMount + 1);

    session.gate!.complete();
    await tester.pumpAndSettle();

    expect(ModalRoute.of(tester.element(find.text('Model B')))?.transitionDuration, FrameMotionTokens.anchoredMenu);
    expect(modelRows, findsNWidgets(2));

    await tester.tap(find.text('Model B'));
    await tester.pumpAndSettle();
    expect(session.selected, ['fixture/b']);
    expect(modelRows, findsNothing);
  });

  testWidgets('same-name models mark and select only the active provider', (tester) async {
    final session = _DuplicateNamePickerSession();
    await mount(tester, session);

    await tester.tap(chip);
    await tester.pumpAndSettle();
    final menuItems = modelRows;
    expect(menuItems, findsNWidgets(2));
    expect(find.descendant(of: menuItems, matching: find.byIcon(FrameIcons.check.regular)), findsOneWidget);

    await tester.tap(find.text('github-copilot'));
    await tester.pumpAndSettle();
    expect(session.selected, ['github-copilot/shared-id']);
  });

  testWidgets('the model menu can be opened again after it was closed', (tester) async {
    final session = _SlowPickerSession();
    await mount(tester, session);

    for (var round = 0; round < 2; round++) {
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(modelRows, findsNWidgets(2));
      // Dismiss through the barrier without choosing.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(modelRows, findsNothing);
    }
    expect(session.selected, isEmpty);
  });
}
