import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/surfaces/surface_source_drafts.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/session_state.dart';
import '../../domain/session/side_session.dart';
import '../../domain/session/surface_submission.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/text_highlights.dart';
import 'chat_search_highlights.dart';
import 'chat_search_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import 'native_surface_content.dart';
import 'native_surface_deferred.dart';
import 'native_surface_source.dart';
import 'native_surface_height.dart';
import 'native_surface_review.dart';
import 'expanded_surface.dart';
import 'native_surface_view_state.dart';
import 'native_surface_visual.dart';
import 'native_surface_submit.dart';
import 'surface_actions.dart';
import 'surface_source_actions.dart';

class NativeSurface extends ConsumerStatefulWidget {
  final GeneratedSurface surface;
  final ChatSearchScope scope;
  final bool superseded;

  /// The newer revision is one a reader saved, which no part of the chat shows.
  final bool edited;

  /// The session whose folder the view's file references name, where that is not the session that drew it.
  final String? workspaceSessionId;
  const NativeSurface({
    required super.key,
    required this.surface,
    required this.scope,
    this.superseded = false,
    this.edited = false,
    this.workspaceSessionId,
  });

  static NativeSurface? fromTool(ToolExecutionState tool, String sessionId) {
    final surface = GeneratedSurface.fromTool(tool);
    if (surface == null) return null;
    return NativeSurface(
      key: ValueKey('surface_${tool.toolCallId}'),
      surface: surface,
      scope: ChatSearchScope(sessionId: sessionId, entryId: tool.toolCallId),
    );
  }

  @override
  ConsumerState<NativeSurface> createState() => _NativeSurfaceState();
}

class _NativeSurfaceState extends ConsumerState<NativeSurface> {
  NativeSurfaceViewState? _view;
  var _hovered = false;
  var _focused = false;
  var _touched = false;
  var _menuOpen = false;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrameTokens>() ?? FrameTokens.dark;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final surface = widget.surface;
    final marks = ref.watch(chatSearchProvider.select((state) => chatSearchHighlightsFor(state, widget.scope)));
    Widget highlighted(String value, int offset, TextStyle style) {
      final highlights = marks.slice(offset, value.length);
      return highlights.isEmpty
          ? Text(value, style: style)
          : Text.rich(markTextSpan(TextSpan(text: value, style: style), highlights, tokens));
    }

