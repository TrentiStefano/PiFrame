import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// A form field box at the form row height (`FrameSize.rowForm`), with the
/// input outline. Dropdowns and text fields in settings sit inside one.
Widget buildSettingsFieldBox(FrameTokens tokens, Widget child) {
  return Container(
    height: FrameSize.rowForm,
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x3),
    decoration: BoxDecoration(
      color: tokens.surfaceElevated,
      borderRadius: BorderRadius.circular(tokens.radiusMd),
      border: Border.all(color: tokens.inputBorder),
    ),
    child: child,
  );
}

Widget buildSettingsInfoRow(FrameTokens tokens, String label, String value) {
  final text = FrameText.fromTokens(tokens);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: FrameSpace.x2),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final labelWidget = Text(label, style: text.body.copyWith(color: tokens.textSecondary));
        final valueWidget = Text(
          value,
          style: text.body.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w600),
        );
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              labelWidget,
              const SizedBox(height: FrameSpace.x1),
              valueWidget,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: labelWidget),
            const SizedBox(width: FrameSpace.x6),
            Expanded(flex: 2, child: valueWidget),
          ],
        );
      },
    ),
  );
}
