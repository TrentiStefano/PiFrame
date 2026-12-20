import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/chat_search.dart';
import 'package:pi_frame/features/transcript/chat_search_provider.dart';

/// #343: the chat search bar's state, the current match and the moves between matches.
void main() {
  late ProviderContainer container;

  setUp(() => container = ProviderContainer());
  tearDown(() => container.dispose());

  ChatSearchNotifier notifier() => container.read(chatSearchProvider.notifier);
  ChatSearchState state() => container.read(chatSearchProvider);

  ChatSearchMatch at(String id, int order, [int start = 0]) =>
      ChatSearchMatch(entryId: id, order: order, start: start, end: start + 3);

  test('open shows the bar on its session and asks for focus each time', () {
    notifier().open('s1');
    expect(state().isOpenFor('s1'), isTrue);
    expect(state().isOpenFor('s2'), isFalse);
    final focus = state().focusSerial;
    notifier().open('s1');
    expect(state().focusSerial, focus + 1);
  });

  test('close hides the bar, drops its matches and keeps the query for the same session', () {
    notifier().open('s1');
    notifier().setQuery('wire');
    notifier().setResults(query: 'wire', matches: [at('a', 0)], anchorOrder: 0);
    notifier().close();
    expect(state().open, isFalse);
    expect(state().matches, isEmpty);
    expect(state().current, -1);
    notifier().open('s1');
    expect(state().query, 'wire');
  });

  test('switching sessions closes the bar and clears the query', () {
    container.read(activeSessionIdProvider.notifier).state = 's1';
    notifier().open('s1');
    notifier().setQuery('wire');
    container.read(activeSessionIdProvider.notifier).state = 's2';
    expect(state().open, isFalse);
    expect(state().query, '');
    notifier().open('s2');
    expect(state().query, '');
  });

  test('a new query goes to the nearest match at or above the anchor, or else to the first one', () {
    notifier().open('s1');
    notifier().setQuery('wire');
    notifier().setResults(query: 'wire', matches: [at('a', 0), at('b', 2), at('c', 5)], anchorOrder: 3);
    expect(state().current, 1);
    expect(state().currentMatch?.entryId, 'b');

    notifier().setQuery('wired');
    notifier().setResults(query: 'wired', matches: [at('c', 5), at('d', 7)], anchorOrder: 3);
    expect(state().current, 0);
  });

  test('results of an older query are ignored', () {
    notifier().open('s1');
    notifier().setQuery('wire');
    notifier().setQuery('wired');
    notifier().setResults(query: 'wire', matches: [at('a', 0)], anchorOrder: 0);
    expect(state().matches, isEmpty);
  });

  test('next and previous wrap around and ask for the match to be revealed', () {
    notifier().open('s1');
    notifier().setQuery('x');
    notifier().setResults(query: 'x', matches: [at('a', 0), at('b', 1)], anchorOrder: 1);
    expect(state().current, 1);
    final reveal = state().revealSerial;
    notifier().next();
    expect(state().currentMatch?.entryId, 'a');
    expect(state().revealSerial, reveal + 1);
    notifier().previous();
    expect(state().currentMatch?.entryId, 'b');
    notifier().previous();
    expect(state().currentMatch?.entryId, 'a');
  });

  test('streamed text that adds matches keeps the current match and does not ask for a reveal', () {
    notifier().open('s1');
    notifier().setQuery('x');
    notifier().setResults(query: 'x', matches: [at('a', 0), at('b', 1)], anchorOrder: 1);
    notifier().next();
    final reveal = state().revealSerial;
    notifier().setResults(query: 'x', matches: [at('a', 0), at('b', 1), at('live', 2)], anchorOrder: 2);
    expect(state().current, 0);
    expect(state().matches, hasLength(3));
    expect(state().revealSerial, reveal);
  });

  test('no matches leaves no current match', () {
    notifier().open('s1');
    notifier().setQuery('nothing');
    notifier().setResults(query: 'nothing', matches: const [], anchorOrder: 0);
    expect(state().current, -1);
    notifier().next();
    expect(state().current, -1);
  });
}
