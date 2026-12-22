import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/pcp_client.dart';
import '../../domain/session/agent_status.dart';
import '../../domain/session/session_state.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_workspace.dart';
import 'workspace_folder.dart';

bool sessionWritesBlocked(SessionState session) =>
    session.readOnly ||
    const {
      AgentStatus.working,
      AgentStatus.retrying,
      AgentStatus.compacting,
      AgentStatus.awaitingUser,
    }.contains(session.agentStatus);

class WorkspaceFileBuffer {
  final String content;
  final String savedContent;
  final String revision;
  const WorkspaceFileBuffer(this.content, this.savedContent, this.revision);
  bool get dirty => content != savedContent;
}

class RepositoryState {
  final String? rootPath;
  final List<Map<String, dynamic>> files;
  final String? selectedPath;
  final Map<String, WorkspaceFileBuffer> buffers;
  final Set<String> manualSavedPaths;
  final bool loading;
  final bool truncated;
  final String? error;
  const RepositoryState({
    this.rootPath,
    this.files = const [],
    this.selectedPath,
    this.buffers = const {},
    this.manualSavedPaths = const {},
    this.loading = false,
    this.truncated = false,
    this.error,
  });
  bool get dirty => buffers.values.any((buffer) => buffer.dirty);
}

final repositoryStateProvider = StateNotifierProvider.family<RepositoryController, RepositoryState, String>((
  ref,
  sessionId,
) {
  final controller = RepositoryController(
    sessionId,
    () => ref.read(pcpClientProvider),
    () => ref.read(appStringsProvider),
    () => ref.read(shownFolderProvider(sessionId)),
  );
  ref.listen<String?>(shownFolderProvider(sessionId), (prev, next) {
    if (prev != next) unawaited(controller.showFolder());
  });
  return controller;
});

class RepositoryController extends StateNotifier<RepositoryState> {
  RepositoryController(this.sessionId, this._readClient, [this._readStrings, this._readFolder])
    : super(const RepositoryState());
  final String sessionId;
  final PcpClient? Function() _readClient;
  final AppStrings Function()? _readStrings;

  /// The worktree the pane shows instead of the session folder, or null (#176).
  final String? Function()? _readFolder;
  String? get _folder => _readFolder?.call();

  /// Another folder is shown (#176): its file list replaces this one. The pane only offers the switch while no
  /// buffer is dirty, so dropping the buffers loses no edit.
  Future<void> showFolder() {
    _pendingFiles = null;
    state = const RepositoryState();
    return loadFiles();
  }

  RepositoryState get currentState => state;

  Future<void>? _pendingFiles;
  int _loadGeneration = 0;

  // Pane mounting and the session snapshot can both request the initial tree.
  Future<void> loadFiles() {
    final pending = _pendingFiles;
    if (pending != null) return pending;
    final generation = ++_loadGeneration;
    return _pendingFiles = _loadFiles(generation).whenComplete(() {
      if (_loadGeneration == generation) _pendingFiles = null;
    });
  }

