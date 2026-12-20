/// The markdown of a transcript message as the user reads it.
///
/// A message's markdown is parsed once into blocks (paragraphs, headings, list items, quotes, tables, code
/// fences and task notifications). Each block carries its inline pieces: the text that is drawn, with the
/// markdown syntax removed, and where that text starts in the source. The rich content renderer draws its
/// spans from these blocks, and chat search matches the plain text of the same blocks, so what is found is
/// what is drawn.
///
/// This file is pure Dart: no Flutter or Riverpod imports. Source offsets index the source with CRLF line
/// ends read as LF.
library;

/// The kind of a styled or plain run of drawn text.
enum MarkdownInlineKind { plain, code, bold, link, filePath }

/// A run of drawn text. [text] is exactly what is drawn, and its first character sits at [sourceStart] in
/// the source; the run is contiguous in the source.
class MarkdownInlinePiece {
  const MarkdownInlinePiece({required this.text, required this.kind, required this.sourceStart, this.target});

  final String text;
  final MarkdownInlineKind kind;
  final int sourceStart;

  /// The URL or path a [MarkdownInlineKind.link] or [MarkdownInlineKind.filePath] run opens.
  final String? target;
}

/// The drawn text of one inline run of markdown, such as a paragraph, a heading or a table cell.
class MarkdownInline {
  const MarkdownInline(this.pieces);

  /// An empty run at [sourceStart], such as a missing table cell.
  factory MarkdownInline.empty(int sourceStart) =>
      MarkdownInline([MarkdownInlinePiece(text: '', kind: MarkdownInlineKind.plain, sourceStart: sourceStart)]);

  final List<MarkdownInlinePiece> pieces;

  /// The drawn text: every piece's text, in order.
  String get text => pieces.map((piece) => piece.text).join();
}

/// A block of a message, in source order.
sealed class MarkdownBlock {
  const MarkdownBlock({required this.sourceStart, required this.source});

  /// Where the block starts in the source.
  final int sourceStart;

  /// The block's source text. Two blocks with the same source draw the same, so the renderer keys its
  /// cached widgets on it.
  final String source;

  /// The drawn text of the block, as runs. A block without drawn text has none.
  List<MarkdownInlinePiece> get pieces;

  /// The drawn text of the block: its [pieces] joined.
  String get text => pieces.map((piece) => piece.text).join();
}

/// Which element of a line-level block a [MarkdownLineBlock] is.
enum MarkdownLineKind { paragraph, heading1, heading2, heading3, quote, bullet, numbered }

/// A paragraph, a heading, a quote, a bullet item or a numbered item. A paragraph spans its consecutive
/// lines.
final class MarkdownLineBlock extends MarkdownBlock {
  const MarkdownLineBlock({
    required super.sourceStart,
    required super.source,
    required this.kind,
    required this.inline,
    this.number,
  });

  final MarkdownLineKind kind;
  final MarkdownInline inline;

  /// The digits of a numbered item, drawn as its marker.
  final String? number;

  @override
  List<MarkdownInlinePiece> get pieces => inline.pieces;
}

/// A Markdown table. [header] and every row of [rows] have one cell per header column.
final class MarkdownTableBlock extends MarkdownBlock {
  const MarkdownTableBlock({
    required super.sourceStart,
    required super.source,
    required this.header,
    required this.rows,
  });

  final List<MarkdownInline> header;
  final List<List<MarkdownInline>> rows;

  /// Every cell of the table in drawn order: the header, then each row.
  List<MarkdownInline> get cells => [...header, for (final row in rows) ...row];

  /// Where each cell starts in the table's drawn text, relative to the table's start. Cells are joined by one
  /// newline each, so a cell starts one past the end of the cell before it.
  List<int> get cellStarts {
    final starts = <int>[];
    var at = 0;
    for (final cell in cells) {
      starts.add(at);
      at += cell.text.length + 1;
    }
    return starts;
  }

