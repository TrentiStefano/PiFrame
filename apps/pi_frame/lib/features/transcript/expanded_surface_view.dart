import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/surface_index_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_source_drafts.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_edit.dart';
import '../../domain/session/surface_index.dart';
import '../../domain/session/surface_placement.dart';
import '../../ui/escape_layers.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_pane_header.dart';
import '../../ui/frame_snack_bar.dart';
import 'expanded_surface.dart';
import 'native_surface.dart';
import 'native_surface_view_state.dart';
import 'surface_actions.dart';
import 'surface_navigator.dart';
import 'surface_revision_bar.dart';
import 'surface_revisions.dart';
import 'surface_source_view.dart';

/// The expanded view of a surface under a pane header whose title lists the session's surfaces. It shows the latest
/// revision unless the reader chose an older one. The shell places it beside the chat or over everything.
class ExpandedSurfaceView extends ConsumerStatefulWidget {
  const ExpandedSurfaceView({super.key, required this.expanded, this.onToggleFullscreen});

  final ExpandedSurface expanded;

  /// Null where the view is always fullscreen.
  final VoidCallback? onToggleFullscreen;

  @override
  ConsumerState<ExpandedSurfaceView> createState() => _ExpandedSurfaceViewState();
}

class _ExpandedSurfaceViewState extends ConsumerState<ExpandedSurfaceView> {
  final _focus = FocusNode(debugLabel: 'expanded-surface');
  ScrollController? _scroll;
  NativeSurfaceViewState? _view;
  GeneratedSurface? _latest;

  /// Removes the Escape layer of the open list; null while the list is closed.
  VoidCallback? _closeList;

  /// The publication the list was last read again for.
  (String, int)? _refreshedFor;

  /// Counts the reader's choices, so that a definition that arrives after a later one is dropped.
  var _choice = 0;

  @override
  void initState() {
    super.initState();
    // Keyboard focus moves into the view, so Tab reaches its controls and Escape closes it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(ExpandedSurfaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.expanded;
    final now = widget.expanded;
    if (before.sessionId == now.sessionId && before.opened.identity == now.opened.identity) {
      // Another revision has a state of its own: nothing of this one is carried into it.
      if (before.older?.toolCallId != now.older?.toolCallId) _view = null;
      return;
    }
    // Another surface was expanded in place.
    _scroll?.dispose();
    _scroll = null;
    _view = null;
    _latest = null;
  }

