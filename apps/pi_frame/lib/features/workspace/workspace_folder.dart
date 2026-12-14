import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/pcp_client.dart';
import '../../data/language/language_settings.dart';
import '../../ui/frame_icon_action.dart';
import 'branch_picker_dialog.dart' show worktreeFolderName;
import 'workspace_change_paths.dart';

/// The folder the repository and Git Changes panes show for a session (#176): null for the session folder, else
/// another worktree of its repository, by the path `workspace.listWorktrees` reports. Kept for the app's lifetime,
/// never saved.
final shownFolderProvider = StateProvider.family<String?, String>((ref, sessionId) => null);

/// The session folder and the other worktrees of its repository, session folder first. Empty when the daemon cannot
/// list them, so the panes then look as they do without worktrees.
final workspaceFoldersProvider = FutureProvider.autoDispose.family<List<WorkspaceFolderInfo>, String>((
  ref,
  sessionId,
) async {
  final client = ref.watch(pcpClientProvider);
  if (client == null) return const [];
  try {
    return await client.listWorktrees(sessionId);
  } catch (_) {
    return const [];
  }
});

/// The worktrees of the session's repository the agent wrote to in this session, by path, the most recent first.
final agentWorktreePathsProvider = Provider.autoDispose.family<List<String>, String>((ref, sessionId) {
  final folders = ref.watch(workspaceFoldersProvider(sessionId)).value ?? const <WorkspaceFolderInfo>[];
  final joined = ref.watch(
    sessionStateFamily(sessionId)
        .select((session) => agentWorktrees(session, folders).map((folder) => folder.path).join('\x00')),
  );
  return joined.isEmpty ? const [] : joined.split('\x00');
});

/// The agent worktree whose notice the user closed, per session; a later worktree brings the notice back.
final dismissedAgentWorktreeProvider = StateProvider.family<String?, String>((ref, sessionId) => null);

/// "Agent is working in `folder`" above the Git Changes list, when the agent's latest worktree is not the folder
/// shown (#176). **Show** switches both panes to it; the pane never switches by itself.
class AgentWorktreeNotice extends ConsumerWidget {
  const AgentWorktreeNotice({super.key, required this.sessionId, this.switchBlockedReason});

  final String sessionId;
  final String? switchBlockedReason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = ref.watch(agentWorktreePathsProvider(sessionId)).firstOrNull;
    final shown = ref.watch(shownFolderProvider(sessionId));
    final dismissed = ref.watch(dismissedAgentWorktreeProvider(sessionId));
    if (latest == null || latest == shown || latest == dismissed) return const SizedBox.shrink();

    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final blocked = switchBlockedReason != null;
    return Container(
      key: const ValueKey('agent-worktree-notice'),
      margin: const EdgeInsets.fromLTRB(FrameSpace.x3, 0, FrameSpace.x3, FrameSpace.x2),
      padding: const EdgeInsets.only(left: FrameSpace.x2),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        border: Border.all(color: tokens.info),
        borderRadius: BorderRadius.circular(tokens.radiusSm),
      ),
      child: Row(
        children: [
          Icon(FrameIcons.agent.regular, size: FrameSize.icon, color: tokens.info),
          const SizedBox(width: FrameSpace.x2),
          Expanded(
            child: Tooltip(
              message: latest,
              child: Text(
                strings.agentWorkingInWorktree(worktreeFolderName(latest)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.body.copyWith(color: tokens.textPrimary),
              ),
            ),
          ),
          Tooltip(
            message: switchBlockedReason ?? latest,
            child: TextButton(
              key: const ValueKey('agent-worktree-show'),
              onPressed: blocked ? null : () => ref.read(shownFolderProvider(sessionId).notifier).state = latest,
              child: Text(strings.agentWorktreeShowAction),
            ),
          ),
          FrameIconAction(
            key: const ValueKey('agent-worktree-dismiss'),
            tooltip: strings.agentWorktreeDismissTooltip,
            onPressed: () => ref.read(dismissedAgentWorktreeProvider(sessionId).notifier).state = latest,
            icon: FrameIcons.close,
          ),
        ],
      ),
    );
  }
}

/// The path row above a workspace pane's content, with the worktree picker beside it (#176).
///
/// [path] is the pane's own rendering of the shown folder's path. With no other worktree in the repository and the
/// session folder shown, the row is just [path]. Otherwise a picker lists the folders; while a worktree is shown, a
/// "Worktree" tag leads the row and a button returns to the session folder. [switchBlockedReason], when set, disables
/// switching (for example unsaved edits in the repository pane) and is the picker's tooltip.
class WorkspaceFolderBar extends ConsumerWidget {
  const WorkspaceFolderBar({super.key, required this.sessionId, required this.path, this.switchBlockedReason});

