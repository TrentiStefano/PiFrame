import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'chat_search_provider.dart';
import 'span_backdrop.dart';

/// Where a piece of rich content sits in chat search: the session and entry it draws, and the offset of its
/// text in that entry's searched text (a command's arguments start after its name).
@immutable
class ChatSearchScope {
  const ChatSearchScope({required this.sessionId, required this.entryId, this.offset = 0});

  final String sessionId;
  final String entryId;
  final int offset;
}

/// One highlighted range of a text, as offsets into that text. [current] marks the match the bar points at.
@immutable
class ChatSearchMark {
  const ChatSearchMark({required this.start, required this.end, required this.current});

  final int start;
  final int end;
  final bool current;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatSearchMark && other.start == start && other.end == end && other.current == current;

  @override
  int get hashCode => Object.hash(start, end, current);
}

/// The highlights of one text, in order. Empty when chat search is closed or has no match in the text.
@immutable
class ChatSearchHighlights {
  const ChatSearchHighlights(this.marks);

  static const none = ChatSearchHighlights([]);

  final List<ChatSearchMark> marks;

  bool get isEmpty => marks.isEmpty;

  /// The highlights of the [length] characters that start at [from] in this text, as offsets into that slice.
  ChatSearchHighlights slice(int from, int length) {
    if (marks.isEmpty) return none;
    final sliced = <ChatSearchMark>[];
    for (final mark in marks) {
      final start = _within(mark.start - from, length);
      final end = _within(mark.end - from, length);
      if (end > start) sliced.add(ChatSearchMark(start: start, end: end, current: mark.current));
    }
    return sliced.isEmpty ? none : ChatSearchHighlights(sliced);
  }

  static int _within(int offset, int length) => offset < 0 ? 0 : (offset > length ? length : offset);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is ChatSearchHighlights && listEquals(marks, other.marks);

  @override
  int get hashCode => Object.hashAll(marks);
}

/// The highlights the find bar gives the text of [scope]: every match of its entry that the bar has searched
/// for the current query. Matches of another session, or stale ones from an earlier query, give none.
ChatSearchHighlights chatSearchHighlightsFor(ChatSearchState state, ChatSearchScope? scope) {
  if (scope == null || !state.isOpenFor(scope.sessionId) || state.resultsQuery != state.query) {
    return ChatSearchHighlights.none;
  }
  final current = state.currentMatch;
  final marks = <ChatSearchMark>[];
  for (final match in state.matches) {
    if (match.entryId != scope.entryId) continue;
    final end = match.end - scope.offset;
    if (end <= 0) continue;
    marks.add(ChatSearchMark(start: match.start - scope.offset, end: end, current: match == current));
  }
  return marks.isEmpty ? ChatSearchHighlights.none : ChatSearchHighlights(marks);
}

/// [root] with the ranges of [highlights] drawn highlighted. Its text is walked in drawn order: a widget span takes no
/// text, so it does not move the offsets. The current match starts with a zero-size [ChatSearchMatchAnchor] that
/// the transcript scrolls to.
InlineSpan markChatSearchSpan(InlineSpan root, ChatSearchHighlights highlights, FrameTokens tokens) {
  if (highlights.isEmpty) return root;
  return _MarkPainter(highlights.marks, tokens).visit(root);
}

class _MarkPainter {
  _MarkPainter(this._marks, this._tokens);

  final List<ChatSearchMark> _marks;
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
      final from = _clamp(mark.start - start, text.length);
      final to = _clamp(mark.end - start, text.length);
      if (from > cursor) parts.add(_run(leaf, text.substring(cursor, from), null));
      if (mark.current) {
        parts.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SelectionContainer.disabled(
              child: const ChatSearchMatchAnchor(key: ValueKey('chat-search-current-match')),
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

  static int _clamp(int offset, int length) => offset < 0 ? 0 : (offset > length ? length : offset);

  InlineSpan _run(TextSpan leaf, String text, ChatSearchMark? mark) {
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
class ChatSearchMatchAnchor extends LeafRenderObjectWidget {
  const ChatSearchMatchAnchor({super.key});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderChatSearchAnchor();
}

class RenderChatSearchAnchor extends RenderBox {
  @override
  void performLayout() {
    size = constraints.constrain(Size.zero);
  }

  @override
  bool hitTestSelf(Offset position) => false;
}

/// The current match's anchor under [root], or null when there is none.
RenderChatSearchAnchor? findCurrentChatSearchAnchor(RenderObject root) {
  RenderChatSearchAnchor? found;
  void visit(RenderObject node) {
    if (found != null) return;
    if (node is RenderChatSearchAnchor) {
      found = node;
      return;
    }
    node.visitChildren(visit);
  }

  visit(root);
  return found;
}
