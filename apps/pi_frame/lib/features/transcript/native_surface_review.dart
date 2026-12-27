import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_component_state.dart';
import '../../domain/session/surface_review.dart';
import '../../ui/code/diff_block.dart';
import '../../ui/code/file_icon.dart';
import '../../ui/frame_focus.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_middle_ellipsis.dart';
import '../../ui/frame_snack_bar.dart';
import '../../ui/frame_status_tag.dart';
import '../workspace/repository_state.dart';
import '../workspace/workspace_pane.dart';
import 'native_surface_view_state.dart';

/// Shows a workspace file in the Files pane, through the daemon's usual access checks.
Future<void> openSurfaceFile(BuildContext context, WidgetRef ref, String sessionId, String path) async {
  final strings = ref.read(appStringsProvider);
  final reveal = ref.read(revealPaneProvider.notifier);
  final error = await ref.read(repositoryStateProvider(sessionId).notifier).openFile(path);
  if (error == null) {
    reveal.state = PaneReveal(WorkspacePane.repository);
  } else if (context.mounted) {
    FrameSnackBar.show(context, message: strings.surfaceFileUnavailable(path, error), isError: true);
  }
}

/// The folders a reader toggled and the files they selected, by path.
class SurfaceFileTreeState extends SurfaceComponentState {
  final toggled = <String>{};
  final selected = <String>{};

  @override
  bool get isPristine => toggled.isEmpty && selected.isEmpty;

  @override
  SurfaceFileTreeState copy() => SurfaceFileTreeState()
    ..toggled.addAll(toggled)
    ..selected.addAll(selected);
}

class _Folder {
  final folders = <String, _Folder>{};
  final files = <String, SurfaceTreeFile>{};
}

/// A tree above this size starts with its folders closed.
const _openTreeFiles = 30;

/// Deeper folders keep this indent, so names stay readable in a narrow pane.
const _maxIndent = 6;

class NativeSurfaceFileTree extends ConsumerWidget {
  const NativeSurfaceFileTree({super.key, required this.tree, required this.view});

  final SurfaceFileTree tree;
  final NativeSurfaceViewState view;

  SurfaceFileTreeState get _state => view.component(tree.id, SurfaceFileTreeState.new);

  _Folder _root() {
    final root = _Folder();
    for (final file in tree.files) {
      final parts = file.path.split('/');
      var folder = root;
      for (final part in parts.take(parts.length - 1)) {
        folder = folder.folders.putIfAbsent(part, _Folder.new);
      }
      folder.files[parts.last] = file;
    }
    return root;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final state = _state;
    // A revision can drop files that were selected.
    final paths = {for (final file in tree.files) file.path};
    state.selected.removeWhere((path) => !paths.contains(path));
    final rows = <Widget>[];

    Widget row(int depth, Widget child) => Padding(
      padding: EdgeInsetsDirectional.only(start: FrameSpace.x4 * depth.clamp(0, _maxIndent)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: FrameSize.rowList),
        child: child,
      ),
    );

