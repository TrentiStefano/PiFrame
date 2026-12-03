import 'dart:async';
import 'dart:convert';
import 'dart:ui' show BoxWidthStyle;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../data/platform/file_system_service.dart';
import '../../ui/precision.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../ui/frame_activity_indicator.dart';
import '../../ui/frame_snack_bar.dart';
import '../../ui/motion.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../side/side_panel.dart';
import '../side/side_provider.dart';
import '../../data/transcript/step_grouping_settings.dart';
import '../../domain/session/session_state.dart';
import '../../domain/session/transcript_grouping.dart';
import '../../ui/bottom_anchored_scroll_controller.dart';
import 'rich_content.dart';
import 'steps_group.dart';
import 'subagent_steps_provider.dart';
import 'subagents_provider.dart';
import 'subagent_tree_expansion.dart';
import 'todo_panel.dart';
import 'todo_provider.dart';
import 'workflows_provider.dart';
import '../../data/platform/widget_test_binding.dart';

/// The Agents/Workflows column beside the chat card: a slim strip while
/// closed, the full [AgentActivityPanel] while open, nothing when the session
/// never delegated work.
/// Width of the open Agents panel, its 360 px card plus the 3 px padding on each side.
const double kAgentSidecarOpenWidth = 366;

/// Adjustable width of the open Agents panel card.
final agentSidecarWidthProvider = StateProvider<double>((ref) => 360.0);

/// Chat pane minimum width (audit R2). When an open Agents panel would leave the
/// chat narrower than this, the panel floats over the chat instead of squeezing it.
const double kChatPaneMinWidth = 420;

/// Largest share of the chat pane height that the overlay sheet covers.
const double kAgentSheetMaxHeightFraction = 0.6;

/// Narrowest the docked Agents card may get before the panel floats instead.
/// Below its preferred width the card shrinks to keep the chat readable, so a
/// half-width window docks the panel beside the chat rather than over it.
const double kAgentSidecarMinCardWidth = 280;

/// Width the open sidecar adds around its card: the 6 px resize handle and the
/// 3 px padding on each side.
const double _kAgentSidecarChrome = 12;

/// Whether the open Agents panel currently floats over the chat, per session.
/// Written by the layout, read by the shell after the panel opens to decide
/// whether a companion pane should collapse to make room. Not a provider: the
/// value changes during layout, where notifying listeners is not allowed.
final Map<String, bool> agentSidecarFloating = <String, bool>{};

/// Whether the Tasks tab of the panel beside the chat is open, per session.
final tasksPanelOpenProvider = StateProvider.family<bool, String>((ref, sessionId) => false);

/// Task ids already seen per session, so only tasks the agent adds later open
/// the Tasks tab on their own. Null until the session's tasks were first read.
final _tasksKnownIdsFamily = StateProvider.family<Set<int>?, String>((ref, sessionId) => null);

/// Set when the user closes the Tasks tab: new tasks then stop reopening it.
final _tasksUserClosedFamily = StateProvider.family<bool, String>((ref, sessionId) => false);

/// What the panel beside the chat can show for a session (agents, side
/// conversations, tasks) and which of them are open. The layout and the
/// sidecar read the same rule, so they always agree on whether it is open.
class SidecarKinds {
  final bool hasAgents;
  final bool hasSide;
  final bool hasTasks;
  final bool agentsOpen;
  final bool sideOpen;
  final bool tasksOpen;

  const SidecarKinds({
    required this.hasAgents,
    required this.hasSide,
    required this.hasTasks,
    required this.agentsOpen,
    required this.sideOpen,
    required this.tasksOpen,
  });

  factory SidecarKinds.watch(WidgetRef ref, String sessionId) {
    final hasAgents =
        ref.watch(subagentsFamily(sessionId)).isNotEmpty || ref.watch(workflowsFamily(sessionId)).isNotEmpty;
    final side = ref.watch(sideThreadFamily(sessionId));
    final hasTasks = ref.watch(todosFamily(sessionId)).isNotEmpty;
    return SidecarKinds(
      hasAgents: hasAgents,
      hasSide: side.conversations.isNotEmpty || side.isOpen,
      hasTasks: hasTasks,
      agentsOpen: ref.watch(agentActivityPanelOpenProvider(sessionId)),
      sideOpen: side.isOpen,
      tasksOpen: ref.watch(tasksPanelOpenProvider(sessionId)),
    );
  }

  /// Tabs in display order: those the session has.
  List<ChatSidecarTab> get available => [
    if (hasAgents) ChatSidecarTab.agents,
    if (hasSide) ChatSidecarTab.side,
    if (hasTasks) ChatSidecarTab.tasks,
  ];

  bool isOpenTab(ChatSidecarTab tab) => switch (tab) {
    ChatSidecarTab.agents => hasAgents && agentsOpen,
    ChatSidecarTab.side => hasSide && sideOpen,
    ChatSidecarTab.tasks => hasTasks && tasksOpen,
  };

  bool get hasItems => available.isNotEmpty;
  bool get isOpen => available.any(isOpenTab);

  /// The tab to show: the one the user picked when it is open, else the
  /// first open one; when closed, the one the strip reopens.
  ChatSidecarTab effectiveTab(ChatSidecarTab requested) {
    final open = available.where(isOpenTab).toList();
    if (open.contains(requested)) return requested;
    if (open.isNotEmpty) return open.first;
    return available.contains(requested) ? requested : (available.isEmpty ? requested : available.first);
  }
}

/// Places the Agents sidecar beside the chat pane. Wide: a sibling column.
/// Narrow with the panel open: an overlay sheet inside the chat pane.
class AgentSidecarLayout extends ConsumerWidget {
  final String sessionId;
  final Widget chat;
  final Widget sidecar;

  const AgentSidecarLayout({super.key, required this.sessionId, required this.chat, required this.sidecar});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = SidecarKinds.watch(ref, sessionId).isOpen;
    // One render object lays out both modes, so switching between the column
    // and the overlay sheet never moves chat or sidecar in the element tree.
    // Reparenting them remounted the sidecar, whose mount re-opened the panel
    // while agents ran and collapsed the Git pane again.
    return CustomMultiChildLayout(
      delegate: _AgentSidecarLayoutDelegate(sessionId: sessionId, open: open),
      children: [
        LayoutId(id: _AgentSidecarSlot.chat, child: chat),
        LayoutId(id: _AgentSidecarSlot.sidecar, child: sidecar),
      ],
    );
  }
}

enum _AgentSidecarSlot { chat, sidecar }

/// Wide: chat and sidecar side by side. The open card keeps its preferred
/// width while the chat stays at least [kChatPaneMinWidth] wide, then shrinks
/// down to [kAgentSidecarMinCardWidth]. Narrower than that, the sidecar floats
/// over the chat's top-right corner as a sheet that stops above the composer,
/// so the send controls stay reachable.
class _AgentSidecarLayoutDelegate extends MultiChildLayoutDelegate {
  final String sessionId;
  final bool open;

  _AgentSidecarLayoutDelegate({required this.sessionId, required this.open});

  @override
  void performLayout(Size size) {
    final floats = open && size.width < kChatPaneMinWidth + _kAgentSidecarChrome + kAgentSidecarMinCardWidth;
    agentSidecarFloating[sessionId] = floats;
    final sidecarSize = layoutChild(
      _AgentSidecarSlot.sidecar,
      floats
          ? BoxConstraints(maxWidth: size.width, maxHeight: size.height * kAgentSheetMaxHeightFraction)
          : BoxConstraints(
              maxWidth: open ? size.width - kChatPaneMinWidth : size.width,
              minHeight: size.height,
              maxHeight: size.height,
            ),
    );
    final chatWidth = floats ? size.width : (size.width - sidecarSize.width).clamp(0.0, size.width);
    layoutChild(_AgentSidecarSlot.chat, BoxConstraints.tight(Size(chatWidth, size.height)));
    positionChild(_AgentSidecarSlot.chat, Offset.zero);
    positionChild(_AgentSidecarSlot.sidecar, Offset(size.width - sidecarSize.width, 0));
  }

  @override
  bool shouldRelayout(_AgentSidecarLayoutDelegate oldDelegate) =>
      oldDelegate.open != open || oldDelegate.sessionId != sessionId;
}

/// Running episodes whose panel was already opened automatically, per session.
/// It outlives the sidecar widget, so a remount (session switch, layout change)
/// does not open again a panel the user closed while the same agents still run.
final _agentsAutoOpenedFamily = StateProvider.family<bool, String>((ref, sessionId) => false);

class AgentActivitySidecar extends ConsumerStatefulWidget {
  final String sessionId;

  /// Called whenever the panel opens, so the shell can make room for it.
  final VoidCallback? onOpened;

  const AgentActivitySidecar({super.key, required this.sessionId, this.onOpened});

  @override
  ConsumerState<AgentActivitySidecar> createState() => _AgentActivitySidecarState();
}

