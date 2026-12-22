import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/session_state.dart';
import '../../ui/text_highlights.dart';
import 'chat_search_highlights.dart';
import 'chat_search_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import 'native_surface_content.dart';
import 'native_surface_drafts.dart';
import 'native_surface_height.dart';
import 'native_surface_submit.dart';

class NativeSurface extends ConsumerStatefulWidget {
  final GeneratedSurface surface;
  final ChatSearchScope scope;
  final bool superseded;
  const NativeSurface({required super.key, required this.surface, required this.scope, this.superseded = false});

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
  NativeSurfaceDraft? _draft;
  var _submitting = false;

  Future<void> _submit(NativeSurfaceDraft draft, String intent) async {
    if (_submitting) return;
    final fields = widget.surface.components.values.whereType<SurfaceTextField>();
    if (fields.any(draft.isInvalid)) {
      setState(() => draft.showValidation = true);
      return;
    }
    _submitting = true;
    try {
      await submitNativeSurface(
        context,
        ref,
        sessionId: widget.scope.sessionId,
        surface: widget.surface,
        draft: draft,
        intent: intent,
      );
    } finally {
      _submitting = false;
    }
  }

  NativeSurfaceDraft _draftFor(GeneratedSurface surface) {
    final GeneratedSurface(:surfaceId, :revision, :toolCallId, :components) = surface;
    // A preview, or a prototype without an identity, keeps its edits to this view.
    if (surfaceId == null || revision == null || toolCallId == null) return _draft ??= NativeSurfaceDraft();
    return _draft = ref
        .read(nativeSurfaceDraftsProvider)
        .of(
          (widget.scope.sessionId, surfaceId),
          (revision, toolCallId),
          components,
          inPlace: _draft?.isEmpty == false ? _draft : null,
        );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrameTokens>() ?? FrameTokens.dark;
    final text = FrameText.of(context);
    final surface = widget.surface;
    final marks = ref.watch(chatSearchProvider.select((state) => chatSearchHighlightsFor(state, widget.scope)));
    Widget highlighted(String value, int offset, TextStyle style) {
      final highlights = marks.slice(offset, value.length);
      return highlights.isEmpty
          ? Text(value, style: style)
          : Text.rich(markTextSpan(TextSpan(text: value, style: style), highlights, tokens));
    }

    final draft = _draftFor(surface);
    // A surface still being written has no revision to name, so it cannot submit.
    final submits = surface.revision != null && surface.components.values.any((c) => submitIntent(c) != null);
    final readOnly = submits && ref.watch(sessionStateFamily(widget.scope.sessionId).select((state) => state.readOnly));

    return Container(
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
          highlighted(surface.title, 0, text.title.copyWith(color: tokens.textPrimary)),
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
                  ref.watch(appStringsProvider).transcriptSurfaceSuperseded,
                  style: text.label.copyWith(color: tokens.textMuted),
                ),
              ),
            ),
          const SizedBox(height: FrameSpace.x2),
          SurfaceHeightLimit(
            child: NativeSurfaceContent(
              components: surface.components,
              draft: draft,
              onSubmit: submits && !readOnly ? (intent) => _submit(draft, intent) : null,
            ),
          ),
          if (readOnly)
            Padding(
              padding: const EdgeInsets.only(top: FrameSpace.x2),
              child: Text(
                ref.watch(appStringsProvider).surfaceSubmissionReadOnly,
                style: text.label.copyWith(color: tokens.textMuted),
              ),
            ),
        ],
      ),
    );
  }
}