  final String sessionId;
  final Widget path;
  final String? switchBlockedReason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final folders = ref.watch(workspaceFoldersProvider(sessionId)).value ?? const <WorkspaceFolderInfo>[];
    final shown = ref.watch(shownFolderProvider(sessionId));
    final agentPaths = ref.watch(agentWorktreePathsProvider(sessionId));
    final hasOthers = folders.any((folder) => !folder.isSessionFolder);
    if (!hasOthers && shown == null) return path;

    final names = <String>{'session'};
    final repeated = <String>{};
    for (final folder in folders.where((f) => !f.isSessionFolder)) {
      final name = worktreeFolderName(folder.path);
      if (!names.add(name)) repeated.add(name);
    }

    String folderKey(WorkspaceFolderInfo folder) {
      if (folder.isSessionFolder) return 'session';
      final name = worktreeFolderName(folder.path);
      return repeated.contains(name) ? folder.path : name;
    }

    final blocked = switchBlockedReason != null;
    void show(String? folder) => ref.read(shownFolderProvider(sessionId).notifier).state = folder;

    return Row(
      children: [
        if (shown != null) ...[
          Container(
            key: const ValueKey('workspace-folder-worktree-tag'),
            padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x1, vertical: 1),
            decoration: BoxDecoration(
              border: Border.all(color: tokens.accent),
              borderRadius: BorderRadius.circular(tokens.radiusSm),
            ),
            child: Text(strings.worktreeShownTag, style: text.caption.copyWith(color: tokens.accent)),
          ),
          const SizedBox(width: FrameSpace.x2),
        ],
        Expanded(child: path),
        const SizedBox(width: FrameSpace.x1),
        FrameIconMenu<String>(
          key: const ValueKey('workspace-folder-picker'),
          icon: FrameIcons.tree,
          tooltip: switchBlockedReason ?? strings.worktreePickerTooltip,
          enabled: !blocked,
          selected: shown != null,
          initialValue: shown ?? folders.where((folder) => folder.isSessionFolder).firstOrNull?.path,
          onSelected: (path) {
            final folder = folders.where((folder) => folder.path == path).firstOrNull;
            show(folder == null || folder.isSessionFolder ? null : folder.path);
          },
          itemBuilder: (_) => [
            for (final folder in folders)
              FrameMenuItem<String>.custom(
                key: ValueKey('workspace-folder-${folderKey(folder)}'),
                value: folder.path,
                enabled: folder.state == WorktreeState.ok,
                child: _FolderMenuItem(
                  folder: folder,
                  showParent: repeated.contains(worktreeFolderName(folder.path)),
                  shown: folder.isSessionFolder ? shown == null : shown == folder.path,
                  agent: agentPaths.contains(folder.path),
                ),
              ),
          ],
        ),
        if (shown != null)
          FrameIconAction(
            key: const ValueKey('workspace-folder-back'),
            tooltip: switchBlockedReason ?? strings.worktreeBackToSessionFolder,
            onPressed: blocked ? null : () => show(null),
            icon: FrameIcons.caretLeft,
          ),
      ],
    );
  }
}

class _FolderMenuItem extends ConsumerWidget {
  const _FolderMenuItem({required this.showParent, required this.folder, required this.shown, required this.agent});

  final bool showParent;
  final WorkspaceFolderInfo folder;
  final bool shown;

  /// The agent wrote to this worktree in this session.
  final bool agent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final name = folder.isSessionFolder
        ? strings.worktreeSessionFolder
        : worktreeFolderName(folder.path, includeParent: showParent);
    final detail = switch (folder.state) {
      WorktreeState.ok => folder.branch ?? strings.worktreeDetached,
      WorktreeState.brokenLinks => strings.worktreeBrokenLinks,
      WorktreeState.missing => strings.worktreeMissing,
    };
    final icon = folder.isSessionFolder ? FrameIcons.folder : FrameIcons.gitBranch;
    return Tooltip(
      message: folder.path,
      child: Row(
        children: [
          Icon(
            icon.resolve(selected: shown),
            size: FrameMenuTokens.iconSize,
            color: shown ? tokens.accent : tokens.textMuted,
          ),
          const SizedBox(width: FrameMenuTokens.iconGap),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.body.copyWith(color: shown ? tokens.accent : tokens.textPrimary),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.caption.copyWith(
                    color: folder.state == WorktreeState.ok ? tokens.textMuted : tokens.warning,
                    fontFamily: folder.state == WorktreeState.ok && folder.branch != null
                        ? tokens.monoFontFamily
                        : null,
                  ),
                ),
              ],
            ),
          ),
          if (agent) ...[
            const SizedBox(width: FrameSpace.x2),
            Tooltip(
              message: strings.agentWorktreeMark,
              child: Icon(
                FrameIcons.agent.regular,
                key: ValueKey('workspace-folder-agent-${worktreeFolderName(folder.path)}'),
                size: FrameSize.icon,
                color: tokens.info,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