class _AgentActivitySidecarState extends ConsumerState<AgentActivitySidecar> {
  @override
  void initState() {
    super.initState();
    final sessionId = widget.sessionId;
    // fireImmediately: a session entered with agents at work, or with the
    // panel left open, must open it and make room just like a fresh launch.
    ref.listenManual<bool>(backgroundAgentsRunningProvider(sessionId), (previous, next) {
      // Deferred: the change can surface while another widget is building.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final autoOpened = ref.read(_agentsAutoOpenedFamily(sessionId).notifier);
        if (!next) {
          autoOpened.state = false;
          return;
        }
        // Open once per running episode: closing the panel while the same
        // agents still work must stick.
        if (autoOpened.state) return;
        autoOpened.state = true;
        ref.read(agentActivityPanelOpenProvider(sessionId).notifier).state = true;
      });
    }, fireImmediately: true);
    ref.listenManual<bool>(agentActivityPanelOpenProvider(sessionId), (previous, next) {
      if (next && previous != true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onOpened?.call();
        });
      }
    }, fireImmediately: true);
    ref.listenManual<bool>(sideThreadFamily(sessionId).select((s) => s.isOpen), (previous, next) {
      if (next && previous != true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onOpened?.call();
        });
      }
    }, fireImmediately: true);
    ref.listenManual<bool>(tasksPanelOpenProvider(sessionId), (previous, next) {
      if (next && previous != true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onOpened?.call();
        });
      }
    }, fireImmediately: true);
    // Tasks the agent adds open the Tasks tab, until the user closes it. The
    // ones a session already had when first shown do not.
    ref.listenManual<List<TodoItem>>(todosFamily(sessionId), (previous, next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final known = ref.read(_tasksKnownIdsFamily(sessionId).notifier);
        final ids = {for (final task in next) task.id};
        final seen = known.state;
        known.state = ids;
        if (seen == null || ids.difference(seen).isEmpty) return;
        if (ref.read(_tasksUserClosedFamily(sessionId))) return;
        ref.read(tasksPanelOpenProvider(sessionId).notifier).state = true;
        // A side conversation is the user's own thread: do not switch away.
        final tab = ref.read(chatSidecarTabFamily(sessionId).notifier);
        final side = ref.read(sideThreadFamily(sessionId));
        if (!(tab.state == ChatSidecarTab.side && side.isOpen)) {
          tab.state = ChatSidecarTab.tasks;
        }
      });
    }, fireImmediately: true);
  }

  void _openTab(ChatSidecarTab tab) {
    final sessionId = widget.sessionId;
    ref.read(chatSidecarTabFamily(sessionId).notifier).state = tab;
    switch (tab) {
      case ChatSidecarTab.agents:
        ref.read(agentActivityPanelOpenProvider(sessionId).notifier).state = true;
      case ChatSidecarTab.side:
        ref.read(sideThreadFamily(sessionId).notifier).openPanel();
      case ChatSidecarTab.tasks:
        ref.read(tasksPanelOpenProvider(sessionId).notifier).state = true;
    }
  }

  /// Hides the whole pane, whichever tabs were open. The tasks stay closed
  /// for this session, as when the Tasks tab was closed on its own.
  void _hidePane() {
    final sessionId = widget.sessionId;
    ref.read(agentActivityPanelOpenProvider(sessionId).notifier).state = false;
    ref.read(tasksPanelOpenProvider(sessionId).notifier).state = false;
    ref.read(_tasksUserClosedFamily(sessionId).notifier).state = true;
    final side = ref.read(sideThreadFamily(sessionId));
    if (side.isOpen) {
      ref.read(sideThreadFamily(sessionId).notifier).closePanel();
    }
  }

  static FrameIcon _tabIcon(ChatSidecarTab tab) => switch (tab) {
    ChatSidecarTab.agents => FrameIcons.hub,
    ChatSidecarTab.side => FrameIcons.split,
    ChatSidecarTab.tasks => FrameIcons.checklist,
  };

  Widget _sidecarTab(
    BuildContext context,
    FrameTokens tokens, {
    required FrameIcon frameIcon,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(tokens.radiusSm),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? tokens.surface : tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: isSelected ? Border.all(color: tokens.border) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              frameIcon.resolve(selected: isSelected),
              size: 14,
              color: isSelected ? tokens.accent : tokens.textMuted,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: FrameText.of(context).caption.copyWith(
                color: isSelected ? tokens.textPrimary : tokens.textSecondary,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sessionId = widget.sessionId;
    final tokens = context.tokens;
    final strings = ref.watch(appStringsProvider);
    final agents = ref.watch(subagentsFamily(sessionId));
    final workflows = ref.watch(workflowsFamily(sessionId));
    final running = agents.where((a) => a.isRunning).length + workflows.where((w) => w.isRunning).length;

    final sideThread = ref.watch(sideThreadFamily(sessionId));
    final todos = ref.watch(todosFamily(sessionId));
    final kinds = SidecarKinds.watch(ref, sessionId);
    final hasItems = kinds.hasItems;
    final isOpen = kinds.isOpen;
    final effectiveTab = kinds.effectiveTab(ref.watch(chatSidecarTabFamily(sessionId)));
    final tabs = kinds.available;
    final tasksDone = todos.where((t) => t.isCompleted).length;

    final Widget child;
    if (!hasItems) {
      child = const SizedBox(key: ValueKey('agent-activity-none'), height: 0);
    } else if (isOpen) {
      final panelWidth = ref.watch(agentSidecarWidthProvider);
      child = Row(
        key: const ValueKey('agent-activity-open'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerMove: (event) {
                if (event.buttons != 0) {
                  final current = ref.read(agentSidecarWidthProvider);
                  final next = (current - event.delta.dx).clamp(240.0, 700.0);
                  ref.read(agentSidecarWidthProvider.notifier).state = next;
                }
              },
              child: SizedBox(
                key: const ValueKey('sidecar-resize-handle'),
                width: 6,
                child: Center(child: Container(width: 1, height: 40, color: tokens.borderStrong)),
              ),
            ),
          ),
          // Flexible: the card is never wider than the slot the layout gives
          // it (a docked panel beside a narrow chat, or an overlay sheet).
          Flexible(
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: LayoutBuilder(
                builder: (context, constraints) => Container(
                  width: panelWidth < constraints.maxWidth ? panelWidth : constraints.maxWidth,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    border: Border.all(color: tokens.border),
                    borderRadius: BorderRadius.circular(tokens.radiusLg),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The plugins pane's own header: its tabs, and one
                      // button that hides the whole pane whichever tab shows.
                      Container(
                        key: const ValueKey('sidecar-header'),
                        height: 34,
                        padding: const EdgeInsets.only(left: 6, right: 2, top: 3, bottom: 3),
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated,
                          border: Border(bottom: BorderSide(color: tokens.border)),
                        ),
                        child: Row(
                          children: [
                            // Scrolls rather than overflows in a narrow panel.
                            Expanded(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final tab in tabs) ...[
                                      if (tab != tabs.first) const SizedBox(width: 4),
                                      KeyedSubtree(
                                        key: ValueKey('sidecar-tab-${tab.name}'),
                                        child: _sidecarTab(
                                          context,
                                          tokens,
                                          frameIcon: _tabIcon(tab),
                                          label: switch (tab) {
                                            ChatSidecarTab.agents => strings.sidecarAgentsTab(
                                              agents.length + workflows.length,
                                            ),
                                            ChatSidecarTab.side => strings.sidecarSideTab(
                                              sideThread.conversations.length,
                                            ),
                                            ChatSidecarTab.tasks => strings.sidecarTasksTab(tasksDone, todos.length),
                                          },
                                          isSelected: effectiveTab == tab,
                                          onTap: () => _openTab(tab),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('sidecar-hide-btn'),
                              tooltip: strings.sidecarHideTooltip,
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                              icon: Icon(
                                FrameIcons.chevronRight.regular,
                                size: FrameSize.iconLg,
                                color: tokens.textSecondary,
                              ),
                              onPressed: _hidePane,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: switch (effectiveTab) {
                          ChatSidecarTab.side => SidePanel(
                            key: ValueKey('side_panel_$sessionId'),
                            sessionId: sessionId,
                            showCloseButton: false,
                            onClose: () => ref.read(sideThreadFamily(sessionId).notifier).closePanel(),
                          ),
                          ChatSidecarTab.tasks => TodoPopDown(
                            key: ValueKey('tasks_panel_$sessionId'),
                            sessionId: sessionId,
                            embedded: true,
                          ),
                          ChatSidecarTab.agents => AgentActivityPanel(sessionId: sessionId),
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      final stripTab = effectiveTab;
      child = Padding(
        key: const ValueKey('agent-activity-strip'),
        padding: const EdgeInsets.all(3),
        child: Material(
          color: tokens.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: tokens.border),
            borderRadius: BorderRadius.circular(tokens.radiusLg),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('agent-activity-open-btn'),
            onTap: () => _openTab(stripTab),
            child: SizedBox(
              width: 34,
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Icon(FrameIcons.chevronLeft.regular, size: FrameSize.iconLg, color: tokens.accent),
                  const SizedBox(height: 6),
                  Icon(_tabIcon(stripTab).regular, size: FrameSize.icon, color: tokens.syntaxFunction),
                  const SizedBox(height: 6),
                  if (stripTab == ChatSidecarTab.agents) SubagentStatusDot(running: running > 0),
                  const SizedBox(height: 12),
                  Expanded(
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: Center(
                        child: Text(
                          switch (stripTab) {
                            ChatSidecarTab.side => strings.sideAllConversationsTitle.toUpperCase(),
                            ChatSidecarTab.tasks => strings.sidecarTasksTab(tasksDone, todos.length).toUpperCase(),
                            ChatSidecarTab.agents =>
                              running > 0 ? strings.subagentsStripActive(running) : strings.subagentsStripIdle,
                          },
                          style: TextStyle(
                            color: tokens.textMuted,
                            fontSize: FrameText.of(context).caption.fontSize,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // AnimatedSize clips while it resizes, so the panel never lays out squeezed.
    // Not FrameMotion.move: a zero-duration AnimatedSize mutates layout mid-frame.
    return AnimatedSize(
      duration: FrameMotion.fade(context, FrameMotion.panel),
      curve: FrameMotion.enterCurve,
      alignment: Alignment.centerLeft,
      child: child,
    );
  }
}

/// This session's workflows and subagents as a live tree; a node expands to
/// the agent's task and output or the workflow's result.
class AgentActivityPanel extends ConsumerStatefulWidget {
  final String sessionId;
  final VoidCallback? onClose;

  const AgentActivityPanel({super.key, required this.sessionId, this.onClose});

  @override
  ConsumerState<AgentActivityPanel> createState() => _AgentActivityPanelState();
}

class _AgentActivityPanelState extends ConsumerState<AgentActivityPanel> {
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = ref.watch(appStringsProvider);
    final subagents = ref.watch(subagentsFamily(widget.sessionId));
    final workflows = ref.watch(workflowsFamily(widget.sessionId)).reversed.toList();
    final runningCount = subagents.where((s) => s.isRunning).length + workflows.where((w) => w.isRunning).length;
    // Unlinked children may belong to a listed agent; summing them could count a cost twice.
    final agents = subagents.where((s) => !s.isUnlinked).toList();
    final knownCost = agents.fold<double>(0, (total, s) => total + (s.cost ?? 0));
    final costLabel =
        '${agents.any((s) => s.cost == null) ? strings.subagentsPartialCostPrefix : ''}\$${knownCost.toStringAsFixed(4)}';

    return Column(
      key: const ValueKey('agent-activity-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 38,
          padding: const EdgeInsets.only(left: 12, right: 4),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            border: Border(bottom: BorderSide(color: tokens.border)),
          ),
          child: Row(
            children: [
              Icon(FrameIcons.hub.regular, size: FrameSize.icon, color: tokens.syntaxFunction),
              const SizedBox(width: 8),
              Text(
                strings.subagentsPanelTitle,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: FrameText.of(context).label.fontSize,
                  fontWeight: FontWeight.bold,
                  fontFamily: tokens.headingFontFamily,
                ),
              ),
              if (agents.any((s) => (s.cost ?? 0) > 0)) ...[
                const SizedBox(width: 8),
                // Cost and running count shorten before the narrow docked
                // card (280 px at half width) overflows.
                Flexible(
                  child: Text(
                    costLabel,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.syntaxString,
                      fontSize: FrameText.of(context).caption.fontSize,
                      fontWeight: FontWeight.bold,
                      fontFamily: tokens.monoFontFamily,
                    ),
                  ),
                ),
              ],
              if (runningCount > 0) ...[
                const SizedBox(width: 8),
                SubagentStatusDot(running: true),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    strings.subagentsRunningCount(runningCount),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: tokens.syntaxKeyword, fontSize: FrameText.of(context).caption.fontSize),
                  ),
                ),
              ],
              const Spacer(),
              if (widget.onClose != null)
                IconButton(
                  key: const ValueKey('agent-activity-close-btn'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  tooltip: strings.subagentsCloseTooltip,
                  icon: Icon(FrameIcons.chevronRight.regular, size: FrameSize.iconLg, color: tokens.textMuted),
                  onPressed: widget.onClose,
                ),
            ],
          ),
        ),
        Expanded(
          // Keyed by session: the rows already shown belong to this session only, so a session shown
          // through the same panel is not new work.
          child: _AgentTree(
            key: ValueKey(widget.sessionId),
            sessionId: widget.sessionId,
            workflows: workflows,
            subagents: subagents,
          ),
        ),
      ],
    );
  }
}

/// Fades and slides a row in when it is new. Rows the list builds lazily while
/// scrolling were already known, so they appear settled (no horizontal jitter).
class _Entrance extends StatelessWidget {
  final Widget child;
  final bool animate;
  const _Entrance({super.key, required this.child, required this.animate});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      // `begin` only matters on the first build of this row's state.
      tween: Tween(begin: animate ? 0 : 1, end: 1),
      duration: FrameMotion.fade(context, FrameMotion.panel),
      curve: FrameMotion.enterCurve,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(12 * (1 - t), 0), child: child),
      ),
      child: child,
    );
  }
}

class SubagentStatusDot extends StatelessWidget {
  final bool running;
  const SubagentStatusDot({super.key, required this.running});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    if (!running) {
      return Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: tokens.textMuted.withValues(alpha: 0.5), shape: BoxShape.circle),
      );
    }
    return SizedBox(
      width: 9,
      height: 9,
      child: FrameActivityIndicator(
        size: 9,
        strokeWidth: 1.6,
        // A spinning indicator never settles; keep widget tests deterministic.
        value: isWidgetTestBinding ? 0.75 : null,
        color: tokens.syntaxKeyword,
      ),
    );
  }
}

/// One settled agent call from a workflow's journal.
typedef _JournalEntry = ({int index, bool ok, String text});

const double _treeStep = 22;
const double _avatarSize = 22;
const double _rowTopPad = 5;
const double _nodeCenterY = _rowTopPad + _avatarSize / 2;

/// One row of the agent map: a node on the session tree.
class _TreeNode {
  final String id;
  final int depth;
  final bool isLast;
  final bool hasChildren;

  /// For each ancestor level, whether its trunk continues past this row.
  final List<bool> guides;
  final SubagentItem? agent;
  final WorkflowItem? run;
  final List<SubagentItem> runChildren;

  const _TreeNode({
    required this.id,
    required this.depth,
    required this.isLast,
    this.hasChildren = false,
    this.guides = const [],
    this.agent,
    this.run,
    this.runChildren = const [],
  });

  bool get isRunning => agent?.isRunning ?? run?.isRunning ?? false;

  /// The same row, placed among its siblings (tree lines depend on it).
  _TreeNode placed({required bool isLast, required List<bool> guides}) => _TreeNode(
    id: id,
    depth: depth,
    isLast: isLast,
    hasChildren: hasChildren,
    guides: guides,
    agent: agent,
    run: run,
    runChildren: runChildren,
  );
}

/// A top-level row with its workflow children. Grouping moves whole blocks.
class _TreeBlock {
  final _TreeNode top;
  final List<_TreeNode> children;

  const _TreeBlock(this.top, this.children);

  List<_TreeNode> get nodes => [top, ...children];
}

/// Flattens top-level blocks into rows, placing each block among its siblings.
List<_TreeNode> _flattenBlocks(List<_TreeBlock> blocks) {
  final out = <_TreeNode>[];
  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    final last = i == blocks.length - 1;
    out.add(block.top.placed(isLast: last, guides: const []));
    for (var j = 0; j < block.children.length; j++) {
      out.add(block.children[j].placed(isLast: j == block.children.length - 1, guides: [!last]));
    }
  }
  return out;
}

/// Running items first, then settled ones; each group newest launch first.
/// [items] arrive oldest first, so a missing launch time falls back to list order.
List<T> _byActivityThenLaunch<T>(List<T> items, bool Function(T) running, int? Function(T) launchedAt) {
  final indexed = [for (var i = 0; i < items.length; i++) (i: i, item: items[i])];
  indexed.sort((a, b) {
    final ra = running(a.item), rb = running(b.item);
    if (ra != rb) return ra ? -1 : 1;
    final byTime = (launchedAt(b.item) ?? 0).compareTo(launchedAt(a.item) ?? 0);
    return byTime != 0 ? byTime : b.i.compareTo(a.i);
  });
  return [for (final e in indexed) e.item];
}

/// How long a running agent's session has been quiet, in minutes, once that
/// is long enough to look stuck (10 min); null otherwise.
@visibleForTesting
int? quietMinutes(SubagentItem agent, {int? now}) {
  final updated = agent.updatedAt;
  if (!agent.isRunning || updated == null || updated <= 0) return null;
  final minutes = ((now ?? DateTime.now().millisecondsSinceEpoch) - updated) ~/ 60000;
  return minutes >= 10 ? minutes : null;
}

/// Duration from [from] to [to] (or now), as `8s`, `3m 05s` or `2h 10m`.
/// A missing or zero time (an entry restored without its timestamp) shows
/// nothing rather than a duration counted from 1970.
@visibleForTesting
String formatAgentElapsed(int? from, int? to, {int? now}) {
  if (from == null || from <= 0 || (to != null && to <= 0)) return '';
  final seconds = ((to ?? now ?? DateTime.now().millisecondsSinceEpoch) - from) ~/ 1000;
  if (seconds < 0) return '';
  if (seconds < 60) return '${seconds}s';
  final minutes = seconds ~/ 60;
  if (minutes < 60) {
    return '${minutes}m ${(seconds % 60).toString().padLeft(2, '0')}s';
  }
  return '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
}

String _elapsed(int? from, int? to) => formatAgentElapsed(from, to);

(String, Color) _statusStyle(FrameTokens tokens, AppStrings strings, String status) => switch (status) {
  'running' || 'steering' => (strings.subagentStatusInProgress, tokens.agentWorking),
  'error' => (strings.subagentStatusError, tokens.agentError),
  'stopped' => (strings.subagentStatusStopped, tokens.textMuted),
  _ => (strings.subagentStatusCompleted, tokens.success),
};

Color _typeColor(FrameTokens tokens, String? type) {
  final palette = [
    tokens.syntaxFunction,
    tokens.syntaxString,
    tokens.syntaxType,
    tokens.syntaxNumber,
    tokens.syntaxVariable,
    tokens.info,
  ];
  final key = (type ?? '').toLowerCase();
  return palette[key.codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff) % palette.length];
}

IconData _typeIcon(String? type) {
  final key = (type ?? '').toLowerCase();
  if (key.contains('explore') || key.contains('locator') || key.contains('scout')) {
    return FrameIcons.explore.regular;
  }
  if (key.contains('review') || key.contains('verif') || key.contains('audit')) {
    return FrameIcons.factCheck.regular;
  }
  if (key.contains('plan') || key.contains('architect')) {
    return FrameIcons.plan.regular;
  }
  if (key.contains('research') || key.contains('web')) {
    return FrameIcons.globe.regular;
  }
  if (key.contains('analy')) return FrameIcons.insights.regular;
  if (key.contains('worker') || key.contains('builder')) {
    return FrameIcons.tool.regular;
  }
  return FrameIcons.agent.regular;
}

IconData _toolIcon(String tool) {
  final key = tool.toLowerCase();
  if (key.contains('shell') || key == 'bash' || key.contains('terminal')) {
    return FrameIcons.terminal.regular;
  }
  if (key.contains('read')) return FrameIcons.file.regular;
  if (key.contains('edit') || key.contains('write')) return FrameIcons.edit.regular;
  if (key.contains('grep') || key.contains('find') || key.contains('ls') || key.contains('search')) {
    return FrameIcons.search.regular;
  }
  if (key.contains('web') || key.contains('fetch')) {
    return FrameIcons.globe.regular;
  }
  return FrameIcons.bolt.regular;
}

/// Agents and workflow runs of a session drawn as a tree hanging from the
/// session, with live activity on each running branch.
class _AgentTree extends ConsumerStatefulWidget {
  final String sessionId;
  final List<WorkflowItem> workflows;
  final List<SubagentItem> subagents;

  const _AgentTree({super.key, required this.sessionId, required this.workflows, required this.subagents});

  @override
  ConsumerState<_AgentTree> createState() => _AgentTreeState();
}

class _AgentTreeState extends ConsumerState<_AgentTree> with SingleTickerProviderStateMixin {
  // Row ids already shown once; only rows missing here play the entrance.
  final Set<String> _seenIds = <String>{};
  bool _firstBuild = true;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: FrameMotion.pulseLoop);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// The expansion state of this session's tree, changed only through this notifier.
  SubagentTreeExpansionNotifier get _expansion => ref.read(subagentTreeExpansionProvider(widget.sessionId).notifier);

  void _toggle(String id) => _expansion.toggleEntry(id);

  /// Top-level rows in tree order, each with its workflow children. Placement among siblings is
  /// set later by [_flattenBlocks].
  List<_TreeBlock> _blocks() {
    final split = workflowChildren(widget.workflows, widget.subagents.where((s) => s.isUnlinked).toList());
    final top = _byActivityThenLaunch<({WorkflowItem? run, SubagentItem? agent})>(
      [
        for (final run in widget.workflows) (run: run, agent: null),
        for (final agent in widget.subagents.where((s) => !s.isUnlinked)) (run: null, agent: agent),
        for (final agent in split['']!) (run: null, agent: agent),
      ],
      (i) => i.run?.isRunning ?? i.agent!.isRunning,
      (i) => i.run?.timestamp ?? i.agent!.startedAt ?? i.agent!.timestamp,
    );
    final blocks = <_TreeBlock>[];
    for (final item in top) {
      final children = item.run == null
          ? const <SubagentItem>[]
          : _byActivityThenLaunch<SubagentItem>(
              split[item.run!.id]!,
              (a) => a.isRunning,
              (a) => a.startedAt ?? a.timestamp,
            );
      blocks.add(
        _TreeBlock(
          _TreeNode(
            id: item.run?.id ?? item.agent!.id,
            depth: 1,
            isLast: false,
            hasChildren: children.isNotEmpty,
            agent: item.agent,
            run: item.run,
            runChildren: children,
          ),
          [for (final child in children) _TreeNode(id: child.id, depth: 2, isLast: false, agent: child)],
        ),
      );
    }
    return blocks;
  }

  @override
  Widget build(BuildContext context) {
    final blocks = _blocks();
    final nodes = [for (final block in blocks) ...block.nodes];
    final anyRunning = nodes.any((n) => n.isRunning);
    if (anyRunning && !isWidgetTestBinding && !MediaQuery.disableAnimationsOf(context)) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else if (_pulse.isAnimating) {
      _pulse.stop();
    }
    final strings = ref.watch(appStringsProvider);
    final notifier = ref.read(subagentsFamily(widget.sessionId).notifier);
    final expansion = ref.watch(subagentTreeExpansionProvider(widget.sessionId));
    final agentNodes = nodes.where((n) => n.agent != null);
    final working = agentNodes.where((n) => n.isRunning).length;
    final runCount = widget.workflows.length;
    final summary = [
      if (runCount > 0) '$runCount workflow',
      strings.subagentsCount(agentNodes.length),
      working > 0 ? strings.subagentsWorking(working) : strings.subagentsAllIdle,
    ].join(' · ');

    final allIds = {for (final n in nodes) n.id};
    final fresh = <String>{
      if (!_firstBuild)
        for (final n in nodes)
          if (!_seenIds.contains(n.id)) n.id,
    };
    _firstBuild = false;
    _seenIds.addAll(nodes.map((n) => n.id));

    // A top-level block (a subagent, or a workflow with its children) joins the Completed subagents group only
    // when nothing in it runs and the user did not expand it. Running or stuck children keep their block in the tree.
    final expandedIds = expansion.expandedIds;
    bool settled(_TreeBlock block) => block.nodes.every((n) => !n.isRunning);
    final groupBlocks = [
      for (final block in blocks)
        if (settled(block) && !expandedIds.contains(block.top.id)) block,
    ];
    final activeBlocks = [
      for (final block in blocks)
        if (!settled(block) || expandedIds.contains(block.top.id)) block,
    ];
    final activeNodes = _flattenBlocks(activeBlocks);
    final groupNodes = _flattenBlocks(groupBlocks);
    // The group closes by itself when new work appears: its open state is derived from the ids it was opened with.
    final groupOpen = expansion.completedOpenFor(allIds);
    final finished = [
      for (final node in groupNodes)
        if (node.agent != null) node,
    ];
    final failed = finished.where((node) => node.agent!.isError).length;
    final header = strings.subagentCompletedHeader(count: finished.length, failed: failed);
    final headerLabel = header.map((part) => part.text).join();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    void toggleGroup() => _expansion.toggleCompleted(allIds);

    final groupBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: groupOpen ? [for (final node in groupNodes) _entry(node, fresh, notifier, strings)] : const [],
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      children: [
        _TreeRow(
          key: const ValueKey('agent-tree-root'),
          depth: 0,
          isLast: activeNodes.isEmpty && groupNodes.isEmpty,
          hasChildren: activeNodes.isNotEmpty || groupNodes.isNotEmpty,
          running: anyRunning,
          color: context.tokens.accent,
          pulse: _pulse,
          avatar: _NodeAvatar(
            icon: FrameIcons.conversation.regular,
            color: context.tokens.accent,
            running: false,
            pulse: _pulse,
          ),
          title: strings.subagentMainSession,
          subtitle: Text(
            summary,
            style: TextStyle(color: context.tokens.textMuted, fontSize: FrameText.of(context).caption.fontSize),
          ),
        ),
        for (final node in activeNodes) _entry(node, fresh, notifier, strings),
        if (groupBlocks.isNotEmpty) ...[
          _Entrance(
            key: const ValueKey('agent-tree-completed-header'),
            animate: false,
            child: _TreeRow(
              key: const ValueKey('agent-tree-completed-toggle'),
              semanticsLabel: headerLabel,
              expanded: groupOpen,
              depth: 1,
              isLast: true,
              running: false,
              color: context.tokens.textMuted,
              pulse: _pulse,
              onTap: toggleGroup,
              avatar: _NodeAvatar(
                icon: FrameIcons.success.regular,
                color: context.tokens.textMuted,
                running: false,
                pulse: _pulse,
              ),
              title: header.first.text,
              titleExtra: [
                for (final part in header.skip(1))
                  TextSpan(
                    text: part.text,
                    style: part.failed ? TextStyle(color: context.tokens.danger) : null,
                  ),
              ],
              trailing: Icon(
                groupOpen ? FrameIcons.chevronUp.regular : FrameIcons.chevronDown.regular,
                size: FrameSize.icon,
                color: context.tokens.textMuted,
              ),
              subtitle: null,
            ),
          ),
          // Reduced motion opens and closes the group at once, like the rest of the panel.
          if (reduceMotion)
            groupBody
          else
            AnimatedSize(
              duration: FrameMotion.fade(context, FrameMotion.panel),
              curve: FrameMotion.enterCurve,
              alignment: Alignment.topLeft,
              child: groupBody,
            ),
        ],
      ],
    );
  }

  Widget _entry(_TreeNode node, Set<String> fresh, SubagentsNotifier notifier, AppStrings strings) {
    final isWorkflow = node.run != null;
    return _Entrance(
      key: ValueKey(isWorkflow ? 'workflow-entry-${node.id}' : 'subagent-entry-${node.id}'),
      animate: fresh.contains(node.id),
      child: isWorkflow ? _workflowRow(node, strings) : _agentRow(node, notifier, strings),
    );
  }

  Widget _workflowRow(_TreeNode node, AppStrings strings) {
    final tokens = context.tokens;
    final run = node.run!;
    final done = node.runChildren.where((c) => !c.isRunning).length;
    final working = node.runChildren.where((c) => c.isRunning).length;
    final (statusLabel, statusColor) = _statusStyle(tokens, strings, run.status);
    final counts = node.runChildren.isEmpty
        ? (run.summary.isNotEmpty ? run.summary : (run.isRunning ? strings.workflowStarting : ''))
        : strings.subagentsFinishedWorking(done, node.runChildren.length, working);
    final expanded = ref.watch(subagentTreeExpansionProvider(widget.sessionId)).expandedIds.contains(run.id);
    return _TreeRow(
      key: ValueKey('workflow-card-${run.id}'),
      depth: node.depth,
      isLast: node.isLast,
      guides: node.guides,
      hasChildren: node.hasChildren,
      running: run.isRunning,
      color: tokens.syntaxKeyword,
      pulse: _pulse,
      onTap: () => _toggle(run.id),
      avatar: _NodeAvatar(
        icon: FrameIcons.tree.regular,
        color: tokens.syntaxKeyword,
        running: run.isRunning,
        pulse: _pulse,
        status: run.status,
      ),
      title: run.name,
      badge: 'WORKFLOW',
      trailing: _StatusChip(
        label: statusLabel,
        color: statusColor,
        detail: _elapsed(run.timestamp, run.endedAt),
        expanded: expanded,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (counts.isNotEmpty)
            Text(
              counts,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: tokens.textSecondary, fontSize: FrameText.of(context).caption.fontSize),
            ),
          if (node.runChildren.isNotEmpty) ...[
            const SizedBox(height: 4),
            _ProgressSegments(children: node.runChildren),
          ],
          if (run.phases.isNotEmpty) ...[
            const SizedBox(height: 4),
            _PhaseTrack(phases: run.phases, settled: !run.isRunning),
          ],
        ],
      ),
      details: expanded ? _WorkflowDetails(run: run, hasChildren: node.runChildren.isNotEmpty, strings: strings) : null,
    );
  }

  Widget _agentRow(_TreeNode node, SubagentsNotifier notifier, AppStrings strings) {
    final tokens = context.tokens;
    final agent = node.agent!;
    final (statusLabel, statusColor) = _statusStyle(tokens, strings, agent.status);
    final color = _typeColor(tokens, agent.agentType ?? agent.name);
    final expanded = ref.watch(subagentTreeExpansionProvider(widget.sessionId)).expandedIds.contains(agent.id);
    // Workflow children have no name of their own; their task line says what they do.
    final title = agent.isUnlinked ? (agent.prompt ?? agent.name) : agent.name;
    final type = agent.agentType ?? (agent.isUnlinked ? agent.name.split('#').first : null);
    final meta = [if (type != null && type.isNotEmpty) type, agent.model ?? strings.transcriptNotAvailable].join(' · ');
    // Unknown stays unknown: never shown as a zero cost.
    final cost = agent.cost == null ? strings.transcriptNotAvailable : '\$${agent.cost!.toStringAsFixed(4)}';
    return _TreeRow(
      key: ValueKey(agent.isUnlinked ? 'unlinked-session-${agent.id}' : 'subagent-card-${agent.id}'),
      depth: node.depth,
      isLast: node.isLast,
      guides: node.guides,
      running: agent.isRunning,
      color: color,
      pulse: _pulse,
      onTap: () => _toggle(agent.id),
      avatar: _NodeAvatar(
        icon: _typeIcon(type ?? agent.name),
        color: color,
        running: agent.isRunning,
        pulse: _pulse,
        status: agent.status,
      ),
      title: title,
      titleMaxLines: agent.isUnlinked ? 2 : 1,
      struck: agent.isCompleted && !agent.isUnlinked,
      trailing: _StatusChip(
        label: statusLabel,
        color: statusColor,
        // The timer sits on the meta line below, next to type, model and cost.
        detail: '',
        expanded: expanded,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AgentMetaLine(
            key: ValueKey('agent-meta-${agent.id}'),
            meta: meta,
            cost: cost,
            elapsed: _elapsed(agent.startedAt, agent.isRunning ? null : agent.updatedAt),
          ),
          if (agent.activity != null && agent.activity!.isNotEmpty) ...[
            const SizedBox(height: 3),
            _ActivityLine(text: agent.activity!, running: agent.isRunning, color: color),
          ],
          // A running agent whose session has not moved for a while is most
          // likely stuck in a tool call: say so, next to its Stop button.
          if (quietMinutes(agent) case final minutes?) ...[
            const SizedBox(height: 3),
            Text(
              strings.subagentQuietFor(minutes),
              key: ValueKey('agent-quiet-${agent.id}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: tokens.warning, fontSize: FrameText.of(context).caption.fontSize),
            ),
          ],
        ],
      ),
      details: expanded
          ? _AgentDetails(
              sessionId: widget.sessionId,
              agent: agent,
              strings: strings,
              onSteer: (msg) => notifier.steerSubagent(agent.id, msg),
              onStop: () async {
                final failure = await notifier.stopSubagent(agent.id);
                if (failure != null && mounted) {
                  FrameSnackBar.show(context, message: strings.subagentStopFailedMessage(failure));
                }
              },
              onToggleSteeringBox: () => notifier.toggleSteering(agent.id),
            )
          : null,
    );
  }
}

