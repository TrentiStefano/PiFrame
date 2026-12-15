// Pi's live messages arrive under provisional ids; the daemon names their session-file entry ids when a turn ends
// (message.identified). The client must rename them, so a message has the same id live and after a reload (#246).
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';

MessageCompletedEvent _completed(int seq, Map<String, dynamic> message) => MessageCompletedEvent(
  protocol: 1,
  id: 'e$seq',
  ts: 1000 + seq,
  sessionId: 's1',
  seq: seq,
  payload: {'message': message},
);

MessageIdentifiedEvent _identified(int seq, String provisionalId, String entryId) => MessageIdentifiedEvent(
  protocol: 1,
  id: 'e$seq',
  ts: 1000 + seq,
  sessionId: 's1',
  seq: seq,
  payload: {'provisionalId': provisionalId, 'entryId': entryId},
);

void main() {
  test('a sent prompt and its answer take their stored ids and become stable', () {
    var state = const SessionState(
      sessionId: 's1',
      cwd: '/test',
      entries: [SessionEntry(id: 'usr_1001', role: 'user', text: 'Make a plan', timestamp: 1001)],
    );
    expect(state.entries.single.hasStableId, isFalse, reason: 'an optimistic prompt has a local id');

    state = reduceSessionState(
      state,
      _completed(1, {
        'id': 'msg_1002',
        'provisional': true,
        'role': 'user',
        'content': 'Make a plan',
        'timestamp': 1002,
      }),
    );
    state = reduceSessionState(
      state,
      _completed(2, {
        'id': 'msg_1003',
        'provisional': true,
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': 'The plan'},
        ],
        'timestamp': 1003,
      }),
    );
    expect(state.entries.map((entry) => entry.hasStableId), [false, false], reason: 'live ids are provisional');

    state = reduceSessionState(state, _identified(3, 'msg_1002', 'e_user'));
    state = reduceSessionState(state, _identified(4, 'msg_1003', 'e_answer'));

    expect(state.entries.map((entry) => entry.id), ['e_user', 'e_answer']);
    expect(state.entries.map((entry) => entry.hasStableId), [true, true]);
    expect(state.entries.map((entry) => entry.text), ['Make a plan', 'The plan'], reason: 'only the id changes');
    expect(state.lastAppliedSeq, 4);
  });

  test('the ids after message.identified match a snapshot of the same messages, with no duplicate', () {
    var live = const SessionState(sessionId: 's1', cwd: '/test');
    live = reduceSessionState(
      live,
      _completed(1, {'id': 'msg_1', 'provisional': true, 'role': 'user', 'content': 'Hi', 'timestamp': 1}),
    );
    live = reduceSessionState(live, _identified(2, 'msg_1', 'e_user'));

    final reloaded = parseSessionEntries([
      {'id': 'e_user', 'role': 'user', 'content': 'Hi', 'timestamp': 1},
    ]);
    expect(live.entries.map((entry) => entry.id), reloaded.map((entry) => entry.id));
    expect(reloaded.single.hasStableId, isTrue);
  });

  test('a snapshot taken mid-turn keeps a provisional message provisional until it is identified', () {
    final entries = parseSessionEntries([
      {'id': 'e_old', 'role': 'user', 'content': 'Earlier', 'timestamp': 1},
      {'id': 'msg_2', 'provisional': true, 'role': 'user', 'content': 'Now', 'timestamp': 2},
    ]);
    expect(entries.map((entry) => entry.hasStableId), [true, false]);
  });

  // A final answer joins the text-less tool-call message before it and keeps that message's id, which the daemon
  // already identified when the tool-call turn ended: the answer must not make it provisional again.
  test('a final answer merged into an identified tool-call message keeps the stored id stable', () {
    var state = const SessionState(sessionId: 's1', cwd: '/test');
    state = reduceSessionState(
      state,
      _completed(1, {
        'id': 'msg_1',
        'provisional': true,
        'role': 'assistant',
        'content': [
          {'type': 'toolCall', 'id': 'call_1', 'name': 'read', 'arguments': <String, dynamic>{}},
        ],
        'timestamp': 1,
      }),
    );
    state = reduceSessionState(state, _identified(2, 'msg_1', 'e_tools'));
    state = reduceSessionState(
      state,
      _completed(3, {
        'id': 'msg_3',
        'provisional': true,
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': 'The plan'},
        ],
        'timestamp': 3,
      }),
    );
    state = reduceSessionState(state, _identified(4, 'msg_3', 'e_answer'));

    final answer = state.entries.singleWhere((entry) => entry.role == 'assistant');
    expect(answer.text, 'The plan');
    expect(answer.id, 'e_tools', reason: 'the merged answer keeps the id a reload gives it');
    expect(answer.hasStableId, isTrue);
  });

  test('message.identified for an id the client does not hold changes nothing', () {
    const entry = SessionEntry(id: 'e_old', role: 'user', text: 'Earlier', timestamp: 1);
    final state = reduceSessionState(
      const SessionState(sessionId: 's1', cwd: '/test', entries: [entry]),
      _identified(1, 'msg_unknown', 'e_new'),
    );
    expect(state.entries.single.id, 'e_old');
    expect(state.lastAppliedSeq, 1);
  });
}
