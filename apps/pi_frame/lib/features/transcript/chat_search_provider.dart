import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../domain/session/chat_search.dart';

/// The find bar of the chat pane (#343). One bar serves the session on screen: the shell opens it, the
/// transcript searches the loaded entries and reveals the current match, and the bar shows the query and the
/// count. Later tickets read the same state for highlights and paging.
///
/// Usage: `ref.read(chatSearchProvider.notifier).open(sessionId)` shows the bar with its field focused.
@immutable
class ChatSearchState {
  const ChatSearchState({
    this.sessionId,
    this.open = false,
    this.query = '',
    this.resultsQuery = '',
    this.matches = const [],
    this.current = -1,
    this.revealSerial = 0,
    this.focusSerial = 0,
  });

  /// The session the bar belongs to, once it has been opened.
  final String? sessionId;
  final bool open;

  /// The query as the bar last committed it (after the typing delay).
  final String query;

  /// The query [matches] were searched for. Matches are stale until it equals [query].
  final String resultsQuery;
  final List<ChatSearchMatch> matches;

  /// The index of the current match in [matches], or -1 when there are none.
  final int current;

  /// Counts the moves that must bring the current match into view. Streamed text does not move it.
  final int revealSerial;

  /// Counts the opens that must put the keyboard focus in the field.
  final int focusSerial;

  /// Whether the bar is open on [id], the session on screen.
  bool isOpenFor(String id) => open && sessionId == id;

  ChatSearchMatch? get currentMatch => current < 0 || current >= matches.length ? null : matches[current];

  ChatSearchState copyWith({
    String? sessionId,
    bool? open,
    String? query,
    String? resultsQuery,
    List<ChatSearchMatch>? matches,
    int? current,
    int? revealSerial,
    int? focusSerial,
  }) {
    return ChatSearchState(
      sessionId: sessionId ?? this.sessionId,
      open: open ?? this.open,
      query: query ?? this.query,
      resultsQuery: resultsQuery ?? this.resultsQuery,
      matches: matches ?? this.matches,
      current: current ?? this.current,
      revealSerial: revealSerial ?? this.revealSerial,
      focusSerial: focusSerial ?? this.focusSerial,
    );
  }
}

/// The find bar's state. Switching sessions closes the bar and clears its query.
class ChatSearchNotifier extends StateNotifier<ChatSearchState> {
  ChatSearchNotifier(Ref ref) : super(const ChatSearchState()) {
    ref.listen<String?>(activeSessionIdProvider, (previous, next) {
      if (previous != next) state = const ChatSearchState();
    });
  }

  /// Opens the bar on [sessionId] with its field focused. An open bar keeps its query.
  /// A [query] (a text selected in the transcript, #346) replaces the query the bar holds.
  void open(String sessionId, {String? query}) {
    if (state.isOpenFor(sessionId)) {
      state = state.copyWith(focusSerial: state.focusSerial + 1, query: query);
      return;
    }
    final sameSession = state.sessionId == sessionId;
    state = ChatSearchState(
      sessionId: sessionId,
      open: true,
      query: query ?? (sameSession ? state.query : ''),
      focusSerial: state.focusSerial + 1,
      revealSerial: state.revealSerial,
    );
  }

  /// Closes the bar and forgets its matches. The query is kept for the next open of the same session.
  void close() {
    if (!state.open) return;
    state = state.copyWith(open: false, matches: const [], current: -1, resultsQuery: '');
  }

  /// Commits the query the field holds. The transcript searches for it on the next frame.
  void setQuery(String query) {
    if (query == state.query) return;
    state = state.copyWith(query: query);
  }

  /// Stores the [matches] of [query], searched over the loaded entries. [anchorOrder] is the searchable entry
  /// at or above the bottom of the view. A new query goes to the nearest match above it, or else to the first
  /// match. Results for the same query keep the current match where it is.
  void setResults({required String query, required List<ChatSearchMatch> matches, required int anchorOrder}) {
    if (!state.open || query != state.query) return;
    final fresh = query != state.resultsQuery;
    final int current;
    var reveal = state.revealSerial;
    if (matches.isEmpty) {
      current = -1;
    } else if (fresh) {
      current = _nearestAbove(matches, anchorOrder);
      reveal++;
    } else {
      current = _keepCurrent(matches);
    }
    if (fresh || current != state.current || !listEquals(matches, state.matches)) {
      state = state.copyWith(resultsQuery: query, matches: matches, current: current, revealSerial: reveal);
    }
  }

  /// Moves to the next match, wrapping from the last to the first.
  void next() => _move(1);

  /// Moves to the previous match, wrapping from the first to the last.
  void previous() => _move(-1);

  /// Makes the match at [index] the current one. [reveal] asks the transcript to bring it into view; without it
  /// the current match moves quietly, as when it is already on screen.
  void selectMatch(int index, {required bool reveal}) {
    if (index < 0 || index >= state.matches.length) return;
    state = state.copyWith(current: index, revealSerial: reveal ? state.revealSerial + 1 : state.revealSerial);
  }

  void _move(int step) {
    final count = state.matches.length;
    if (count == 0) return;
    final from = state.current < 0 ? 0 : state.current;
    state = state.copyWith(current: _wrap(from + step, count), revealSerial: state.revealSerial + 1);
  }

  int _wrap(int index, int count) => ((index % count) + count) % count;

  /// The last match whose entry is at or above [anchorOrder]; the first match when none is.
  int _nearestAbove(List<ChatSearchMatch> matches, int anchorOrder) {
    var pick = 0;
    for (var i = 0; i < matches.length; i++) {
      if (matches[i].order <= anchorOrder) pick = i;
    }
    return pick;
  }

  /// The index of the current match in [matches] (the same occurrence), or the same index clamped.
  int _keepCurrent(List<ChatSearchMatch> matches) {
    final previous = state.currentMatch;
    final found = previous == null ? -1 : matches.indexOf(previous);
    if (found >= 0) return found;
    final clamped = state.current < 0 ? 0 : state.current;
    return clamped.clamp(0, matches.length - 1);
  }
}

final chatSearchProvider = StateNotifierProvider<ChatSearchNotifier, ChatSearchState>((ref) {
  return ChatSearchNotifier(ref);
});