/// A tree row: guide lines and elbow in the gutter, avatar, then content.
class _TreeRow extends StatelessWidget {
  final int depth;
  final bool isLast;
  final bool hasChildren;
  final List<bool> guides;
  final bool running;
  final Color color;
  final Animation<double> pulse;
  final Widget avatar;
  final String title;
  final int titleMaxLines;

  /// Extra title spans after [title], for a header that colours part of its text.
  final List<InlineSpan> titleExtra;

  /// Settled agents read as done, like a ticked-off task.
  final bool struck;
  final String? badge;
  final Widget? trailing;
  final Widget? subtitle;
  final Widget? details;
  final VoidCallback? onTap;

  /// When set, screen readers announce the row as one button with this label (instead of its visible texts)
  /// and, when [expanded] is set, its expanded state; the row's own [onTap] stays its only handler.
  final String? semanticsLabel;
  final bool? expanded;

  const _TreeRow({
    super.key,
    required this.depth,
    required this.isLast,
    this.hasChildren = false,
    this.guides = const [],
    required this.running,
    required this.color,
    required this.pulse,
    required this.avatar,
    required this.title,
    this.titleMaxLines = 1,
    this.titleExtra = const [],
    this.struck = false,
    this.badge,
    this.trailing,
    this.subtitle,
    this.details,
    this.onTap,
    this.semanticsLabel,
    this.expanded,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final indent = depth * _treeStep;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            avatar,
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (badge != null) ...[
                        Container(
                          margin: const EdgeInsets.only(top: 1, right: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(context.tokens.radiusSm),
                          ),
                          child: Text(
                            badge!,
                            style: TextStyle(
                              color: color,
                              fontSize: FrameText.of(context).caption.fontSize,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                      ],
                      Expanded(
                        child: Text.rich(
                          TextSpan(text: title, children: titleExtra),
                          maxLines: titleMaxLines,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: struck ? tokens.textMuted : tokens.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: FrameText.of(context).label.fontSize,
                            height: 1.25,
                            decoration: struck ? TextDecoration.lineThrough : null,
                            decorationColor: tokens.textMuted,
                          ),
                        ),
                      ),
                      if (trailing != null) ...[const SizedBox(width: 6), trailing!],
                    ],
                  ),
                  if (subtitle != null) ...[const SizedBox(height: 2), subtitle!],
                ],
              ),
            ),
          ],
        ),
        if (details != null)
          Padding(
            padding: const EdgeInsets.only(left: _avatarSize + 8, top: 6),
            child: details!,
          ),
      ],
    );
    return CustomPaint(
      painter: _TreeLinePainter(
        depth: depth,
        isLast: isLast,
        hasChildren: hasChildren,
        guides: guides,
        running: running,
        line: tokens.borderStrong,
        color: color,
        pulse: pulse,
      ),
      child: Padding(
        padding: EdgeInsets.only(left: indent),
        child: Material(
          type: MaterialType.transparency,
          child: _withSemantics(
            InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, _rowTopPad, 4, 7),
                child: semanticsLabel == null ? content : ExcludeSemantics(child: content),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Merges the label, the button role and the expanded state with the InkWell's own tap action into one node.
  Widget _withSemantics(Widget inkWell) {
    final label = semanticsLabel;
    if (label == null) return inkWell;
    return MergeSemantics(
      child: Semantics(button: true, expanded: expanded, label: label, child: inkWell),
    );
  }
}

class _TreeLinePainter extends CustomPainter {
  final int depth;
  final bool isLast;
  final bool hasChildren;
  final List<bool> guides;
  final bool running;
  final Color line;
  final Color color;
  final Animation<double> pulse;

  _TreeLinePainter({
    required this.depth,
    required this.isLast,
    required this.hasChildren,
    required this.guides,
    required this.running,
    required this.line,
    required this.color,
    required this.pulse,
  }) : super(repaint: running ? pulse : null);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = line
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < guides.length; i++) {
      if (!guides[i]) continue;
      final x = i * _treeStep + _avatarSize / 2;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), stroke);
    }
    if (hasChildren) {
      final x = depth * _treeStep + _avatarSize / 2;
      canvas.drawLine(Offset(x, _nodeCenterY + _avatarSize / 2), Offset(x, size.height), stroke);
    }
    if (depth == 0) return;
    final x = (depth - 1) * _treeStep + _avatarSize / 2;
    final end = depth * _treeStep;
    const radius = 6.0;
    final elbow = Path()
      ..moveTo(x, 0)
      ..lineTo(x, _nodeCenterY - radius)
      ..quadraticBezierTo(x, _nodeCenterY, x + radius, _nodeCenterY)
      ..lineTo(end, _nodeCenterY);
    canvas.drawPath(elbow, stroke);
    if (!isLast) {
      canvas.drawLine(Offset(x, _nodeCenterY - radius), Offset(x, size.height), stroke);
    }
    if (!running) return;
    canvas.drawPath(
      elbow,
      Paint()
        ..color = color.withValues(alpha: 0.55)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
    // A spark travels down the branch while the agent works.
    final metric = elbow.computeMetrics().first;
    final at = metric.getTangentForOffset(metric.length * pulse.value)?.position;
    if (at == null) return;
    canvas.drawCircle(at, 4, Paint()..color = color.withValues(alpha: 0.25));
    canvas.drawCircle(at, 2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TreeLinePainter old) =>
      old.depth != depth ||
      old.isLast != isLast ||
      old.hasChildren != hasChildren ||
      old.running != running ||
      old.line != line ||
      old.color != color ||
      old.guides.length != guides.length ||
      !Iterable<int>.generate(guides.length).every((i) => old.guides[i] == guides[i]);
}

