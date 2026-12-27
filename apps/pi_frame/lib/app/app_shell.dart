import 'dart:async';
import 'dart:math' as math;

import '../ui/escape_layers.dart';
import '../ui/frame_focus.dart';
import '../ui/frame_activity_indicator.dart';
import '../ui/frame_icon_action.dart';
import '../ui/layout_by.dart';
import '../ui/motion.dart';
import '../ui/phone_corners.dart';
import 'focus_regions.dart';
import 'layout_breakpoints.dart';
import 'single_pane_strip.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop_chrome.dart';
import '../ui/precision.dart';
import '../data/daemon/daemon_providers.dart';
import '../data/daemon/pcp_client.dart';
import '../data/language/language_settings.dart';
import '../data/language/strings_shell.dart';
import '../data/language/strings_workspace.dart';
import '../data/language/strings_transcript.dart';
import '../data/theme/theme_providers.dart';
import '../features/sessions_sidebar/session_actions.dart';
import '../features/sessions_sidebar/sessions_sidebar.dart';
import '../features/sessions_sidebar/unread_sessions_provider.dart';
import '../features/workspace/workspace_pane_header.dart';
import '../features/transcript/surface_discard_dialog.dart';
import '../features/transcript/transcript_view.dart';
import '../features/transcript/expanded_surface.dart';
import '../features/transcript/expanded_surface_view.dart';
import '../features/transcript/chat_search_provider.dart';
import '../features/transcript/transcript_selection.dart';
import '../features/transcript/subagent_panel.dart';
import '../features/transcript/chat_drop_target.dart';
import '../features/composer/composer.dart';
import '../features/context_panel/context_panel.dart';
import '../features/workspace/pane_drag_state.dart';
import '../features/workspace/repository_workspace.dart';
import '../features/browser/browser_models.dart';
import '../features/browser/browser_controller.dart';
import '../features/browser/web_browser_pane.dart';
import '../features/command_palette/command_palette.dart';
import '../features/settings/settings_view.dart';
import '../features/welcome/welcome_view.dart';
import '../data/notifications/notification_providers.dart';
import '../features/notifications/session_notification_watcher.dart';
import '../features/settings/updates_watcher.dart';
import '../data/update/update_providers.dart';
import '../features/session_changes/session_changes_provider.dart';
import '../features/session_changes/session_changes_pane.dart';
import '../data/pi_install/pi_install_service.dart';
import '../features/dialogs/pi_install_dialog.dart';
import '../features/side/side_provider.dart';
import '../data/metrics/launch_timings.dart';
import '../data/platform/home_screen_app.dart';
import '../data/metrics/nerd_stats_settings.dart';
import '../data/metrics/system_metrics_controller.dart';
import '../features/metrics/nerd_stats_bar.dart';
import '../features/updates/startup_update_banner.dart';
import '../features/updates/startup_updates_watcher.dart';
import '../features/changelog/startup_changelog_watcher.dart';
import '../data/window/window_state_service.dart';
import '../data/layout/layout_store.dart';

/// Minimum width of a companion pane (repository, git or browser). Narrower, and
/// the companion collapses to its tab (audit R2 / plan task 1.2f).
const double kCompanionMinWidth = 160;

/// Companion panes whose share of [availableWidth] would be narrower than
/// [kCompanionMinWidth]. Only applies while another pane stays open, so the last
/// visible pane is never hidden. The chat pane is never a companion.
Set<WorkspacePane> narrowCompanionPanes({
  required List<WorkspacePane> panes,
  required Set<WorkspacePane> collapsed,
  required Map<WorkspacePane, int> weights,
  required double availableWidth,
  double minWidth = kCompanionMinWidth,
}) {
  final open = panes.where((p) => !collapsed.contains(p)).toList();
  if (open.length < 2) return <WorkspacePane>{};
  final totalWeight = open.fold<int>(0, (sum, p) => sum + (weights[p] ?? 1));
  if (totalWeight <= 0) return <WorkspacePane>{};
  return {
    for (final p in open)
      if (p != WorkspacePane.chat && availableWidth * (weights[p] ?? 1) / totalWeight < minWidth) p,
  };
}

/// Minimum width of the chat pane when the layout is restored (plan task 6.6).
const double kChatMinWidth = 420;

/// The expanded surface pane: its share of the work area at first, its least width and one keyboard step.
const double _kSurfacePaneShare = 0.45;
const double _kSurfacePaneMinWidth = 320;
const double _kSurfacePaneStep = 20;
const double _kSurfaceDividerWidth = 8;

/// Window width from which the sessions rail is docked beside the panes.
const double kSessionRailMinWidth = 1560;

/// Clamps restored pane weights so that every open companion is at least
/// [kCompanionMinWidth] wide and the chat pane at least [kChatMinWidth]. Pinned panes
/// keep their minimum share; the other open panes share what is left, in proportion.
/// Returns weights summing to 100 over the open panes. A single open pane is untouched.
Map<WorkspacePane, double> clampRestoredPaneWeights({
  required List<WorkspacePane> panes,
  required Set<WorkspacePane> collapsed,
  required Map<WorkspacePane, double> weights,
  required double availableWidth,
}) {
  final result = {for (final p in panes) p: weights[p] ?? 1.0};
  final open = panes.where((p) => !collapsed.contains(p)).toList();
  if (open.length < 2 || availableWidth <= 0) return result;
  // Flex weights are rounded to whole numbers when laid out, so each minimum gets a
  // small margin; otherwise a pane could land a few pixels under its minimum.
  double minShare(WorkspacePane p) =>
      (p == WorkspacePane.chat ? kChatMinWidth : kCompanionMinWidth) * 1.03 / availableWidth;

  final pinned = <WorkspacePane, double>{};
  var changed = true;
  while (changed) {
    changed = false;
    final free = open.where((p) => !pinned.containsKey(p)).toList();
    final freeTotal = free.fold<double>(0, (sum, p) => sum + result[p]!);
    final budget = 1.0 - pinned.values.fold<double>(0, (sum, v) => sum + v);
    for (final p in free) {
      final share = freeTotal > 0 ? result[p]! / freeTotal * budget : budget / free.length;
      if (share < minShare(p)) {
        pinned[p] = minShare(p);
        changed = true;
      }
    }
  }

  final freeTotal = open.where((p) => !pinned.containsKey(p)).fold<double>(0, (sum, p) => sum + result[p]!);
  final budget = 1.0 - pinned.values.fold<double>(0, (sum, v) => sum + v);
  for (final p in open) {
    final share = pinned[p] ?? (freeTotal > 0 ? result[p]! / freeTotal * budget : budget);
    result[p] = share * 100;
  }
  return result;
}

WorkspacePane? _paneNamed(Object? name) {
  for (final pane in WorkspacePane.values) {
    if (pane.name == name) return pane;
  }
  return null;
}

/// Below this window width the title bar shows the connection dot without its label
/// (plan task 5.4). The dot keeps a tooltip and a semantic label.
const double kConnectionLabelMinWidth = 920;

/// Window width from which the context drawer button shows its label "Sessione" (plan
/// task 5.4); below it the button is icon-only.
const double kContextDrawerLabelMinWidth = 1100;

/// Title bar connection status (plan task 5.4): a dot, with the label from
/// [kConnectionLabelMinWidth] up. A click opens Diagnostics in Settings.
class _ConnectionIndicator extends StatelessWidget {
  const _ConnectionIndicator({
    required this.connected,
    required this.label,
    required this.tooltip,
    required this.showLabel,
    required this.onTap,
  });