  Future<void> _loadFiles(int generation) async {
    final client = _readClient();
    if (client == null) {
      state = RepositoryState(error: _readStrings?.call().daemonNotConnectedCapital ?? 'Daemon not connected');
      return;
    }
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: state.selectedPath,
      buffers: state.buffers,
      manualSavedPaths: state.manualSavedPaths,
      loading: true,
    );
    try {
      final result = await client.listWorkspaceFiles(sessionId, folder: _folder);
      if (!mounted || generation != _loadGeneration) return;
      final data = (result['data'] as Map<String, dynamic>?) ?? result;
      final files = (data['files'] as List? ?? []).cast<Map<String, dynamic>>();
      state = RepositoryState(
        rootPath: data['rootPath'] as String?,
        files: files,
        selectedPath: state.selectedPath,
        buffers: state.buffers,
        manualSavedPaths: state.manualSavedPaths,
        truncated: data['truncated'] == true,
      );
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      state = RepositoryState(
        rootPath: state.rootPath,
        files: state.files,
        selectedPath: state.selectedPath,
        buffers: state.buffers,
        manualSavedPaths: state.manualSavedPaths,
        error: error.toString(),
      );
    }
  }

  Future<void> selectFile(String path) async {
    final client = _readClient();
    final buffers = Map<String, WorkspaceFileBuffer>.of(state.buffers)
      ..removeWhere((existingPath, buffer) => existingPath != path && !buffer.dirty);
    final cached = buffers[path];
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: path,
      buffers: buffers,
      manualSavedPaths: state.manualSavedPaths,
      truncated: state.truncated,
    );
    if (cached != null || client == null) return;
    try {
      final result = await client.readWorkspaceFile(sessionId, path, folder: _folder);
      final data = (result['data'] as Map<String, dynamic>?) ?? result;
      final updatedBuffers = Map<String, WorkspaceFileBuffer>.of(state.buffers);
      updatedBuffers[path] = WorkspaceFileBuffer(
        data['content'] as String,
        data['content'] as String,
        data['revision'].toString(),
      );
      state = RepositoryState(
        rootPath: data['rootPath'] as String? ?? state.rootPath,
        files: state.files,
        selectedPath: state.selectedPath,
        buffers: updatedBuffers,
        manualSavedPaths: state.manualSavedPaths,
        truncated: state.truncated,
      );
    } catch (error) {
      state = RepositoryState(
        rootPath: state.rootPath,
        files: state.files,
        selectedPath: path,
        buffers: state.buffers,
        manualSavedPaths: state.manualSavedPaths,
        error: error.toString(),
        truncated: state.truncated,
      );
    }
  }

  /// Selects [path] as [selectFile] does, or leaves the pane as it was and returns why it cannot be read.
  /// The daemon applies its workspace access checks to the read.
  Future<String?> openFile(String path) async {
    if (_readClient() == null) return _readStrings?.call().daemonNotConnectedCapital ?? 'Daemon not connected';
    final before = state;
    await selectFile(path);
    final error = state.error;
    if (state.buffers.containsKey(path) || error == null) return null;
    state = before;
    return error;
  }

  void showFileList() {
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      buffers: state.buffers,
      manualSavedPaths: state.manualSavedPaths,
      truncated: state.truncated,
      error: state.error,
    );
  }

  void edit(String path, String content) {
    final current = state.buffers[path];
    if (current == null) return;
    final buffers = Map<String, WorkspaceFileBuffer>.of(state.buffers);
    buffers[path] = WorkspaceFileBuffer(content, current.savedContent, current.revision);
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: state.selectedPath,
      buffers: buffers,
      manualSavedPaths: state.manualSavedPaths,
      truncated: state.truncated,
    );
  }

  Future<void> save(String path, {String? revisionOverride}) async {
    final client = _readClient();
    final buffer = state.buffers[path];
    if (client == null || buffer == null) {
      throw StateError('File not available');
    }
    final content = buffer.content;
    final result = await client.saveWorkspaceFile(sessionId, {
      'path': path,
      'content': content,
      'revision': revisionOverride ?? buffer.revision,
    }, folder: _folder);
    final data = (result['data'] as Map<String, dynamic>?) ?? result;
    final buffers = Map<String, WorkspaceFileBuffer>.of(state.buffers);
    buffers[path] = WorkspaceFileBuffer(content, content, data['revision'].toString());
    final manualSavedPaths = Set<String>.of(state.manualSavedPaths)..add(path);
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: state.selectedPath,
      buffers: buffers,
      manualSavedPaths: manualSavedPaths,
      truncated: state.truncated,
    );
  }

  void clearManualSavedPaths(Iterable<String> paths) {
    final manualSavedPaths = Set<String>.of(state.manualSavedPaths)..removeAll(paths);
    if (manualSavedPaths.length == state.manualSavedPaths.length) return;
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: state.selectedPath,
      buffers: state.buffers,
      manualSavedPaths: manualSavedPaths,
      truncated: state.truncated,
    );
  }

  Future<({String content, String revision})> currentDisk(String path) async {
    final client = _readClient();
    if (client == null) throw StateError('Daemon not connected');
    final result = await client.readWorkspaceFile(sessionId, path, folder: _folder);
    final data = (result['data'] as Map<String, dynamic>?) ?? result;
    return (content: data['content'] as String, revision: data['revision'].toString());
  }

  void reload(String path, String content, String revision) {
    final buffers = Map<String, WorkspaceFileBuffer>.of(state.buffers);
    buffers[path] = WorkspaceFileBuffer(content, content, revision);
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: state.selectedPath,
      buffers: buffers,
      manualSavedPaths: state.manualSavedPaths,
      truncated: state.truncated,
    );
  }

  void discardDirty() {
    final buffers = Map<String, WorkspaceFileBuffer>.of(state.buffers);
    for (final entry in buffers.entries.toList()) {
      if (entry.value.dirty) {
        buffers[entry.key] = WorkspaceFileBuffer(
          entry.value.savedContent,
          entry.value.savedContent,
          entry.value.revision,
        );
      }
    }
    state = RepositoryState(
      rootPath: state.rootPath,
      files: state.files,
      selectedPath: state.selectedPath,
      buffers: buffers,
      manualSavedPaths: state.manualSavedPaths,
      truncated: state.truncated,
    );
  }
}
