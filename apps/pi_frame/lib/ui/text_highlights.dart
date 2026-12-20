import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'span_backdrop.dart';

/// One highlighted range of a text, as offsets into that text. [current] marks the match the chat search bar points at,
/// which is drawn more strongly than the others.
@immutable
class TextHighlight {
  const TextHighlight({required this.start, required this.end, required this.current});

  final int start;
  final int end;
  final bool current;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextHighlight && other.start == start && other.end == end && other.current == current;

  @override
  int get hashCode => Object.hash(start, end, current);
}

/// The highlights of one text, in order. Empty when nothing in the text is highlighted.
@immutable
class TextHighlights {
  const TextHighlights(this.marks);

  static const none = TextHighlights([]);

  final List<TextHighlight> marks;

  bool get isEmpty => marks.isEmpty;

  /// The highlights of the [length] characters that start at [from] in this text, as offsets into that slice.
  TextHighlights slice(int from, int length) {
    if (marks.isEmpty) return none;
    final sliced = <TextHighlight>[];
    for (final mark in marks) {
      final start = _clampOffset(mark.start - from, length);
      final end = _clampOffset(mark.end - from, length);
      if (end > start) sliced.add(TextHighlight(start: start, end: end, current: mark.current));
    }
    return sliced.isEmpty ? none : TextHighlights(sliced);
  }

  @override
  bool operator ==(Object other) => identical(this, other) || other is TextHighlights && listEquals(marks, other.marks);

  @override
  int get hashCode => Object.hashAll(marks);
}

/// [root] with the ranges of [highlights] drawn highlighted, in the editor's colours: the current match is solid
/// accent with background text, the others a 25% accent tint with primary text. Its text is walked in drawn order:
/// a widget span takes no text, so it does not move the offsets. The current match starts with a zero-size
/// [TextMatchAnchor] that the transcript scrolls to.
TextSpan markTextSpan(TextSpan root, TextHighlights highlights, FrameTokens tokens) {
  if (highlights.isEmpty) return root;
  final painted = _MarkPainter(highlights.marks, tokens).visit(root);
  return painted is TextSpan ? painted : TextSpan(children: [painted]);
}

class _MarkPainter {
  _MarkPainter(this._marks, this._tokens);

  final List<TextHighlight> _marks;
  final FrameTokens _tokens;
  int _position = 0;

  InlineSpan visit(InlineSpan span) {
    if (span is! TextSpan) return span;
    final text = span.text;
    if (text == null) {
      final children = span.children;
      if (children == null) return span;
      return TextSpan(
        style: span.style,
        recognizer: span.recognizer,
        children: [for (final child in children) visit(child)],
      );
    }
    final start = _position;
    _position += text.length;
    return _paint(span, text, start);
  }

  InlineSpan _paint(TextSpan leaf, String text, int start) {
    final end = start + text.length;
    final parts = <InlineSpan>[];
    var cursor = 0;
    for (final mark in _marks) {
      if (mark.end <= start || mark.start >= end) continue;
      final from = _clampOffset(mark.start - start, text.length);
      final to = _clampOffset(mark.end - start, text.length);
      if (from > cursor) parts.add(_run(leaf, text.substring(cursor, from), null));
      if (mark.current) {
        parts.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SelectionContainer.disabled(
              child: const TextMatchAnchor(key: ValueKey('chat-search-current-match')),
            ),
          ),
        );
      }
      parts.add(_run(leaf, text.substring(from, to), mark));
      cursor = to;
    }
    if (parts.isEmpty) return leaf;
    if (cursor < text.length) parts.add(_run(leaf, text.substring(cursor), null));
    return TextSpan(children: parts);
  }

  InlineSpan _run(TextSpan leaf, String text, TextHighlight? mark) {
    final style = mark == null
        ? leaf.style
        : (leaf.style ?? const TextStyle()).copyWith(
            backgroundColor: mark.current ? _tokens.accent : _tokens.accent.withValues(alpha: 0.25),
            color: mark.current ? _tokens.background : _tokens.textPrimary,
          );
    if (leaf is BackdropTextSpan) {
      return BackdropTextSpan(text: text, backdrop: leaf.backdrop, style: style, recognizer: leaf.recognizer);
    }
    return TextSpan(text: text, style: style, recognizer: leaf.recognizer);
  }
}

/// Marks where the current match sits in a text. It takes no room, and the transcript reveals it.
class TextMatchAnchor extends LeafRenderObjectWidget {
  const TextMatchAnchor({super.key});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderTextMatchAnchor();
}

class RenderTextMatchAnchor extends RenderBox {
  // An intrinsic parent (a diff line's IntrinsicWidth) asks for the size without laying out.
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(Size.zero);

  @override
  void performLayout() {
    size = constraints.constrain(Size.zero);
  }

  @override
  bool hitTestSelf(Offset position) => false;
}

/// The current match's anchor under [root], or null when there is none.
RenderTextMatchAnchor? findCurrentTextMatchAnchor(RenderObject root) {
  RenderTextMatchAnchor? found;
  void visit(RenderObject node) {
    if (found != null) return;
    if (node is RenderTextMatchAnchor) {
      found = node;
      return;
    }
    node.visitChildren(visit);
  }

  visit(root);
  return found;
}

/// [offset] held within 0..[length]: the offset of a highlight edge in a text of that length.
int _clampOffset(int offset, int length) => offset < 0 ? 0 : (offset > length ? length : offset);
