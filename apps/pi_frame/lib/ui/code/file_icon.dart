import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// Renders a file/folder icon based on file type, using the active theme's
/// semantic palette colors. Phosphor Regular glyphs from [FrameIcons] at [FrameSize.icon].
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
        isExpanded ? FrameIcons.folderOpen.regular : FrameIcons.folder.regular,
        size: size,
        color: tokens.textSecondary,
      );
    }

    final lower = path.toLowerCase();
    IconData icon = FrameIcons.file.regular;
    Color color = tokens.textMuted;

    if (lower.endsWith('.dart')) {
      icon = FrameIcons.fileCode.regular;
      color = tokens.info;
    } else if (lower.endsWith('.json')) {
      icon = FrameIcons.json.regular;
      color = tokens.syntaxType;
    } else if (lower.endsWith('.yaml') || lower.endsWith('.yml')) {
      icon = FrameIcons.settings.regular;
      color = tokens.syntaxKeyword;
    } else if (lower.endsWith('.ts') || lower.endsWith('.tsx')) {
      icon = FrameIcons.fileTs.regular;
      color = tokens.info;
    } else if (lower.endsWith('.py')) {
      icon = FrameIcons.filePy.regular;
      color = tokens.syntaxKeyword;
    } else if (lower.endsWith('.rs')) {
      icon = FrameIcons.fileRs.regular;
      color = tokens.syntaxNumber;
    } else if (lower.endsWith('.csv')) {
      icon = FrameIcons.fileCsv.regular;
      color = tokens.success;
    } else if (lower.endsWith('.js') || lower.endsWith('.jsx') || lower.endsWith('.mjs') || lower.endsWith('.cjs')) {
      icon = FrameIcons.fileJs.regular;
      color = tokens.syntaxString;
    } else if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
      icon = FrameIcons.file.regular;
      color = tokens.info;
    } else if (lower.endsWith('.lock')) {
      icon = FrameIcons.lock.regular;
      color = tokens.textMuted;
    } else if (lower.contains('.git')) {
      icon = FrameIcons.diff.regular;
      color = tokens.textMuted;
    } else if (lower.endsWith('.html') || lower.endsWith('.htm')) {
      icon = FrameIcons.fileHtml.regular;
      color = tokens.syntaxNumber;
    } else if (lower.endsWith('.css') ||
        lower.endsWith('.scss') ||
        lower.endsWith('.sass') ||
        lower.endsWith('.less')) {
      icon = FrameIcons.fileCss.regular;
      color = tokens.accent;
    } else if (lower.endsWith('.sh') ||
        lower.endsWith('.bash') ||
        lower.endsWith('.cmd') ||
        lower.endsWith('.bat') ||
        lower.endsWith('.ps1')) {
      icon = FrameIcons.terminal.regular;
      color = tokens.syntaxNumber;
    } else if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.ico')) {
      icon = FrameIcons.fileImage.regular;
      color = tokens.success;
    }

    return Icon(icon, size: size, color: color);
  }
}
