import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/remote_mode_provider.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/chat_search_bar.dart';
import 'package:pi_frame/features/transcript/chat_search_provider.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame/ui/frame_icon_action.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #345: the chat search bar searches the whole session. Going past the oldest loaded match loads older history pages
/// until a match turns up or history runs out, and the count reads "N+" while older history is unsearched.
const _sessionId = 'whole';
const _otherSessionId = 'elsewhere';

final _field = find.byKey(const ValueKey('chat-search-field'));
final _count = find.byKey(const ValueKey('chat-search-count'));
final _previous = find.byKey(const ValueKey('chat-search-previous'));
final _next = find.byKey(const ValueKey('chat-search-next'));

SessionEntry _user(String id, String text) => SessionEntry(id: id, role: 'user', text: text, timestamp: 1000);
SessionEntry _answer(String id, String text) => SessionEntry(id: id, role: 'assistant', text: text, timestamp: 2000);

/// The loaded transcript. Its matches for "parser" are the first prompt and the answer after it.
List<SessionEntry> _loaded() => [
  _user('u1', 'Build the parser'),
  _answer('a1', 'Parser built.'),
  _user('u2', 'Now test it'),
  _answer('a2', 'Tests pass.'),
];

/// A session whose older history arrives one page at a time, nearest page first.
class _PagedSession extends SessionStateNotifier {
  _PagedSession(this.pages) : super(_sessionId, null);

  final List<List<SessionEntry>> pages;
  int loads = 0;
  Completer<void>? hold;

  /// Text the answer streams while a page loads, when a test asks for it.
  String? streamWhileLoading;

  @override
  Future<int> loadOlderHistory({int limit = 20}) async {
    loads++;
    if (hold != null) await hold!.future;
    if (pages.isEmpty) {
      state = state.copyWith(hasMoreHistory: false);
      return 0;
    }
    final page = pages.removeAt(0);
    state = state.copyWith(entries: [...page, ...state.entries], hasMoreHistory: pages.isNotEmpty);
    if (streamWhileLoading != null) {
      state = state.copyWith(streamingTextBlocks: {0: streamWhileLoading!});
    }
    return page.length;
  }
}

