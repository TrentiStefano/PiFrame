import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../ui/frame_linear_progress.dart';

class NativeSurfaceMetric extends StatelessWidget {
  const NativeSurfaceMetric({super.key, required this.label, required this.value, this.progress});

  final String label;
  final String value;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    return Semantics(
      container: true,
      label: label,
      value: value,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(FrameSpace.x3),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(color: tokens.border),
        ),
        child: Column(
          spacing: FrameSpace.x1,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: text.label.copyWith(color: tokens.textSecondary)),
            Text(value, style: text.title.copyWith(color: tokens.textPrimary)),
            SizedBox(
              height: FrameSpace.x1,
              child: progress == null
                  ? null
                  : FrameLinearProgress(
                      value: progress,
                      minHeight: FrameSpace.x1,
                      backgroundColor: tokens.border,
                      color: tokens.accent,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
