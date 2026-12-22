import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Companion panes shown beside the chat in the workspace.
enum WorkspacePane { chat, repository, git }

/// One request to bring [pane] on screen. Each request is its own instance, so asking twice asks twice.
class PaneReveal {
  PaneReveal(this.pane);

  final WorkspacePane pane;
}

/// The pane something outside the shell asked to see. The shell shows it.
final revealPaneProvider = StateProvider<PaneReveal?>((ref) => null);
