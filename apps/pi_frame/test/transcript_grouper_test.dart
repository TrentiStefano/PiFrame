// The transcript grouper regroups only the turns that changed (#231): a
// streamed fragment regroups the running turn alone, and the result always
// matches grouping the whole transcript afresh.
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';

const _tool = ToolExecutionState(
  toolCallId: 't1',
  toolName: 'bash',
  args: {'command': 'ls'},
  output: 'ok',
  isRunning: false,
);

final _history = <SessionEntry>[
  const SessionEntry(id: 'u1', role: 'user', text: 'First', timestamp: 1000),
  const SessionEntry(id: 'a1', role: 'assistant', text: 'Thinking done', thinking: 'hmm', timestamp: 1001),
  const SessionEntry(id: 'u2', role: 'user', text: 'Second', timestamp: 1002),
  const SessionEntry(id: 'a2', role: 'assistant', text: '', toolCalls: [_tool], timestamp: 1003),
  const SessionEntry(id: 'a3', role: 'assistant', text: 'Second answer', timestamp: 1004),
  const SessionEntry(id: 'u3', role: 'user', text: 'Third', timestamp: 1005),
];

TranscriptLiveState _streaming(String text) => TranscriptLiveState(isRunning: true, streamingText: text);

/// Blocks compared by what they show, since a fresh grouping builds new objects.
List<String> _shape(List<TranscriptBlock> blocks) => [
  for (final block in blocks)
    switch (block) {
      StepsGroupBlock() => '$block ${block.steps.map((s) => s.id).join(',')} ${block.aborted} ${block.failed}',
      LiveTailBlock() => '$block',
      EntryBlock() => '$block',
      IntermediateTextBlock() => '$block ${block.text}',
      FinalTextBlock() => '$block ${block.text}',
    },
];

void main() {
  for (final mode in StepGroupingMode.values) {
    for (final showIntermediate in [true, false]) {
      group('mode ${mode.name}, intermediate answers $showIntermediate', () {
        test('a streamed fragment regroups only the running turn', () {
          final grouped = <String>[];
          final grouper = TranscriptGrouper(onTurnGrouped: grouped.add);
          grouper.group(
            entries: _history,
            mode: mode,
            live: _streaming('Thi'),
            showIntermediateAnswers: showIntermediate,
          );
          final before = grouper.group(
            entries: _history,
            mode: mode,
            live: _streaming('Thi'),
            showIntermediateAnswers: showIntermediate,
          );
          grouped.clear();

          final after = grouper.group(
            entries: _history,
            mode: mode,
            live: _streaming('Third answer'),
            showIntermediateAnswers: showIntermediate,
          );

          if (mode != StepGroupingMode.off) expect(grouped, ['u3']);
          // The earlier turns are the very same blocks: their widgets need not change.
          final earlier = before.takeWhile((b) => !(b is EntryBlock && b.entry.id == 'u3')).toList();
          expect(earlier, isNotEmpty);
          for (var i = 0; i < earlier.length; i++) {
            expect(identical(after[i], earlier[i]), isTrue, reason: 'block $i of an earlier turn is reused');
          }
        });

        test('every step matches grouping the whole transcript afresh', () {
          final grouper = TranscriptGrouper();
          final steps = <(List<SessionEntry>, TranscriptLiveState)>[
            (_history, TranscriptLiveState.empty),
            (_history, _streaming('Thi')),
            (_history, _streaming('Third answer')),
            (
              [..._history, const SessionEntry(id: 'a4', role: 'assistant', text: 'Third answer', timestamp: 1006)],
              TranscriptLiveState.empty,
            ),
            // An older page arrives in front of the transcript.
            (
              [
                const SessionEntry(id: 'u0', role: 'user', text: 'Zero', timestamp: 900),
                const SessionEntry(id: 'a0', role: 'assistant', text: 'Zero answer', timestamp: 901),
                ..._history,
              ],
              TranscriptLiveState.empty,
            ),
            // A committed entry in an earlier turn changes (a retried send, say).
            (
              [
                _history[0],
                _history[1].copyWith(metadata: {'stopReason': 'error'}),
                ..._history.skip(2),
              ],
              TranscriptLiveState.empty,
            ),
            ([], TranscriptLiveState.empty),
          ];
          for (final (entries, live) in steps) {
            final incremental = grouper.group(
              entries: entries,
              mode: mode,
              live: live,
              showIntermediateAnswers: showIntermediate,
            );
            final fresh = groupTranscript(
              entries: entries,
              mode: mode,
              live: live,
              showIntermediateAnswers: showIntermediate,
            );
            expect(_shape(incremental), _shape(fresh));
          }
        });
      });
    }
  }

  test('a changed grouping mode regroups every turn', () {
    final grouped = <String>[];
    final grouper = TranscriptGrouper(onTurnGrouped: grouped.add);
    grouper.group(entries: _history, mode: StepGroupingMode.always, live: TranscriptLiveState.empty);
    grouped.clear();
    grouper.group(entries: _history, mode: StepGroupingMode.full, live: TranscriptLiveState.empty);
    expect(grouped, ['u1', 'u2', 'u3']);
  });

  test('the junk filter runs once per entry list', () {
    final grouper = TranscriptGrouper();
    final entries = [..._history, const SessionEntry(id: 's1', role: 'system', text: 'internal', timestamp: 1)];
    final first = grouper.visibleEntries(entries);
    expect(first.map((e) => e.id), isNot(contains('s1')));
    expect(identical(grouper.visibleEntries(entries), first), isTrue);
  });
}
