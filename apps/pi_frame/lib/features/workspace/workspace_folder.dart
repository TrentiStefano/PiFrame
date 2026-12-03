import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/pcp_client.dart';
import '../../data/language/language_settings.dart';
import '../../ui/frame_icon_action.dart';
import 'branch_picker_dialog.dart' show worktreeFolderName;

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
    final hasOthers = folders.any((folder) => !folder.isSessionFolder);
    if (!hasOthers && shown == null) return path;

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
          onSelected: (path) {
            final folder = folders.where((folder) => folder.path == path).firstOrNull;
            show(folder == null || folder.isSessionFolder ? null : folder.path);
          },
          itemBuilder: (_) => [
            for (final folder in folders)
              PopupMenuItem<String>(
                key: ValueKey(
                  'workspace-folder-${folder.isSessionFolder ? 'session' : worktreeFolderName(folder.path)}',
                ),
                value: folder.path,
                enabled: folder.state == WorktreeState.ok,
                child: _FolderMenuItem(
                  folder: folder,
                  shown: folder.isSessionFolder ? shown == null : shown == folder.path,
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
  const _FolderMenuItem({required this.folder, required this.shown});

  final WorkspaceFolderInfo folder;
  final bool shown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final name = folder.isSessionFolder ? strings.worktreeSessionFolder : worktreeFolderName(folder.path);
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
            size: FrameSize.icon,
            color: shown ? tokens.accent : tokens.textMuted,
          ),
          const SizedBox(width: FrameSpace.x2),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.body.copyWith(color: shown ? tokens.accent : tokens.textPrimary),
            ),
          ),
          const SizedBox(width: FrameSpace.x2),
          Text(
            detail,
            style: text.caption.copyWith(
              color: folder.state == WorktreeState.ok ? tokens.textMuted : tokens.warning,
              fontFamily: folder.state == WorktreeState.ok && folder.branch != null ? tokens.monoFontFamily : null,
            ),
          ),
        ],
      ),
    );
  }
}
