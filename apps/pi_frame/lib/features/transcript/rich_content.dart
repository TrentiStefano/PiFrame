import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/markdown_rendered_text.dart';
import '../../ui/code/code_block.dart';
import '../../ui/code/diff_block.dart';
import '../../ui/frame_focus.dart';
import '../../data/platform/host_file_opener.dart';
import 'chat_search_highlights.dart';
import 'chat_search_provider.dart';
import '../../ui/span_backdrop.dart';
import '../../ui/text_highlights.dart';
import 'task_notification_card.dart';

bool isLikelyFilePath(String s) {
  final clean = s.trim();
  if (clean.isEmpty || clean.contains('\n') || clean.length > 300) return false;
  if (clean.startsWith('http://') || clean.startsWith('https://')) return false;
  if (clean.startsWith('file://')) return true;
  if (RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(clean)) return true;
  final hasSep = clean.contains('/') || clean.contains(r'\');
  final hasExt = RegExp(
    r'\.(dart|ts|js|jsx|tsx|json|yaml|yml|md|markdown|txt|html|css|scss|sh|ps1|bat|cpp|c|h|hpp|rs|go|py|lock|toml|env|gradle|properties|xml|svg|png|jpg|jpeg|gif|webp|ico|wasm)$',
    caseSensitive: false,
  ).hasMatch(clean);
  if (hasExt) return true;
  if (hasSep && RegExp(r'[\w\-.]+$').hasMatch(clean)) {
    return true;
  }
  return false;
}

class RichContent extends ConsumerStatefulWidget {
  final String text;
  final String? cwd;
  final Color? textColor;

  /// False when an enclosing [SelectionArea] owns the selection and its menu, as the message menu does for user
  /// prompts and final answers.
  final bool selectable;

  /// The chat search entry this text belongs to, when it is searched; its matches are highlighted.
  final ChatSearchScope? search;

  /// Reports the selection of this text (#346); the transcript reads it to seed chat search. Only used when
  /// [selectable] is true.
  final ValueChanged<SelectedContent?>? onSelectionChanged;

  const RichContent({
    super.key,
    required this.text,
    this.cwd,
    this.textColor,
    this.selectable = true,
    this.onSelectionChanged,
    this.search,
  });

  @override
  ConsumerState<RichContent> createState() => _RichContentState();

  /// Draws a table. [header] and each of [rows] hold one cell per column.
  /// The table is as wide as its content and scrolls horizontally inside the block.
  static Widget _buildMarkdownTable(
    List<MarkdownInline> header,
    List<List<MarkdownInline>> rows,
    FrameTokens tokens, {
    String? cwd,
    AppStrings? strings,
    required TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    required HostFileOpener opener,
    required TextHighlights highlights,
  }) {
    // Each cell's text starts after the cells before it, one newline apart, as the rendered text joins them.
    final cellStarts = <int>[];
    var at = 0;
    for (final cell in [...header, for (final row in rows) ...row]) {
      cellStarts.add(at);
      at += cell.text.length + 1;
    }
    Widget cell(MarkdownInline content, int index, {required bool isHeader}) {
      final cellHighlights = highlights.slice(cellStarts[index], content.text.length);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: SpanBackdrop(
          child: Text.rich(
            markTextSpan(
              _parseInlineSpans(
                content,
                tokens,
                cwd: cwd,
                strings: strings,
                createTapRecognizer: createTapRecognizer,
                opener: opener,
              ),
              cellHighlights,
              tokens,
            ),
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: FrameText.fromTokens(tokens).label.fontSize,
              height: 1.45,
              fontWeight: isHeader ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
      );
    }

    final tableRows = <TableRow>[
      TableRow(
        decoration: BoxDecoration(color: tokens.surfaceElevated),
        children: [for (var i = 0; i < header.length; i++) cell(header[i], i, isHeader: true)],
      ),
      for (var r = 0, index = header.length; r < rows.length; r++)
        TableRow(children: [for (final c in rows[r]) cell(c, index++, isHeader: false)]),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.all(
                color: tokens.border,
                width: 1,
                borderRadius: BorderRadius.circular(tokens.radiusSm),
              ),
              children: tableRows,
            ),
          ),
        ),
      ),
    );
  }

  /// Draws one paragraph, heading, quote, bullet item or numbered item of the markdown model.
  static Widget _buildLineBlock(
    MarkdownLineBlock block,
    FrameTokens tokens, {
    String? cwd,
    AppStrings? strings,
    required TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    required HostFileOpener opener,
    required TextHighlights highlights,
    Color? textColor,
  }) {
    final effectiveTextColor = textColor ?? tokens.textPrimary;
    TextSpan spans() => markTextSpan(
      _parseInlineSpans(
        block.inline,
        tokens,
        cwd: cwd,
        strings: strings,
        createTapRecognizer: createTapRecognizer,
        opener: opener,
      ),
      highlights,
      tokens,
    );

    switch (block.kind) {
      case MarkdownLineKind.paragraph:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: SpanBackdrop(
            child: Text.rich(
              spans(),
              style: TextStyle(
                color: effectiveTextColor,
                fontSize: FrameText.fromTokens(tokens).body.fontSize,
                height: 1.55,
              ),
            ),
          ),
        );
      case MarkdownLineKind.heading3:
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 4),
          child: SpanBackdrop(
            child: Text.rich(
              spans(),
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: FrameText.fromTokens(tokens).bodyLarge.fontSize,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        );
      case MarkdownLineKind.heading2:
        return Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Container(
            padding: const EdgeInsets.only(left: 8),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: tokens.accent, width: 3)),
            ),
            child: SpanBackdrop(
              child: Text.rich(
                spans(),
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: FrameText.fromTokens(tokens).title.fontSize,
                  fontWeight: FontWeight.bold,
                  fontFamily: tokens.headingFontFamily,
                ),
              ),
            ),
          ),
        );
      case MarkdownLineKind.heading1:
        return Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 8),
          child: SpanBackdrop(
            child: Text.rich(
              spans(),
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: FrameText.fromTokens(tokens).heading.fontSize,
                fontWeight: FontWeight.bold,
                fontFamily: tokens.headingFontFamily,
              ),
            ),
          ),
        );
      case MarkdownLineKind.quote:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            border: Border(left: BorderSide(color: tokens.accent.withValues(alpha: 0.6), width: 3)),
          ),
          child: SpanBackdrop(
            child: Text.rich(
              spans(),
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: FrameText.fromTokens(tokens).body.fontSize,
                fontStyle: FontStyle.italic,
                height: 1.5,
              ),
            ),
          ),
        );
      case MarkdownLineKind.bullet:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8, left: 4),
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: tokens.accent),
                ),
              ),
              Expanded(
                child: SpanBackdrop(
                  child: Text.rich(
                    spans(),
                    style: TextStyle(
                      color: effectiveTextColor,
                      fontSize: FrameText.fromTokens(tokens).body.fontSize,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      case MarkdownLineKind.numbered:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 20,
                padding: const EdgeInsets.only(top: 1),
                child: Text(
                  '${block.number}.',
                  style: TextStyle(
                    color: tokens.accent,
                    fontSize: FrameText.fromTokens(tokens).label.fontSize,
                    fontWeight: FontWeight.bold,
                    fontFamily: tokens.monoFontFamily,
                  ),
                ),
              ),
              Expanded(
                child: SpanBackdrop(
                  child: Text.rich(
                    spans(),
                    style: TextStyle(
                      color: effectiveTextColor,
                      fontSize: FrameText.fromTokens(tokens).body.fontSize,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }

  /// The spans of [inline], drawn as the markdown model gives them.
  static TextSpan _parseInlineSpans(
    MarkdownInline inline,
    FrameTokens tokens, {
    String? cwd,
    AppStrings? strings,
    required TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    required HostFileOpener opener,
  }) {
    return TextSpan(
      children: [
        for (final piece in inline.pieces)
          switch (piece.kind) {
            MarkdownInlineKind.plain => TextSpan(text: piece.text),
            MarkdownInlineKind.code when isLikelyFilePath(piece.text) => _buildFileChip(
              displayText: piece.text,
              targetPath: piece.text,
              tokens: tokens,
              cwd: cwd,
              strings: strings,
              createTapRecognizer: createTapRecognizer,
              opener: opener,
            ),
            MarkdownInlineKind.code => BackdropTextSpan(
              text: piece.text,
              backdrop: tokens.surfaceElevated,
              style: TextStyle(
                color: tokens.textPrimary,
                fontFamily: tokens.monoFontFamily,
                fontSize: FrameText.fromTokens(tokens).label.fontSize,
              ),
            ),
            MarkdownInlineKind.bold => TextSpan(
              text: piece.text,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            MarkdownInlineKind.filePath => _buildFileChip(
              displayText: piece.text,
              targetPath: piece.target ?? piece.text,
              tokens: tokens,
              cwd: cwd,
              strings: strings,
              createTapRecognizer: createTapRecognizer,
              opener: opener,
            ),
            MarkdownInlineKind.link => _buildLink(
              piece,
              tokens,
              cwd: cwd,
              strings: strings,
              createTapRecognizer: createTapRecognizer,
              opener: opener,
            ),
          },
      ],
    );
  }

  static InlineSpan _buildLink(
    MarkdownInlinePiece piece,
    FrameTokens tokens, {
    String? cwd,
    AppStrings? strings,
    required TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    required HostFileOpener opener,
  }) {
    final targetUrl = piece.target ?? piece.text;
    final isFile = targetUrl.startsWith('file://') || isLikelyFilePath(targetUrl);
    if (isFile) {
      return _buildFileChip(
        displayText: piece.text,
        targetPath: targetUrl,
        tokens: tokens,
        cwd: cwd,
        strings: strings,
        createTapRecognizer: createTapRecognizer,
        opener: opener,
      );
    }
    return _buildWebLink(
      displayText: piece.text,
      targetUrl: targetUrl,
      tokens: tokens,
      createTapRecognizer: createTapRecognizer,
      opener: opener,
    );
  }

  static InlineSpan _buildFileChip({
    required String displayText,
    required String targetPath,
    required FrameTokens tokens,
    required TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    required HostFileOpener opener,
    String? cwd,
    AppStrings? strings,
  }) {
    void openFile() => opener.openInOsFileExplorer(targetPath, cwd: cwd);

    return TextSpan(
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: SelectionContainer.disabled(
            child: Tooltip(
              message: strings?.richContentOpenFileTooltip ?? 'Ctrl+Click to open in File Explorer',
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                // Focusable link (plan 6.1): reachable by Tab, activated by
                // Enter or Space, announced as a link.
                child: Semantics(
                  link: true,
                  label: displayText,
                  child: FrameFocusRing(
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      onTap: openFile,
                      child: Container(
                        margin: const EdgeInsets.only(right: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated,
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          border: Border.all(color: tokens.accent.withValues(alpha: 0.5)),
                        ),
                        child: Icon(FrameIcons.file.regular, size: 11, color: tokens.accent),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        BackdropTextSpan(
          text: displayText,
          backdrop: tokens.surfaceElevated,
          style: TextStyle(
            color: tokens.textPrimary,
            fontFamily: tokens.monoFontFamily,
            fontSize: FrameText.fromTokens(tokens).label.fontSize,
            decoration: TextDecoration.underline,
            decorationColor: tokens.accent.withValues(alpha: 0.6),
          ),
          recognizer: createTapRecognizer(openFile),
        ),
      ],
    );
  }

  static InlineSpan _buildWebLink({
    required String displayText,
    required String targetUrl,
    required FrameTokens tokens,
    required TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    required HostFileOpener opener,
  }) {
    return TextSpan(
      text: displayText,
      style: TextStyle(
        color: tokens.accent,
        decoration: TextDecoration.underline,
        decorationColor: tokens.accent.withValues(alpha: 0.6),
        fontWeight: FontWeight.w500,
      ),
      recognizer: createTapRecognizer(() => opener.openUrl(targetUrl)),
    );
  }
}

/// Own the recognizers for exactly as long as their spans are reused.
class _MarkdownSection {
  _MarkdownSection(this.source, this.highlights);
  final String source;
  final TextHighlights highlights;
  final _recognizers = <TapGestureRecognizer>[];
  late final Widget child;

  TapGestureRecognizer recognize(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(recognizer);
    return recognizer;
  }

  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
  }
}

class _RichContentState extends ConsumerState<RichContent> {
  final _sections = <_MarkdownSection>[];
  Record? _style;
  String? _text;
  Widget? _content;

  void _discardFrom(int index) {
    while (_sections.length > index) {
      _sections.removeLast().dispose();
    }
  }

  /// A task notification is a card when its XML parses; otherwise it reads as ordinary text.
  static bool _isTaskNotificationCard(String raw) => TaskNotificationData.tryParse(raw) != null;

  Widget _buildSection(
    MarkdownBlock block,
    FrameTokens tokens,
    AppStrings? strings,
    HostFileOpener opener,
    TapGestureRecognizer Function(VoidCallback) createTapRecognizer,
    TextHighlights highlights,
  ) {
    switch (block) {
      case MarkdownLineBlock():
        return RichContent._buildLineBlock(
          block,
          tokens,
          cwd: widget.cwd,
          strings: strings,
          createTapRecognizer: createTapRecognizer,
          opener: opener,
          textColor: widget.textColor,
          highlights: highlights,
        );
      case MarkdownTableBlock():
        return RichContent._buildMarkdownTable(
          block.header,
          block.rows,
          tokens,
          cwd: widget.cwd,
          strings: strings,
          createTapRecognizer: createTapRecognizer,
          opener: opener,
          highlights: highlights,
        );
      case MarkdownFenceBlock() || MarkdownNoticeBlock():
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = safeTranscriptStrings(context);
    final opener = ref.read(hostFileOpenerProvider);
    final highlights = ref.watch(chatSearchProvider.select((state) => chatSearchHighlightsFor(state, widget.search)));
    final style = (tokens, strings, opener, widget.cwd, widget.textColor, widget.selectable, highlights);
    if (_style != style) {
      _discardFrom(0);
      _style = style;
    } else if (_text == widget.text && _content != null) {
      return _content!;
    }
    _text = widget.text;

    // Each markdown block keeps its widgets while its source is unchanged, so a streamed
    // tail reparses alone and earlier blocks keep their recognizers and widget identity.
    var index = 0;
    // Where each block's drawn text starts in the rendered text, which chat search matches, one newline between blocks.
    var cursor = 0;
    var started = false;
    final children = <Widget>[];
    for (final block in parseMarkdownBlocks(widget.text, isTaskNotification: _isTaskNotificationCard)) {
      final length = block.pieces.fold(0, (sum, piece) => sum + piece.text.length);
      final hasText = block.pieces.isNotEmpty;
      final blockStart = hasText && started ? cursor + 1 : cursor;
      if (hasText) {
        cursor = blockStart + length;
        started = true;
      }
      final blockHighlights = highlights.slice(blockStart, length);
      switch (block) {
        case MarkdownFenceBlock():
          children.add(
            block.language == 'diff'
                ? DiffBlock(diffText: block.code, highlights: blockHighlights)
                : CodeBlock(code: block.code, language: block.language, highlights: blockHighlights),
          );
        case MarkdownNoticeBlock():
          final data = TaskNotificationData.tryParse(block.source);
          if (data != null) children.add(TaskNotificationCard(data: data, cwd: widget.cwd));
        case MarkdownLineBlock() || MarkdownTableBlock():
          if (index < _sections.length &&
              (_sections[index].source != block.source || _sections[index].highlights != blockHighlights)) {
            _discardFrom(index);
          }
          if (index == _sections.length) {
            final section = _MarkdownSection(block.source, blockHighlights);
            section.child = _buildSection(block, tokens, strings, opener, section.recognize, blockHighlights);
            _sections.add(section);
          }
          children.add(_sections[index++].child);
      }
    }
    _discardFrom(index);
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    return _content = widget.selectable
        ? SelectionArea(onSelectionChanged: widget.onSelectionChanged, child: content)
        : content;
  }

  @override
  void dispose() {
    _discardFrom(0);
    super.dispose();
  }
}
