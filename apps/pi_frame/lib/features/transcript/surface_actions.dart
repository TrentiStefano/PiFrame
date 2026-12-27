import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/generated_surface.dart';
import '../../ui/frame_icon_action.dart';
import 'native_surface_view_state.dart';
import 'surface_export_actions.dart';
import 'surface_html_actions.dart';
import 'surface_reference_actions.dart';
import 'surface_source_actions.dart';

/// The published revision a menu was opened on, inline or [expanded], with what the reader changed in it.
typedef SurfaceActionTarget = ({
  String sessionId,
  GeneratedSurface surface,
  NativeSurfaceViewState view,
  bool expanded,
});

/// One entry of a surface's overflow menu. [run] gets the context of the menu's button.
class SurfaceAction {
  const SurfaceAction({required this.id, required this.label, required this.icon, required this.run});

  /// Names the entry: its key is `surface-action-<id>`.
  final String id;
  final String label;
  final FrameIcon icon;
  final Future<void> Function(BuildContext context, WidgetRef ref) run;
}

/// The groups of a surface's menu in their order, each from its own file. An empty group leaves no divider.
List<List<SurfaceAction>> surfaceActionGroups(WidgetRef ref, SurfaceActionTarget target) => [
  surfaceReferenceActions(ref, target),
  surfaceSourceActions(ref, target),
  surfaceExportActions(ref, target),
  surfaceHtmlActions(ref, target),
];

/// The overflow menu of a published surface. It is not there while no action applies.
class SurfaceActionsMenu extends ConsumerWidget {
  const SurfaceActionsMenu({super.key, required this.target});

  final SurfaceActionTarget target;

  // What a menu offers follows what the reader changed: a filter, a selection, a visual that started.
  @override
  Widget build(BuildContext context, WidgetRef ref) => ListenableBuilder(
    listenable: target.view,
    builder: (context, _) => Consumer(builder: (context, ref, _) => _menu(context, ref)),
  );

  Widget _menu(BuildContext context, WidgetRef ref) {
    final groups = surfaceActionGroups(ref, target).where((group) => group.isNotEmpty).toList();
    if (groups.isEmpty) return const SizedBox.shrink();
    return FrameIconMenu<SurfaceAction>(
      key: ValueKey('surface-actions-${target.surface.identity}'),
      icon: FrameIcons.more,
      tooltip: ref.watch(appStringsProvider).surfaceActions(target.surface.title),
      onSelected: (action) => unawaited(action.run(context, ref)),
      itemBuilder: (_) => [
        for (final (index, group) in groups.indexed) ...[
          if (index > 0) const FrameMenuDivider(),
          for (final action in group)
            FrameMenuItem(
              key: ValueKey('surface-action-${action.id}'),
              value: action,
              label: action.label,
              icon: action.icon.regular,
            ),
        ],
      ],
    );
  }
}