    final view = _view = surfaceViewState(ref, widget.scope.sessionId, surface, inPlace: _view);
    // Touch screens have no hover, so the control stays visible there. An open menu takes the hover and the focus, and
    // closes when its button is no longer painted.
    final revealed =
        _menuOpen ||
        _hovered ||
        _focused ||
        _touched ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    // An edit of this revision that is only in this client is never out of sight.
    final edited = ref.watch(
      surfaceSourceDraftsProvider.select((drafts) {
        final draft = drafts.of(widget.scope.sessionId, surface.identity ?? '');
        return draft != null && draft.dirty && draft.base.toolCallId == surface.toolCallId;
      }),
    );
    // A surface still being written has no revision to expand.
    final published = surface.revision != null && surface.identity != null;
    // A side conversation's view stays in its panel: the expanded view is the main session's.
    final expandable = published && !isSideSession(widget.scope.sessionId);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: (event) {
          if (event.kind == PointerDeviceKind.touch && !_touched) setState(() => _touched = true);
        },
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: Container(
            margin: const EdgeInsets.only(bottom: FrameSpace.x3),
            padding: const EdgeInsets.all(FrameSpace.x4),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: highlighted(surface.title, 0, text.title.copyWith(color: tokens.textPrimary))),
                    if (published)
                      Opacity(
                        key: const ValueKey('surface-controls'),
                        opacity: revealed ? 1 : 0,
                        alwaysIncludeSemantics: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            NotificationListener<FrameMenuVisibility>(
                              onNotification: (menu) {
                                setState(() => _menuOpen = menu.open);
                                return true;
                              },
                              child: SurfaceActionsMenu(
                                target: (
                                  sessionId: widget.scope.sessionId,
                                  surface: surface,
                                  view: view,
                                  expanded: false,
                                ),
                              ),
                            ),
                            if (expandable)
                              FrameIconAction(
                                key: ValueKey('surface-expand-${surface.identity}'),
                                icon: FrameIcons.fullscreen,
                                tooltip: strings.surfaceExpand(surface.title),
                                onPressed: () => openExpandedSurface(ref, widget.scope.sessionId, surface),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: FrameSpace.x1),
                  child: highlighted(
                    surface.alternative,
                    surface.title.length + 1,
                    text.bodyLarge.copyWith(color: tokens.textSecondary),
                  ),
                ),
                if (widget.superseded)
                  Padding(
                    padding: const EdgeInsets.only(top: FrameSpace.x1),
                    child: Semantics(
                      container: true,
                      child: Text(
                        widget.edited ? strings.surfaceSupersededByEdit : strings.transcriptSurfaceSuperseded,
                        style: text.label.copyWith(color: tokens.textMuted),
                      ),
                    ),
                  ),
                if (edited)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: ValueKey('surface-unsaved-${surface.identity}'),
                      onPressed: () => unawaited(openSurfaceSource(context, ref, widget.scope.sessionId, surface)),
                      child: Text(strings.surfaceSourceUnsaved),
                    ),
                  ),
                const SizedBox(height: FrameSpace.x2),
                SurfaceHeightLimit(
                  child: NativeSurfaceBody(
                    sessionId: widget.scope.sessionId,
                    surface: surface,
                    view: view,
                    workspaceSessionId: widget.workspaceSessionId,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The view state of this revision of [surface]. A preview, which has no revision yet, keeps its edits in [inPlace].
NativeSurfaceViewState surfaceViewState(
  WidgetRef ref,
  String sessionId,
  GeneratedSurface surface, {
  NativeSurfaceViewState? inPlace,
}) {
  final GeneratedSurface(:identity, :revision, :toolCallId, :components) = surface;
  if (identity == null || revision == null || toolCallId == null) return inPlace ?? NativeSurfaceViewState();
  return ref
      .read(nativeSurfaceViewStatesProvider)
      .of(
        (sessionId, identity),
        (revision, toolCallId),
        components,
        inPlace: inPlace?.isPristine == false ? inPlace : null,
      );
}

/// The components of a surface with their submission rules, the same inline and expanded.
class NativeSurfaceBody extends ConsumerWidget {
  const NativeSurfaceBody({
    super.key,
    required this.sessionId,
    required this.surface,
    required this.view,
    this.expanded = false,
    this.newest,
    this.workspaceSessionId,
  });

  final bool expanded;

  /// The session whose folder file references name; [sessionId] when null.
  final String? workspaceSessionId;

  /// The newest revision, where the loaded chat may not hold it.
  final GeneratedSurface? newest;

  final String sessionId;
  final GeneratedSurface surface;
  final NativeSurfaceViewState view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (surface.deferred) {
      return DeferredSurface(
        sessionId: sessionId,
        surface: surface,
        placeholderHeight: customVisualHeight,
        builder: (loaded) =>
            NativeSurfaceBody(sessionId: sessionId, surface: loaded, view: view, expanded: expanded, newest: newest),
      );
    }
    if (surface.visual case final visual?) {
      return CustomVisual(sessionId: sessionId, surface: surface, visual: visual, view: view, newest: newest);
    }
    if (surface.components.isEmpty) {
      final notice = Text(
        ref.watch(appStringsProvider).transcriptSurfaceUnsupported,
        style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
      );
      final source = surface.unsupportedSource;
      if (source == null) return notice;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          notice,
          VisualSource(source: source, view: view),
        ],
      );
    }
    // A surface still being written has no revision to name, so it cannot submit.
    // Nothing is sent from a side conversation, so its views offer no submission at all.
    final side = isSideSession(sessionId);
    final submits = !side && surface.revision != null && surface.components.values.any((c) => submitIntent(c) != null);
    final readOnly = submits && ref.watch(sessionStateFamily(sessionId).select((state) => state.readOnly));
    final sent = submits
        ? ref.watch(
            sessionStateFamily(sessionId).select(
              (state) => surfaceSubmissionCount(state, surfaceId: surface.surfaceId, toolCallId: surface.toolCallId),
            ),
          )
        : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NativeSurfaceContent(
          components: surface.components,
          view: view,
          expanded: expanded,
          offersSubmit: !side,
          onOpenFile: (path) => openSurfaceFile(context, ref, workspaceSessionId ?? sessionId, path),
          onSubmit: submits && !readOnly
              ? (intent) => submitSurfaceForm(
                  context,
                  ref,
                  sessionId: sessionId,
                  surface: surface,
                  view: view,
                  intent: intent,
                  newest: newest,
                )
              : null,
        ),
        if (sent > 0)
          Padding(
            padding: const EdgeInsets.only(top: FrameSpace.x2),
            child: Semantics(
              container: true,
              child: Text(
                ref.watch(appStringsProvider).surfaceSubmitted(sent),
                style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
              ),
            ),
          ),
        if (readOnly)
          Padding(
            padding: const EdgeInsets.only(top: FrameSpace.x2),
            child: Text(
              ref.watch(appStringsProvider).surfaceSubmissionReadOnly,
              style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
            ),
          ),
      ],
    );
  }
}
