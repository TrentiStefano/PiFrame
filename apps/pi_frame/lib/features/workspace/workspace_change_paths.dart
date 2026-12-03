import '../../data/daemon/pcp_client.dart';
import '../../domain/session/session_state.dart';

const _backslash = r'\';

/// The paths the agent wrote or edited in this session, relative to [root] (the session folder by default, or the
/// worktree the Git Changes pane shows, #176). Paths outside [root] are left out.
Set<String> piTouchedPaths(SessionState session, {String? root}) {
  final paths = <String>{};
  final base = (root ?? session.cwd).replaceAll(_backslash, '/').replaceFirst(RegExp(r'/$'), '');
  final rootPrefix = '$base/';
  final relativeCounts = root == null || _sameFolderKey(root) == _sameFolderKey(session.cwd);
  for (final rawPath in _agentWritePaths(session)) {
    final candidate = rawPath.replaceAll(_backslash, '/');
    if (candidate.toLowerCase().startsWith(rootPrefix.toLowerCase())) {
      paths.add(candidate.substring(rootPrefix.length));
    } else if (relativeCounts && !_isAbsolute(candidate)) {
      // A relative path is relative to the session folder, where the agent runs.
      paths.add(candidate.replaceFirst(RegExp(r'^\./'), ''));
    }
  }
  return paths;
}

/// The worktrees among [folders] that the agent wrote or edited files in during this session, the most recent write
/// first (#176). A path belongs to the deepest folder that contains it, so a worktree nested in the session folder
/// counts as itself; writes in the session folder count for none.
List<WorkspaceFolderInfo> agentWorktrees(SessionState session, List<WorkspaceFolderInfo> folders) {
  if (folders.length < 2) return const [];
  final sessionKey = _sameFolderKey(session.cwd);
  final keyed = [for (final folder in folders) (folder: folder, keys: _folderKeys(folder.path))];
  final lastWrite = <WorkspaceFolderInfo, int>{};
  var index = 0;
  for (final rawPath in _agentWritePaths(session)) {
    index++;
    final path = _isAbsolute(rawPath.replaceAll(_backslash, '/'))
        ? _sameFolderKey(rawPath)
        : _sameFolderKey('$sessionKey/${rawPath.replaceAll(_backslash, '/').replaceFirst(RegExp(r'^\./'), '')}');
    WorkspaceFolderInfo? owner;
    var ownerLength = -1;
    for (final entry in keyed) {
      for (final key in entry.keys) {
        if ((path == key || path.startsWith('$key/')) && key.length > ownerLength) {
          owner = entry.folder;
          ownerLength = key.length;
        }
      }
    }
    if (owner != null && !owner.isSessionFolder) lastWrite[owner] = index;
  }
  final found = lastWrite.keys.toList()..sort((a, b) => lastWrite[b]!.compareTo(lastWrite[a]!));
  return found;
}

/// The `path` argument of each successful write and edit tool call, in the order the agent made them.
Iterable<String> _agentWritePaths(SessionState session) sync* {
  final tools = [...session.entries.expand((entry) => entry.toolCalls), ...session.activeToolCalls.values];
  for (final tool in tools) {
    if (!const {'write', 'edit'}.contains(tool.toolName.toLowerCase()) || tool.isError) continue;
    final rawPath = tool.args['path']?.toString();
    if (rawPath != null && rawPath.isNotEmpty) yield rawPath;
  }
}

bool _isAbsolute(String path) => path.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(path);

/// [path] with forward slashes, no trailing slash, `.` and `..` segments resolved, and lower case on Windows-style
/// paths (a drive letter or a UNC share), whose folders compare without case.
String _sameFolderKey(String path) {
  var value = path.replaceAll(_backslash, '/');
  final unc = value.startsWith('//');
  final segments = <String>[];
  for (final segment in value.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (segments.isNotEmpty) segments.removeLast();
      continue;
    }
    segments.add(segment);
  }
  value = '${unc ? '//' : (value.startsWith('/') ? '/' : '')}${segments.join('/')}';
  final windows = unc || RegExp(r'^[a-zA-Z]:').hasMatch(value);
  return windows ? value.toLowerCase() : value;
}

/// The forms a folder's path can take in the agent's tool calls: as listed, and for a WSL folder reached through
/// `\wsl.localhost\<distro>` or `\wsl$\<distro>`, also its Linux path.
List<String> _folderKeys(String folder) {
  final key = _sameFolderKey(folder);
  final wsl = RegExp(r'^//(wsl\.localhost|wsl\$)/[^/]+(/.*)?$').firstMatch(folder.replaceAll(_backslash, '/'));
  final linux = wsl == null ? null : _sameFolderKey(wsl.group(2) ?? '/');
  return [key, ?linux];
}