    void add(_Folder folder, String prefix, int depth) {
      for (final name in folder.folders.keys.toList()..sort()) {
        final path = '$prefix$name';
        // Small trees start open and large ones closed; a tap flips either.
        final open = (tree.files.length <= _openTreeFiles) != state.toggled.contains(path);
        rows.add(
          row(
            depth,
            Semantics(
              button: true,
              expanded: open,
              child: FrameFocusRing(
                child: InkWell(
                  key: ValueKey('surface-tree-${tree.id}-folder-$path'),
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  onTap: () => view.change(() {
                    if (!state.toggled.add(path)) state.toggled.remove(path);
                  }),
                  child: Row(
                    spacing: FrameSpace.x2,
                    children: [
                      Icon(
                        (open ? FrameIcons.chevronDown : FrameIcons.chevronRight).regular,
                        size: FrameSize.iconSm,
                        color: tokens.textSecondary,
                      ),
                      FileIcon(path: path, isDirectory: true, isExpanded: open),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.body.copyWith(color: tokens.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        if (open) add(folder.folders[name]!, '$path/', depth + 1);
      }
      for (final name in folder.files.keys.toList()..sort()) {
        final file = folder.files[name]!;
        final (label, tone) = switch (file.status) {
          'added' => (strings.surfaceFileAdded, FrameStatusTone.success),
          'modified' => (strings.surfaceFileModified, FrameStatusTone.info),
          'deleted' => (strings.surfaceFileDeleted, FrameStatusTone.danger),
          'renamed' => (strings.surfaceFileRenamed, FrameStatusTone.warning),
          _ => (strings.surfaceFileUnchanged, FrameStatusTone.neutral),
        };
        final status = FrameStatusTag(label: label, tone: tone);
        rows.add(
          row(
            depth,
            LayoutBuilder(
              builder: (context, constraints) {
                // A narrow row, or large text, leaves the name no room beside its status.
                final stacked = constraints.maxWidth < MediaQuery.textScalerOf(context).scale(_statusBesideName);
                final label = Tooltip(
                  message: file.path,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.mono.copyWith(color: tokens.textPrimary),
                  ),
                );
                return Row(
                  spacing: FrameSpace.x2,
                  children: [
                    Checkbox(
                      key: ValueKey('surface-tree-${tree.id}-select-${file.path}'),
                      semanticLabel: strings.surfaceFileSelect(file.path),
                      activeColor: tokens.accent,
                      visualDensity: VisualDensity.compact,
                      value: state.selected.contains(file.path),
                      onChanged: (checked) => view.change(() {
                        if (checked ?? false) {
                          state.selected.add(file.path);
                        } else {
                          state.selected.remove(file.path);
                        }
                      }),
                    ),
                    FileIcon(path: file.path),
                    Expanded(
                      child: stacked
                          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, status])
                          : label,
                    ),
                    if (!stacked) status,
                  ],
                );
              },
            ),
          ),
        );
      }
    }

    add(_root(), '', 0);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tree.label, style: text.label.copyWith(color: tokens.textSecondary)),
          ...rows,
          if (state.selected.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                strings.surfaceFilesSelected(state.selected.length, tree.files.length),
                style: text.label.copyWith(color: tokens.accent),
              ),
            ),
        ],
      ),
    );
  }
}

/// The narrowest file row, at the normal text size, that shows the status beside the name.
const _statusBesideName = FrameSpace.x12 * 6;

class NativeSurfaceFileReference extends ConsumerWidget {
  const NativeSurfaceFileReference({super.key, required this.reference, required this.onOpen});

  final SurfaceFileReference reference;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Row(
        spacing: FrameSpace.x2,
        children: [
          FileIcon(path: reference.path),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(reference.label, style: text.body.copyWith(color: tokens.textPrimary)),
                FrameMiddleEllipsis(
                  text: reference.path,
                  style: text.mono.copyWith(color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          FrameIconAction(
            key: ValueKey('surface-file-open-${reference.id}'),
            icon: FrameIcons.openExternal,
            tooltip: ref.watch(appStringsProvider).surfaceFileOpen(reference.path),
            onPressed: () => onOpen(reference.path),
          ),
        ],
      ),
    );
  }
}

/// The hunks a reader selected, opened or closed, and how far into each they read. Hunks are named by header.
class SurfaceDiffState extends SurfaceComponentState {
  final selected = <String>{};
  final toggled = <String>{};
  final shown = <String, int>{};

  @override
  bool get isPristine => selected.isEmpty && toggled.isEmpty && shown.isEmpty;

  @override
  SurfaceDiffState copy() => SurfaceDiffState()
    ..selected.addAll(selected)
    ..toggled.addAll(toggled)
    ..shown.addAll(shown);
}

/// Lines of one hunk drawn at a time, and of a whole diff that starts open.
const _diffPage = 200;

class NativeSurfaceDiff extends ConsumerWidget {
  const NativeSurfaceDiff({super.key, required this.diff, required this.view});

  final SurfaceDiff diff;
  final NativeSurfaceViewState view;