  @override
  void dispose() {
    _closeList?.call();
    _focus.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  void _browse() {
    if (_closeList != null) return _dismissList();
    ref.invalidate(surfaceIndexProvider(widget.expanded.sessionId));
    setState(() {
      _closeList = ref.read(escapeLayersProvider).register(EscapeLayer.menu, () {
        _dismissList();
        return true;
      });
    });
  }

  void _dismissList() {
    if (_closeList == null) return;
    setState(() {
      _closeList!();
      _closeList = null;
    });
    _focus.requestFocus();
  }

  /// Shows [surface], with [older] pinned over it, unless another session's view took its place.
  void _show(ExpandedSurface from, GeneratedSurface surface, {GeneratedSurface? older}) {
    _choice++;
    final expanded = ref.read(expandedSurfaceProvider);
    if (expanded == null || expanded.sessionId != from.sessionId) return;
    ref.read(expandedSurfaceProvider.notifier).state = expanded.showing(surface, older: older);
  }

  /// Drops an older revision the reader was inspecting, after their edit became the latest.
  void _followLatest(String sessionId) {
    if (!mounted) return;
    final expanded = ref.read(expandedSurfaceProvider);
    if (expanded?.sessionId != sessionId || expanded?.older == null) return;
    _show(expanded!, expanded.opened);
  }

  void _openFailed() => FrameSnackBar.show(context, message: ref.read(appStringsProvider).surfaceOpenFailed);

  Future<void> _choose(ListedSurface listed) async {
    final from = widget.expanded;
    final choice = ++_choice;
    _dismissList();
    final loaded = latestPublishedSurface(ref.read(sessionStateFamily(from.sessionId)), listed.identity);
    final (:revision, :toolCallId, entryId: _) = listed.latest;
    final surface = loaded != null && loaded.revision! >= revision
        ? loaded
        : await loadSurfaceRevision(
            ref.read(pcpClientProvider),
            from.sessionId,
            toolCallId: toolCallId,
            revision: revision,
          );
    if (!mounted || choice != _choice) return;
    if (surface == null) return _openFailed();
    _show(from, surface);
  }

  Future<void> _inspect(GeneratedSurface latest, ListedRevision older) async {
    final from = widget.expanded;
    final choice = ++_choice;
    final surface = await loadSurfaceRevision(
      ref.read(pcpClientProvider),
      from.sessionId,
      toolCallId: older.toolCallId,
      revision: older.revision,
    );
    if (!mounted || choice != _choice) return;
    if (surface == null) return _openFailed();
    _show(from, latest, older: surface);
  }

  void _goToAnswer(GeneratedSurface surface, ListedSurface? listed) {
    final ExpandedSurface(:sessionId, :fullscreen) = widget.expanded;
    // A saved edit belongs to no answer: the last one before it made what it was edited from.
    final call = !isSavedSurfaceEdit(surface.toolCallId)
        ? surface.toolCallId!
        : listed?.revisions
                  .where((r) => !isSavedSurfaceEdit(r.toolCallId) && r.revision < surface.revision!)
                  .lastOrNull
                  ?.toolCallId ??
              surface.toolCallId!;
    final entryId = listed?.revisions.where((r) => r.toolCallId == call).firstOrNull?.entryId;
    final jump = ref.read(surfaceAnswerProvider.notifier);
    // Over the whole window it would hide the answer.
    if (widget.onToggleFullscreen == null || fullscreen) closeExpandedSurface(ref, restoreFocus: false);
    jump.state = (sessionId: sessionId, toolCallId: call, entryId: entryId);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final ExpandedSurface(:sessionId, :opened, :older, :fullscreen) = widget.expanded;
    final identity = opened.identity!;
    // Only what can publish a revision: a streamed reply does not rebuild this view.
    final provider = sessionStateFamily(sessionId);
    ref.watch(
      provider.select((state) => (state.entries, state.activeToolCalls, state.isStreaming, state.surfaceEdits)),
    );
    final draft = ref.watch(surfaceSourceDraftsProvider.select((drafts) => drafts.of(sessionId, identity)));
    // The store changes one draft in place, so what the view needs of it is watched too.
    final editing = ref.watch(
      surfaceSourceDraftsProvider.select((drafts) => drafts.of(sessionId, identity)?.open ?? false),
    );
    final state = ref.read(provider);
    final found = latestPublishedSurface(state, identity);
    final index = ref.watch(surfaceIndexProvider(sessionId));
    // What the daemon last said, unless it is being asked again.
    final listing = index.isLoading || index.hasError ? null : index.valueOrNull;
    final listed = index.valueOrNull?.find(identity);
    bool lists(GeneratedSurface surface) =>
        listing?.find(identity)?.revisions.any((r) => r.toolCallId == surface.toolCallId) ?? false;

    // A reload can drop the page that held it: keep the newest one seen, while the session still holds it.
    var latest = _latest ?? opened;
    if (found != null && (found.revision! >= latest.revision! || (listing != null && !lists(latest)))) {
      latest = found;
    }
    _latest = latest;

    if (listing != null) {
      if (found == null && !lists(latest) && (!listing.truncated || listing.find(identity) != null)) {
        // Another branch is active: what it does not hold is not shown.
        _after(() => closeExpandedSurface(ref, restoreFocus: false));
      } else if (older != null && listing.find(identity) != null && !lists(older)) {
        _after(() => _show(widget.expanded, latest));
      } else if (found != null && !lists(found) && _refreshedFor != (found.toolCallId!, state.entries.length)) {
        // A revision published since the list was read.
        _refreshedFor = (found.toolCallId!, state.entries.length);
        _after(() => ref.invalidate(surfaceIndexProvider(sessionId)));
      }
    }

    final surface = older ?? latest;
    final view = _view = surfaceViewState(ref, sessionId, surface, inPlace: _view);
    final scroll = _scroll ??= ScrollController(initialScrollOffset: view.scrollOffset)
      ..addListener(() => _view?.scrollOffset = _scroll!.offset);
    final toggle = widget.onToggleFullscreen;
    final browsing = _closeList != null;

    final revisions = listed?.revisions ?? const <ListedRevision>[];
    final newest = listed == null || listed.latest.revision < latest.revision!
        ? latest.revision!
        : listed.latest.revision;
    final previous = revisions.where((r) => r.revision < surface.revision!).lastOrNull;
    final next = revisions.where((r) => r.revision > surface.revision!).firstOrNull;
    void showLatest() => _show(widget.expanded, latest);

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: strings.surfaceViewerName,
      child: Focus(
        focusNode: _focus,
        skipTraversal: true,
        child: Material(
          key: const ValueKey('expanded-surface'),
          color: tokens.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FramePaneHeader(
                title: surface.title,
                titleWidget: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Tooltip(
                    message: strings.surfaceBrowse(surface.title),
                    excludeFromSemantics: true,
                    child: Semantics(
                      button: true,
                      expanded: browsing,
                      label: strings.surfaceBrowse(surface.title),
                      excludeSemantics: true,
                      onTap: _browse,
                      child: InkWell(
                        key: const ValueKey('expanded-surface-title'),
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        onTap: _browse,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: FrameSize.hitMin),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  surface.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.title.copyWith(color: tokens.textPrimary),
                                ),
                              ),
                              const SizedBox(width: FrameSpace.x1),
                              Icon(
                                browsing ? FrameIcons.chevronUp.regular : FrameIcons.chevronDown.regular,
                                size: FrameSize.iconSm,
                                color: tokens.textMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                actions: [
                  if (!browsing)
                    SurfaceActionsMenu(target: (sessionId: sessionId, surface: surface, view: view, expanded: true)),
                  FrameIconAction(
                    key: const ValueKey('expanded-surface-answer'),
                    icon: FrameIcons.chat,
                    tooltip: strings.surfaceGoToAnswer,
                    onPressed: () => _goToAnswer(surface, listed),
                  ),
                  if (toggle != null)
                    FrameIconAction(
                      key: const ValueKey('expanded-surface-fullscreen'),
                      icon: FrameIcons.fullscreen,
                      selected: fullscreen,
                      tooltip: fullscreen ? strings.surfaceViewerExitFullscreen : strings.surfaceViewerFullscreen,
                      onPressed: toggle,
                    ),
                  FrameIconAction(
                    key: const ValueKey('expanded-surface-close'),
                    icon: FrameIcons.close,
                    tooltip: strings.surfaceViewerClose,
                    onPressed: () => closeExpandedSurface(ref),
                  ),
                ],
              ),
              Divider(height: 1, color: tokens.border),
              if (!browsing && !editing && (newest > 1 && (revisions.length > 1 || older != null))) ...[
                SurfaceRevisionBar(
                  strings: strings,
                  revision: surface.revision!,
                  latest: newest,
                  edited: isSavedSurfaceEdit(surface.toolCallId),
                  onPrevious: previous == null ? null : () => unawaited(_inspect(latest, previous)),
                  onNext: next == null
                      ? null
                      : next.revision >= latest.revision!
                      ? showLatest
                      : () => unawaited(_inspect(latest, next)),
                  onLatest: showLatest,
                ),
                Divider(height: 1, color: tokens.border),
              ],
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Kept while the list covers it; its ticker tells a running visual that it is out of sight.
                    Offstage(
                      offstage: browsing,
                      child: TickerMode(
                        enabled: !browsing,
                        child: SingleChildScrollView(
                          key: const ValueKey('expanded-surface-scroll'),
                          controller: scroll,
                          padding: const EdgeInsets.all(FrameSpace.x4),
                          child: editing && draft != null
                              ? SurfaceSourceView(
                                  key: ValueKey((sessionId, draft)),
                                  sessionId: sessionId,
                                  draft: draft,
                                  latest: latest,
                                  onSaved: () => _followLatest(sessionId),
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      surface.alternative,
                                      style: text.bodyLarge.copyWith(color: tokens.textSecondary),
                                    ),
                                    const SizedBox(height: FrameSpace.x2),
                                    NativeSurfaceBody(
                                      key: ValueKey((surface.toolCallId, surface.revision)),
                                      sessionId: sessionId,
                                      surface: surface,
                                      view: view,
                                      expanded: true,
                                      newest: latest,
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    if (browsing)
                      SurfaceNavigator(
                        index: index,
                        current: identity,
                        onChosen: (listed) => unawaited(_choose(listed)),
                        onRetry: () => ref.invalidate(surfaceIndexProvider(sessionId)),
                        onDismiss: _dismissList,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Runs [action] once this build is drawn: a build changes no provider.
  void _after(VoidCallback action) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) action();
  });
}