  @override
  List<MarkdownInlinePiece> get pieces {
    final result = <MarkdownInlinePiece>[];
    for (final cell in cells) {
      if (result.isNotEmpty) {
        result.add(
          MarkdownInlinePiece(text: '\n', kind: MarkdownInlineKind.plain, sourceStart: cell.pieces.first.sourceStart),
        );
      }
      result.addAll(cell.pieces);
    }
    return result;
  }
}

/// A fenced code block. Its drawn text is [code], which starts at [codeSourceStart] in the source.
final class MarkdownFenceBlock extends MarkdownBlock {
  const MarkdownFenceBlock({
    required super.sourceStart,
    required super.source,
    required this.language,
    required this.code,
    required this.codeSourceStart,
  });

  final String language;
  final String code;
  final int codeSourceStart;

  /// Where each line of [code] starts in the code, which is the block's drawn text.
  List<int> get lineStarts => lineStartOffsets(code);

  @override
  List<MarkdownInlinePiece> get pieces => [
    MarkdownInlinePiece(text: code, kind: MarkdownInlineKind.plain, sourceStart: codeSourceStart),
  ];
}

/// The offset of the start of each line of [text], lines being separated by one newline. The offsets index
/// [text] the way the rendered text does, so a highlight of a line starts at its entry.
List<int> lineStartOffsets(String text) {
  final starts = <int>[];
  var at = 0;
  for (final line in text.split('\n')) {
    starts.add(at);
    at += line.length + 1;
  }
  return starts;
}

/// A task notification. The transcript draws it as a card, so it has no drawn text here.
final class MarkdownNoticeBlock extends MarkdownBlock {
  const MarkdownNoticeBlock({required super.sourceStart, required super.source});

  @override
  List<MarkdownInlinePiece> get pieces => const [];
}

/// The rendered plain text of a message, with a map from its positions back to the source, and the blocks the
/// text is drawn from, each with the offset where its drawn text starts.
class RenderedMarkdown {
  RenderedMarkdown._(this.text, this.blocks, this.blockStarts, this._sourceOffsets);

  /// The text the user sees: no markdown syntax, blocks separated by newlines.
  final String text;

  /// The blocks of the message in source order, including those without drawn text.
  final List<MarkdownBlock> blocks;

  /// Where each block's drawn text starts in [text], parallel to [blocks]. Blocks are separated by one newline,
  /// and a block without drawn text starts where the text before it ends.
  final List<int> blockStarts;

  /// For each position of [text], the source offset it came from; the last entry is the source length.
  final List<int> _sourceOffsets;

  /// The source offset of the character at [renderedOffset] in [text]. [renderedOffset] may equal the text
  /// length, which maps to the source length.
  int sourceOffset(int renderedOffset) => _sourceOffsets[renderedOffset];
}

/// The rendered text of [source]. A task notification is dropped when [isTaskNotification] accepts it, and
/// every notification is dropped when no predicate is given.
RenderedMarkdown renderMarkdownText(String source, {bool Function(String raw)? isTaskNotification}) {
  final blocks = parseMarkdownBlocks(source, isTaskNotification: isTaskNotification);
  final text = StringBuffer();
  final offsets = <int>[];
  final starts = <int>[];
  var started = false;
  for (final block in blocks) {
    final pieces = block.pieces;
    if (pieces.isEmpty) {
      starts.add(text.length);
      continue;
    }
    if (started) {
      text.write('\n');
      offsets.add(block.sourceStart);
    }
    starts.add(text.length);
    started = true;
    for (final piece in pieces) {
      text.write(piece.text);
      for (var i = 0; i < piece.text.length; i++) {
        offsets.add(piece.sourceStart + i);
      }
    }
  }
  offsets.add(source.length);
  return RenderedMarkdown._(text.toString(), blocks, starts, offsets);
}