  SurfaceDiffState get _state => view.component(diff.id, SurfaceDiffState.new);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final state = _state;
    final hunks = splitDiffHunks(diff.diff)!;
    final lines = hunks.expand((hunk) => hunk.skip(1));
    final added = lines.where((line) => line.startsWith('+')).length;
    final removed = lines.where((line) => line.startsWith('-')).length;
    // A revision can change the hunks that were selected.
    state.selected.removeWhere((header) => !hunks.any((hunk) => hunk.first == header));
    final children = <Widget>[
      Row(
        spacing: FrameSpace.x2,
        children: [
          FileIcon(path: diff.path),
          Expanded(
            child: FrameMiddleEllipsis(
              text: diff.path,
              style: text.mono.copyWith(color: tokens.textPrimary),
            ),
          ),
          Text('+$added', style: text.mono.copyWith(color: tokens.diffAddedFg)),
          Text('−$removed', style: text.mono.copyWith(color: tokens.diffRemovedFg)),
        ],
      ),
      if (diff.truncated) Text(strings.surfaceDiffPartial, style: text.label.copyWith(color: tokens.warning)),
    ];
    var drawn = 0;
    for (final (index, hunk) in hunks.indexed) {
      final header = hunk.first;
      final total = hunk.length - 1;
      drawn += total;
      final open = (drawn <= _diffPage) != state.toggled.contains(header);
      children.add(
        Row(
          spacing: FrameSpace.x2,
          children: [
            Checkbox(
              key: ValueKey('surface-diff-${diff.id}-hunk-$index'),
              semanticLabel: strings.surfaceDiffSelectHunk(index + 1, diff.path),
              activeColor: tokens.accent,
              value: state.selected.contains(header),
              onChanged: (checked) => view.change(() {
                if (checked ?? false) {
                  state.selected.add(header);
                } else {
                  state.selected.remove(header);
                }
              }),
            ),
            Expanded(
              child: Semantics(
                button: true,
                expanded: open,
                child: FrameFocusRing(
                  child: InkWell(
                    key: ValueKey('surface-diff-${diff.id}-toggle-$index'),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    onTap: () => view.change(() {
                      if (!state.toggled.add(header)) state.toggled.remove(header);
                    }),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: FrameSize.rowForm),
                      child: Row(
                        spacing: FrameSpace.x2,
                        children: [
                          Icon(
                            (open ? FrameIcons.chevronDown : FrameIcons.chevronRight).regular,
                            size: FrameSize.iconSm,
                            color: tokens.textSecondary,
                          ),
                          Text(
                            strings.surfaceDiffHunk(index + 1),
                            style: text.label.copyWith(color: tokens.textPrimary),
                          ),
                          Expanded(
                            child: Text(
                              header,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.mono.copyWith(color: tokens.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
      if (!open) continue;
      final shown = state.shown[header] ?? _diffPage;
      children.add(DiffBlock(diffText: hunk.take(shown + 1).join('\n'), filename: diff.path, header: false));
      if (total > shown) {
        children.add(
          Wrap(
            spacing: FrameSpace.x2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(strings.surfaceDiffShown(shown, total), style: text.label.copyWith(color: tokens.textMuted)),
              TextButton(
                key: ValueKey('surface-diff-${diff.id}-more-$index'),
                onPressed: () => view.change(() => state.shown[header] = shown + _diffPage),
                child: Text(strings.surfaceDiffShowMore),
              ),
            ],
          ),
        );
      }
    }
    if (state.selected.isNotEmpty) {
      children.add(
        Semantics(
          liveRegion: true,
          child: Text(
            strings.surfaceDiffHunksSelected(state.selected.length, hunks.length),
            style: text.label.copyWith(color: tokens.accent),
          ),
        ),
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

/// A list of work to tick. The ticks are form values: a submit button sends them.
class NativeSurfaceChecklist extends ConsumerWidget {
  const NativeSurfaceChecklist({super.key, required this.checklist, required this.view});

  final SurfaceChecklist checklist;
  final NativeSurfaceViewState view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final SurfaceChecklist(:id, :value, :options, :disabled) = checklist;
    final ticked = view.draft.value(id, value);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(checklist.label, style: text.label.copyWith(color: tokens.textSecondary)),
          for (final option in options)
            CheckboxListTile(
              key: ValueKey('surface-field-$id-${option.value}'),
              title: Text(option.label),
              value: ticked.contains(option.value),
              onChanged: disabled
                  ? null
                  : (checked) => view.change(
                      () => view.draft.update(checklist, [
                        for (final other in options)
                          if (other.value == option.value ? checked ?? false : ticked.contains(other.value))
                            other.value,
                      ]),
                    ),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
          Semantics(
            liveRegion: true,
            child: Text(
              strings.surfaceChecklistDone(ticked.length, options.length),
              style: text.label.copyWith(color: tokens.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
