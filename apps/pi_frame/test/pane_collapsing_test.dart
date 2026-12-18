import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame/features/sessions_sidebar/sessions_sidebar.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame/features/transcript/subagents_provider.dart';
import 'package:pi_frame/features/transcript/workflows_provider.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';

class _Files extends RepositoryController {
  _Files() : super('session_1', () => null);

  @override
  Future<void> loadFiles() async {
    state = RepositoryState(
      files: [
        for (var i = 0; i < 100; i++) {'path': 'file-$i.dart', 'sizeBytes': 100},
      ],
    );
  }
}

void main() {
  testWidgets('divider drags resize the panes without rebuilding the shell or chat', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        activeSessionIdProvider.overrideWith((ref) => 'session_1'),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionStateFamily('session_1').overrideWith(
          (ref) => SessionStateNotifier('session_1', null)
            ..state = const SessionState(
              sessionId: 'session_1',
              cwd: 'C:/repo',
              entries: [
                SessionEntry(id: 'u1', role: 'user', text: 'First question', timestamp: 1000),
                SessionEntry(id: 'a1', role: 'assistant', text: 'First answer', timestamp: 1001),
              ],
            ),
        ),
        repositoryStateProvider('session_1').overrideWith((ref) => _Files()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in ['pane-divider-WorkspacePane.repository-WorkspacePane.chat', 'sessions-sidebar-divider']) {
      final divider = find.byKey(ValueKey(key));
      final gesture = await tester.startGesture(tester.getCenter(divider));
      await gesture.moveBy(const Offset(24, 0));
      await tester.pumpAndSettle();
      final start = tester.getCenter(divider).dx;
      final file = find.byKey(const ValueKey('file-0.dart'));
      final send = find.byKey(const ValueKey('composer-send-btn'));
      final fileRow = tester.widget(file);
      final sendButton = tester.widget(send);
      final counts = <Type, int>{};
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, _) {
        final type = element.widget.runtimeType;
        counts[type] = (counts[type] ?? 0) + 1;
      };

      try {
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(const Offset(4, 0));
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }

      for (final type in [AppShell, TranscriptView, Composer, SessionsSidebar, RepositoryPane, GitChangesPane]) {
        expect(counts[type] ?? 0, 0, reason: '$key rebuilt $type on a width-only change');
      }
      expect(tester.widget(file), same(fileRow));
      expect(tester.widget(send), same(sendButton));
      expect(tester.getCenter(divider).dx, greaterThan(start));
      await gesture.up();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Panes can collapse and expand using arrow icons', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        activeSessionIdProvider.overrideWith((ref) => 'session_1'),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionStateFamily('session_1').overrideWith(
          (ref) =>
              SessionStateNotifier('session_1', null)
                ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
        ),
        repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    // Verify Repository pane collapse button exists
    final repoCollapseBtn = find.byTooltip('Collapse Repository panel');
    expect(repoCollapseBtn, findsOneWidget);

    // Click collapse button on Repository pane
    await tester.tap(repoCollapseBtn);
    await tester.pumpAndSettle();

    // Now collapsed strip for Repository should be visible
    expect(find.text('REPOSITORY'), findsOneWidget);
    final repoExpandBtn = find.byTooltip('Expand Repository panel');
    expect(repoExpandBtn, findsOneWidget);

    // Tap expand button to restore Repository pane
    await tester.tap(repoExpandBtn);
    await tester.pumpAndSettle();

    // Repository pane is expanded again
    expect(find.byTooltip('Collapse Repository panel'), findsOneWidget);

    // Verify Git Changes pane collapse button exists
    final gitCollapseBtn = find.byTooltip('Collapse Git Changes panel');
    expect(gitCollapseBtn, findsOneWidget);

    // Click collapse button on Git Changes pane
    await tester.tap(gitCollapseBtn);
    await tester.pumpAndSettle();

    // Collapsed strip for Git Changes should be visible
    expect(find.text('GIT CHANGES'), findsOneWidget);
    final gitExpandBtn = find.byTooltip('Expand Git Changes panel');
    expect(gitExpandBtn, findsOneWidget);

    // Tap expand button to restore Git Changes pane
    await tester.tap(gitExpandBtn);
    await tester.pumpAndSettle();

    expect(find.byTooltip('Collapse Git Changes panel'), findsOneWidget);
  });

  testWidgets('Sessions sidebar can collapse and expand using arrow icon', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        activeSessionIdProvider.overrideWith((ref) => 'session_1'),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionStateFamily('session_1').overrideWith(
          (ref) =>
              SessionStateNotifier('session_1', null)
                ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
        ),
        repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    // Verify Sessions sidebar collapse button exists
    final sidebarCollapseBtn = find.byTooltip('Collapse sessions sidebar');
    expect(sidebarCollapseBtn, findsOneWidget);

    // Tap collapse button
    await tester.tap(sidebarCollapseBtn);
    await tester.pumpAndSettle();

    // Verify collapsed sidebar strip exists
    final sidebarExpandBtn = find.byTooltip('Expand sessions sidebar');
    expect(sidebarExpandBtn, findsOneWidget);

    // Tap expand button
    await tester.tap(sidebarExpandBtn);
    await tester.pumpAndSettle();

    // Expanded sidebar is back
    expect(find.byTooltip('Collapse sessions sidebar'), findsOneWidget);
  });

  testWidgets('Pane collapses when dragging border over minimum space', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        activeSessionIdProvider.overrideWith((ref) => 'session_1'),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionStateFamily('session_1').overrideWith(
          (ref) =>
              SessionStateNotifier('session_1', null)
                ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
        ),
        repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    // Find the divider between repository and chat
    final dividerFinder = find.byKey(const ValueKey('pane-divider-WorkspacePane.repository-WorkspacePane.chat'));
    expect(dividerFinder, findsOneWidget);

    // Drag the divider far to the left (past the minimum space)
    await tester.drag(dividerFinder, const Offset(-500, 0));
    await tester.pumpAndSettle();

    // Repository should now be collapsed!
    expect(find.text('REPOSITORY'), findsOneWidget);
    expect(find.byTooltip('Expand Repository panel'), findsOneWidget);
  });

  for (final preOpened in [false, true]) {
    testWidgets(
      preOpened
          ? 'entering a session with the agents panel open preserves Git Changes'
          : 'opening the agents panel preserves Git Changes',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final container = ProviderContainer(
          overrides: [
            desktopWindowLifecycleProvider.overrideWithValue(false),
            desktopChromeProvider.overrideWithValue(false),
            activeSessionIdProvider.overrideWith((ref) => 'session_1'),
            connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
            sessionStateFamily('session_1').overrideWith(
              (ref) =>
                  SessionStateNotifier('session_1', null)
                    ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
            ),
            repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
            subagentsFamily('session_1').overrideWith(
              (ref) =>
                  _FixedSubagents(ref, 'session_1', const [SubagentItem(id: 'a1', name: 'Scout', status: 'completed')]),
            ),
          ],
        );
        addTearDown(container.dispose);
        if (preOpened) {
          container.read(agentActivityPanelOpenProvider('session_1').notifier).state = true;
        }

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AppShell()),
          ),
        );
        await tester.pumpAndSettle();
        if (!preOpened) {
          expect(find.byTooltip('Collapse Git Changes panel'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('agent-activity-open-btn')));
          await tester.pumpAndSettle();
        }

        expect(find.byKey(const ValueKey('agent-activity-panel')), findsOneWidget);
        expect(find.byTooltip('Collapse Git Changes panel'), findsOneWidget);
      },
    );
  }

  // Pane transitions (task 7.3). The entering pane is laid out at its final
  // width inside a clipped slot, so its width does not change while the slot
  // grows; reduced motion keeps the final layout and cross-fades the content.
  for (final reduced in [false, true]) {
    testWidgets('expanding a collapsed pane keeps its final width during the transition '
        '(reduced: $reduced)', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final container = ProviderContainer(
        overrides: [
          desktopWindowLifecycleProvider.overrideWithValue(false),
          desktopChromeProvider.overrideWithValue(false),
          activeSessionIdProvider.overrideWith((ref) => 'session_1'),
          connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
          sessionStateFamily('session_1').overrideWith(
            (ref) =>
                SessionStateNotifier('session_1', null)
                  ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
          ),
          repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('pane-enter-WorkspacePane.repository'));
      await tester.tap(find.byTooltip('Collapse Repository panel'));
      await tester.pumpAndSettle();
      expect(card, findsNothing);

      await tester.tap(find.byTooltip('Expand Repository panel'));
      await tester.pump(const Duration(milliseconds: 60));
      final midWidth = tester.getSize(card).width;
      final midSlot = tester.getSize(find.ancestor(of: card, matching: find.byType(ClipRect)).first).width;

      await tester.pumpAndSettle();
      final finalWidth = tester.getSize(card).width;
      expect(finalWidth, greaterThan(200));
      // No reflow: the card keeps its final width during the transition.
      expect(midWidth, closeTo(finalWidth, 0.5));
      if (!reduced) {
        // The slot itself is still growing at 60 ms.
        expect(midSlot, lessThan(finalWidth));
      }
    });
  }

  // Panes already open that widen while another collapses used to be faded
  // out like entering panes for 60 % of the transition, so they vanished for
  // a moment (flicker).
  testWidgets('panes that widen while another collapses stay fully visible', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        activeSessionIdProvider.overrideWith((ref) => 'session_1'),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionStateFamily('session_1').overrideWith(
          (ref) =>
              SessionStateNotifier('session_1', null)
                ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
        ),
        repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();
    final git = find.byKey(const ValueKey('git_session_1'));
    expect(git, findsOneWidget);
    final gitBefore = tester.getSize(git).width;

    await tester.tap(find.byTooltip('Collapse Repository panel'));
    for (final ms in [30, 30, 60, 60]) {
      await tester.pump(Duration(milliseconds: ms));
      final opacities = tester.widgetList<Opacity>(find.ancestor(of: git, matching: find.byType(Opacity)));
      for (final opacity in opacities) {
        expect(opacity.opacity, 1.0, reason: 'Git Changes faded out while widening');
      }
    }
    await tester.pumpAndSettle();
    expect(tester.getSize(git).width, greaterThan(gitBefore), reason: 'Git Changes widened into the freed space');
  });
}

class _FixedSubagents extends SubagentsNotifier {
  _FixedSubagents(super.ref, super.sessionId, List<SubagentItem> initial) {
    state = initial;
  }
}