Future<(ProviderContainer, _PagedSession)> _pump(
  WidgetTester tester,
  List<List<SessionEntry>> pages, {
  bool readOnly = false,
  RemoteAccessMode mode = RemoteAccessMode.local,
}) async {
  tester.view.physicalSize = const Size(1200, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = _PagedSession(pages)
    ..state = SessionState(
      sessionId: _sessionId,
      cwd: '/repo',
      entries: _loaded(),
      hasMoreHistory: pages.isNotEmpty,
      readOnly: readOnly,
    );
  final container = ProviderContainer(
    overrides: [
      daemonEndpointProvider.overrideWith((ref) async => null),
      sessionStateFamily(_sessionId).overrideWith((ref) => session),
      remoteModeProvider.overrideWith((ref) => RemoteModeNotifier(null)..state = mode),
    ],
  );
  addTearDown(container.dispose);
  container.read(activeSessionIdProvider.notifier).state = _sessionId;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: const Scaffold(body: TranscriptView(sessionId: _sessionId)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  container.read(chatSearchProvider.notifier).open(_sessionId);
  await tester.pumpAndSettle();
  return (container, session);
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump(chatSearchTypingDelay);
  await tester.pumpAndSettle();
}

String _countText(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: _count, matching: find.byType(Text))).data!;

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  _modeGroup();

  testWidgets('the count keeps the position while older history is unsearched', (tester) async {
    await _pump(tester, [
      [_user('o1', 'Quiet old prompt'), _answer('o2', 'Nothing here')],
    ]);
    await _type(tester, 'parser');
    expect(_countText(tester), '2 of 2+', reason: 'the nearest loaded match is shown, and older history may hold more');

    await _tap(tester, _previous);
    expect(_countText(tester), '1 of 2+');
  });

  testWidgets('going past the oldest loaded match loads older pages and moves to the nearest match found', (
    tester,
  ) async {
    final (container, session) = await _pump(tester, [
      [_user('o1', 'Quiet old prompt'), _answer('o2', 'Nothing here')],
      [_user('p1', 'A parser from long ago')],
    ]);
    await _type(tester, 'parser');
    expect(_countText(tester), '2 of 2+', reason: 'older history is not searched yet');

    await _tap(tester, _previous); // from the nearest match to the oldest loaded one
    expect(_countText(tester), '1 of 2+');
    await _tap(tester, _previous); // past the oldest: the first page has no match, the second has one

    expect(session.loads, 2);
    expect(container.read(chatSearchProvider).currentMatch?.entryId, 'p1');
    expect(_countText(tester), '1 of 3', reason: 'history has run out, so the count is exact');
  });

  testWidgets('with no match loaded, the query loads older history until one turns up', (tester) async {
    final (container, session) = await _pump(tester, [
      [_user('o1', 'Quiet old prompt')],
      [_user('p1', 'A zebra far back')],
    ]);
    await _type(tester, 'zebra');

    expect(session.loads, 2, reason: 'the query searches older history on its own');
    expect(container.read(chatSearchProvider).currentMatch?.entryId, 'p1');
    expect(_countText(tester), '1 of 1');
  });

  testWidgets('with no match anywhere, the count says so once history runs out', (tester) async {
    final (_, session) = await _pump(tester, [
      [_user('o1', 'Quiet old prompt')],
    ]);
    await _type(tester, 'zebra');

    expect(session.loads, 1);
    expect(_countText(tester), 'No matches');
    expect(tester.widget<FrameIconAction>(_previous).onPressed, isNull);
    expect(tester.widget<FrameIconAction>(_next).onPressed, isNull);
  });

  testWidgets('a streamed match while older history loads does not stop the search at the first page', (tester) async {
    final (container, session) = await _pump(tester, [
      [_user('o1', 'Quiet old prompt')],
      [_user('p1', 'A parser from long ago')],
    ]);
    await _type(tester, 'parser');
    session.streamWhileLoading = 'the parser streams while history loads';

    await _tap(tester, _previous);
    await _tap(tester, _previous); // past the oldest: the first page streams a match, but holds none older

    expect(session.loads, 2);
    expect(container.read(chatSearchProvider).currentMatch?.entryId, 'p1');
  });

  testWidgets('a query changed while older history loads cancels the search for the old query', (tester) async {
    final (container, session) = await _pump(tester, [
      [_user('p1', 'A zebra from long ago')],
    ]);
    session.hold = Completer<void>();
    await _type(tester, 'zebra'); // searches older history on its own, and the page waits
    expect(session.loads, 1);

    await _type(tester, 'parser'); // the new query has loaded matches, so it does not load history
    session.hold!.complete();
    await tester.pumpAndSettle();

    expect(container.read(chatSearchProvider).query, 'parser');
    expect(container.read(chatSearchProvider).currentMatch?.entryId, isNot('p1'));
  });

  testWidgets('when history runs out with no new match, the current match stays on the oldest one', (tester) async {
    final (container, session) = await _pump(tester, [
      [_user('o1', 'Quiet old prompt'), _answer('o2', 'Nothing here')],
    ]);
    await _type(tester, 'parser');
    await _tap(tester, _previous); // to the oldest loaded match
    expect(container.read(chatSearchProvider).currentMatch?.entryId, 'u1');

    await _tap(tester, _previous); // the only page has no match, and no page is left

    expect(session.loads, 1);
    expect(container.read(chatSearchProvider).currentMatch?.entryId, 'u1');
    expect(_countText(tester), '1 of 2');
  });

  testWidgets('the count reads the position and N+ while older history is unsearched', (tester) async {
    final (_, session) = await _pump(tester, [
      [_user('p1', 'A parser from long ago')],
      [_user('o1', 'Quiet old prompt')],
    ]);
    await _type(tester, 'parser');
    expect(_countText(tester), '2 of 2+');

    await _tap(tester, _previous);
    await _tap(tester, _previous); // loads the page with a match; one page is still unsearched
    expect(session.loads, 1);
    expect(_countText(tester), '1 of 3+');
  });

  testWidgets('switching sessions while older history loads stops the search for the old session', (tester) async {
    final (container, session) = await _pump(tester, [
      [_user('p1', 'A parser from long ago')],
    ]);
    await _type(tester, 'parser');
    await _tap(tester, _previous);
    session.hold = Completer<void>();
    await _tap(tester, _previous); // starts loading, and the page waits
    expect(session.loads, 1);

    container.read(activeSessionIdProvider.notifier).state = _otherSessionId;
    await tester.pumpAndSettle();
    session.hold!.complete();
    await tester.pumpAndSettle();

    expect(_field, findsNothing);
    expect(container.read(chatSearchProvider).open, isFalse);
    expect(container.read(chatSearchProvider).currentMatch, isNull);
  });
}

void _modeGroup() {
  for (final (label, readOnly, mode) in [
    ('a read-only session', true, RemoteAccessMode.local),
    ('a paired device in view mode', false, RemoteAccessMode.view),
  ]) {
    testWidgets('paging to an older match works in $label', (tester) async {
      final (container, session) = await _pump(
        tester,
        [
          [_user('o1', 'Quiet old prompt')],
          [_user('p1', 'A parser from long ago')],
        ],
        readOnly: readOnly,
        mode: mode,
      );
      await _type(tester, 'parser');
      await _tap(tester, _previous);
      await _tap(tester, _previous);

      expect(session.loads, 2);
      expect(container.read(chatSearchProvider).currentMatch?.entryId, 'p1');
      expect(_countText(tester), '1 of 3');
    });
  }
}
