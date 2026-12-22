import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/transcript_grouping.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_pane_header.dart';
import 'expanded_surface.dart';
import 'native_surface.dart';
import 'native_surface_view_state.dart';

/// The expanded view of a surface: its latest revision under a pane header. The shell places it beside the chat or
/// over everything.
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
    if (before.sessionId == now.sessionId && before.opened.identity == now.opened.identity) return;
    // Another surface was expanded in place.
    _scroll?.dispose();
    _scroll = null;
    _view = null;
    _latest = null;
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final ExpandedSurface(:sessionId, :opened, :fullscreen) = widget.expanded;
    // Only what can publish a revision: a streamed reply does not rebuild this view.
    final provider = sessionStateFamily(sessionId);
    ref.watch(provider.select((state) => (state.entries, state.activeToolCalls, state.isStreaming)));
    final state = ref.read(provider);
    final live = TranscriptLiveState.fromSession(state);
    final found = latestSurfaceRevision(
      placeSurfaceAnswers(
        TranscriptGrouper().group(entries: state.entries, mode: StepGroupingMode.full, live: live),
        live,
      ),
      opened.identity!,
    );
    // A reload can drop the page that held it: keep the newest one seen.
    var surface = _latest ?? opened;
    if (found != null && found.revision! >= surface.revision!) surface = found;
    _latest = surface;
    final view = _view = surfaceViewState(ref, sessionId, surface, inPlace: _view);
    final scroll = _scroll ??= ScrollController(initialScrollOffset: view.scrollOffset)
      ..addListener(() => _view?.scrollOffset = _scroll!.offset);
    final toggle = widget.onToggleFullscreen;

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
                titleWidget: Text(
                  surface.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.title.copyWith(color: tokens.textPrimary),
                ),
                actions: [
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
              Expanded(
                child: SingleChildScrollView(
                  key: const ValueKey('expanded-surface-scroll'),
                  controller: scroll,
                  padding: const EdgeInsets.all(FrameSpace.x4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(surface.alternative, style: text.bodyLarge.copyWith(color: tokens.textSecondary)),
                      const SizedBox(height: FrameSpace.x2),
                      NativeSurfaceBody(
                        key: ValueKey((surface.toolCallId, surface.revision)),
                        sessionId: sessionId,
                        surface: surface,
                        view: view,
                        expanded: true,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