/// Round agent badge; a running agent gets an orbiting arc.
class _NodeAvatar extends StatelessWidget {
  final IconData icon;
  final Color color;
  final bool running;
  final Animation<double> pulse;
  final String? status;

  const _NodeAvatar({required this.icon, required this.color, required this.running, required this.pulse, this.status});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final (badgeIcon, badgeColor) = switch (status) {
      'error' => (FrameIcons.error.regular, tokens.agentError),
      'stopped' => (FrameIcons.stop.regular, tokens.textMuted),
      'completed' || 'steered' => (FrameIcons.check.regular, tokens.success),
      _ => (null, null),
    };
    return SizedBox(
      width: _avatarSize,
      height: _avatarSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color.alphaBlend(color.withValues(alpha: running ? 0.22 : 0.12), tokens.surface),
                border: Border.all(color: color.withValues(alpha: running ? 0.9 : 0.45), width: 1.2),
              ),
              child: Icon(icon, size: 12, color: running ? color : color.withValues(alpha: 0.8)),
            ),
          ),
          if (running)
            Positioned(
              left: -3,
              top: -3,
              right: -3,
              bottom: -3,
              child: CustomPaint(
                painter: _OrbitPainter(color: color, pulse: pulse),
              ),
            ),
          if (badgeIcon != null)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.surface, width: 1.5),
                ),
                child: Icon(badgeIcon, size: 7, color: tokens.surface),
              ),
            ),
        ],
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  final Color color;
  final Animation<double> pulse;
  _OrbitPainter({required this.color, required this.pulse}) : super(repaint: pulse);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawArc(
      rect.deflate(0.8),
      pulse.value * 2 * 3.14159265,
      1.9,
      false,
      Paint()
        ..color = color
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter old) => old.color != color;
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  final String detail;
  final bool expanded;
  const _StatusChip({required this.label, required this.color, required this.detail, required this.expanded});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: FrameText.of(context).caption.fontSize,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (detail.isNotEmpty)
              Text(
                detail,
                style: TextStyle(
                  color: tokens.textMuted,
                  fontSize: FrameText.of(context).caption.fontSize,
                  fontFamily: tokens.monoFontFamily,
                ),
              ),
          ],
        ),
        Icon(
          expanded ? FrameIcons.chevronUp.regular : FrameIcons.chevronDown.regular,
          size: FrameSize.icon,
          color: tokens.textMuted,
        ),
      ],
    );
  }
}

