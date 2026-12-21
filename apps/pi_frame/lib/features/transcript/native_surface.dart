import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../domain/session/generated_surface.dart';
import '../../domain/session/session_state.dart';
import '../../ui/text_highlights.dart';
import 'chat_search_highlights.dart';
import 'chat_search_provider.dart';

class NativeSurface extends ConsumerStatefulWidget {
  final GeneratedSurface surface;
  final ChatSearchScope scope;
  const NativeSurface._({required super.key, required this.surface, required this.scope});

  static NativeSurface? fromTool(ToolExecutionState tool, String sessionId) {
    final surface = GeneratedSurface.fromTool(tool);
    if (surface == null) return null;
    return NativeSurface._(
      key: ValueKey('surface_${tool.toolCallId}'),
      surface: surface,
      scope: ChatSearchScope(sessionId: sessionId, entryId: tool.toolCallId),
    );
  }

  @override
  ConsumerState<NativeSurface> createState() => _NativeSurfaceState();
}

class _NativeSurfaceState extends ConsumerState<NativeSurface> {
  final _shown = <String>{};

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrameTokens>() ?? FrameTokens.dark;
    final text = FrameText.of(context);
    final surface = widget.surface;
    final marks = ref.watch(chatSearchProvider.select((state) => chatSearchHighlightsFor(state, widget.scope)));
    Widget render(String id) => switch (surface.components[id]!) {
      SurfaceText(:final text) => Text(
        text,
        style: FrameText.of(context).bodyLarge.copyWith(color: tokens.textPrimary),
      ),
      SurfaceColumn(:final children) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final child in children)
            Padding(
              padding: const EdgeInsets.only(top: FrameSpace.x1),
              child: render(child),
            ),
        ],
      ),
      SurfaceDisclosure(:final label, :final child) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              key: ValueKey('surface-toggle-$id'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(label, style: text.bodyLarge.copyWith(color: tokens.textPrimary)),
              value: _shown.contains(id),
              onChanged: (value) => setState(() {
                if (value == true) {
                  _shown.add(id);
                } else {
                  _shown.remove(id);
                }
              }),
            ),
          ),
          if (_shown.contains(id)) render(child),
        ],
      ),
    };
    Widget highlighted(String value, int offset, TextStyle style) {
      final highlights = marks.slice(offset, value.length);
      return highlights.isEmpty
          ? Text(value, style: style)
          : Text.rich(markTextSpan(TextSpan(text: value, style: style), highlights, tokens));
    }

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
          render('root'),
        ],
      ),
    );
  }
}