/// Parses [source] into blocks in source order. [isTaskNotification] says which task notification matches
/// are cards; the others are read as ordinary text. Without it, every match is a card.
List<MarkdownBlock> parseMarkdownBlocks(String source, {bool Function(String raw)? isTaskNotification}) {
  final accept = isTaskNotification ?? (_) => true;
  final normalized = source.contains('\r') ? source.replaceAll('\r\n', '\n') : source;
  final blocks = <MarkdownBlock>[];
  var last = 0;
  for (final match in _taskNotifRegex.allMatches(normalized)) {
    final raw = match.group(0)!;
    _addFencesAndText(blocks, normalized.substring(last, match.start), last);
    if (accept(raw)) {
      blocks.add(MarkdownNoticeBlock(sourceStart: match.start, source: raw));
    } else {
      _addFencesAndText(blocks, raw, match.start);
    }
    last = match.end;
  }
  _addFencesAndText(blocks, normalized.substring(last), last);
  return blocks;
}

/// Parses the inline markdown of [text], which starts at [sourceStart] in the source.
MarkdownInline parseMarkdownInline(String text, {int sourceStart = 0}) {
  final pieces = <MarkdownInlinePiece>[];
  final lines = text.split('\n');
  var lineStart = sourceStart;
  for (var l = 0; l < lines.length; l++) {
    final line = lines[l];
    _addInlineLine(pieces, line, lineStart);
    if (l < lines.length - 1) {
      pieces.add(MarkdownInlinePiece(text: '\n', kind: MarkdownInlineKind.plain, sourceStart: lineStart + line.length));
    }
    lineStart += line.length + 1;
  }
  return MarkdownInline(pieces);
}

final _taskNotifRegex = RegExp(
  r'<task-notification>[\s\S]*?</task-notification>(?:\s*Full transcript available at:\s*[^\r\n]+)?',
  caseSensitive: false,
);
final _fenceRegex = RegExp(r'```([a-zA-Z0-9_\-\+]*)\n([\s\S]*?)```');
final _numberedListRegex = RegExp(r'^(\d+)\.\s');
final _mdLinkRegex = RegExp(r'\[([^\]]+)\]\(([^)]+)\)');
final _rawUrlRegex = RegExp(r'(?<![\(\[])(https?://[^\s\)]+|file://[^\s\)]+)');
final _inlineCodeRegex = RegExp(r'`([^`]+)`');
final _boldRegex = RegExp(r'\*\*([^*]+)\*\*');
final _rawFilePathRegex = RegExp(
  r'(?<![/\w\-])((?:[a-zA-Z]:[\\/]|(?:\.{1,2}[\\/])|(?:[\w\-]+[\\/]))[\w\-./\\]+\.(?:dart|ts|js|jsx|tsx|json|yaml|yml|md|txt|html|css|sh|ps1|bat|cpp|c|h|rs|go|py|lock|toml))\b',
);
final _tableSeparatorRegex = RegExp(r'^\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?$');
final _unescapedPipeRegex = RegExp(r'(?<!\\)\|');

int _leadingWhitespace(String s) => s.length - s.trimLeft().length;

/// Adds the fenced code and the text of [text], which starts at [base] in the source.
void _addFencesAndText(List<MarkdownBlock> blocks, String text, int base) {
  var lastIndex = 0;
  for (final match in _fenceRegex.allMatches(text)) {
    _addText(blocks, text.substring(lastIndex, match.start), base + lastIndex);
    blocks.add(
      MarkdownFenceBlock(
        sourceStart: base + match.start,
        source: match.group(0)!,
        language: match.group(1)!,
        code: match.group(2) ?? '',
        codeSourceStart: base + match.start + 4 + match.group(1)!.length,
      ),
    );
    lastIndex = match.end;
  }
  _addText(blocks, text.substring(lastIndex), base + lastIndex);
}

/// Adds the line-level blocks of [part], which starts at [start] in the source, once trimmed.
void _addText(List<MarkdownBlock> blocks, String part, int start) {
  final content = part.trim();
  if (content.isEmpty) return;
  _addLineBlocks(blocks, content, start + _leadingWhitespace(part));
}

bool _isTableRow(String line) => line.trim().contains('|');

/// A table header is a line with a pipe followed directly by a `|---|` separator row.
bool _isTableHeaderAt(List<String> lines, int index) {
  if (index + 1 >= lines.length || !_isTableRow(lines[index])) return false;
  final separator = lines[index + 1].trim();
  return separator.contains('-') && _tableSeparatorRegex.hasMatch(separator);
}

