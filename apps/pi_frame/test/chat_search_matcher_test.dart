import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/chat_search.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';

/// #343: the chat search matcher reads what the transcript draws: user prompts and final answers, with
/// their markdown syntax removed, in transcript order.
void main() {
  SessionEntry entry(String id, String role, String text) =>
      SessionEntry(id: id, role: role, text: text, timestamp: 1000);

  const noTemplates = <String, String>{};

  List<ChatSearchMatch> search(
    List<TranscriptBlock> blocks,
    String query, [
    Map<String, String> templates = noTemplates,
  ]) {
    return findChatMatches(chatSearchEntries(blocks: blocks, templates: templates), query);
  }

  String matchedText(ChatSearchMatch match, List<ChatSearchEntry> entries) {
    final entry = entries.firstWhere((e) => e.entryId == match.entryId);
    return entry.text.substring(match.start, match.end);
  }

  test('an empty query matches nothing', () {
    final blocks = [EntryBlock(entry('u1', 'user', 'hello'))];
    expect(search(blocks, ''), isEmpty);
  });

  test('matching is a plain substring, ignoring case', () {
    final blocks = [
      EntryBlock(entry('u1', 'user', 'Refactor the Parser')),
      FinalTextBlock(entry: entry('a1', 'assistant', 'The parser is done.'), turnId: 't1'),
    ];
    final entries = chatSearchEntries(blocks: blocks, templates: noTemplates);
    final matches = findChatMatches(entries, 'PARSER');
    expect(matches.map((m) => m.entryId), ['u1', 'a1']);
    expect(matches.map((m) => matchedText(m, entries)), ['Parser', 'parser']);
    expect(findChatMatches(entries, 'par.er'), isEmpty);
  });

  test('matches come in transcript order, with each occurrence counted without overlap', () {
    final blocks = [
      EntryBlock(entry('u1', 'user', 'aaaa')),
      FinalTextBlock(entry: entry('a1', 'assistant', 'one aa'), turnId: 't1'),
    ];
    final matches = search(blocks, 'aa');
    expect(matches.map((m) => (m.entryId, m.start)), [('u1', 0), ('u1', 2), ('a1', 4)]);
  });

  test('step groups, intermediate answers, milestones and other roles are never searched', () {
    final blocks = [
      EntryBlock(entry('m1', 'compactionSummary', 'needle in a milestone')),
      EntryBlock(entry('sys', 'system', 'needle in a system note')),
      const StepsGroupBlock(
        groupId: 'steps_s1',
        turnId: 't1',
        steps: [],
        isRunning: false,
        hasError: false,
        aborted: false,
        stepCount: 2,
      ),
      IntermediateTextBlock(entry: entry('i1', 'assistant', 'needle in an intermediate answer'), turnId: 't1'),
      EntryBlock(entry('a0', 'assistant', 'needle in an ungrouped answer')),
    ];
    expect(search(blocks, 'needle'), isEmpty);
  });

  test('a streaming final answer matches, and a turn with nothing outside its step group has no matches', () {
    final blocks = [
      const StepsGroupBlock(
        groupId: 'steps_t2',
        turnId: 't2',
        steps: [],
        isRunning: true,
        hasError: false,
        aborted: false,
        stepCount: 1,
      ),
      const LiveTailBlock(turnId: 't1', text: 'Streaming answer about wiring', live: TranscriptLiveState.empty),
    ];
    final matches = search(blocks, 'wiring');
    expect(matches.map((m) => m.entryId), ['livestream']);
    expect(search(blocks, 'steps'), isEmpty);
  });

  test('a missing surface placement is hidden and the same text in a code fence remains searchable', () {
    const before = 'Before the lookup.';
    const after = 'After the lookup.';
    const missing = '[[surface:missing]]';
    const literal = '[[surface:literal]]';
    const fence = '\x60\x60\x60';
    final answer = '$before\n\n$missing\n\n$after\n\n$fence\n$literal\n$fence';
    final blocks = [FinalTextBlock(entry: entry('a1', 'assistant', answer), turnId: 't1')];
    expect(search(blocks, missing), isEmpty);
    expect(search(blocks, literal), hasLength(1));
    expect(search(blocks, before), hasLength(1));
    expect(search(blocks, after), hasLength(1));
  });

  test('task notifications never match, even when they sit inside a final answer', () {
    const notice = '<task-notification><task-id>1</task-id><summary>deploy finished</summary></task-notification>';
    final blocks = [FinalTextBlock(entry: entry('a1', 'assistant', 'All done.\n\n$notice'), turnId: 't1')];
    expect(search(blocks, 'deploy'), isEmpty);
    expect(search(blocks, 'all done'), hasLength(1));
  });

  test('a user prompt that ran a command matches the command name and its arguments, not the template body', () {
    const body = 'Review the following change carefully for bugs and risks:\n\n\$ARGUMENTS\n\nList findings.';
    final blocks = [
      EntryBlock(entry('u1', 'user', '/review login flow')),
      EntryBlock(entry('u2', 'user', body.replaceFirst(r'$ARGUMENTS', 'the signup form'))),
    ];
    final templates = {'review': body};
    // Both prompts show the same `review` chip, so the name matches in each.
    expect(search(blocks, 'review', templates).map((m) => m.entryId), ['u1', 'u2']);
    expect(search(blocks, 'signup', templates).map((m) => m.entryId), ['u2']);
    expect(search(blocks, 'findings', templates), isEmpty);
  });

  test('a command prompt is searched as the chip draws it, slash included', () {
    final blocks = [EntryBlock(entry('u1', 'user', '/review login flow'))];
    final templates = {'review': 'Review \$ARGUMENTS'};
    final entries = chatSearchEntries(blocks: blocks, templates: templates);
    expect(entries.single.text, '/review\nlogin flow');
    final matches = findChatMatches(entries, '/review');
    expect(matches.single.start, 0);
    expect(matches.single.end, 7);
    expect(chatSearchCommandArgsOffset('review'), 8);
    expect(search(blocks, 'login', templates).single.start, 8);
  });

  test('a final answer matches the text it draws, so markdown syntax is not searched', () {
    final blocks = [FinalTextBlock(entry: entry('a1', 'assistant', 'Run **build** now'), turnId: 't1')];
    final entries = chatSearchEntries(blocks: blocks, templates: noTemplates);
    expect(findChatMatches(entries, '**'), isEmpty);
    final matches = findChatMatches(entries, 'build now');
    expect(matches, hasLength(1));
    expect(entries.single.text, 'Run build now');
    expect(matches.single.start, 4);
    expect(matches.single.end, 13);
  });

  test('the entry order of each match is the index of its entry among the searchable entries', () {
    final blocks = [
      EntryBlock(entry('u1', 'user', 'first')),
      const StepsGroupBlock(
        groupId: 'steps_x',
        turnId: 't1',
        steps: [],
        isRunning: false,
        hasError: false,
        aborted: false,
        stepCount: 0,
      ),
      FinalTextBlock(entry: entry('a1', 'assistant', 'first answer'), turnId: 't1'),
    ];
    final matches = search(blocks, 'first');
    expect(matches.map((m) => m.order), [0, 1]);
  });
}
