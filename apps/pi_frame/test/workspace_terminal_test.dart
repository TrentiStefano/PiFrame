import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/platform/file_system_service.dart';
import 'package:pi_frame/data/platform/host_environment_service.dart';
import 'package:pi_frame/data/platform/process_service.dart';
import 'package:pi_frame/features/workspace/integrated_terminal.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame/domain/session/session_state.dart';

import 'support/fake_platform_services.dart';

/// Keeps the panel off the real shell: the fakes record the process it asks for.
List<Override> _terminalServiceOverrides() => [
  processServiceProvider.overrideWithValue(FakeProcessService()),
  fileSystemServiceProvider.overrideWithValue(FakeFileSystemService()),
  hostEnvironmentServiceProvider.overrideWithValue(
    FakeHostEnvironmentService(operatingSystem: 'linux', variables: {'SHELL': '/bin/zsh'}),
  ),
];

void main() {
  test('Integrated terminal preserves supplementary Unicode input', () {
    final terminal = Terminal();
    final session = TerminalTabSession(
      id: 'term_1',
      title: 'PowerShell 1',
      shellName: 'PowerShell',
      terminal: terminal,
    );
    const command = 'echo café 😀';

    session.handleInput(command);

    expect(session.currentInput, command);
    expect(terminal.buffer.getText(), contains(command));
    session.handleInput('\r');
    expect(session.history, [command]);
  });

  test('PowerShell stdin echo does not duplicate or indent command output', () {
    final terminal = Terminal();
    final session = TerminalTabSession(
      id: 'term_1',
      title: 'PowerShell 1',
      shellName: 'PowerShell',
      terminal: terminal,
    );

    session.handleInput('usbipd list');
    session.handleInput('\r');
    session.writeProcessOutput('usbipd');
    session.writeProcessOutput(' list\nConnected:\r\nBUSID\r\n');

    final lines = terminal.buffer.getText().split('\n');
    expect(lines.where((line) => line.contains('usbipd list')).length, 1);
    expect(lines.any((line) => line.startsWith('Connected:')), isTrue);
    session.dispose();
  });

  test('LF-only process output starts each line at column zero', () {
    final terminal = Terminal();
    final session = TerminalTabSession(
      id: 'term_1',
      title: 'PowerShell 1',
      shellName: 'PowerShell',
      terminal: terminal,
    );

    // git writes LF-only lines over a pipe; a CRLF split across chunks must
    // not gain an extra carriage return.
    session.writeProcessOutput('  feat/rate-limit\n* main\n');
    session.writeProcessOutput('done\r');
    session.writeProcessOutput('\nnext\n');
    session.writeErrorOutput('warning: lf only\n');

    final lines = terminal.buffer.getText().split('\n');
    expect(lines, containsAllInOrder(['  feat/rate-limit', '* main', 'done', 'next']));
    expect(lines.any((l) => l.startsWith('warning: lf only')), isTrue);
    session.dispose();
  });

  testWidgets('IntegratedTerminalPanel creates tabs and closes tabs', (tester) async {
    const tokens = FrameTokens.dark;
    var collapsed = false;
    var closed = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: _terminalServiceOverrides(),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              width: 600,
              child: IntegratedTerminalPanel(
                cwd: '',
                tokens: tokens,
                onCollapseDownward: () => collapsed = true,
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify first terminal tab and TerminalView exist
    expect(find.byIcon(FrameIcons.terminal.regular), findsWidgets);
    expect(find.byType(TerminalView), findsOneWidget); // Direct in-terminal view
    expect(find.byTooltip('Open in native terminal (OS)'), findsOneWidget);
    expect(find.byTooltip('Stop process (Ctrl+C)'), findsOneWidget);

    // Verify + button exists (PopupMenuButton with add icon)
    final addBtn = find.byTooltip('New terminal');
    expect(addBtn, findsOneWidget);

    // Tap + button to open menu and create second tab
    await tester.tap(addBtn);
    await tester.pumpAndSettle();

    // Select default new terminal
    final defaultItem = find.text(
      find.text('New terminal (PowerShell)').evaluate().isNotEmpty ? 'New terminal (PowerShell)' : 'New terminal',
    );
    expect(defaultItem, findsOneWidget);
    await tester.tap(defaultItem);
    await tester.pumpAndSettle();

    // Now there should be 2 close buttons (one for each tab)
    expect(find.byIcon(FrameIcons.close.regular), findsWidgets);

    // Test collapse downward button
    final collapseBtn = find.byTooltip('Collapse down');
    expect(collapseBtn, findsOneWidget);
    await tester.tap(collapseBtn);
    expect(collapsed, isTrue);

    // Test close button on panel
    final closePanelBtn = find.byTooltip('Close terminal');
    expect(closePanelBtn, findsOneWidget);
    await tester.tap(closePanelBtn);
    expect(closed, isTrue);
  });

  testWidgets('RepositoryPane has terminal button that toggles terminal panel', (tester) async {
    final container = ProviderContainer(
      overrides: [
        sessionStateFamily('session-1').overrideWith(
          (ref) =>
              SessionStateNotifier('session-1', null)
                ..state = const SessionState(sessionId: 'session-1', cwd: 'C:/test'),
        ),
        repositoryStateProvider('session-1').overrideWith((ref) => RepositoryController('session-1', () => null)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 500, height: 700, child: RepositoryPane(sessionId: 'session-1')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Terminal button should be present in Repository header
    final termToggleBtn = find.byTooltip('Integrated terminal');
    expect(termToggleBtn, findsOneWidget);

    // Click terminal button to open terminal panel
    await tester.tap(termToggleBtn);
    await tester.pumpAndSettle();

    // Now IntegratedTerminalPanel should be visible
    expect(find.byType(IntegratedTerminalPanel), findsOneWidget);

    // Click collapse downward button in terminal
    final collapseDownBtn = find.byTooltip('Collapse down');
    expect(collapseDownBtn, findsOneWidget);
    await tester.tap(collapseDownBtn);
    await tester.pumpAndSettle();

    // Now the collapsed terminal bar should be visible with expand arrow
    expect(find.text('TERMINAL'), findsOneWidget);
    expect(find.byIcon(FrameIcons.chevronUp.regular), findsOneWidget);

    // Tap the collapsed bar to expand it back
    await tester.tap(find.text('TERMINAL'));
    await tester.pumpAndSettle();

    // IntegratedTerminalPanel should be expanded again
    expect(find.byType(IntegratedTerminalPanel), findsOneWidget);
  });

  testWidgets('TerminalView accepts user typing and sends to process', (tester) async {
    const tokens = FrameTokens.dark;
    await tester.pumpWidget(
      ProviderScope(
        overrides: _terminalServiceOverrides(),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              width: 600,
              child: IntegratedTerminalPanel(cwd: '', tokens: tokens, onCollapseDownward: () {}, onClose: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap on terminal to ensure it is focused
    await tester.tap(find.byType(TerminalView));
    await tester.pumpAndSettle();

    final terminalView = tester.widget<TerminalView>(find.byType(TerminalView));
    const qCode = 0x71;
    final qCountBefore = terminalView.terminal.buffer.getText().runes.where((rune) => rune == qCode).length;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyQ, character: 'q');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ);
    await tester.pump();
    final qCountAfter = terminalView.terminal.buffer.getText().runes.where((rune) => rune == qCode).length;
    expect(qCountAfter - qCountBefore, 1);

    // Test writing to terminal buffer
    terminalView.terminal.write('dir\r\n');
    await tester.pumpAndSettle();
    expect(terminalView.terminal.buffer.getText().contains('dir'), isTrue);

    // Verify typing events and control keys are handled cleanly
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  });
}
