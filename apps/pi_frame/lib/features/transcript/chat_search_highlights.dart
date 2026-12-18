import 'package:flutter/foundation.dart';

import '../../ui/text_highlights.dart';
import 'chat_search_provider.dart';

/// Where a piece of rich content sits in chat search: the session and entry it draws, and the offset of its
/// text in that entry's searched text (a command's arguments start after its name).
@immutable
class ChatSearchScope {
  const ChatSearchScope({required this.sessionId, required this.entryId, this.offset = 0});

  final String sessionId;
  final String entryId;
  final int offset;
}

/// The highlights the chat search bar gives the text of [scope]: every match of its entry that the bar has searched
/// for the current query. Matches of another session, or stale ones from an earlier query, give none.
TextHighlights chatSearchHighlightsFor(ChatSearchState state, ChatSearchScope? scope) {
  if (scope == null || !state.isOpenFor(scope.sessionId) || state.resultsQuery != state.query) {
    return TextHighlights.none;
  }
  final current = state.currentMatch;
  final marks = <TextHighlight>[];
  for (final match in state.matches) {
    if (match.entryId != scope.entryId) continue;
    final end = match.end - scope.offset;
    if (end <= 0) continue;
    marks.add(TextHighlight(start: match.start - scope.offset, end: end, current: match == current));
  }
  return marks.isEmpty ? TextHighlights.none : TextHighlights(marks);
}
