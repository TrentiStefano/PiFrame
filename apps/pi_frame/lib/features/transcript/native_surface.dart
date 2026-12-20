import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../domain/session/session_state.dart';

/// The prototype accepts plain text only. Both live PCP events and Pi history
/// carry the definition in the call arguments, with success in the result.
class NativeSurface extends StatefulWidget {
  final String title;
  final String summary;
  final String label;
  final String detail;

  const NativeSurface._({
    required super.key,
    required this.title,
    required this.summary,
    required this.label,
    required this.detail,
  });

  static NativeSurface? fromTool(ToolExecutionState tool) {
    if (tool.toolName != 'ui_render' || tool.isRunning || tool.isError || tool.output.isEmpty) return null;
    final args = tool.args;
    if (args case {'title': String title, 'summary': String summary, 'label': String label, 'detail': String detail}) {
      if (args.length != 4 ||
          title.length > 120 ||
          label.length > 120 ||
          summary.length > 1000 ||
          detail.length > 1000 ||
          [title, summary, label, detail].any((s) => s.trim().isEmpty)) {
        return null;
      }
      return NativeSurface._(
        key: ValueKey('surface_${tool.toolCallId}'),
        title: title,
        summary: summary,
        label: label,
        detail: detail,
      );
    }
    return null;
  }

  @override
  State<NativeSurface> createState() => _NativeSurfaceState();
}

class _NativeSurfaceState extends State<NativeSurface> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrameTokens>() ?? FrameTokens.dark;
    final text = FrameText.of(context);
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
          Text(widget.title, style: text.title.copyWith(color: tokens.textPrimary)),
          const SizedBox(height: FrameSpace.x1),
          Text(widget.summary, style: text.bodyLarge.copyWith(color: tokens.textSecondary)),
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              key: const ValueKey('surface-toggle'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(widget.label, style: text.bodyLarge.copyWith(color: tokens.textPrimary)),
              value: _shown,
              onChanged: (value) => setState(() => _shown = value ?? false),
            ),
          ),
          if (_shown) Text(widget.detail, style: text.bodyLarge.copyWith(color: tokens.textPrimary)),
        ],
      ),
    );
  }
}