  final bool connected;
  final String label;
  final String tooltip;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('shell-connection-indicator'),
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: FrameSize.hitMin, minHeight: FrameSize.hitMin),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: FrameSpace.x2),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: connected ? tokens.success : tokens.warning, shape: BoxShape.circle),
                ),
                if (showLabel) ...[
                  const SizedBox(width: FrameSpace.x2),
                  Text(label, style: FrameText.of(context).caption.copyWith(color: tokens.textMuted)),
                ],
                const SizedBox(width: FrameSpace.x2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Keyboard and screen-reader access for every resizable divider (plan task 6.7): the
/// divider takes focus, ←/→ move it one step (the same step the Semantics actions use),
/// and the increase/decrease actions are exposed. The caller owns the drag gestures.
class _ResizeDividerFocus extends StatefulWidget {
  const _ResizeDividerFocus({
    required this.label,
    required this.value,
    required this.builder,
    this.increasedValue,
    this.decreasedValue,
    this.onIncrease,
    this.onDecrease,
  });

  final String label;
  final String value;
  final String? increasedValue;
  final String? decreasedValue;
  // Null when the divider cannot move further in that direction.
  final VoidCallback? onIncrease;
  final VoidCallback? onDecrease;
  final Widget Function(BuildContext context, bool focused) builder;

  @override
  State<_ResizeDividerFocus> createState() => _ResizeDividerFocusState();
}

class _ResizeDividerFocusState extends State<_ResizeDividerFocus> {
  bool _focused = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft && widget.onDecrease != null) {
      widget.onDecrease!();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight && widget.onIncrease != null) {
      widget.onIncrease!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      slider: true,
      label: widget.label,
      value: widget.value,
      // Semantics requires both or neither: fall back to the current value.
      increasedValue: widget.increasedValue ?? widget.value,
      decreasedValue: widget.decreasedValue ?? widget.value,
      onIncrease: widget.onIncrease,
      onDecrease: widget.onDecrease,
      // The ring wraps the Focus, so it shows while the divider has keyboard focus.
      child: FrameFocusRing(
        child: Focus(
          onKeyEvent: _handleKey,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: widget.builder(context, _focused),
        ),
      ),
    );
  }
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});
  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WindowListener, WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _closingWindow = false;
  bool _workspaceReady = false;
  late final bool _handlesNativeClose;
  late final bool _hasWindowListener;
  bool _creating = false;
  int _settingsEpoch = 0;
  // Section id for the next Settings open; null means the tab index provider decides.
  String? _settingsSection;
  WorkspacePane _compactPane = WorkspacePane.chat;
  // Single-pane strip (ADR 0030): true while its sessions list page shows.
  bool _stripAtSessions = false;
  // Where the pointer last pressed, and where it rests, relative to the chat pane (Ctrl/Cmd+F routing, #346).
  bool _pressedInChatPane = false;
  bool _hoveringChatPane = false;

  /// Sessions whose repository and third pages are mounted in the single-pane strip. They mount on the frame after the chat
  /// has drawn the session's first messages (#233), or at once when the user opens one of them, and
  /// then stay mounted, keeping their state.
  final Set<String> _stripSidePagesMounted = {};
  final Set<String> _stripSidePagesScheduled = {};

  bool _stripSidePagesReady(String sessionId, {required bool showingSidePage}) {
    if (showingSidePage) _stripSidePagesMounted.add(sessionId);
    if (_stripSidePagesMounted.contains(sessionId)) return true;
    if (_stripSidePagesScheduled.add(sessionId)) {
      unawaited(
        // The frame after the one that drew the messages: the chat is on screen before the side pages build.
        // (Not a scheduler task at idle priority: that polls the event loop for as long as any animation runs.)
        ref.read(sessionStateFamily(sessionId).notifier).firstSnapshotDrawn.then((_) async {
          if (!mounted) return;
          SchedulerBinding.instance.scheduleFrame();
          await SchedulerBinding.instance.endOfFrame;
          if (mounted) setState(() => _stripSidePagesMounted.add(sessionId));
        }),
      );
    }
    return false;
  }

  // The context panel (the end drawer) is open: the strip's edge swipes are off under it.
  bool _contextPanelOpen = false;
  // The session open at the last exit; the single-pane layout opens it once the list arrives.
  String? _lastSessionAtLaunch;
  ProviderSubscription<AsyncValue<List<Map<String, dynamic>>>>? _lastSessionRestore;
  WorkspacePane _companionPane = WorkspacePane.repository;
  final Map<WorkspacePane, bool> _paneVisibility = {
    WorkspacePane.repository: true,
    WorkspacePane.chat: true,
    WorkspacePane.git: true,
  };
  // Width-only changes belong to the pane row. Structural changes (collapse,
  // review, restore) still update the whole layout together in setState.
  Map<WorkspacePane, double> get _paneWeights => _paneSizes.value;
  final _paneSizes = ValueNotifier<Map<WorkspacePane, double>>({
    WorkspacePane.repository: 32,
    WorkspacePane.chat: 44,
    WorkspacePane.git: 24,
  });
  final Set<WorkspacePane> _collapsedPanes = {};
  // The expanded surface (spec #304) sits beside the panes without changing the saved layout: companions that would
  // squeeze the chat stand as strips only while it is open.
  final _surfaceViewKey = GlobalKey();
  final _surfaceWidth = ValueNotifier<double?>(null);
  bool _surfaceBeside = false;
  Set<WorkspacePane> _yieldedPanes = const {};
  // Pane width transition (task 7.3). Show, hide, collapse and expand from the
  // title bar or strips animate the slot widths from the last displayed layout
  // to the new one. Divider drags, keyboard toggles and palette toggles set
  // no animation. Under reduced motion the layout is final at once and the
  // entering pane cross-fades over _kReducedPaneFade.
  late final AnimationController _paneTransition = AnimationController(vsync: this)
    ..addStatusListener(_onPaneTransitionStatus);
  // Slot widths shown in the last pane row, and the snapshot taken when a
  // transition starts. Both keyed by pane.
  Map<WorkspacePane, double> _slotPx = {};
  Map<WorkspacePane, double> _slotFromPx = {};
  // Panes hidden from the title bar that still hold a slot while they shrink,
  // mapped to their index in the previous row.
  final Map<WorkspacePane, int> _exitingPanes = {};
  List<WorkspacePane> _rowOrder = const [];
  bool _paneAnimating = false;
  final Map<WorkspacePane, double> _savedPaneWeights = {
    WorkspacePane.repository: 32,
    WorkspacePane.chat: 44,
    WorkspacePane.git: 24,
  };
  bool _sidebarCollapsed = false;
  // Set when weights are restored; they are clamped on the first pane row with a known width.
  bool _pendingWeightClamp = false;
  // The session that was active before the current one (Ctrl+Tab target).
  String? _previousSessionId;
  Widget? _chatSidecar;
  String? _chatSidecarSessionId;
  // Width of the last pane row, used to size a restored companion (task 1.2f).
  double _rowWidth = 0;
  static const _defaultSidebarWidth = 280.0;
  static const _minimumSidebarWidth = 220.0;
  static const _maximumSidebarWidth = 560.0;
  static const _sidebarDividerWidth = 8.0;
  final _sidebarWidth = ValueNotifier<double>(_defaultSidebarWidth);
  bool? _preReviewSidebarCollapsed;
  Map<WorkspacePane, bool>? _preReviewPaneVisibility;
  Map<WorkspacePane, double>? _preReviewPaneWeights;
  // Focus regions in Tab order (plan task 6.2). Each key is attached once per build.
  final Map<FocusRegion, GlobalKey> _regionKeys = {for (final region in FocusRegion.values) region: GlobalKey()};
  // Escape layers this shell registered (drawers, settings), removed when they close.
  final Map<String, VoidCallback> _escapeHandles = {};

  void _enterReviewMode() {
    _preReviewSidebarCollapsed ??= _sidebarCollapsed;
    _preReviewPaneVisibility ??= Map.from(_paneVisibility);
    _preReviewPaneWeights ??= Map.from(_paneWeights);

    setState(() {
      _sidebarCollapsed = true; // Minimize Sessions pane
      _paneVisibility[WorkspacePane.repository] = false; // Hide Repository pane
      _paneVisibility[WorkspacePane.chat] = true;
      _paneVisibility[WorkspacePane.git] = true; // Use Git slot for Review Changes
      _paneWeights[WorkspacePane.chat] = 50.0;
      _paneWeights[WorkspacePane.git] = 50.0;
      _collapsedPanes.remove(WorkspacePane.chat);
      _collapsedPanes.remove(WorkspacePane.git);
    });
  }

  void _exitReviewMode() {
    setState(() {
      if (_preReviewSidebarCollapsed != null) {
        _sidebarCollapsed = _preReviewSidebarCollapsed!;
      }
      if (_preReviewPaneVisibility != null) {
        _paneVisibility.clear();
        _paneVisibility.addAll(_preReviewPaneVisibility!);
      }
      if (_preReviewPaneWeights != null) {
        _paneWeights.clear();
        _paneWeights.addAll(_preReviewPaneWeights!);
      }
      _preReviewSidebarCollapsed = null;
      _preReviewPaneVisibility = null;
      _preReviewPaneWeights = null;
    });
    _persistLayout();
  }

  // Review mode temporarily replaces the layout; persist only the user's own layout.
  void _persistLayout() {
    if (_preReviewPaneVisibility != null) return;
    LayoutStore.instance.save({
      'visibility': {for (final pane in WorkspacePane.values) pane.name: _paneVisibility[pane] ?? true},
      'sidebarCollapsed': _sidebarCollapsed,
      'sidebarWidth': _sidebarWidth.value,
      'paneWeights': {for (final pane in WorkspacePane.values) pane.name: _paneWeights[pane] ?? 1.0},
      'collapsedPanes': [
        for (final pane in WorkspacePane.values)
          if (_collapsedPanes.contains(pane)) pane.name,
      ],
      'compactPane': _compactPane.name,
      'companionPane': _companionPane.name,
      'lastSession': ref.read(activeSessionIdProvider),
    });
  }

  void _selectCompanionPane(WorkspacePane pane) {
    setState(() => _companionPane = pane);
    _persistLayout();
  }

  void _selectCompactPane(WorkspacePane pane) {
    ref.read(launchTimingsProvider).beginInteraction('paneSwitch');
    setState(() {
      _compactPane = pane;
      _stripAtSessions = false;
    });
    _persistLayout();
  }

  /// Slides the single-pane strip to its sessions list page, or back to the chat.
  void _toggleStripSessions() {
    if (_stripAtSessions || ref.read(activeSessionIdProvider) == null) {
      _showStripChat();
    } else {
      setState(() => _stripAtSessions = true);
    }
  }

  /// Slides the single-pane strip to the chat of the open session.
  void _showStripChat() {
    setState(() {
      _stripAtSessions = false;
      if (_visiblePanes().contains(WorkspacePane.chat)) _compactPane = WorkspacePane.chat;
    });
  }

  /// Opens the session that was open at the last exit, once the session list has
  /// arrived, if it still exists and the window launched in the single-pane layout.
  void _restoreLastSession(AsyncValue<List<Map<String, dynamic>>> list) {
    final sessions = list.valueOrNull;
    if (sessions == null) return;
    final id = _lastSessionAtLaunch;
    _lastSessionAtLaunch = null;
    _lastSessionRestore?.close();
    _lastSessionRestore = null;
    if (id == null || !sessions.any((session) => session['id'] == id)) return;
    // Not from inside the provider notification: open it before the next frame.
    scheduleMicrotask(() {
      if (!mounted || !isSinglePaneLayout(MediaQuery.sizeOf(context).width)) return;
      if (ref.read(activeSessionIdProvider) != null) return;
      ref.read(activeSessionIdProvider.notifier).state = id;
    });
  }

  AppStrings get strings => ref.watch(appStringsProvider);

  // Restores hidden panes after restart; keeps at least one pane visible and the companion valid.
  void _applyPersistedLayout() {
    final saved = LayoutStore.instance.load();
    final visibility = saved['visibility'];
    if (visibility is Map) {
      for (final pane in WorkspacePane.values) {
        final value = visibility[pane.name];
        if (value is bool) _paneVisibility[pane] = value;
      }
    }
    if (saved['sidebarCollapsed'] is bool) {
      _sidebarCollapsed = saved['sidebarCollapsed'] as bool;
    }
    final sidebarWidth = saved['sidebarWidth'];
    if (sidebarWidth is num && sidebarWidth.isFinite) {
      _sidebarWidth.value = sidebarWidth.clamp(_minimumSidebarWidth, _maximumSidebarWidth).toDouble();
    }
    if (!_paneVisibility.containsValue(true)) {
      _paneVisibility[WorkspacePane.chat] = true;
    }
    final weights = saved['paneWeights'];
    if (weights is Map) {
      for (final pane in WorkspacePane.values) {
        final value = weights[pane.name];
        if (value is num && value.isFinite && value > 0) {
          _paneWeights[pane] = value.clamp(1, 100).toDouble();
        }
      }
      // Clamped against the real row width on the first multi-pane build.
      _pendingWeightClamp = true;
    }
    final collapsed = saved['collapsedPanes'];
    if (collapsed is List) {
      _collapsedPanes.clear();
      for (final name in collapsed) {
        final pane = _paneNamed(name);
        if (pane != null && _paneVisibility[pane] == true) {
          _collapsedPanes.add(pane);
        }
      }
      // Never restore a layout with every visible pane collapsed.
      if (_collapsedPanes.length >= _visiblePanes().length) {
        _collapsedPanes.clear();
      }
    }
    final remaining = _visiblePanes();
    // The single-pane layout launches on the chat of the last open session (ADR 0030),
    // not on the pane last shown, so the saved compact pane is not restored.
    if (!remaining.contains(_compactPane)) _compactPane = remaining.first;
    final lastSession = saved['lastSession'];
    if (lastSession is String && lastSession.isNotEmpty) _lastSessionAtLaunch = lastSession;
    final companion = _paneNamed(saved['companionPane']);
    if (companion != null && companion != WorkspacePane.chat && remaining.contains(companion)) {
      _companionPane = companion;
    }
    if (!remaining.contains(_companionPane)) {
      _companionPane = remaining.firstWhere((item) => item != WorkspacePane.chat, orElse: () => remaining.first);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyPersistedLayout();
    if (_lastSessionAtLaunch != null) {
      _lastSessionRestore = ref.listenManual(
        sessionListProvider,
        (_, next) => _restoreLastSession(next),
        fireImmediately: true,
      );
    }
    // Marks the first frame and reports this launch's timings to the daemon log (#227).
    ref.read(launchTimingsProvider);
    final desktopLifecycle = ref.read(desktopWindowLifecycleProvider);
    _handlesNativeClose = desktopLifecycle && defaultTargetPlatform != TargetPlatform.windows;
    _hasWindowListener = desktopLifecycle;
    if (_hasWindowListener) {
      windowManager.addListener(this);
      if (_handlesNativeClose) {
        unawaited(windowManager.setPreventClose(true));
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkFirstRunPiInstall());
    });
  }

  Future<void> _checkFirstRunPiInstall() async {
    final service = ref.read(piInstallServiceProvider);
    final isFirst = await service.isFirstRun();
    if (!isFirst || !mounted) return;
    final isInstalled = await service.isPiInstalled();
    if (!isInstalled && mounted) {
      await PiInstallDialog.show(context);
    }
  }

  @override
  void onWindowFocus() {
    ref.read(appFocusProvider.notifier).state = true;
  }

  @override
  void onWindowBlur() {
    ref.read(appFocusProvider.notifier).state = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(appFocusProvider.notifier).state = true;
    } else {
      ref.read(appFocusProvider.notifier).state = false;
    }
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    ref
        .read(activeThemeSpecProvider.notifier)
        .onPlatformBrightnessChanged(WidgetsBinding.instance.platformDispatcher.platformBrightness);
  }

  @override
  void onWindowResize() {
    WindowStateService.instance.debounceRecordCurrentState();
  }

  @override
  void onWindowMove() {
    WindowStateService.instance.debounceRecordCurrentState();
  }

  @override
  void onWindowEnterFullScreen() {
    unawaited(WindowStateService.instance.recordCurrentWindowState());
  }

  @override
  void onWindowLeaveFullScreen() {
    unawaited(WindowStateService.instance.recordCurrentWindowState());
  }

  @override
  void onWindowMaximize() {
    unawaited(WindowStateService.instance.recordCurrentWindowState());
  }

  @override
  void onWindowUnmaximize() {
    unawaited(WindowStateService.instance.recordCurrentWindowState());
  }

  @override
  void onWindowClose() async {
    if (_closingWindow || !_handlesNativeClose) return;
    _closingWindow = true;
    try {
      unawaited(WindowStateService.instance.recordCurrentWindowState());
      final allowClose = await resolveDirtyRepository(context, ref, ref.read(activeSessionIdProvider));
      if (!mounted || !allowClose || !await resolveDirtySurfaceEdits(context, ref) || !mounted) return;
      await windowManager.setPreventClose(false);
      await windowManager.close();
    } finally {
      _closingWindow = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lastSessionRestore?.close();
    _paneTransition.dispose();
    _paneSizes.dispose();
    _sidebarWidth.dispose();
    _surfaceWidth.dispose();
    if (_hasWindowListener) {
      windowManager.removeListener(this);
    }
    for (final unregister in _escapeHandles.values) {
      unregister();
    }
    _escapeHandles.clear();
    super.dispose();
  }

  /// Registers or removes one of the shell's own Escape layers (plan task 6.3). [tag]
  /// names the layer; a new registration replaces the old one.
  void _setEscapeLayer(String tag, EscapeLayer layer, bool open, bool Function() close) {
    _escapeHandles.remove(tag)?.call();
    if (!open) return;
    _escapeHandles[tag] = ref.read(escapeLayersProvider).register(layer, close);
  }

  /// Focuses the first focusable control of [region] in reading order. Returns false
  /// when the region has nothing to focus (for example, no session is open).
  bool _focusRegion(FocusRegion region) {
    for (final part in region.paneRegions) {
      final nodes = focusableNodesIn(_regionKeys[part]!);
      if (nodes.isEmpty) continue;
      nodes.first.requestFocus();
      return true;
    }
    return false;
  }

  /// F6 and Shift+F6: move focus to the next or previous pane (plan task 6.2).
  void _cyclePane({required bool backwards}) {
    final primary = FocusManager.instance.primaryFocus;
    final panes = FocusRegion.panes;
    final current = panes.indexWhere(
      (pane) => pane.paneRegions.any((part) => focusIsWithin(_regionKeys[part]!, primary)),
    );
    final step = backwards ? -1 : 1;
    var index = current < 0 ? (backwards ? panes.length - 1 : 0) : (current + step + panes.length) % panes.length;
    // Skip panes with nothing to focus (a closed companion, for example).
    for (var attempt = 0; attempt < panes.length; attempt++) {
      if (_focusRegion(panes[index])) return;
      index = (index + step + panes.length) % panes.length;
    }
  }

  /// Opens Settings on Diagnostics (plan task 5.4). [_settingsEpoch] remounts the view,
  /// because a view that is already open keeps its first tab.
  void _openDiagnostics() {
    setState(() {
      _settingsSection = kSettingsSectionDiagnostics;
      _settingsEpoch++;
    });
    ref.read(showSettingsProvider.notifier).state = true;
  }

  void _palette() => CommandPalette.show(
    context,
    ref: ref,
    onOpenSettings: () => ref.read(showSettingsProvider.notifier).state = true,
    isPaneVisible: (pane) => _paneVisibility[pane] == true,
    // Opened from the keyboard: the toggle is instant.
    onTogglePane: (pane) => _togglePane(pane, animate: false),
    onShowChat: _showStripChat,
  );
  Future<void> _create() async {
    if (_creating) return;
    setState(() => _creating = true);
    await createSession(context, ref);
    if (mounted) setState(() => _creating = false);
  }

  /// Shell-level keyboard shortcuts (plan task 6.4). The composer, the editor and the
  /// integrated terminal handle their own keys first, so this only sees keys they leave
  /// unhandled. Ctrl/Cmd+S is not here: editor save belongs to Phase 9.
  KeyEventResult _handleShortcut(KeyEvent event, String? activeId) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final hardware = HardwareKeyboard.instance;
    final commandKey = hardware.isMetaPressed || hardware.isControlPressed;
    final shift = hardware.isShiftPressed;
    final alt = hardware.isAltPressed;
    final key = event.logicalKey;

    // Escape closes the topmost layer (plan task 6.3). Layers that take focus, such as
    // menus and dialogs, close themselves before the key reaches the shell. The composer
    // interrupts a run on Escape only when no layer is open.
    if (key == LogicalKeyboardKey.escape) {
      return ref.read(escapeLayersProvider).closeTopmost() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    // F6 / Shift+F6 move between panes (plan task 6.2).
    if (key == LogicalKeyboardKey.f6 && !commandKey && !alt) {
      _cyclePane(backwards: shift);
      return KeyEventResult.handled;
    }
    // Ctrl/Cmd+1…4 focus sessions, repository, chat and companion (plan task 6.2).
    if (commandKey && !shift && !alt) {
      final number = _pressedDigit(key);
      final region = number == null ? null : FocusRegion.numbered[number];
      if (region != null) {
        return _focusRegion(region) ? KeyEventResult.handled : KeyEventResult.ignored;
      }
    }

    if (key == LogicalKeyboardKey.keyK && commandKey) {
      _palette();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyB && commandKey && shift) {
      if (activeId != null) {
        final thread = ref.read(sideThreadFamily(activeId));
        if (!thread.isOpen) {
          ref.read(chatSidecarTabFamily(activeId).notifier).state = ChatSidecarTab.side;
        }
        ref.read(sideThreadFamily(activeId).notifier).togglePanel(instant: true);
        return KeyEventResult.handled;
      }
    }
    // Ctrl+Tab is the only one that is Ctrl-only; Cmd+Tab belongs to the OS.
    if (key == LogicalKeyboardKey.tab && hardware.isControlPressed && !shift && !alt) {
      _switchToPreviousSession();
      return KeyEventResult.handled;
    }
    // Ctrl/Cmd+F opens the chat search bar where the user is working in the chat pane (#343, #346). Panes with
    // their own find (the repository editor, the terminal, the browser) keep the key.
    if (key == LogicalKeyboardKey.keyF && commandKey && !shift && !alt) {
      if (activeId != null && _ctrlFGoesToChat()) {
        ref
            .read(chatSearchProvider.notifier)
            .open(activeId, query: singleLineSelection(ref.read(transcriptSelectedTextProvider)));
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (!commandKey || shift || alt) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyN) {
      unawaited(_create());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.comma) {
      ref.read(showSettingsProvider.notifier).state = true;
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyB) {
      _toggleSessionsRail();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// True when the keyboard focus is in the chat pane: its transcript (chat search bar included) or its composer.
  bool _chatPaneHasFocus() {
    final primary = FocusManager.instance.primaryFocus;
    return focusIsWithin(_regionKeys[FocusRegion.transcript]!, primary) ||
        focusIsWithin(_regionKeys[FocusRegion.composer]!, primary);
  }

  /// Whether Ctrl/Cmd+F belongs to chat search (#346). Keyboard focus decides first: the repository and the
  /// companion panes (editor, terminal, browser) keep their own find. Then the chat pane wins when it has focus,
  /// when it is the pane on screen in the single-pane layout, or when the pointer pressed or rests over it.
  bool _ctrlFGoesToChat() {
    final primary = FocusManager.instance.primaryFocus;
    if (focusIsWithin(_regionKeys[FocusRegion.repository]!, primary) ||
        focusIsWithin(_regionKeys[FocusRegion.companion]!, primary)) {
      return false;
    }
    if (_chatPaneHasFocus()) return true;
    if (isSinglePaneLayout(MediaQuery.sizeOf(context).width)) {
      return !_stripAtSessions && _visiblePanes().contains(WorkspacePane.chat) && _compactPane == WorkspacePane.chat;
    }
    return _pressedInChatPane || _hoveringChatPane;
  }

  /// Records where a pointer press or hover landed, for [_ctrlFGoesToChat]. The chat pane is its transcript and
  /// its composer; a press on transcript text counts although that text takes no focus.
  void _notePointer(PointerEvent event, {required bool pressed}) {
    final inChat = _offsetInChatPane(event.position);
    if (pressed) _pressedInChatPane = inChat;
    _hoveringChatPane = inChat;
  }

  bool _offsetInChatPane(Offset global) {
    for (final region in [FocusRegion.transcript, FocusRegion.composer]) {
      final box = _regionKeys[region]!.currentContext?.findRenderObject();
      if (box is RenderBox &&
          box.attached &&
          box.hasSize &&
          (box.localToGlobal(Offset.zero) & box.size).contains(global)) {
        return true;
      }
    }
    return false;
  }

  /// Shows or hides the sessions rail when it is docked; otherwise opens or closes the drawer.
  void _toggleSessionsRail() {
    final width = MediaQuery.sizeOf(context).width;
    if (isSinglePaneLayout(width)) {
      _toggleStripSessions();
      return;
    }
    final docked = width >= kSessionRailMinWidth;
    if (docked) {
      setState(() => _sidebarCollapsed = !_sidebarCollapsed);
      _persistLayout();
      return;
    }
    final scaffold = _scaffoldKey.currentState;
    if (scaffold == null) return;
    if (scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
    } else {
      scaffold.openDrawer();
    }
  }

  /// The digit 1…4 of a top-row digit key, or null for any other key.
  int? _pressedDigit(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1) return 1;
    if (key == LogicalKeyboardKey.digit2) return 2;
    if (key == LogicalKeyboardKey.digit3) return 3;
    if (key == LogicalKeyboardKey.digit4) return 4;
    return null;
  }

  /// Switches back to the session that was active before the current one, if it still exists.
  void _switchToPreviousSession() {
    final target = _previousSessionId;
    if (target == null || target == ref.read(activeSessionIdProvider)) return;
    final listed = ref.read(sessionListProvider).value;
    if (listed != null && !listed.any((session) => session['id'] == target)) {
      return;
    }
    ref.read(activeSessionIdProvider.notifier).state = target;
  }

  @override
  Widget build(BuildContext context) {
    // Keeps unread tracking alive while the sessions rail is hidden.
    ref.listen(unreadSessionsProvider, (_, _) {});
    ref.listen<bool>(isReviewingChangesProvider, (prev, next) {
      if (next) {
        closeExpandedSurface(ref);
        _enterReviewMode();
      } else {
        _exitReviewMode();
      }
    });
    ref.listen<String?>(activeSessionIdProvider, (prev, next) {
      if (prev != null && next != null && prev != next) {
        _previousSessionId = prev;
      }
      if (prev == next) return;
      // The expanded surface belongs to the session that was left.
      if (ref.read(expandedSurfaceProvider)?.sessionId != next) closeExpandedSurface(ref, restoreFocus: false);
      // A session opened from the strip's sessions list page slides in its chat.
      if (next != null && _stripAtSessions) _showStripChat();
      // Remembered so the single-pane layout launches on it next time.
      _persistLayout();
    });
    ref.listen<bool>(showSettingsProvider, (prev, next) {
      // Closing Settings forgets the section, so a later plain open uses the tab index.
      if (!next) {
        _settingsSection = null;
      } else {
        closeExpandedSurface(ref, restoreFocus: false);
      }
      _setEscapeLayer('settings', EscapeLayer.settings, next, () {
        final wasOpen = ref.read(showSettingsProvider);
        ref.read(showSettingsProvider.notifier).state = false;
        return wasOpen;
      });
    });

    ref.listen(revealPaneProvider, (_, next) {
      if (next != null) _revealPane(next.pane);
    });

    ref.listen(sessionListProvider, (prev, next) {
      final id = ref.read(expandedSurfaceProvider)?.sessionId;
      bool lists(List<Map<String, dynamic>>? sessions) => sessions?.any((session) => session['id'] == id) ?? false;
      // Deleted, here or on another client.
      if (id != null && lists(prev?.valueOrNull) && next.hasValue && !lists(next.valueOrNull)) {
        closeExpandedSurface(ref, restoreFocus: false);
      }
    });
    ref.listen(expandedSurfaceProvider, (_, next) {
      _setEscapeLayer('surface', EscapeLayer.surface, next != null, () {
        final wasOpen = ref.read(expandedSurfaceProvider) != null;
        closeExpandedSurface(ref);
        return wasOpen;
      });
    });

    final tokens = context.tokens;
    final strings = ref.watch(appStringsProvider);
    final activeId = ref.watch(activeSessionIdProvider);
    final settings = ref.watch(showSettingsProvider);
    final connectionState = ref.watch(connectionStateProvider);
    final connection =
        connectionState.valueOrNull ??
        (connectionState.hasError ? DaemonConnectionState.disconnected : DaemonConnectionState.connecting);
    final connected = connection == DaemonConnectionState.connected;
    // Only gate initial startup. Keep mounted panes, drafts and scroll positions
    // through later reconnects and background index refreshes.
    if (!_workspaceReady && connected && !ref.watch(sessionListProvider).isLoading) {
      _workspaceReady = true;
    }
    final starting =
        !_workspaceReady &&
        !settings &&
        !connectionState.hasError &&
        (connected ||
            connection == DaemonConnectionState.connecting ||
            connection == DaemonConnectionState.authenticating);
    final connectionLabel = connected
        ? strings.localPi
        : starting
        ? strings.startingDaemon
        : strings.disconnected;
    final width = MediaQuery.sizeOf(context).width;
    final showSessionRail = width >= kSessionRailMinWidth;
    // Below 900 px the sessions list is the strip's first page instead of a drawer (ADR 0030).
    final singlePane = isSinglePaneLayout(width);
    final bannerInRail = showSessionRail && !_sidebarCollapsed && !settings;
    final nativeChrome = ref.watch(desktopChromeProvider);
    final expanded = ref.watch(expandedSurfaceProvider);
    final viewing = expanded != null && expanded.sessionId == activeId && !settings && !starting;
    // Asked for, or a window too narrow to show it beside the chat.
    final covering = viewing && (singlePane || expanded.fullscreen);
    _surfaceBeside = viewing && !covering;
    final viewer = viewing
        ? ExpandedSurfaceView(
            key: _surfaceViewKey,
            expanded: expanded,
            onToggleFullscreen: singlePane
                ? null
                : () => ref.read(expandedSurfaceProvider.notifier).state = expanded.copyWith(
                    fullscreen: !expanded.fullscreen,
                  ),
          )
        : null;
    Widget workArea() => activeId == null
        ? WelcomeView(
            narrow: !showSessionRail,
            connected: connected,
            onOpenSessionsDrawer: () => _scaffoldKey.currentState?.openDrawer(),
            onOpenCommandPalette: _palette,
          )
        : ChatDropTarget(
            key: ValueKey('chat_drop_target_$activeId'),
            sessionId: activeId,
            child: layoutBy(
              select: (box) => box.maxHeight,
              builder: (height) => Column(
                children: [
                  Expanded(
                    child: FocusRegionMarker(
                      region: FocusRegion.transcript,
                      regionKey: _regionKeys[FocusRegion.transcript]!,
                      child: TranscriptView(key: ValueKey('transcript_$activeId'), sessionId: activeId),
                    ),
                  ),
                  FocusRegionMarker(
                    region: FocusRegion.composer,
                    regionKey: _regionKeys[FocusRegion.composer]!,
                    child: Composer(key: ValueKey('composer_$activeId'), sessionId: activeId, availableHeight: height),
                  ),
                ],
              ),
            ),
          );

    final shell = FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      // Sees every pointer press and hover, so Ctrl/Cmd+F can tell where the user is working (#346).
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) => _notePointer(event, pressed: true),
        onPointerHover: (event) => _notePointer(event, pressed: false),
        child: Focus(
          autofocus: true,
          // Only receives keys when nothing inside has focus; it is not a Tab stop.
          skipTraversal: true,
          onKeyEvent: (_, event) => _handleShortcut(event, activeId),
          child: Scaffold(
            key: _scaffoldKey,
            backgroundColor: tokens.background,
            // In the home-screen app the right screen edge moves the single-pane strip forward
            // (ADR 0030), so it no longer drags the context panel open; its button still opens it.
            endDrawerEnableOpenDragGesture: !(singlePane && ref.watch(homeScreenAppProvider)),
            onDrawerChanged: (open) => _setEscapeLayer('drawer', EscapeLayer.drawer, open, () {
              final wasOpen = _scaffoldKey.currentState?.isDrawerOpen ?? false;
              _scaffoldKey.currentState?.closeDrawer();
              return wasOpen;
            }),
            onEndDrawerChanged: (open) {
              if (open != _contextPanelOpen) setState(() => _contextPanelOpen = open);
              _setEscapeLayer('endDrawer', EscapeLayer.drawer, open, () {
                final wasOpen = _scaffoldKey.currentState?.isEndDrawerOpen ?? false;
                _scaffoldKey.currentState?.closeEndDrawer();
                return wasOpen;
              });
            },
            drawer: singlePane ? null : _sessionsSidebar(width, inDrawer: true),
            endDrawer: activeId == null
                ? null
                : Drawer(
                    width: width < 420 ? width - 24 : 320,
                    // The panel draws its own heading. Escape and a tap on the scrim close it
                    // (plan task 6.3), so the shell adds no heading or close button here.
                    child: SafeArea(
                      child: ContextPanel(key: ValueKey('drawer-context_$activeId'), sessionId: activeId),
                    ),
                  ),
            body: Stack(
              children: [
                const SessionNotificationWatcher(),
                const UpdatesPeriodicWatcher(),
                if (_workspaceReady) const StartupUpdatesWatcher(),
                const StartupChangelogWatcher(),
                _uncovered(
                  covered: singlePane && covering,
                  child: SafeArea(
                    // Rounded-corner phones: the web view reports no safe area, so leave the same margin
                    // below as at the sides; the panel's corners then follow the display curve.
                    minimum: EdgeInsets.only(bottom: phoneDisplayCornerRadius(context) == null ? 0 : 6),
                    child: Column(
                      children: [
                        FocusRegionMarker(
                          region: FocusRegion.titleBar,
                          regionKey: _regionKeys[FocusRegion.titleBar]!,
                          child: Container(
                            height: kTitleBarHeight,
                            margin: EdgeInsets.fromLTRB(
                              width < 600 ? 12 : 8,
                              width < 600 ? 6 : kTitleBarMargin,
                              width < 600 ? 12 : 8,
                              kTitleBarMargin,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.chassis,
                              borderRadius: BorderRadius.circular(tokens.radiusMd),
                              border: Border.all(color: tokens.border),
                            ),
                            child: Row(
                              children: [
                                if (ref.watch(macWindowButtonsProvider)) const SizedBox(width: kMacWindowButtonsWidth),
                                if (!showSessionRail)
                                  FrameIconAction(
                                    tooltip: strings.openSessionsTooltip,
                                    icon: FrameIcons.menu,
                                    onPressed: singlePane
                                        ? _toggleStripSessions
                                        : () => _scaffoldKey.currentState?.openDrawer(),
                                  ),
                                Expanded(
                                  child: DesktopDragRegion(
                                    child: Padding(
                                      padding: EdgeInsets.only(left: showSessionRail ? 16 : 4),
                                      child: Row(
                                        children: [
                                          const PiFrameMark(size: FrameSize.iconLg),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: const BrandWordmark(size: FrameSize.icon),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          _ConnectionIndicator(
                                            connected: connected,
                                            label: connectionLabel,
                                            tooltip: strings.connectionIndicatorTooltip(connectionLabel),
                                            showLabel: width >= kConnectionLabelMinWidth,
                                            onTap: _openDiagnostics,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (ref.watch(nerdStatsSettingsProvider).enabled &&
                                    width >= (ref.watch(isWebProvider) ? 450 : 760)) ...[
                                  const SizedBox(width: 8),
                                  NerdStatsBar(width: width),
                                  const SizedBox(width: 8),
                                ],
                                if (width > 680)
                                  PressFeedback(
                                    child: TextButton.icon(
                                      onPressed: _palette,
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        foregroundColor: tokens.textSecondary,
                                      ),
                                      icon: Icon(FrameIcons.search.regular, size: FrameSize.icon),
                                      label: Text(strings.commandsButtonLabel, style: FrameText.of(context).label),
                                    ),
                                  ),
                                // Vista: pane layout and theme.
                                Semantics(
                                  container: true,
                                  label: strings.viewGroupLabel,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (width >= 900 && activeId != null && !settings)
                                        _layoutMenu(const ValueKey('shell-layout-button'), strings.togglePanelsTooltip),
                                      FrameIconAction(
                                        key: const ValueKey('shell-theme-toggle'),
                                        tooltip: Theme.of(context).brightness == Brightness.light
                                            ? strings.darkThemeTooltip
                                            : strings.lightThemeTooltip,
                                        icon: Theme.of(context).brightness == Brightness.light
                                            ? FrameIcons.themeDark
                                            : FrameIcons.themeLight,
                                        onPressed: () => ref
                                            .read(activeThemeSpecProvider.notifier)
                                            .switchToVariant(
                                              Theme.of(context).brightness == Brightness.light
                                                  ? Brightness.dark
                                                  : Brightness.light,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  key: const ValueKey('shell-title-divider'),
                                  width: 1,
                                  height: 18,
                                  margin: const EdgeInsets.symmetric(horizontal: FrameSpace.x2),
                                  color: tokens.borderStrong,
                                ),
                                // Area di lavoro: session drawer and settings.
                                Semantics(
                                  container: true,
                                  label: strings.workspaceTitle,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (activeId != null && !settings)
                                        width >= kContextDrawerLabelMinWidth
                                            ? Tooltip(
                                                message: strings.sessionDrawerTooltip,
                                                child: TextButton.icon(
                                                  key: const ValueKey('shell-context-drawer-button'),
                                                  style: TextButton.styleFrom(
                                                    visualDensity: VisualDensity.compact,
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: FrameSpace.x2,
                                                      vertical: FrameSpace.x1,
                                                    ),
                                                    foregroundColor: tokens.textSecondary,
                                                  ),
                                                  onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                                                  icon: Icon(FrameIcons.insights.regular, size: FrameSize.icon),
                                                  label: Text(
                                                    strings.sessionDrawerLabel,
                                                    style: FrameText.of(context).label,
                                                  ),
                                                ),
                                              )
                                            : FrameIconAction(
                                                key: const ValueKey('shell-context-drawer-button'),
                                                icon: FrameIcons.insights,
                                                tooltip: strings.sessionDrawerTooltip,
                                                onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                                              ),
                                      Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          FrameIconAction(
                                            key: const ValueKey('shell-settings-button'),
                                            icon: FrameIcons.settings,
                                            tooltip: strings.settingsTooltip,
                                            shortcut: strings.settingsShortcutLabel,
                                            onPressed: () => ref.read(showSettingsProvider.notifier).state = !settings,
                                          ),
                                          Positioned(
                                            top: 2,
                                            right: 2,
                                            child: IgnorePointer(
                                              child: Consumer(
                                                builder: (context, ref, _) {
                                                  if (!ref.watch(hasUpdateBadgeProvider)) {
                                                    return const SizedBox.shrink();
                                                  }
                                                  return Container(
                                                    width: 7,
                                                    height: 7,
                                                    decoration: BoxDecoration(
                                                      color: tokens.accent,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                if (nativeChrome && defaultTargetPlatform == TargetPlatform.windows) ...[
                                  Container(
                                    width: 1,
                                    height: 18,
                                    margin: const EdgeInsets.symmetric(horizontal: 4),
                                    color: tokens.borderStrong,
                                  ),
                                  DesktopCaptionButtons(
                                    onCloseRequested: () async =>
                                        await resolveDirtyRepository(context, ref, activeId) &&
                                        context.mounted &&
                                        await resolveDirtySurfaceEdits(context, ref),
                                  ),
                                ] else
                                  const SizedBox(width: 6),
                              ],
                            ),
                          ),
                        ),
                        if (!connected && !starting)
                          Container(
                            color: tokens.signalWarning.withValues(alpha: 0.16),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                            child: Row(
                              children: [
                                Icon(FrameIcons.linkOff.regular, size: FrameSize.icon, color: tokens.warning),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    connection == DaemonConnectionState.reconnecting
                                        ? strings.reconnectingToDaemon
                                        : strings.daemonUnreachableNotice,
                                    style: FrameText.of(context).label.copyWith(color: tokens.textPrimary),
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(foregroundColor: tokens.textPrimary),
                                  onPressed: () => ref.invalidate(daemonEndpointProvider),
                                  child: Text(strings.retryAction),
                                ),
                              ],
                            ),
                          ),
                        // Full-width notice under the title bar when the sessions
                        // rail is not showing; the rail hosts it otherwise.
                        if (!bannerInRail && !starting) const StartupUpdateBanner(),
                        if (starting)
                          Expanded(
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FrameActivityIndicator(size: FrameSize.iconLg, color: tokens.accent, strokeWidth: 2),
                                  const SizedBox(width: FrameSpace.x3),
                                  Text(
                                    connected ? strings.loadingSessions : strings.startingDaemon,
                                    style: FrameText.of(context).body.copyWith(color: tokens.textPrimary),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          Expanded(
                            child: settings
                                ? SettingsView(
                                    key: ValueKey('settings-view-$_settingsEpoch'),
                                    initialTabIndex: ref.watch(settingsTabIndexProvider),
                                    initialSection: _settingsSection,
                                    onClose: () => ref.read(showSettingsProvider.notifier).state = false,
                                  )
                                : singlePane
                                ? _singlePaneStrip(activeId, width, workArea)
                                : Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      _uncovered(
                                        covered: covering,
                                        child: Row(
                                          children: [
                                            if (showSessionRail)
                                              FocusRegionMarker(
                                                region: FocusRegion.sessions,
                                                regionKey: _regionKeys[FocusRegion.sessions]!,
                                                child: _sidebarCollapsed
                                                    ? _collapsedSidebarStrip(tokens)
                                                    : _sessionsSidebar(width),
                                              ),
                                            Expanded(
                                              child: activeId == null
                                                  ? RepaintBoundary(child: workArea())
                                                  : _besideSurface(
                                                      _workspace(activeId, width, workArea),
                                                      covering ? null : viewer,
                                                      companions: _visiblePanes().length > 1 ? 1 : 0,
                                                    ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (viewer != null && covering) Positioned.fill(child: _bentoPane(viewer)),
                                    ],
                                  ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (viewer != null && singlePane) Positioned.fill(child: _coveringSurface(viewer)),
              ],
            ),
          ),
        ),
      ),
    );
    // The system back gesture closes the expanded view before it leaves the app.
    return PopScope(
      canPop: !viewing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) closeExpandedSurface(ref);
      },
      // The title bar and the drawers make room for the window buttons themselves.
      child: WindowButtonsSafeArea.remove(child: shell),
    );
  }

  /// Keeps [child] mounted under a fullscreen view while keys and screen readers cannot reach it.
  Widget _uncovered({required bool covered, required Widget child}) => ExcludeFocus(
    excluding: covered,
    child: ExcludeSemantics(excluding: covered, child: child),
  );

  /// The single-pane layout (ADR 0030): one strip of the sessions list page, then the
  /// visible workspace panes in the pane selector's order. With no session open the
  /// strip is the sessions list alone.
  Widget _singlePaneStrip(String? activeId, double width, Widget Function() chat) {
    final sessionsPage = KeyedSubtree(
      key: const ValueKey('strip-page-sessions'),
      child: FocusRegionMarker(
        region: FocusRegion.sessions,
        regionKey: _regionKeys[FocusRegion.sessions]!,
        child: _bentoPane(SessionsSidebar(onSessionSelected: _showStripChat)),
      ),
    );
    if (activeId == null) {
      return SinglePaneStrip(pages: [sessionsPage], index: 0);
    }
    final panes = _workspacePanes(activeId, width, chat);
    final visible = _visiblePanes(chatFirst: true);
    final selected = visible.contains(_compactPane) ? _compactPane : visible.first;
    final sidePagesReady = _stripSidePagesReady(
      activeId,
      showingSidePage: !_stripAtSessions && selected != WorkspacePane.chat,
    );
    return SinglePaneStrip(
      header: _paneSelector(visible, selected, _selectCompactPane, showLayoutMenu: true),
      index: _stripAtSessions ? 0 : 1 + visible.indexOf(selected),
      // Only in the home-screen app (in a Safari tab the browser owns the edges), and not
      // under the context panel (ADR 0030). Dialogs and menus block them in the strip.
      edgeSwipes: ref.watch(homeScreenAppProvider) && !_contextPanelOpen && ref.watch(expandedSurfaceProvider) == null,
      onSwipe: (index) {
        if (index == 0) {
          setState(() => _stripAtSessions = true);
        } else {
          _selectCompactPane(visible[index - 1]);
        }
      },
      pages: [
        sessionsPage,
        for (final pane in visible)
          KeyedSubtree(
            key: ValueKey('strip-page-${pane.name}'),
            child: pane == WorkspacePane.chat || sidePagesReady ? _bentoPane(panes[pane]!) : const SizedBox.expand(),
          ),
      ],
    );
  }

  Widget _workspace(String sessionId, double width, Widget Function() chat) {
    final panes = _workspacePanes(sessionId, width, chat);
    final visible = _visiblePanes();
    final companions = visible.where((pane) => pane != WorkspacePane.chat).toList();
    final selectedCompanion = companions.contains(_companionPane)
        ? _companionPane
        : (companions.isNotEmpty ? companions.first : null);

    if (width < 1440 && _paneVisibility[WorkspacePane.chat] == true) {
      if (companions.isNotEmpty && selectedCompanion != null) {
        return _resizablePaneRow([WorkspacePane.chat, selectedCompanion], panes);
      }
    }

    return _resizablePaneRow(visible, panes);
  }

  /// The workspace panes of [sessionId], keyed by pane.
  Map<WorkspacePane, Widget> _workspacePanes(String sessionId, double width, Widget Function() chat) {
    _chatSidecarSessionId = sessionId;
    _chatSidecar = AgentActivitySidecar(
      key: ValueKey('agent_activity_$sessionId'),
      sessionId: sessionId,
      onOpened: () {
        // Half-width windows: if the panel still has to float over the chat,
        // fold the Repository pane to its strip once so the panel can dock
        // beside the chat. Only on opening, so expanding it again sticks.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              agentSidecarFloating[sessionId] == true &&
              _paneVisibility[WorkspacePane.repository] == true &&
              !_collapsedPanes.contains(WorkspacePane.repository) &&
              !ref.read(isReviewingChangesProvider)) {
            _collapsePane(WorkspacePane.repository);
          }
        });
      },
    );
    final isReviewing = ref.watch(isReviewingChangesProvider);
    final visible = _visiblePanes(chatFirst: width < 900);
    final companions = visible.where((pane) => pane != WorkspacePane.chat).toList();
    final companionTabs = width >= 900 && width < 1440 && companions.length > 1 ? companions : null;
    final selectedCompanion = companions.contains(_companionPane)
        ? _companionPane
        : (companions.isNotEmpty ? companions.first : null);

    final panes = <WorkspacePane, Widget>{
      WorkspacePane.repository: RepositoryPane(
        key: ValueKey('repo_$sessionId'),
        sessionId: sessionId,
        onCollapse: () => _collapsePane(WorkspacePane.repository),
        companionTabs: companionTabs,
        activeCompanionTab: selectedCompanion,
        onSelectCompanionTab: (pane) => _selectCompanionPane(pane),
      ),
      WorkspacePane.chat: chat(),
      WorkspacePane.git: isReviewing
          ? SessionChangesPane(
              key: ValueKey('review_changes_$sessionId'),
              sessionId: sessionId,
              onClose: () => ref.read(isReviewingChangesProvider.notifier).state = false,
              companionTabs: companionTabs,
              activeCompanionTab: selectedCompanion,
              onSelectCompanionTab: (pane) => _selectCompanionPane(pane),
            )
          : (ref.watch(browserPaneSupportedProvider) && ref.watch(rightPaneModeProvider) == RightPaneMode.browser
                ? WebBrowserPane(
                    key: ValueKey('browser_$sessionId'),
                    sessionId: sessionId,
                    onCollapse: () => _collapsePane(WorkspacePane.git),
                    companionTabs: companionTabs,
                    activeCompanionTab: selectedCompanion,
                    onSelectCompanionTab: (pane) => _selectCompanionPane(pane),
                  )
                : GitChangesPane(
                    key: ValueKey('git_$sessionId'),
                    sessionId: sessionId,
                    onCollapse: () => _collapsePane(WorkspacePane.git),
                    companionTabs: companionTabs,
                    activeCompanionTab: selectedCompanion,
                    onSelectCompanionTab: (pane) => _selectCompanionPane(pane),
                  )),
    };
    // Tab order by region (plan task 6.2). The chat pane's transcript and composer are
    // marked inside workArea().
    panes[WorkspacePane.repository] = _regionMarker(FocusRegion.repository, panes[WorkspacePane.repository]!);
    panes[WorkspacePane.git] = _regionMarker(FocusRegion.companion, panes[WorkspacePane.git]!);
    return panes;
  }

  List<WorkspacePane> _visiblePanes({bool chatFirst = false}) {
    final order = chatFirst
        ? WorkspacePane.values
        : const [WorkspacePane.repository, WorkspacePane.chat, WorkspacePane.git];
    return order.where((pane) => _paneVisibility[pane] == true).toList();
  }

  String _paneLabel(WorkspacePane pane) {
    final strings = ref.watch(appStringsProvider);
    return switch (pane) {
      WorkspacePane.chat => strings.companionChatTab,
      WorkspacePane.repository => strings.paletteRepositoryPaneName,
      WorkspacePane.git =>
        ref.watch(isReviewingChangesProvider)
            ? strings.companionReviewTab
            : (ref.watch(browserPaneSupportedProvider) && ref.watch(rightPaneModeProvider) == RightPaneMode.browser
                  ? strings.companionWebBrowserTab
                  : strings.paletteGitPaneName),
    };
  }

  bool get _reducedMotion => FrameMotion.reduced(context);

  /// Starts a pane width transition from the layout on screen. Call it before
  /// the state change: the next build interpolates from [_slotPx] to the new
  /// layout over the `panel` (show) or `panelExit` (hide) token.
  void _beginPaneTransition({required bool animate, required bool showing}) {
    if (!animate) {
      _paneTransition.stop();
      _paneAnimating = false;
      _exitingPanes.clear();
      return;
    }
    _slotFromPx = Map.of(_slotPx);
    _paneAnimating = true;
    // Reduced motion: the layout is final at once and the entering pane
    // cross-fades over the crossFade token (120 ms, within the 150 ms limit).
    _paneTransition.duration = _reducedMotion
        ? FrameMotion.crossFade
        : (showing ? FrameMotion.panel : FrameMotion.panelExit);
    _paneTransition.forward(from: 0);
  }

  void _onPaneTransitionStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    setState(() {
      _paneAnimating = false;
      _exitingPanes.clear();
    });
  }

  void _togglePane(WorkspacePane pane, {bool animate = true}) {
    final visible = _visiblePanes();
    if (_paneVisibility[pane] == true && visible.length <= 1) return;
    final nowVisible = !(_paneVisibility[pane] ?? false);
    _beginPaneTransition(animate: animate, showing: nowVisible);
    final rowIndex = _rowOrder.indexOf(pane);
    if (animate && !nowVisible && rowIndex >= 0 && !_reducedMotion) {
      _exitingPanes[pane] = rowIndex;
    }
    setState(() {
      _paneVisibility[pane] = nowVisible;
      if (nowVisible) {
        _collapsedPanes.remove(pane);
        _exitingPanes.remove(pane);
      }
      final remaining = _visiblePanes();
      if (!remaining.contains(_compactPane)) _compactPane = remaining.first;
      if (!remaining.contains(_companionPane)) {
        _companionPane = remaining.firstWhere((item) => item != WorkspacePane.chat, orElse: () => remaining.first);
      }
    });
    _persistLayout();
  }

  /// Puts [pane] on screen in whichever layout is showing.
  void _revealPane(WorkspacePane pane) {
    // It would cover the pane, or take its room.
    closeExpandedSurface(ref, restoreFocus: false);
    if (_paneVisibility[pane] != true) _togglePane(pane);
    if (_collapsedPanes.contains(pane)) _expandPane(pane);
    _selectCompanionPane(pane);
    _selectCompactPane(pane);
  }

  /// Marks [child] as [region] for Tab order and F6 (see [FocusRegionMarker]).
  Widget _regionMarker(FocusRegion region, Widget child) =>
      FocusRegionMarker(region: region, regionKey: _regionKeys[region]!, child: child);

  /// Chat keeps the Agents/Workflows column as a sibling card on its right.
  Widget _paneCard(WorkspacePane pane, Widget child) {
    final sidecar = _chatSidecar;
    final sessionId = _chatSidecarSessionId;
    if (pane != WorkspacePane.chat || sidecar == null || sessionId == null) {
      return _bentoPane(child);
    }
    return AgentSidecarLayout(
      sessionId: sessionId,
      chat: _bentoPane(child),
      // The sidecar belongs to the chat pane for Tab order, after the transcript.
      sidecar: FocusTraversalOrder(order: NumericFocusOrder(FocusRegion.transcript.index.toDouble()), child: sidecar),
    );
  }

  Widget _bentoPane(Widget child) {
    final tokens = context.tokens;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 600;
    final baseRadius = isMobile ? tokens.radiusMd : tokens.radiusLg;
    // iOS concentric corners: the bottom corners follow the display curve (display radius minus
    // the 8px the panel is inset from the screen edge).
    final displayRadius = phoneDisplayCornerRadius(context);
    final bottomRadius = displayRadius == null ? baseRadius : concentricRadius(displayRadius, 8, min: baseRadius);
    // Inset between the frame edge and its content (matches the padding below).
    final paneInset = isMobile ? 2.0 : 3.0;
    return RepaintBoundary(
      child: Padding(
        padding: isMobile ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2) : EdgeInsets.all(paneInset),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: tokens.surface,
            border: Border.all(color: tokens.border),
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(baseRadius),
              topRight: Radius.circular(baseRadius),
              bottomLeft: Radius.circular(bottomRadius),
              bottomRight: Radius.circular(bottomRadius),
            ),
          ),
          // Concentric: content clips at the outer radius minus the inset, so
          // headers and fills follow the frame corner without a gap.
          child: ClipRRect(borderRadius: BorderRadius.circular(math.max(0, baseRadius - paneInset)), child: child),
        ),
      ),
    );
  }

  void _collapsePane(WorkspacePane pane, {bool animate = true}) {
    final visible = _visiblePanes();
    final openPanes = visible.where((p) => !_collapsedPanes.contains(p)).toList();
    if (openPanes.length <= 1) return; // Always keep at least one pane open

    _beginPaneTransition(animate: animate, showing: false);
    setState(() {
      _savedPaneWeights[pane] = _paneWeights[pane] ?? 30;
      _collapsedPanes.add(pane);

      final remaining = openPanes.where((p) => p != pane).toList();
      if (remaining.isNotEmpty) {
        final freed = _paneWeights[pane] ?? 30;
        final extra = freed / remaining.length;
        for (final rem in remaining) {
          _paneWeights[rem] = (_paneWeights[rem] ?? 30) + extra;
        }
      }
    });
    _persistLayout();
  }

  /// Expands a pane from its strip. A companion the layout collapsed only for being
  /// narrower than kCompanionMinWidth is not in _collapsedPanes, so it is added first.
  void _expandStripPane(WorkspacePane pane) {
    if (_yieldedPanes.contains(pane)) {
      // It made room for the expanded surface, so closing that view brings it back.
      closeExpandedSurface(ref);
      return;
    }
    _collapsedPanes.add(pane);
    _expandPane(pane);
  }

  void _expandPane(WorkspacePane pane, {bool animate = true}) {
    if (!_collapsedPanes.contains(pane)) return;
    _beginPaneTransition(animate: animate, showing: true);
    setState(() {
      _collapsedPanes.remove(pane);
      final visible = _visiblePanes();
      final openOthers = visible.where((p) => p != pane && !_collapsedPanes.contains(p)).toList();

      var restoreWeight = (_savedPaneWeights[pane] ?? 30).clamp(15.0, 50.0);
      // Restoring must not hand the pane a share narrower than the companion
      // minimum, or the layout would collapse it again straight away.
      if (_rowWidth > 0) {
        final minWeight = (kCompanionMinWidth * 100 / _rowWidth * 1.05).clamp(15.0, 60.0).toDouble();
        if (restoreWeight < minWeight) restoreWeight = minWeight;
      }
      _paneWeights[pane] = restoreWeight;

      if (openOthers.isNotEmpty) {
        final totalOther = openOthers.fold<double>(0.0, (sum, p) => sum + (_paneWeights[p] ?? 30));
        final targetOther = (100.0 - restoreWeight).clamp(20.0, 85.0);
        final factor = totalOther > 0 ? targetOther / totalOther : 1.0;
        for (final other in openOthers) {
          _paneWeights[other] = ((_paneWeights[other] ?? 30) * factor).clamp(10.0, 85.0);
        }
      }
    });
    _persistLayout();
  }

  Widget _collapsedPaneStrip(WorkspacePane pane) {
    final tokens = context.tokens;
    final isLeft = pane == WorkspacePane.repository;
    final isBrowser =
        pane == WorkspacePane.git &&
        !ref.watch(isReviewingChangesProvider) &&
        ref.watch(browserPaneSupportedProvider) &&
        ref.watch(rightPaneModeProvider) == RightPaneMode.browser;
    final iconData = switch (pane) {
      WorkspacePane.repository => FrameIcons.folder.regular,
      WorkspacePane.git => isBrowser ? FrameIcons.globe.regular : FrameIcons.gitBranch.regular,
      WorkspacePane.chat => FrameIcons.chat.regular,
    };
    final expandIcon = isLeft ? FrameIcons.chevronRight : FrameIcons.caretLeft;
    final label = _paneLabel(pane).toUpperCase();

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Container(
          width: 34,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: tokens.surface,
            border: Border.all(color: tokens.border),
            borderRadius: BorderRadius.circular(tokens.radiusLg),
          ),
          child: Column(
            children: [
              const SizedBox(height: workspacePaneHeaderActionTop),
              FrameIconAction(
                tooltip: strings.expandPaneTooltip(_paneLabel(pane)),
                icon: expandIcon,
                onPressed: () => _expandStripPane(pane),
              ),
              const SizedBox(height: 6),
              Icon(iconData, size: FrameSize.icon, color: tokens.textMuted),
              const SizedBox(height: 12),
              Expanded(
                child: RotatedBox(
                  quarterTurns: 3,
                  child: Center(
                    child: Text(
                      label,
                      style: FrameText.of(context).caption
                          .copyWith(color: tokens.textMuted, fontWeight: FontWeight.w700, letterSpacing: 1.0),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  double _effectiveSidebarWidth(double windowWidth, {bool inDrawer = false}) {
    return _clampSidebarWidth(_sidebarWidth.value, windowWidth, inDrawer: inDrawer);
  }

  double _clampSidebarWidth(double value, double windowWidth, {bool inDrawer = false}) {
    final maximum = inDrawer ? (windowWidth - 32).clamp(0.0, _maximumSidebarWidth).toDouble() : _maximumSidebarWidth;
    final minimum = maximum < _minimumSidebarWidth ? maximum : _minimumSidebarWidth;
    return value.clamp(minimum, maximum).toDouble();
  }

  void _resizeSidebar(double delta, double windowWidth, {required bool inDrawer}) {
    final current = _effectiveSidebarWidth(windowWidth, inDrawer: inDrawer);
    _sidebarWidth.value = _clampSidebarWidth(current + delta, windowWidth, inDrawer: inDrawer);
  }

  void _finishSidebarResize() {
    ref.read(paneDraggingProvider.notifier).state = false;
    _persistLayout();
  }

  /// Keyboard step on the sessions divider (plan task 6.7). Same resize path as a drag.
  void _stepSidebar(double delta, double windowWidth, {required bool inDrawer}) {
    _resizeSidebar(delta, windowWidth, inDrawer: inDrawer);
    _persistLayout();
  }

  /// The 1 px line drawn inside every divider. It turns accent-coloured while focused.
  Widget _dividerLine(BuildContext context, bool focused) {
    final tokens = context.tokens;
    return Container(width: focused ? 2 : 1, height: 40, color: focused ? tokens.accent : tokens.borderStrong);
  }

  Widget _sessionsSidebar(double windowWidth, {bool inDrawer = false}) {
    final strings = this.strings;
    return ValueListenableBuilder<double>(
      valueListenable: _sidebarWidth,
      child: Column(
        children: [
          if (!inDrawer) const StartupUpdateBanner(inRail: true),
          Expanded(
            child: SessionsSidebar(
              // The drawer starts at the window's corner, so its title moves beside the window buttons.
              titleInset: inDrawer && ref.watch(macWindowButtonsProvider) ? kMacWindowButtonsWidth : 0,
              onSessionSelected: inDrawer ? () => _scaffoldKey.currentState?.closeDrawer() : null,
              onCollapse: inDrawer
                  ? null
                  : () {
                      setState(() => _sidebarCollapsed = true);
                      _persistLayout();
                    },
            ),
          ),
        ],
      ),
      builder: (context, _, content) {
        final sidebarWidth = _effectiveSidebarWidth(windowWidth, inDrawer: inDrawer);
        final increasedWidth = _clampSidebarWidth(sidebarWidth + 20, windowWidth, inDrawer: inDrawer);
        final decreasedWidth = _clampSidebarWidth(sidebarWidth - 20, windowWidth, inDrawer: inDrawer);
        final sidebar = SizedBox(key: const ValueKey('sessions-sidebar-pane'), width: sidebarWidth, child: content);
        final row = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            inDrawer ? sidebar : _bentoPane(sidebar),
            MouseRegion(
              key: const ValueKey('sessions-sidebar-divider'),
              cursor: SystemMouseCursors.resizeLeftRight,
              child: _ResizeDividerFocus(
                label: strings.sessionsSidebarDividerLabel,
                value: strings.dividerPixelValue(sidebarWidth.round()),
                increasedValue: strings.dividerPixelValue(increasedWidth.round()),
                decreasedValue: strings.dividerPixelValue(decreasedWidth.round()),
                onIncrease: increasedWidth > sidebarWidth
                    ? () => _stepSidebar(20, windowWidth, inDrawer: inDrawer)
                    : null,
                onDecrease: decreasedWidth < sidebarWidth
                    ? () => _stepSidebar(-20, windowWidth, inDrawer: inDrawer)
                    : null,
                builder: (context, focused) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) => ref.read(paneDraggingProvider.notifier).state = true,
                  onHorizontalDragUpdate: (details) =>
                      _resizeSidebar(details.delta.dx, windowWidth, inDrawer: inDrawer),
                  onHorizontalDragEnd: (_) => _finishSidebarResize(),
                  onHorizontalDragCancel: _finishSidebarResize,
                  child: Tooltip(
                    message: strings.sessionsSidebarDividerTooltip,
                    child: SizedBox(
                      width: _sidebarDividerWidth,
                      child: Center(child: _dividerLine(context, focused)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );

        return inDrawer ? Drawer(width: sidebarWidth + _sidebarDividerWidth, child: row) : row;
      },
    );
  }

  Widget _collapsedSidebarStrip(FrameTokens tokens) {
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Container(
          width: 36,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: tokens.surface,
            border: Border.all(color: tokens.border),
            borderRadius: BorderRadius.circular(tokens.radiusLg),
          ),
          child: Column(
            children: [
              const SizedBox(height: sessionsHeaderActionTop),
              FrameIconAction(
                tooltip: strings.expandSessionsSidebarTooltip,
                icon: FrameIcons.chevronRight,
                onPressed: () {
                  setState(() => _sidebarCollapsed = false);
                  _persistLayout();
                },
              ),
              const SizedBox(height: 8),
              const PiFrameMark(size: FrameSize.iconLg),
              const SizedBox(height: 12),
              Icon(FrameIcons.chat.regular, size: FrameSize.icon, color: tokens.textMuted),
              const SizedBox(height: 12),
              Expanded(
                child: RotatedBox(
                  quarterTurns: 3,
                  child: Center(
                    child: Text(
                      strings.sessionsRailHeader,
                      style: FrameText.of(context).caption
                          .copyWith(color: tokens.textMuted, fontWeight: FontWeight.w700, letterSpacing: 1.0),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resizablePaneRow(List<WorkspacePane> panes, Map<WorkspacePane, Widget> contents) {
    if (panes.isEmpty) return const SizedBox.shrink();
    if (panes.length == 1 && _collapsedPanes.isEmpty && _exitingPanes.isEmpty) {
      return _paneCard(panes.single, contents[panes.single]!);
    }
    final rowPanes = _withExitingPanes(panes);
    // Every slot is a fixed width in pixels. The row is rebuilt on each frame of
    // a pane transition, so widths interpolate from the last layout on screen.
    return AnimatedBuilder(
      animation: Listenable.merge([_paneTransition, _paneSizes]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          const dividerWidth = 8.0;
          const collapsedWidth = 40.0;
          _rowWidth = constraints.maxWidth;
          final openWidth = constraints.maxWidth - dividerWidth * (rowPanes.length - 1);
          final stateCollapsed = panes.where((p) => _collapsedPanes.contains(p)).length;
          if (_pendingWeightClamp && openWidth > 0) {
            _pendingWeightClamp = false;
            _paneWeights.addAll(
              clampRestoredPaneWeights(
                panes: panes,
                collapsed: _collapsedPanes,
                weights: _paneWeights,
                availableWidth: openWidth - collapsedWidth * stateCollapsed,
              ),
            );
          }
          // A companion narrower than kCompanionMinWidth collapses to its tab.
          final narrow = narrowCompanionPanes(
            panes: panes,
            collapsed: _collapsedPanes,
            weights: {for (final p in panes) p: (_paneWeights[p] ?? 1).round().clamp(1, 100).toInt()},
            availableWidth: openWidth - collapsedWidth * stateCollapsed,
          );
          var yielded = <WorkspacePane>{};
          bool isCollapsed(WorkspacePane p) => _collapsedPanes.contains(p) || narrow.contains(p) || yielded.contains(p);
          if (_surfaceBeside && panes.contains(WorkspacePane.chat)) {
            final open = panes.where((p) => !isCollapsed(p)).toList();
            final total = open.fold<double>(0, (sum, p) => sum + (_paneWeights[p] ?? 1));
            final room = openWidth - collapsedWidth * (panes.length - open.length);
            if (total > 0 && room * (_paneWeights[WorkspacePane.chat] ?? 1) / total < kChatMinWidth) {
              yielded = panes.where((p) => p != WorkspacePane.chat).toSet();
            }
          }
          _yieldedPanes = yielded;
          final collapsedCount = panes.where(isCollapsed).length;
          final availableWidth = openWidth - (collapsedWidth * collapsedCount);
          int flexOf(WorkspacePane p) => (_paneWeights[p] ?? 1).round().clamp(1, 100).toInt();
          final openFlex = panes.where((p) => !isCollapsed(p)).fold<int>(0, (sum, p) => sum + flexOf(p));
          final targets = <WorkspacePane, double>{
            for (final p in rowPanes)
              p: !panes.contains(p)
                  ? 0.0
                  : isCollapsed(p)
                  ? collapsedWidth
                  : (openFlex > 0 ? availableWidth * flexOf(p) / openFlex : 0.0),
          };
          final shown = _displayedWidths(rowPanes, targets, openWidth);
          _slotPx = shown;
          _rowOrder = rowPanes;

          final children = <Widget>[];
          for (var index = 0; index < rowPanes.length; index++) {
            final pane = rowPanes[index];
            final Widget body;
            if (!panes.contains(pane)) {
              body = const SizedBox.shrink(); // hidden, still shrinking
            } else if (isCollapsed(pane)) {
              body = _collapsedPaneStrip(pane);
            } else {
              final fromPx = _slotFromPx[pane] ?? 0;
              final isEntering = fromPx <= 40;
              final card = _paneCard(pane, contents[pane]!);
              body = Opacity(
                opacity: _entryAlpha(pane, targets[pane]!),
                child: isEntering ? FrameEnter(key: ValueKey('pane-enter-$pane'), child: card) : card,
              );
            }
            children.add(_paneSlot(width: shown[pane]!, layoutWidth: targets[pane]!, child: body));
            if (index < rowPanes.length - 1) {
              children.add(_paneDivider(pane, rowPanes[index + 1], availableWidth));
            }
          }
          return Row(children: children);
        },
      ),
    );
  }

  /// The visible panes plus any hidden pane still shrinking, at its old index.
  List<WorkspacePane> _withExitingPanes(List<WorkspacePane> panes) {
    final rows = List<WorkspacePane>.of(panes);
    final exiting = _exitingPanes.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    for (final entry in exiting) {
      if (rows.contains(entry.key)) continue;
      rows.insert(entry.value > rows.length ? rows.length : entry.value, entry.key);
    }
    return rows;
  }

  /// Slot widths in pixels for this frame. Animating, each slot moves from its
  /// width in the layout on screen to its target. The starting widths are
  /// scaled to the row, so the total never changes during the transition.
  Map<WorkspacePane, double> _displayedWidths(
    List<WorkspacePane> rowPanes,
    Map<WorkspacePane, double> targets,
    double rowWidth,
  ) {
    final raw = <WorkspacePane, double>{};
    if (!_paneAnimating || _reducedMotion) {
      raw.addAll(targets);
    } else {
      final eased = FrameMotion.panelCurve.transform(_paneTransition.value);
      var fromTotal = 0.0;
      for (final p in rowPanes) {
        fromTotal += _slotFromPx[p] ?? 0;
      }
      final scale = fromTotal > 0 ? rowWidth / fromTotal : 1.0;
      for (final p in rowPanes) {
        final from = (_slotFromPx[p] ?? 0) * scale;
        raw[p] = from + (targets[p]! - from) * eased;
      }
    }
    return _snapToRow(raw, rowPanes, rowWidth);
  }

  /// Rounds slot widths down to a thousandth of a pixel and keeps a margin
  /// under [rowWidth], so the row never overflows on floating-point rounding.
  Map<WorkspacePane, double> _snapToRow(Map<WorkspacePane, double> raw, List<WorkspacePane> rowPanes, double rowWidth) {
    final out = <WorkspacePane, double>{};
    for (final p in rowPanes) {
      final v = raw[p] ?? 0;
      out[p] = (v > 0 ? (v * 1000).floorToDouble() / 1000 : 0.0);
    }
    final total = out.values.fold<double>(0, (sum, v) => sum + v);
    final excess = total - (rowWidth - 0.001);
    if (excess > 0 && out.isNotEmpty) {
      final largest = out.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
      final reduced = out[largest]! - excess;
      out[largest] = reduced > 0 ? reduced : 0.0;
    }
    return out;
  }

  /// Opacity of an entering pane's content. Under motion it appears after 60 %
  /// of the travel. Under reduced motion it cross-fades over the whole duration
  /// at the final layout. Panes that are not entering stay opaque.
  double _entryAlpha(WorkspacePane pane, double target) {
    if (!_paneAnimating) return 1;
    final from = _slotFromPx[pane] ?? 0;
    // An existing open pane expanding width must stay fully opaque at all times:
    if (from > 40 && !_collapsedPanes.contains(pane)) return 1;
    if (from >= target - 0.5) return 1;
    final t = _paneTransition.value;
    if (_reducedMotion) return t;
    return ((t - 0.6) / 0.4).clamp(0.0, 1.0);
  }

  /// One pane slot. [width] is the animated slot width, and [layoutWidth] the
  /// final width the child is laid out at, so its content does not reflow while
  /// the slot clips it.
  Widget _paneSlot({required double width, required double layoutWidth, required Widget child}) {
    return SizedBox(
      width: width,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: layoutWidth,
          maxWidth: layoutWidth,
          child: RepaintBoundary(
            child: SizedBox(width: layoutWidth, child: child),
          ),
        ),
      ),
    );
  }

  /// The workspace with the expanded surface pane to its right, when [viewer] is given.
  Widget _besideSurface(Widget workspace, Widget? viewer, {required int companions}) => LayoutBuilder(
    builder: (context, constraints) => ValueListenableBuilder<double?>(
      valueListenable: _surfaceWidth,
      builder: (context, chosen, _) {
        // The chat keeps its minimum, and each companion at least its strip and divider.
        final maximum = math.max(
          kCompanionMinWidth,
          constraints.maxWidth - kChatMinWidth - _kSurfaceDividerWidth - companions * 48,
        );
        final minimum = math.min(_kSurfacePaneMinWidth, maximum);
        final width = (chosen ?? constraints.maxWidth * _kSurfacePaneShare).clamp(minimum, maximum);
        void resize(double delta) => _surfaceWidth.value = (width + delta).clamp(minimum, maximum);
        return Row(
          children: [
            Expanded(child: workspace),
            if (viewer != null) ...[
              _dragDivider(
                key: const ValueKey('surface-pane-divider'),
                order: FocusRegion.companion.index + 0.7,
                label: strings.paneDividerLabel(_paneLabel(WorkspacePane.chat), strings.surfaceViewerName),
                value: strings.dividerPercentValue(
                  ((constraints.maxWidth - width) / constraints.maxWidth * 100).round(),
                ),
                onIncrease: width > minimum ? () => resize(-_kSurfacePaneStep) : null,
                onDecrease: width < maximum ? () => resize(_kSurfacePaneStep) : null,
                onDrag: (dx) => resize(-dx),
              ),
              FocusTraversalOrder(
                order: NumericFocusOrder(FocusRegion.companion.index + 0.8),
                child: SizedBox(width: width, child: _bentoPane(viewer)),
              ),
            ],
          ],
        );
      },
    ),
  );

  /// The single-pane fullscreen view: a second strip over the workspace, so that the home-screen app's left edge
  /// swipe closes it as it moves a page back elsewhere (ADR 0030).
  Widget _coveringSurface(Widget viewer) => SinglePaneStrip(
    pages: [
      const SizedBox.expand(),
      ColoredBox(
        color: context.tokens.background,
        child: WindowButtonsSafeArea(child: SafeArea(child: _bentoPane(viewer))),
      ),
    ],
    index: 1,
    edgeSwipes: ref.watch(homeScreenAppProvider),
    onSwipe: (_) => closeExpandedSurface(ref),
  );

  Widget _paneDivider(WorkspacePane left, WorkspacePane right, double availableWidth) => _dragDivider(
    key: ValueKey('pane-divider-$left-$right'),
    order: _dividerFocusOrder(left),
    label: strings.paneDividerLabel(_paneLabel(left), _paneLabel(right)),
    value: strings.dividerPercentValue(_leftSharePercent(left, right)),
    onIncrease: () => _stepAdjacent(left, right, 20, availableWidth),
    onDecrease: () => _stepAdjacent(left, right, -20, availableWidth),
    onDrag: (dx) => _resizeAdjacent(left, right, dx, availableWidth),
    onDragEnd: _persistLayout,
  );

  /// A divider between two panes: dragged, or focused and moved with the arrow keys.
  Widget _dragDivider({
    required Key key,
    required double order,
    required String label,
    required String value,
    required VoidCallback? onIncrease,
    required VoidCallback? onDecrease,
    required ValueChanged<double> onDrag,
    VoidCallback? onDragEnd,
  }) {
    const dividerWidth = 8.0;
    void end() {
      ref.read(paneDraggingProvider.notifier).state = false;
      onDragEnd?.call();
    }

    return FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: MouseRegion(
        key: key,
        cursor: SystemMouseCursors.resizeLeftRight,
        child: _ResizeDividerFocus(
          label: label,
          value: value,
          onIncrease: onIncrease,
          onDecrease: onDecrease,
          builder: (context, focused) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) => ref.read(paneDraggingProvider.notifier).state = true,
            onHorizontalDragEnd: (_) => end(),
            onHorizontalDragCancel: end,
            onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
            child: SizedBox(
              width: dividerWidth,
              child: Center(child: _dividerLine(context, focused)),
            ),
          ),
        ),
      ),
    );
  }

  /// Tab order of the divider after the pane [left] (plan task 6.2): it follows the
  /// region that ends at the divider, so it sits between two panes, not after all of them.
  double _dividerFocusOrder(WorkspacePane left) => switch (left) {
    WorkspacePane.repository => FocusRegion.repository.index + 0.5,
    WorkspacePane.chat => FocusRegion.composer.index + 0.5,
    WorkspacePane.git => FocusRegion.companion.index + 0.5,
  };

  /// Keyboard step on a pane divider (plan task 6.7). Same path as a drag, then saved.
  void _stepAdjacent(WorkspacePane left, WorkspacePane right, double delta, double availableWidth) {
    _resizeAdjacent(left, right, delta, availableWidth);
    _persistLayout();
  }

  /// Share of the two neighbouring panes that the left one occupies, for screen readers.
  int _leftSharePercent(WorkspacePane left, WorkspacePane right) {
    final leftWeight = _paneWeights[left] ?? 1;
    final total = leftWeight + (_paneWeights[right] ?? 1);
    if (total <= 0) return 50;
    return (leftWeight / total * 100).round();
  }

  void _resizeAdjacent(WorkspacePane left, WorkspacePane right, double delta, double availableWidth) {
    // Divider drags and keyboard steps are instant: no pane width transition.
    if (_yieldedPanes.contains(left) || _yieldedPanes.contains(right)) return;
    if (_collapsedPanes.contains(left)) {
      if (delta > 6) {
        _expandPane(left, animate: false);
      }
      return;
    }
    if (_collapsedPanes.contains(right)) {
      if (delta < -6) {
        _expandPane(right, animate: false);
      }
      return;
    }

    final leftWeight = _paneWeights[left] ?? 1;
    final rightWeight = _paneWeights[right] ?? 1;
    final total = leftWeight + rightWeight;
    if (availableWidth <= 0 || total <= 0) return;

    final minimum = total * 0.15;
    final candidateLeft = leftWeight + delta / availableWidth * total;

    final openCount = _visiblePanes().where((p) => !_collapsedPanes.contains(p)).length;
    if (openCount > 1) {
      if (candidateLeft < minimum) {
        _collapsePane(left, animate: false);
        return;
      }
      if (total - candidateLeft < minimum) {
        _collapsePane(right, animate: false);
        return;
      }
    }

    final nextLeft = candidateLeft.clamp(minimum, total - minimum).toDouble();
    _paneSizes.value = {..._paneWeights, left: nextLeft, right: total - nextLeft};
  }

  Widget _layoutMenu(Key key, String tooltip) => FrameIconMenu<WorkspacePane>(
    key: key,
    tooltip: tooltip,
    icon: FrameIcons.columns,
    onSelected: _togglePane,
    itemBuilder: (_) => [
      for (final pane in WorkspacePane.values)
        FrameMenuItem(
          value: pane,
          checked: _paneVisibility[pane] == true,
          icon: FrameIcons.checkbox.resolve(selected: _paneVisibility[pane] == true),
          label: _paneLabel(pane),
        ),
    ],
  );

  Widget _paneSelector(
    List<WorkspacePane> panes,
    WorkspacePane selected,
    ValueChanged<WorkspacePane> onSelected, {
    bool showLayoutMenu = false,
  }) {
    final tokens = context.tokens;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 600;
    final isBrowser =
        ref.watch(browserPaneSupportedProvider) && ref.watch(rightPaneModeProvider) == RightPaneMode.browser;
    final strings = ref.watch(appStringsProvider);
    // The run status rides on the Chat tab as a dot (task 10.3). Only that tab
    // watches it, and only whether the agent streams, so a streamed fragment
    // rebuilds neither the shell nor the hidden panes (#231).
    final activeId = ref.watch(activeSessionIdProvider);
    String label(WorkspacePane pane) => switch (pane) {
      WorkspacePane.chat => strings.companionChatTab,
      WorkspacePane.repository => strings.companionFileTab,
      WorkspacePane.git => isBrowser ? strings.companionWebBrowserTab : strings.paletteGitPaneName,
    };
    Widget tab(WorkspacePane pane, {required bool running}) => Semantics(
      button: true,
      selected: pane == selected,
      label: running ? '${label(pane)}, ${strings.companionChatRunningLabel}' : null,
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          foregroundColor: pane == selected ? tokens.accent : tokens.textPrimary,
          backgroundColor: tokens.chassis,
          shape: const RoundedRectangleBorder(),
        ),
        onPressed: () => onSelected(pane),
        child: Container(
          // Selected tab: accent text and a 2 px accent underline.
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: pane == selected ? tokens.accent : tokens.chassis, width: 2)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(label(pane), maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (running) ...[
                const SizedBox(width: 6),
                Container(
                  key: const ValueKey('compact-chat-run-dot'),
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: tokens.accent, shape: BoxShape.circle),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return Container(
      height: 44,
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 6, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.chassis,
        border: Border(bottom: BorderSide(color: tokens.borderStrong)),
      ),
      child: Row(
        children: [
          for (final pane in panes)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: pane == WorkspacePane.chat && activeId != null
                    ? Consumer(
                        builder: (context, ref, _) =>
                            tab(pane, running: ref.watch(sessionStateFamily(activeId).select((s) => s.isStreaming))),
                      )
                    : tab(pane, running: false),
              ),
            ),
          if (showLayoutMenu) _layoutMenu(const ValueKey('shell-compact-layout-button'), strings.togglePanelsTooltip),
        ],
      ),
    );
  }
}