/// "tool: argument" while the agent works; its last answer line once done.
class _ActivityLine extends StatelessWidget {
  final String text;
  final bool running;
  final Color color;
  const _ActivityLine({required this.text, required this.running, required this.color});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final tool = running ? RegExp(r'^([\w.\-]+):\s+(.*)$').firstMatch(text) : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: running ? color.withValues(alpha: 0.08) : tokens.background.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border(left: BorderSide(color: running ? color : tokens.border, width: 2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              tool != null ? _toolIcon(tool.group(1)!) : (running ? FrameIcons.chat.regular : FrameIcons.notes.regular),
              size: 11,
              color: running ? color : tokens.textMuted,
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  if (tool != null)
                    TextSpan(
                      text: '${tool.group(1)} ',
                      style: TextStyle(color: color, fontWeight: FontWeight.w700),
                    ),
                  TextSpan(text: tool?.group(2) ?? text),
                ],
              ),
              maxLines: running ? 2 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: running ? tokens.textPrimary : tokens.textSecondary,
                fontSize: FrameText.of(context).caption.fontSize,
                height: 1.3,
                fontFamily: tool != null ? tokens.monoFontFamily : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One segment per workflow agent: filled when done, pulsing while it works.
class _ProgressSegments extends StatelessWidget {
  final List<SubagentItem> children;
  const _ProgressSegments({required this.children});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      height: 4,
      child: Row(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(context.tokens.radiusSm),
                  color: switch (children[i].status) {
                    'running' || 'steering' => tokens.agentWorking.withValues(alpha: 0.55),
                    'error' => tokens.agentError,
                    'stopped' => tokens.textMuted.withValues(alpha: 0.5),
                    _ => tokens.success,
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The workflow's declared phases as a connected track.
class _PhaseTrack extends StatelessWidget {
  final List<String> phases;
  final bool settled;
  const _PhaseTrack({required this.phases, required this.settled});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 0,
      runSpacing: 3,
      children: [
        for (var i = 0; i < phases.length; i++) ...[
          if (i > 0) Container(width: 8, height: 1, color: tokens.borderStrong),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(context.tokens.radiusSm),
              border: Border.all(color: settled ? tokens.success.withValues(alpha: 0.6) : tokens.border),
              color: tokens.surfaceElevated,
            ),
            child: Text(
              phases[i],
              style: TextStyle(color: tokens.textSecondary, fontSize: FrameText.of(context).caption.fontSize),
            ),
          ),
        ],
      ],
    );
  }
}

