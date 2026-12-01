import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/platform/file_system_service.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/subagents_provider.dart';

import 'support/fake_platform_services.dart';

class _RunningAgentClient extends PcpClient {
  _RunningAgentClient() : super(port: 0, token: 'test');

  @override
  DaemonConnectionState get state => DaemonConnectionState.connected;

  @override
  Future<Map<String, dynamic>> listSessions({String? query, int? limit}) async => {'sessions': <dynamic>[]};

  @override
  Future<({List<Map<String, dynamic>> subagents, Map<String, dynamic> live})> getSubagentsWithLive(
    String sessionId,
  ) async {
    // The real daemon reads every child file, so its reply lands after the
    // app has read the output file.
    await Future<void>.delayed(_daemonLatency);
    return (
      subagents: [
        {
          'id': 'bg-1',
          'toolCallId': 'call-bg',
          'sessionId': 'child-1',
          'status': 'running',
          'output': '{"bash_n_rc": 0}',
        },
      ],
      live: const <String, dynamic>{},
    );
  }
}

const _daemonLatency = Duration(milliseconds: 500);

void main() {
  // Issue #145: the daemon's output and the raw output file both wrote
  // `output`, so the Agents pane flipped between them on every refresh.
  testWidgets('a running subagent keeps one output across refreshes', (tester) async {
    final files = FakeFileSystemService()..files['/tmp/bg-1.output'] = '{"isSidechain":true,"agentId":"bg-1"}';
    final client = _RunningAgentClient();
    final session = SessionStateNotifier('parent', null)
      ..state = const SessionState(
        sessionId: 'parent',
        cwd: '/repo',
        agentStatus: AgentStatus.settled,
        entries: [
          SessionEntry(
            id: 'launch',
            role: 'assistant',
            text: '',
            timestamp: 1000,
            toolCalls: [
              ToolExecutionState(
                toolCallId: 'call-bg',
                toolName: 'Agent',
                args: {'description': 'Build'},
                output: 'Agent started in background.\nAgent ID: bg-1\nType: worker\nOutput file: /tmp/bg-1.output',
              ),
            ],
          ),
        ],
      );
    final container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWithValue(client),
        fileSystemServiceProvider.overrideWithValue(files),
        sessionStateFamily('parent').overrideWith((ref) => session),
      ],
    );
    final subscription = container.listen(subagentsFamily('parent'), (_, _) {});
    // Before the daemon's first answer the launch receipt is all there is.
    await tester.pump(_daemonLatency * 2);

    final seen = <String>{};
    for (var step = 0; step < 60; step++) {
      await tester.pump(const Duration(milliseconds: 250));
      seen.add(container.read(subagentsFamily('parent')).single.output);
    }
    expect(seen, {'{"bash_n_rc": 0}'}, reason: 'Only the daemon output may be shown; the output file is a raw log');
    expect(container.read(subagentsFamily('parent')).single.childSessionId, 'child-1');

    subscription.close();
    container.dispose();
    client.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });
}
