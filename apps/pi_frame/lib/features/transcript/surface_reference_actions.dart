import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/remote_mode_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_surface_reference.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/side_session.dart';
import '../../domain/session/surface_chart.dart';
import '../../domain/session/surface_edit.dart';
import '../../domain/session/surface_reference.dart';
import '../../ui/frame_snack_bar.dart';
import '../composer/composer_references.dart';
import 'native_surface_deferred.dart';
import 'native_surface_diagram.dart';
import 'native_surface_review.dart';
import 'native_surface_table.dart';
import 'native_surface_view_state.dart';
import 'surface_actions.dart';

/// The menu entries that stage a reference in the composer of the surface's session. A custom visual can only be
/// referenced whole: what it shows is drawn by its own script, which no recorded revision could confirm.
List<SurfaceAction> surfaceReferenceActions(WidgetRef ref, SurfaceActionTarget target) {
  final (:sessionId, surface: opened, :view, expanded: _) = target;
  // A side conversation sends nothing of its views, and neither does a reader who may only look.
  if (isSideSession(sessionId) ||
      !ref.watch(remoteModeProvider).canControl ||
      ref.watch(sessionStateFamily(sessionId).select((state) => state.readOnly))) {
    return const [];
  }
  var surface = opened;
  if (opened case GeneratedSurface(deferred: true, :final toolCallId?, :final revision?)) {
    final key = (sessionId: sessionId, toolCallId: toolCallId, revision: revision);
    final loaded = ref.watch(deferredSurfaceProvider(key)).valueOrNull;
    if (loaded != null && !loaded.deferred) {
      surface = loaded;
    } else if (isSavedSurfaceEdit(toolCallId)) {
      // A saved revision may be native: naming its type before it is here would be a guess.
      return const [];
    }
  }
  final strings = ref.read(appStringsProvider);
  SurfaceAction action(String id, String label, SurfacePicks picks) => SurfaceAction(
    id: id,
    label: label,
    icon: FrameIcons.addToChat,
    run: (context, ref) async => _stage(context, ref, sessionId, surface, picks, composerHidden: target.expanded),
  );
  final picks = surfacePicks(surface, view);
  return [
    action('reference', strings.surfaceReferenceAction, const {}),
    if (picks.isNotEmpty) action('reference-selection', strings.surfaceReferenceSelectionAction, picks),
  ];
}

void _stage(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
  GeneratedSurface surface,
  SurfacePicks picks, {
  required bool composerHidden,
}) {
  final reference = referenceSurface(surface, picks);
  if (reference == null) return;
  final strings = ref.read(appStringsProvider);
  final (message, isError) = switch (ref.read(composerReferencesProvider(sessionId).notifier).add(reference)) {
    ReferenceStaged.added => (strings.surfaceReferenceAdded, false),
    ReferenceStaged.already => (strings.surfaceReferenceAlready, false),
    ReferenceStaged.full => (strings.surfaceReferenceFull(maxSurfaceReferences), true),
    ReferenceStaged.tooLarge => (strings.surfaceReferenceTooLarge, true),
  };
  // In the chat the new chip says it. A notice there would only cover the composer's buttons.
  if (isError || composerHidden) FrameSnackBar.show(context, message: message, isError: isError);
}

/// What the reader has selected in [view] of [surface], in the parts of it that a message can name.
SurfacePicks surfacePicks(GeneratedSurface surface, NativeSurfaceViewState view) {
  final picks = <String, Set<Object>>{};
  for (final component in surface.components.values) {
    final state = view.peek(component.id);
    final Set<Object> wanted = switch ((component, state)) {
      (SurfaceTable(), final SurfaceTableViewState table) => {...table.selected},
      (SurfaceFlowchart(), SurfaceDiagramState(selected: final node?)) => {node},
      (SurfaceFileTree(), final SurfaceFileTreeState tree) => {...tree.selected},
      (SurfaceDiff(), final SurfaceDiffState diff) => {...diff.selected},
      (_, ChartViewState(:final selection?, :final hidden)) => _chartPicks(component, selection, hidden),
      _ => const {},
    };
    if (wanted.isNotEmpty) picks[component.id] = wanted;
  }
  return picks;
}

/// The points of a chart's selection as `surfacePicks` names them.
Set<Object> _chartPicks(SurfaceComponent chart, ChartSelection selection, Set<int> hidden) {
  final data = chartSelectionData(chart, selection, hidden: hidden);
  return switch (chart) {
    SurfaceChart(:final categories, :final series) => {
      for (var index = selection.first; index <= selection.last && index < categories.length; index++)
        for (final (at, item) in series.indexed)
          if (!hidden.contains(at))
            (item.label, categories[index], categories.take(index).where((one) => one == categories[index]).length),
    },
    SurfacePieChart() => {for (final datum in data) (null, datum.at, 0)},
    _ => {for (final datum in data) (datum.series, datum.at, datum.value)},
  };
}