/// Description, final result and, without child sessions, the journal of a
/// workflow run.
class _WorkflowDetails extends ConsumerStatefulWidget {
  final WorkflowItem run;
  final bool hasChildren;
  final AppStrings? strings;
  const _WorkflowDetails({required this.run, required this.hasChildren, this.strings});

  @override
  ConsumerState<_WorkflowDetails> createState() => _WorkflowDetailsState();
}

/// How often the subagent panel re-reads its journal while a run is in progress.
const _journalPollInterval = Duration(seconds: 2);

class _WorkflowDetailsState extends ConsumerState<_WorkflowDetails> {
  List<_JournalEntry> _journal = const [];
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_readJournal());
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _WorkflowDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.run.status != widget.run.status) unawaited(_readJournal());
    _syncTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _syncTimer() {
    if (widget.run.isRunning && !widget.hasChildren && !kIsWeb && !isWidgetTestBinding) {
      _timer ??= Timer.periodic(_journalPollInterval, (_) => _readJournal());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _readJournal() async {
    final path = widget.run.journalPath;
    // The journal lives on the host disk; the browser build only sees the final notification.
    if (kIsWeb || path == null || widget.hasChildren) return;
    try {
      final files = ref.read(fileSystemServiceProvider);
      if (!await files.fileExists(path)) return;
      final contents = await files.readText(path);
      if (!mounted) return;
      final entries = <_JournalEntry>[];
      for (final line in const LineSplitter().convert(contents)) {
        try {
          final raw = jsonDecode(line) as Map<String, dynamic>;
          entries.add((
            index: (raw['index'] as num?)?.toInt() ?? entries.length,
            ok: raw['ok'] == true,
            text: raw['text']?.toString() ?? '',
          ));
        } catch (_) {
          // The run may be mid-append; the next read picks the line up.
        }
      }
      if (mounted && entries.length != _journal.length) {
        setState(() => _journal = entries);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = widget.strings ?? safeTranscriptStrings(context);
    final run = widget.run;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (run.description != null && run.description!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              run.description!,
              style: TextStyle(color: tokens.textSecondary, fontSize: FrameText.of(context).caption.fontSize),
            ),
          ),
        for (final entry in _journal)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  entry.ok ? FrameIcons.success.regular : FrameIcons.error.regular,
                  size: 12,
                  color: entry.ok ? tokens.success : tokens.danger,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    strings.workflowJournalAgent(
                      entry.index,
                      entry.text.isEmpty ? '' : entry.text.trim().split('\n').first,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: tokens.textSecondary, fontSize: FrameText.of(context).caption.fontSize),
                  ),
                ),
              ],
            ),
          ),
        if (run.result.isNotEmpty)
          _OutputBox(text: run.result)
        else if (_journal.isEmpty && !widget.hasChildren)
          Text(
            run.isRunning ? strings.workflowWaitingFirstAgent : strings.workflowNoResultsRecorded,
            style: TextStyle(
              color: tokens.textMuted,
              fontSize: FrameText.of(context).caption.fontSize,
              fontStyle: FontStyle.italic,
            ),
          ),
      ],
    );
  }
}