/// The cells of a table row that starts at [lineStart] in the source.
List<MarkdownInline> _tableCells(String line, int lineStart) {
  var contentStart = lineStart + _leadingWhitespace(line);
  var content = line.trim();
  if (content.startsWith('|')) {
    content = content.substring(1);
    contentStart += 1;
  }
  if (content.endsWith('|')) content = content.substring(0, content.length - 1);
  final cells = <MarkdownInline>[];
  var cellStart = 0;
  for (final separator in _unescapedPipeRegex.allMatches(content)) {
    cells.add(_tableCell(content, cellStart, separator.start, contentStart));
    cellStart = separator.end;
  }
  cells.add(_tableCell(content, cellStart, content.length, contentStart));
  return cells;
}

MarkdownInline _tableCell(String content, int from, int to, int contentStart) {
  final raw = content.substring(from, to);
  final cellStart = contentStart + from + _leadingWhitespace(raw);
  return parseMarkdownInline(raw.trim(), sourceStart: cellStart);
}

/// Adds the line-level blocks of [text], which starts at [base] in the source. Blank lines end paragraphs.
void _addLineBlocks(List<MarkdownBlock> blocks, String text, int base) {
  final lines = text.split('\n');
  final lineStarts = <int>[];
  var offset = base;
  for (final line in lines) {
    lineStarts.add(offset);
    offset += line.length + 1;
  }

  var paragraphStart = -1;

  void flushParagraph(int end) {
    if (paragraphStart < 0) return;
    final raw = lines.sublist(paragraphStart, end).join('\n');
    final content = raw.trim();
    final start = lineStarts[paragraphStart] + _leadingWhitespace(raw);
    if (content.isNotEmpty) {
      blocks.add(
        MarkdownLineBlock(
          sourceStart: start,
          source: content,
          kind: MarkdownLineKind.paragraph,
          inline: parseMarkdownInline(content, sourceStart: start),
        ),
      );
    }
    paragraphStart = -1;
  }

  void addLine(int index, MarkdownLineKind kind, int prefixLength, {String? number}) {
    final line = lines[index];
    final trimmed = line.trim();
    final from = prefixLength;
    final rest = trimmed.substring(from).trim();
    final start = lineStarts[index] + _leadingWhitespace(line) + from + _leadingWhitespace(trimmed.substring(from));
    blocks.add(
      MarkdownLineBlock(
        sourceStart: start,
        source: rest,
        kind: kind,
        inline: parseMarkdownInline(rest, sourceStart: start),
        number: number,
      ),
    );
  }

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    if (_isTableHeaderAt(lines, i)) {
      flushParagraph(i);
      var end = i + 2;
      while (end < lines.length && _isTableRow(lines[end])) {
        end++;
      }
      final header = _tableCells(lines[i], lineStarts[i]);
      final body = [
        for (var r = i + 2; r < end; r++)
          _normalizeCells(_tableCells(lines[r], lineStarts[r]), header.length, lineStarts[r] + lines[r].length),
      ];
      blocks.add(
        MarkdownTableBlock(
          sourceStart: lineStarts[i],
          source: lines.sublist(i, end).join('\n'),
          header: header,
          rows: body,
        ),
      );
      i = end - 1;
    } else if (trimmed.startsWith('### ')) {
      flushParagraph(i);
      addLine(i, MarkdownLineKind.heading3, 4);
    } else if (trimmed.startsWith('## ')) {
      flushParagraph(i);
      addLine(i, MarkdownLineKind.heading2, 3);
    } else if (trimmed.startsWith('# ')) {
      flushParagraph(i);
      addLine(i, MarkdownLineKind.heading1, 2);
    } else if (trimmed.startsWith('> ')) {
      flushParagraph(i);
      addLine(i, MarkdownLineKind.quote, 2);
    } else if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      flushParagraph(i);
      addLine(i, MarkdownLineKind.bullet, 2);
    } else if (_numberedListRegex.hasMatch(trimmed)) {
      flushParagraph(i);
      final match = _numberedListRegex.firstMatch(trimmed)!;
      addLine(i, MarkdownLineKind.numbered, match.end, number: match.group(1));
    } else if (trimmed.isEmpty) {
      flushParagraph(i);
    } else {
      if (paragraphStart < 0) paragraphStart = i;
    }
  }
  flushParagraph(lines.length);
}

