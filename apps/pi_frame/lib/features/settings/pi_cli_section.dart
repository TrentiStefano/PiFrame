import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_settings.dart';
import '../../data/platform/host_environment_service.dart';
import '../../data/platform/link_service.dart';
import '../../data/platform/platform_environment.dart';
import '../../data/platform/process_service.dart';
import '../../data/update/pi_release_notes_service.dart';
import '../../data/update/startup_updates_provider.dart';

import 'mcp_servers_dialog.dart';
import '../transcript/rich_content.dart';
import '../../ui/frame_activity_indicator.dart';
import '../../ui/frame_section.dart';
import '../../ui/frame_snack_bar.dart';
import '../../ui/frame_status_tag.dart';
import '../../ui/motion.dart';
import 'sections/settings_common.dart';
import '../../ui/precision.dart';
import '../../ui/frame_icon_action.dart';

class PiCommandItem {
  final String label;
  final String command;
  final List<String> args;
  final String description;
  final IconData icon;

  /// The one command marked with the "Consigliato" tag.
  final bool isRecommended;

  const PiCommandItem({
    required this.label,
    required this.command,
    required this.args,
    required this.description,
    required this.icon,
    this.isRecommended = false,
  });
}

/// Content width at which the console moves to a right column.
const _piCliWideBreakpoint = 880.0;
const _piReleaseNotesMaxHeight = 260.0;
const _piReleasesUrl = 'https://github.com/earendil-works/pi/releases';

List<PiCommandItem> get kBuiltinPiCommands => getBuiltinPiCommands(const AppStrings(AppLanguage.defaultLanguage));

List<PiCommandItem> getBuiltinPiCommands(AppStrings strings) => [
  // Update All is the most used command, so it leads the list.
  PiCommandItem(
    label: strings.piCmdUpdateAllLabel,
    command: 'pi update --all',
    args: ['update', '--all'],
    description: strings.piCmdUpdateAllDesc,
    icon: FrameIcons.sparkle.regular,
  ),
  PiCommandItem(
    label: strings.piCmdUpdateCliLabel,
    command: 'pi update',
    args: ['update'],
    description: strings.piCmdUpdateCliDesc,
    icon: FrameIcons.arrowCircleDown.regular,
    isRecommended: true,
  ),
  PiCommandItem(
    label: strings.piCmdUpdateExtLabel,
    command: 'pi update --extensions',
    args: ['update', '--extensions'],
    description: strings.piCmdUpdateExtDesc,
    icon: FrameIcons.extension.regular,
  ),
  PiCommandItem(
    label: strings.piCmdUpdateModelsLabel,
    command: 'pi update --models',
    args: ['update', '--models'],
    description: strings.piCmdUpdateModelsDesc,
    icon: FrameIcons.thinking.regular,
  ),
  PiCommandItem(
    label: strings.piCmdListLabel,
    command: 'pi list',
    args: ['list'],
    description: strings.piCmdListDesc,
    icon: FrameIcons.listDashes.regular,
  ),
  PiCommandItem(
    label: strings.piCmdMcpListLabel,
    command: 'pi mcp list',
    args: ['mcp', 'list'],
    description: strings.piCmdMcpListDesc,
    icon: FrameIcons.network.regular,
  ),
  PiCommandItem(
    label: strings.piCmdModelsLabel,
    command: 'pi --list-models',
    args: ['--list-models'],
    description: strings.piCmdModelsDesc,
    icon: FrameIcons.viewRows.regular,
  ),
  PiCommandItem(
    label: strings.piCmdVersionLabel,
    command: 'pi --version',
    args: ['--version'],
    description: strings.piCmdVersionDesc,
    icon: FrameIcons.info.regular,
  ),
];

class PiCliSection extends ConsumerStatefulWidget {
  final FrameTokens tokens;
  final VoidCallback? onRecheck;
  final AppStrings? strings;
  final Future<void> Function()? onPackagesChanged;

  const PiCliSection({super.key, required this.tokens, this.onRecheck, this.strings, this.onPackagesChanged});

  @override
  ConsumerState<PiCliSection> createState() => _PiCliSectionState();
}

/// Narrowest MCP row that keeps its two buttons beside the text; below it the
/// buttons move under the description.
const double _kMcpRowInlineMinWidth = 420;

class _PiCliSectionState extends ConsumerState<PiCliSection> {
  AppStrings get _strings {
    if (widget.strings != null) return widget.strings!;
    try {
      return ProviderScope.containerOf(context, listen: false).read(appStringsProvider);
    } catch (_) {
      return const AppStrings(AppLanguage.defaultLanguage);
    }
  }

