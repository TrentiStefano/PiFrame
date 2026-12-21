import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

void main() {
  var state = const SessionState(sessionId: 'live', cwd: '/repo');
  void receive(String type, [Map<String, Object> payload = const {}, int? seq]) {
    state = reduceSessionState(
      state,
      PcpCodec.decodeEvent({'type': type, 'seq': seq ?? state.lastAppliedSeq + 1, 'ts': 1, 'payload': payload}),
    );
  }

  test('reopening a page keeps each result with its prompt even when Pi reuses the call ID', () {
    final entries = parseSessionEntries([
      for (final label in ['saved', 'failed']) ...[
        {'role': 'user', 'content': label},
        {
          'role': 'assistant',
          'content': [
            {
              'type': 'toolCall',
              'id': 'a',
              'name': 'ui_render',
              'arguments': {'title': label},
            },
          ],
        },
        {'role': 'toolResult', 'toolCallId': 'a', 'content': label, 'isError': label == 'failed'},
      ],
    ]);
    final calls = entries.expand((entry) => entry.toolCalls);
    expect(calls.map((tool) => tool.output), ['saved', 'failed']);
    expect(calls.map((tool) => tool.isError), [false, true]);
  });

  const first = {'toolCallId': 'a', 'toolName': 'ui_render'};
  setUp(() {
    state = const SessionState(sessionId: 'live', cwd: '/repo');
    receive('run.started');
    receive('toolcall.started', first);
  });
  test('live surface streams stay distinct and replayed fragments are ignored', () {
    receive('toolcall.argsDelta', {'toolCallId': 'a', 'delta': '{'}, 3);
    receive('toolcall.argsDelta', {'toolCallId': 'a', 'delta': '{'}, 3);
    receive('toolcall.started', first);
    receive('toolcall.started', {...first, 'toolCallId': 'b'});
    receive('toolcall.argsDelta', {'toolCallId': 'a', 'delta': '"title"'});
    expect(TranscriptLiveState.fromSession(state).pendingSurfaces, {'a': '{"title"', 'b': ''});
    receive('tool.started', first);
    expect(state.pendingSurfaces, {'b': ''});
  });
  test('a reused call ID cannot give a new surface an old result or erase the earlier answer', () {
    void startAnswer(String prompt) {
      receive('run.started');
      receive('message.completed', {
        'message': {'id': prompt, 'role': 'user', 'content': prompt},
      });
      receive('message.completed', {
        'message': {
          'id': 'answer-$prompt',
          'role': 'assistant',
          'content': [
            {
              'type': 'toolCall',
              'id': 'a',
              'name': 'ui_render',
              'arguments': {'title': prompt},
            },
          ],
        },
      });
      receive('tool.started', first);
    }

    startAnswer('first');
    receive('tool.completed', {...first, 'result': 'valid'});
    receive('run.settled');
    startAnswer('second');
    expect(state.entries.last.toolCalls.single.output, isEmpty);
    receive('tool.completed', {...first, 'result': 'failed', 'isError': true});
    receive('message.completed', {
      'message': {'role': 'toolResult', 'toolCallId': 'a', 'content': 'failed', 'isError': true},
    });
    receive('run.settled');
    final calls = state.entries.expand((entry) => entry.toolCalls);
    expect(calls.map((tool) => tool.output), ['valid', 'failed']);
    expect(calls.map((tool) => tool.isError), [false, true]);
  });
  for (final end in ['run.settled', 'turn.ended', 'run.ended', 'worker.crashed', 'message.completed']) {
    test('$end releases incomplete surfaces and ignores late fragments', () {
      expect(state.pendingSurfaces, contains('a'));
      receive(end, {
        'message': {'role': 'assistant', 'content': <Object>[], 'stopReason': 'aborted'},
      });
      receive('toolcall.argsDelta', {'toolCallId': 'a', 'delta': 'late'});
      expect(state.pendingSurfaces, isEmpty);
    });
  }
}