/// Pads or cuts a body row to [columns] cells, as the table has one cell per header column.
List<MarkdownInline> _normalizeCells(List<MarkdownInline> cells, int columns, int rowEnd) => [
  for (var c = 0; c < columns; c++) c < cells.length ? cells[c] : MarkdownInline.empty(rowEnd),
];

void _addInlineLine(List<MarkdownInlinePiece> pieces, String line, int lineStart) {
  void plain(String text, int start) {
    if (text.isNotEmpty) {
      pieces.add(MarkdownInlinePiece(text: text, kind: MarkdownInlineKind.plain, sourceStart: start));
    }
  }

  final hasMarkdown =
      line.contains('[') ||
      line.contains('http') ||
      line.contains('file') ||
      line.contains('`') ||
      line.contains('*') ||
      line.contains('/') ||
      line.contains(r'\');
  if (!hasMarkdown) {
    plain(line, lineStart);
    return;
  }

  final matches = <_InlineMatch>[];

  // Markdown links: [label](target)
  for (final m in _mdLinkRegex.allMatches(line)) {
    matches.add(_InlineMatch(m.start, m.end, m.group(1)!, MarkdownInlineKind.link, m.start + 1, target: m.group(2)!));
  }

  // Raw URLs: https://... or file://...
  for (final m in _rawUrlRegex.allMatches(line)) {
    if (!_overlapsAny(matches, m.start, m.end)) {
      matches.add(_InlineMatch(m.start, m.end, m.group(1)!, MarkdownInlineKind.link, m.start, target: m.group(1)!));
    }
  }

  // Inline code: `code`
  for (final m in _inlineCodeRegex.allMatches(line)) {
    if (!_overlapsAny(matches, m.start, m.end)) {
      matches.add(_InlineMatch(m.start, m.end, m.group(1)!, MarkdownInlineKind.code, m.start + 1));
    }
  }

  // Bold: **text**
  for (final m in _boldRegex.allMatches(line)) {
    if (!_overlapsAny(matches, m.start, m.end)) {
      matches.add(_InlineMatch(m.start, m.end, m.group(1)!, MarkdownInlineKind.bold, m.start + 2));
    }
  }

  // Raw file paths in text (e.g. apps/pi_frame/lib/main.dart)
  for (final m in _rawFilePathRegex.allMatches(line)) {
    if (!_overlapsAny(matches, m.start, m.end)) {
      matches.add(_InlineMatch(m.start, m.end, m.group(1)!, MarkdownInlineKind.filePath, m.start, target: m.group(1)!));
    }
  }

  matches.sort((a, b) => a.start.compareTo(b.start));

  var lastEnd = 0;
  for (final m in matches) {
    if (m.start < lastEnd) continue;
    plain(line.substring(lastEnd, m.start), lineStart + lastEnd);
    pieces.add(
      MarkdownInlinePiece(text: m.text, kind: m.kind, sourceStart: lineStart + m.textOffset, target: m.target),
    );
    lastEnd = m.end;
  }
  if (lastEnd < line.length) plain(line.substring(lastEnd), lineStart + lastEnd);
}

bool _overlapsAny(List<_InlineMatch> matches, int start, int end) =>
    matches.any((other) => (start >= other.start && start < other.end) || (end > other.start && end <= other.end));

class _InlineMatch {
  _InlineMatch(this.start, this.end, this.text, this.kind, this.textOffset, {this.target});

  final int start;
  final int end;
  final String text;
  final MarkdownInlineKind kind;

  /// Where [text] starts in the line.
  final int textOffset;
  final String? target;
}