class _OutputBox extends StatelessWidget {
  final String text;
  const _OutputBox({required this.text});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // Long transcripts only matter at their end; keep layout cheap.
    final shown = text.length > 6000 ? '…${text.substring(text.length - 6000)}' : text;
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.border),
      ),
      child: SingleChildScrollView(
        reverse: true,
        child: SelectableText(
          shown,
          selectionWidthStyle: BoxWidthStyle.tight,
          style: TextStyle(
            color: tokens.textPrimary,
            fontSize: FrameText.of(context).caption.fontSize,
            fontFamily: tokens.monoFontFamily,
            height: 1.4,
          ),
        ),
      ),
    );
  }
}

/// Task, output and controls of one agent in the tree.
class _AgentDetails extends StatefulWidget {
  final String sessionId;
  final SubagentItem agent;
  final ValueChanged<String> onSteer;
  final VoidCallback onStop;
  final VoidCallback onToggleSteeringBox;
  final AppStrings? strings;

  const _AgentDetails({
    required this.sessionId,
    required this.agent,
    required this.onSteer,
    required this.onStop,
    required this.onToggleSteeringBox,
    this.strings,
  });

  @override
  State<_AgentDetails> createState() => _AgentDetailsState();
}

class _AgentDetailsState extends State<_AgentDetails> {
  final TextEditingController _steer = TextEditingController();

  @override
  void dispose() {
    _steer.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _steer.text.trim();
    if (text.isEmpty) return;
    widget.onSteer(text);
    _steer.clear();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = widget.strings ?? safeTranscriptStrings(context);
    final agent = widget.agent;
    final task = agent.isUnlinked ? null : (agent.description ?? agent.prompt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (task != null && task.isNotEmpty && task != agent.name)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              task,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: FrameText.of(context).caption.fontSize,
                height: 1.35,
              ),
            ),
          ),
        // Child sessions run in a worker the daemon cannot steer.
        if (!agent.isUnlinked)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                TextButton.icon(
                  key: ValueKey('subagent-steer-btn-${agent.id}'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: agent.isRunning ? widget.onToggleSteeringBox : null,
                  icon: Icon(FrameIcons.gitBranch.regular, size: 13, color: tokens.syntaxFunction),
                  label: Text(
                    agent.isSteeringOpen ? strings.subagentSteerClose : strings.subagentSteer,
                    style: TextStyle(fontSize: FrameText.of(context).caption.fontSize, color: tokens.textSecondary),
                  ),
                ),
                TextButton.icon(
                  key: ValueKey('subagent-stop-btn-${agent.id}'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: agent.isRunning ? widget.onStop : null,
                  icon: Icon(
                    FrameIcons.stopCircle.regular,
                    size: 13,
                    color: agent.isRunning ? tokens.danger : tokens.textMuted.withValues(alpha: 0.4),
                  ),
                  label: Text(
                    agent.isRunning ? strings.subagentStop : strings.subagentFinished,
                    style: TextStyle(fontSize: FrameText.of(context).caption.fontSize, color: tokens.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        if (agent.isSteeringOpen && agent.isRunning)
          Padding(
            key: ValueKey('subagent-steer-box-${agent.id}'),
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('subagent-steer-input-${agent.id}'),
                    controller: _steer,
                    autofocus: true,
                    onSubmitted: (_) => _submit(),
                    style: TextStyle(color: tokens.textPrimary, fontSize: FrameText.of(context).label.fontSize),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: strings.subagentSteerInputHint,
                      hintStyle: TextStyle(color: tokens.textMuted, fontSize: FrameText.of(context).label.fontSize),
                      filled: true,
                      fillColor: tokens.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        borderSide: BorderSide(color: tokens.border),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('subagent-steer-send-${agent.id}'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(FrameIcons.send.regular, size: FrameSize.icon, color: tokens.syntaxFunction),
                  onPressed: _submit,
                ),
              ],
            ),
          ),
        if (agent.childSessionId case final child?)
          _AgentRunView(
            key: ValueKey('subagent-run-${agent.id}'),
            stepsKey: (sessionId: widget.sessionId, childSessionId: child),
            agent: agent,
            fallback: _outputFallback(context, agent, strings),
          )
        else
          _outputFallback(context, agent, strings),
      ],
    );
  }
}

/// The agent's plain output, for an agent whose child session is unknown.
Widget _outputFallback(BuildContext context, SubagentItem agent, AppStrings strings) {
  if (agent.output.isNotEmpty) return _OutputBox(text: agent.output);
  return Text(
    agent.isRunning ? strings.subagentWorkingOutput : strings.subagentNoOutputRecorded,
    style: TextStyle(
      color: context.tokens.textMuted,
      fontSize: FrameText.of(context).caption.fontSize,
      fontStyle: FontStyle.italic,
    ),
  );
}

/// Type, model and cost on the left; the elapsed time right-aligned under the status.
/// When the line is short of room only the type and model shorten: the cost and
/// the timer always show in full.
class _AgentMetaLine extends StatelessWidget {
  final String meta;
  final String cost;
  final String elapsed;

  const _AgentMetaLine({super.key, required this.meta, required this.cost, required this.elapsed});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final style = TextStyle(
      color: tokens.textMuted,
      fontSize: FrameText.of(context).caption.fontSize,
      fontFamily: tokens.monoFontFamily,
    );
    return Row(
      children: [
        // All free width goes to the type and model; the cost follows them.
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
              ),
              Text(' · $cost', maxLines: 1, style: style),
            ],
          ),
        ),
        if (elapsed.isNotEmpty) ...[
          const SizedBox(width: 8),
          // Line up with the status label, which ends before the chevron.
          Padding(
            padding: const EdgeInsets.only(right: FrameSize.icon),
            child: Text(elapsed, style: style),
          ),
        ],
      ],
    );
  }
}

/// Height an agent's steps may take before they scroll.
const double _agentRunMaxHeight = 320;

/// An agent's run as the chat shows a turn: answers as text, tool calls and
/// thinking in collapsible step groups. Follows the newest step while the
/// view is at the bottom.
class _AgentRunView extends ConsumerStatefulWidget {
  final SubagentStepsKey stepsKey;
  final SubagentItem agent;
  final Widget fallback;

  const _AgentRunView({super.key, required this.stepsKey, required this.agent, required this.fallback});

  @override
  ConsumerState<_AgentRunView> createState() => _AgentRunViewState();
}

class _AgentRunViewState extends ConsumerState<_AgentRunView> {
  final BottomAnchoredScrollController _scroll = BottomAnchoredScrollController();
  bool _startedAtEnd = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jumpToEndOnce() {
    if (_startedAtEnd) return;
    _startedAtEnd = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final entries = ref.watch(subagentStepsFamily(widget.stepsKey));
    if (entries == null) return widget.fallback;
    final grouping = ref.watch(stepGroupingSettingsProvider);
    final blocks = groupTranscript(
      entries: entries,
      // Steps are always compacted here: the pane is too narrow for every call.
      mode: grouping.mode == StepGroupingMode.off ? StepGroupingMode.always : grouping.mode,
      live: TranscriptLiveState(isRunning: widget.agent.isRunning),
    );
    final children = <Widget>[];
    for (final block in blocks) {
      switch (block) {
        case StepsGroupBlock():
          children.add(
            StepsGroup(
              key: ValueKey('subagent-steps-${block.groupId}'),
              block: block,
              // The launching session: its cwd resolves the steps' paths, and
              // no session is opened for the child.
              sessionId: widget.stepsKey.sessionId,
              tokens: tokens,
            ),
          );
        case IntermediateTextBlock(:final entry) || FinalTextBlock(:final entry):
          children.add(_AgentRunText(entry: entry));
        case EntryBlock(:final entry) when entry.role != 'user' && entry.text.trim().isNotEmpty:
          children.add(_AgentRunText(entry: entry));
        case EntryBlock() || LiveTailBlock():
          break;
      }
    }
    if (children.isEmpty) return widget.fallback;
    _jumpToEndOnce();
    return Container(
      constraints: const BoxConstraints(maxHeight: _agentRunMaxHeight),
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.border),
      ),
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

class _AgentRunText extends StatelessWidget {
  final SessionEntry entry;
  const _AgentRunText({required this.entry});

