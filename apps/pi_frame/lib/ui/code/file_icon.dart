import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// Renders a file/folder icon based on file type, using the active theme's
/// semantic palette colors. Phosphor Light glyphs from [FrameIcons] at [FrameSize.icon].
class FileIcon extends StatelessWidget {
  final String path;
  final double size;
  final bool isDirectory;
  final bool isExpanded;

  const FileIcon({
    super.key,
    required this.path,
    this.size = FrameSize.icon,
    this.isDirectory = false,
    this.isExpanded = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    if (isDirectory) {
      return Icon(
        isExpanded ? FrameIcons.folderOpen.light : FrameIcons.folder.light,
        size: size,
        color: tokens.textSecondary,
      );
    }

    final lower = path.toLowerCase();
    IconData icon = FrameIcons.file.light;
    Color color = tokens.textMuted;

    if (lower.endsWith('.dart')) {
      icon = FrameIcons.fileCode.light;
      color = tokens.info;
    } else if (lower.endsWith('.json')) {
      icon = FrameIcons.json.light;
      color = tokens.syntaxType;
    } else if (lower.endsWith('.yaml') || lower.endsWith('.yml')) {
      icon = FrameIcons.settings.light;
      color = tokens.syntaxKeyword;
    } else if (lower.endsWith('.ts') || lower.endsWith('.tsx')) {
      icon = FrameIcons.fileTs.light;
      color = tokens.info;
    } else if (lower.endsWith('.py')) {
      icon = FrameIcons.filePy.light;
      color = tokens.syntaxKeyword;
    } else if (lower.endsWith('.rs')) {
      icon = FrameIcons.fileRs.light;
      color = tokens.syntaxNumber;
    } else if (lower.endsWith('.csv')) {
      icon = FrameIcons.fileCsv.light;
      color = tokens.success;
    } else if (lower.endsWith('.js') || lower.endsWith('.jsx') || lower.endsWith('.mjs') || lower.endsWith('.cjs')) {
      icon = FrameIcons.fileJs.light;
      color = tokens.syntaxString;
    } else if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
      icon = FrameIcons.file.light;
      color = tokens.info;
    } else if (lower.endsWith('.lock')) {
      icon = FrameIcons.lock.light;
      color = tokens.textMuted;
    } else if (lower.contains('.git')) {
      icon = FrameIcons.diff.light;
      color = tokens.textMuted;
    } else if (lower.endsWith('.html') || lower.endsWith('.htm')) {
      icon = FrameIcons.fileHtml.light;
      color = tokens.syntaxNumber;
    } else if (lower.endsWith('.css') ||
        lower.endsWith('.scss') ||
        lower.endsWith('.sass') ||
        lower.endsWith('.less')) {
      icon = FrameIcons.fileCss.light;
      color = tokens.accent;
    } else if (lower.endsWith('.sh') ||
        lower.endsWith('.bash') ||
        lower.endsWith('.cmd') ||
        lower.endsWith('.bat') ||
        lower.endsWith('.ps1')) {
      icon = FrameIcons.terminal.light;
      color = tokens.syntaxNumber;
    } else if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.ico')) {
      icon = FrameIcons.fileImage.light;
      color = tokens.success;
    }

    return Icon(icon, size: size, color: color);
  }
}