  final TextEditingController _customCmdController = TextEditingController();
  final ScrollController _logScrollController = ScrollController();
  final ScrollController _releaseNotesScrollController = ScrollController();

  bool _isExecuting = false;
  String? _currentCommand;
  String _consoleOutput = '';
  int? _exitCode;
  DateTime? _startTime;
  Duration? _executionDuration;
  RunningProcess? _activeProcess;

  @override
  void dispose() {
    _customCmdController.dispose();
    _logScrollController.dispose();
    _releaseNotesScrollController.dispose();
    _activeProcess?.kill();
    super.dispose();
  }

  /// Keeps the output console on screen: in the narrow layout it sits below
  /// the commands, so a running command scrolls it into view.
  final GlobalKey _consoleKey = GlobalKey();

  void _revealConsole() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _consoleKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, duration: FrameMotion.small, curve: FrameMotion.enterCurve);
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScrollController.hasClients) {
        _logScrollController.animateTo(
          _logScrollController.position.maxScrollExtent,
          duration: FrameMotion.small,
          curve: FrameMotion.enterCurve,
        );
      }
    });
  }

  Future<void> _executeCommand(String displayCmd, List<String> args) async {
    if (_isExecuting) return;
    // Shell commands run on the host only; the browser cannot spawn processes.
    if (kIsWeb) {
      setState(() {
        _consoleOutput = _strings.piCliDesktopOnly;
        _exitCode = -1;
      });
      return;
    }

    setState(() {
      _isExecuting = true;
      _currentCommand = displayCmd;
      _consoleOutput = '\$ $displayCmd\n';
      _exitCode = null;
      _startTime = DateTime.now();
      _executionDuration = null;
    });
    _revealConsole();

    try {
      final RunningProcess process;
      final processes = ref.read(processServiceProvider);
      final piExe = PlatformEnvironment.findExecutable('pi');
      if (ref.read(hostEnvironmentServiceProvider).isWindows) {
        process = await processes.start('cmd.exe', ['/c', piExe ?? 'pi', ...args], runInShell: true);
      } else {
        if (piExe != null) {
          process = await processes.start(piExe, args, runInShell: false);
        } else {
          process = await processes.start('pi', args, runInShell: true);
        }
      }

      _activeProcess = process;

      final stdoutDone = process.stdout.transform(utf8.decoder).forEach((data) {
        if (!mounted) return;
        setState(() {
          _consoleOutput += data;
        });
        _scrollToBottom();
      });

      final stderrDone = process.stderr.transform(utf8.decoder).forEach((data) {
        if (!mounted) return;
        setState(() {
          _consoleOutput += data;
        });
        _scrollToBottom();
      });

      final code = await process.exitCode;
      await Future.wait([stdoutDone, stderrDone]);

      if (!mounted) return;
      final duration = _startTime != null ? DateTime.now().difference(_startTime!) : null;

      setState(() {
        _exitCode = code;
        _isExecuting = false;
        _activeProcess = null;
        _executionDuration = duration;
        _consoleOutput += _strings.piCliProcessCompleted(code, duration?.inMilliseconds ?? 0);
      });
      _scrollToBottom();
      if (args.isNotEmpty && const {'install', 'update', 'remove'}.contains(args.first)) {
        await widget.onPackagesChanged?.call();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExecuting = false;
        _activeProcess = null;
        _exitCode = -1;
        _consoleOutput += _strings.piCliExecutionError(e);
      });
      _scrollToBottom();
    }
  }

  void _runCustomCommand() {
    final raw = _customCmdController.text.trim();
    if (raw.isEmpty) return;

    final parts = raw.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return;

    final display = 'pi $raw';
    unawaited(_executeCommand(display, parts));
  }

  void _copyConsoleOutput() {
    if (_consoleOutput.isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: _consoleOutput)));
    FrameSnackBar.show(context, message: _strings.piCliOutputCopiedSnackBar, duration: const Duration(seconds: 2));
  }

  void _clearConsoleOutput() {
    setState(() {
      _consoleOutput = '';
      _currentCommand = null;
      _exitCode = null;
      _executionDuration = null;
    });
  }

  void _cancelActiveProcess() {
    if (_activeProcess != null) {
      _activeProcess!.kill();
      setState(() {
        _consoleOutput += _strings.piCliCommandCancelled;
        _isExecuting = false;
        _activeProcess = null;
      });
      _scrollToBottom();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final strings = _strings;
    final text = FrameText.of(context);
    final commands = getBuiltinPiCommands(strings);
    final isWeb = kIsWeb || ref.read(hostEnvironmentServiceProvider).isWeb;
    final updateState = ref.watch(startupUpdatesProvider);
    final releaseNotesSection = (!isWeb && updateState.piHasUpdate && updateState.latestPiVersion != null)
        ? _buildReleaseNotesSection(tokens, text, strings, updateState.currentPiVersion, updateState.latestPiVersion!)
        : null;

    final title = Row(
      children: [
        Icon(FrameIcons.terminalWindow.regular, color: tokens.accent, size: FrameSize.iconLg),
        const SizedBox(width: FrameSpace.x3),
        Text(strings.piCliTitle, style: text.title.copyWith(color: tokens.textPrimary)),
      ],
    );

    final commandsSection = FrameSection(
      title: strings.piCliFastCommands,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final cmd in commands) _buildActionRow(tokens, cmd, strings)],
      ),
    );

    final customSection = FrameSection(
      title: strings.piCliCustomCmdHeader,
      child: Row(
        children: [
          Expanded(
            child: buildSettingsFieldBox(
              tokens,
              Row(
                children: [
                  Text(
                    'pi ',
                    style: text.mono.copyWith(color: tokens.accent, fontWeight: FontWeight.w700),
                  ),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('pi-cli-custom-command-field'),
                      controller: _customCmdController,
                      enabled: !_isExecuting,
                      style: text.mono.copyWith(color: tokens.textPrimary),
                      decoration: InputDecoration(
                        hintText: strings.piCliCustomCmdHint,
                        hintStyle: text.caption.copyWith(color: tokens.textMuted),
                        // The surrounding box draws the one border; the
                        // field's own states must not add another.
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onSubmitted: (_) => _runCustomCommand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: FrameSpace.x2),
          PressFeedback(
            enabled: (_isExecuting ? null : _runCustomCommand) != null,
            child: OutlinedButton.icon(
              key: const ValueKey('pi-cli-custom-run-btn'),
              style: _outlinedRunStyle(tokens),
              onPressed: _isExecuting ? null : _runCustomCommand,
              icon: Icon(FrameIcons.play.regular, size: FrameSize.icon),
              label: Text(strings.piCliRunBtn),
            ),
          ),
        ],
      ),
    );

    final consoleSection = FrameSection(
      key: _consoleKey,
      title: strings.piCliConsoleOutputHeader,
      child: Column(
        // Stretch, not start: the output box must span the card, not shrink to its text.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildConsoleToolbar(tokens, text, strings),
          const SizedBox(height: FrameSpace.x2),
          Container(
            key: const ValueKey('pi-cli-console'),
            height: 480,
            decoration: BoxDecoration(
              color: tokens.chassis,
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(color: tokens.borderStrong),
            ),
            child: _consoleOutput.isEmpty && !_isExecuting
                ? Center(
                    child: Text(
                      strings.piCliEmptyOutput,
                      textAlign: TextAlign.center,
                      style: text.caption.copyWith(color: tokens.textMuted),
                    ),
                  )
                : Scrollbar(
                    controller: _logScrollController,
                    child: SingleChildScrollView(
                      controller: _logScrollController,
                      padding: const EdgeInsets.all(FrameSpace.x3),
                      child: SelectableText(
                        _consoleOutput,
                        style: text.mono.copyWith(color: tokens.displayText, height: 1.4),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );

    // System verification footer: flat, no second border level.
    final footer = Row(
      children: [
        Icon(FrameIcons.success.regular, size: FrameSize.icon, color: tokens.success),
        const SizedBox(width: FrameSpace.x3),
        Expanded(
          child: Text(strings.piCliSystemPathNotice, style: text.caption.copyWith(color: tokens.textMuted)),
        ),
        if (widget.onRecheck != null)
          PressFeedback(
            enabled: (widget.onRecheck) != null,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, FrameSize.rowForm)),
              onPressed: widget.onRecheck,
              child: Text(strings.piCliRecheckBtn),
            ),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= _piCliWideBreakpoint) {
          // Wide: commands on the left, the console in a right column starting at the same height as quick commands.
          return ListView(
            padding: const EdgeInsets.all(FrameSpace.x6),
            children: [
              title,
              const SizedBox(height: FrameSpace.x6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        commandsSection,
                        const SizedBox(height: FrameSpace.x6),
                        customSection,
                        const SizedBox(height: FrameSpace.x6),
                        footer,
                      ],
                    ),
                  ),
                  const SizedBox(width: FrameSpace.x6),
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        consoleSection,
                        if (releaseNotesSection != null) ...[
                          const SizedBox(height: FrameSpace.x6),
                          releaseNotesSection,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          );
        }
        return ListView(
          padding: const EdgeInsets.all(FrameSpace.x6),
          children: [
            title,
            const SizedBox(height: FrameSpace.x6),
            commandsSection,
            const SizedBox(height: FrameSpace.x6),
            customSection,
            const SizedBox(height: FrameSpace.x6),
            consoleSection,
            if (releaseNotesSection != null) ...[const SizedBox(height: FrameSpace.x6), releaseNotesSection],
            const SizedBox(height: FrameSpace.x6),
            footer,
          ],
        );
      },
    );
  }

  Widget _buildReleaseNotesSection(
    FrameTokens tokens,
    FrameText text,
    AppStrings strings,
    String? currentVersion,
    String latestVersion,
  ) {
    final notesQuery = PiReleaseNotesQuery(currentVersion: currentVersion, latestVersion: latestVersion);
    final notesAsync = ref.watch(piReleaseNotesProvider(notesQuery));

    return FrameSection(
      key: const ValueKey('pi-cli-release-notes-card'),
      title: strings.piCliReleaseNotesTitle(currentVersion, latestVersion),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          notesAsync.when(
            loading: () => Row(
              children: [
                FrameActivityIndicator(size: FrameSize.icon, strokeWidth: 2, color: tokens.accent),
                const SizedBox(width: FrameSpace.x2),
                Text(strings.piCliReleaseNotesLoading, style: text.caption.copyWith(color: tokens.textMuted)),
              ],
            ),
            error: (_, _) => Row(
              children: [
                Expanded(
                  child: Text(
                    strings.piCliReleaseNotesUnavailable,
                    style: text.caption.copyWith(color: tokens.textMuted),
                  ),
                ),
                const SizedBox(width: FrameSpace.x2),
                OutlinedButton(
                  key: const ValueKey('pi-cli-release-notes-retry'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.textPrimary,
                    side: BorderSide(color: tokens.borderStrong),
                    minimumSize: const Size(0, FrameSize.hitMin),
                  ),
                  onPressed: () => ref.invalidate(piReleaseNotesProvider(notesQuery)),
                  child: Text(strings.retryAction),
                ),
              ],
            ),
            data: (markdown) => ConstrainedBox(
              key: const ValueKey('pi-cli-release-notes-scroll'),
              constraints: const BoxConstraints(maxHeight: _piReleaseNotesMaxHeight),
              child: Scrollbar(
                controller: _releaseNotesScrollController,
                child: SingleChildScrollView(
                  controller: _releaseNotesScrollController,
                  child: RichContent(text: markdown, textColor: tokens.textSecondary),
                ),
              ),
            ),
          ),
          const SizedBox(height: FrameSpace.x2),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const ValueKey('pi-cli-release-notes-external-link'),
              onPressed: () => unawaited(ref.read(linkServiceProvider).openExternal(Uri.parse(_piReleasesUrl))),
              icon: Icon(FrameIcons.link.regular, size: FrameSize.icon),
              label: Text(strings.piCliReleaseNotesOpenBtn),
            ),
          ),
        ],
      ),
    );
  }

  /// One style for every "Run" button: outlined, neutral border.
  ButtonStyle _outlinedRunStyle(FrameTokens tokens) => OutlinedButton.styleFrom(
    foregroundColor: tokens.accent,
    side: BorderSide(color: tokens.borderStrong),
    minimumSize: const Size(0, FrameSize.hitMin),
  );

  Widget _buildConsoleToolbar(FrameTokens tokens, FrameText text, AppStrings strings) {
    return Row(
      children: [
        if (_isExecuting) ...[
          FrameActivityIndicator(size: FrameSize.icon - FrameSpace.x1, strokeWidth: 2, color: tokens.accent),
          const SizedBox(width: FrameSpace.x2),
          Flexible(
            child: Text(
              strings.piCliRunningNotice(_currentCommand ?? ''),
              overflow: TextOverflow.ellipsis,
              style: text.caption.copyWith(color: tokens.accent),
            ),
          ),
          const Spacer(),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: tokens.danger),
            onPressed: _cancelActiveProcess,
            icon: Icon(FrameIcons.stop.regular, size: FrameSize.icon),
            label: Text(strings.piCliStopBtn),
          ),
        ] else ...[
          if (_exitCode != null)
            FrameStatusTag(
              key: const ValueKey('pi-cli-exit-status'),
              label: _exitCode == 0 ? strings.piCliSuccessCode : strings.piCliExitCode(_exitCode!),
              tone: _exitCode == 0 ? FrameStatusTone.success : FrameStatusTone.danger,
            ),
          if (_executionDuration != null) ...[
            const SizedBox(width: FrameSpace.x2),
            Text(
              '${(_executionDuration!.inMilliseconds / 1000).toStringAsFixed(2)}s',
              style: text.caption.copyWith(color: tokens.textMuted),
            ),
          ],
          const Spacer(),
        ],
        if (_consoleOutput.isNotEmpty) ...[
          FrameIconAction(
            icon: FrameIcons.copy,
            tooltip: strings.piCliCopyOutputTooltip,
            onPressed: _copyConsoleOutput,
          ),
          FrameIconAction(
            icon: FrameIcons.clearAll,
            tooltip: strings.piCliClearOutputTooltip,
            onPressed: _clearConsoleOutput,
          ),
        ],
      ],
    );
  }

  Widget _buildActionRow(FrameTokens tokens, PiCommandItem item, AppStrings strings) {
    final text = FrameText.of(context);
    final isRunning = _currentCommand == item.command && _isExecuting;
    final isMcpRow = item.command == 'pi mcp list';

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(item.label, style: text.label.copyWith(color: tokens.textPrimary)),
            ),
            if (item.isRecommended) ...[
              const SizedBox(width: FrameSpace.x2),
              FrameStatusTag(
                key: const ValueKey('pi-cli-recommended-tag'),
                label: strings.piCliRecommendedTag,
                tone: FrameStatusTone.info,
              ),
            ],
          ],
        ),
        Text(item.command, style: text.mono.copyWith(color: tokens.textMuted)),
        Text(item.description, style: text.caption.copyWith(color: tokens.textMuted)),
      ],
    );

    final buttons = <Widget>[
      if (isMcpRow) ...[
        PressFeedback(
          child: OutlinedButton(
            key: const ValueKey('btn-manage-mcp-servers'),
            style: OutlinedButton.styleFrom(
              foregroundColor: tokens.textPrimary,
              side: BorderSide(color: tokens.borderStrong),
              minimumSize: const Size(0, FrameSize.hitMin),
            ),
            onPressed: () => McpServersDialog.show(context, tokens, strings: strings),
            child: Text(strings.piCliManageMcpBtn),
          ),
        ),
        const SizedBox(width: FrameSpace.x2),
      ],
      PressFeedback(
        child: OutlinedButton.icon(
          key: ValueKey('pi-cli-run-${item.command.replaceAll(' ', '-')}'),
          style: _outlinedRunStyle(tokens),
          onPressed: _isExecuting ? null : () => _executeCommand(item.command, item.args),
          icon: isRunning
              ? FrameActivityIndicator(size: FrameSize.icon, strokeWidth: 2, color: tokens.accent)
              : Icon(FrameIcons.play.regular, size: FrameSize.icon),
          label: Text(isRunning ? strings.piCliInProgress : strings.piCliRunBtn),
        ),
      ),
    ];

    Widget inline() => Row(
      children: [
        Icon(item.icon, size: FrameSize.icon, color: tokens.textSecondary),
        const SizedBox(width: FrameSpace.x3),
        Expanded(child: info),
        const SizedBox(width: FrameSpace.x2),
        ...buttons,
      ],
    );

    // The MCP row carries two buttons. In a narrow card they would squeeze the
    // text to a sliver (or overflow), so they move to their own line below it.
    final rowContent = !isMcpRow
        ? inline()
        : LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= _kMcpRowInlineMinWidth) {
                return inline();
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(item.icon, size: FrameSize.icon, color: tokens.textSecondary),
                      const SizedBox(width: FrameSpace.x3),
                      Expanded(child: info),
                    ],
                  ),
                  const SizedBox(height: FrameSpace.x2),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: buttons),
                ],
              );
            },
          );

    if (isMcpRow) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: FrameSpace.x1),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(color: tokens.border),
        ),
        child: Material(
          key: const ValueKey('pi-cli-card-pi-mcp-list'),
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          child: Tooltip(
            message: strings.piCliMcpCardTooltip,
            child: InkWell(
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              onTap: () => McpServersDialog.show(context, tokens, strings: strings),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x3, vertical: FrameSpace.x2),
                child: rowContent,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FrameSpace.x2),
      child: rowContent,
    );
  }
}
