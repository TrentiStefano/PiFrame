import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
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