  @override
  Widget build(BuildContext context) => Padding(
    key: ValueKey('subagent-text-${entry.id}'),
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: RichContent(text: entry.text),
  );
}

class SubagentExpandableCard extends StatefulWidget {
  final SubagentItem subagent;
  final bool isExpanded;
  final VoidCallback onToggleExpand;
  final ValueChanged<String> onSteer;
  final VoidCallback onStop;
  final VoidCallback onToggleSteeringBox;
  final AppStrings? strings;

  const SubagentExpandableCard({
    super.key,
    required this.subagent,
    required this.isExpanded,
    required this.onToggleExpand,
    required this.onSteer,
    required this.onStop,
    required this.onToggleSteeringBox,
    this.strings,
  });

  @override
  State<SubagentExpandableCard> createState() => _SubagentExpandableCardState();
}

class _SubagentExpandableCardState extends State<SubagentExpandableCard> {
  final TextEditingController _steerController = TextEditingController();
  final ScrollController _outputScrollController = ScrollController();

  @override
  void dispose() {
    _steerController.dispose();
    _outputScrollController.dispose();
    super.dispose();
  }

  void _submitSteer() {
    final text = _steerController.text.trim();
    if (text.isEmpty) return;
    widget.onSteer(text);
    _steerController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = widget.strings ?? safeTranscriptStrings(context);
    final sub = widget.subagent;

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(
          color: sub.isRunning ? tokens.syntaxKeyword.withValues(alpha: 0.5) : tokens.border,
          width: sub.isRunning ? 1.2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Card Title Bar / Window Header
          InkWell(
            onTap: widget.onToggleExpand,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  _buildStatusIndicator(tokens, sub.status),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sub.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: sub.isCompleted ? tokens.textMuted : tokens.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: FrameText.of(context).label.fontSize,
                            decoration: sub.isCompleted ? TextDecoration.lineThrough : null,
                            decorationColor: tokens.textMuted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            // Always display the model used for each subagent
                            Flexible(
                              child: Text(
                                sub.model != null && sub.model!.isNotEmpty
                                    ? sub.model!
                                    : strings.transcriptNotAvailable,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: FrameText.of(context).caption.fontSize,
                                  fontFamily: tokens.monoFontFamily,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              sub.cost == null ? strings.transcriptNotAvailable : '\$${sub.cost!.toStringAsFixed(4)}',
                              style: TextStyle(
                                color: tokens.syntaxString,
                                fontSize: FrameText.of(context).caption.fontSize,
                                fontWeight: FontWeight.w600,
                                fontFamily: tokens.monoFontFamily,
                              ),
                            ),
                          ],
                        ),
                        if (sub.description != null && sub.description!.isNotEmpty && sub.description != sub.name)
                          Text(
                            sub.description!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: tokens.textMuted, fontSize: FrameText.of(context).caption.fontSize),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    widget.isExpanded ? FrameIcons.chevronUp.regular : FrameIcons.chevronDown.regular,
                    size: FrameSize.icon,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),

          // Card Expanded Body
          if (widget.isExpanded) ...[
            Container(height: 1, color: tokens.border),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      TextButton.icon(
                        key: ValueKey('subagent-steer-btn-${sub.id}'),
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        icon: Icon(
                          sub.isSteeringOpen ? FrameIcons.close.regular : FrameIcons.navigate.regular,
                          size: FrameSize.icon,
                          color: sub.isSteeringOpen ? tokens.textMuted : tokens.syntaxFunction,
                        ),
                        label: Text(
                          sub.isSteeringOpen ? strings.subagentSteerClose : strings.subagentSteer,
                          style: TextStyle(
                            fontSize: FrameText.of(context).caption.fontSize,
                            color: tokens.textSecondary,
                          ),
                        ),
                        onPressed: widget.onToggleSteeringBox,
                      ),
                      const SizedBox(width: 4),
                      TextButton.icon(
                        key: ValueKey('subagent-stop-btn-${sub.id}'),
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        icon: Icon(
                          FrameIcons.stopCircle.regular,
                          size: FrameSize.icon,
                          color: sub.isRunning ? tokens.danger : tokens.textMuted.withValues(alpha: 0.4),
                        ),
                        label: Text(
                          sub.isRunning ? strings.subagentStop : strings.subagentFinished,
                          style: TextStyle(
                            fontSize: FrameText.of(context).caption.fontSize,
                            color: tokens.textSecondary,
                          ),
                        ),
                        onPressed: sub.isRunning ? widget.onStop : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Steering Input Box (when active)
                  if (sub.isSteeringOpen) ...[
                    Container(
                      key: ValueKey('subagent-steer-box-${sub.id}'),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: tokens.surfaceElevated,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.syntaxFunction, width: 1.2),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(FrameIcons.navigate.regular, size: 13, color: tokens.syntaxFunction),
                              const SizedBox(width: 5),
                              Text(
                                strings.subagentManualSteeringTitle,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: FrameText.of(context).caption.fontSize,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: ValueKey('subagent-steer-input-${sub.id}'),
                                  controller: _steerController,
                                  autofocus: true,
                                  style: TextStyle(
                                    color: tokens.textPrimary,
                                    fontSize: FrameText.of(context).label.fontSize,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: strings.subagentManualSteeringHint,
                                    hintStyle: TextStyle(
                                      color: tokens.textMuted,
                                      fontSize: FrameText.of(context).caption.fontSize,
                                    ),
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                    filled: true,
                                    fillColor: tokens.background,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                                      borderSide: BorderSide(color: tokens.border),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                                      borderSide: BorderSide(color: tokens.syntaxFunction, width: 1.2),
                                    ),
                                  ),
                                  onSubmitted: (_) => _submitSteer(),
                                ),
                              ),
                              const SizedBox(width: 6),
                              PressFeedback(
                                enabled: true,
                                child: FilledButton.icon(
                                  key: ValueKey('subagent-steer-send-${sub.id}'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: tokens.syntaxFunction,
                                    foregroundColor: tokens.surface,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: Icon(FrameIcons.send.regular, size: 12),
                                  label: Text(
                                    strings.subagentSendButton,
                                    style: TextStyle(fontSize: FrameText.of(context).caption.fontSize),
                                  ),
                                  onPressed: _submitSteer,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Output Terminal/Console Display
                  Container(
                    constraints: const BoxConstraints(maxHeight: 180),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: tokens.background,
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      border: Border.all(color: tokens.border),
                    ),
                    child: sub.output.isNotEmpty
                        ? Scrollbar(
                            controller: _outputScrollController,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              controller: _outputScrollController,
                              child: SelectableText(
                                sub.output,
                                selectionWidthStyle: BoxWidthStyle.tight,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: FrameText.of(context).caption.fontSize,
                                  fontFamily: tokens.monoFontFamily,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          )
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              child: Text(
                                sub.isRunning
                                    ? (sub.description != null && sub.description!.isNotEmpty
                                          ? strings.subagentWaitingWithTask(sub.description!)
                                          : strings.subagentWaitingOutput)
                                    : (sub.description != null && sub.description!.isNotEmpty
                                          ? strings.subagentCompletedWithTask(sub.description!)
                                          : strings.subagentNoOutputForThis),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: tokens.textMuted,
                                  fontSize: FrameText.of(context).caption.fontSize,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusIndicator(FrameTokens tokens, String status) {
    Color color;
    IconData icon;
    String label;
    final strings = widget.strings ?? safeTranscriptStrings(context);

    switch (status) {
      case 'running':
        color = tokens.syntaxKeyword;
        icon = FrameIcons.refresh.regular;
        label = strings.subagentStatusInProgress;
        break;
      case 'steering':
      case 'steered':
        color = tokens.syntaxFunction;
        icon = FrameIcons.gitBranch.regular;
        label = strings.subagentStatusSteered;
        break;
      case 'stopped':
        color = tokens.textMuted;
        icon = FrameIcons.stopCircle.regular;
        label = strings.subagentStatusStopped;
        break;
      case 'error':
        color = tokens.danger;
        icon = FrameIcons.error.regular;
        label = strings.subagentStatusError;
        break;
      case 'completed':
      default:
        color = tokens.syntaxFunction;
        icon = FrameIcons.success.regular;
        label = strings.subagentStatusCompleted;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: FrameText.of(context).caption.fontSize,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
