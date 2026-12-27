import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../../domain/session/surface_component_state.dart';
import 'native_surface_drafts.dart';

/// Everything a reader changed in one revision of a surface. The inline and expanded views of that revision share it
/// and follow each other. It stays in this client and is never saved.
class NativeSurfaceViewState extends ChangeNotifier {
  NativeSurfaceViewState() : draft = NativeSurfaceDraft();

  /// Keeps what an [earlier] revision's state still means for the new [components].
  NativeSurfaceViewState.carry(NativeSurfaceViewState? earlier, Map<String, SurfaceComponent> components)
    : draft = NativeSurfaceDraft.carry(earlier?.draft, components) {
    if (earlier == null) return;
    openSections.addAll(earlier.openSections);
    selectedTabs.addAll(earlier.selectedTabs);
    for (final MapEntry(key: id, value: state) in earlier._components.entries) {
      if (components.containsKey(id)) _components[id] = state.copy();
    }
    scrollOffset = earlier.scrollOffset;
  }

  final NativeSurfaceDraft draft;

  /// Open accordion items and disclosures, by child or component ID.
  final openSections = <String>{};

  /// The selected tab child of each Tabs component.
  final selectedTabs = <String, String>{};

  final _components = <String, SurfaceComponentState>{};

  /// How far the expanded view is scrolled.
  double scrollOffset = 0;

  /// One send at a time, whichever view asked.
  bool submitting = false;

  /// A send that got no answer. The same message, sent before anything says it arrived, keeps its ID, so the
  /// daemon cannot deliver it twice.
  ({String message, int knownSubmissions, String submissionId})? unanswered;

  /// The state a component has so far, or none.
  SurfaceComponentState? peek(String id) => _components[id];

  S component<S extends SurfaceComponentState>(String id, S Function() create) {
    final current = _components[id];
    if (current is S) return current;
    final created = create();
    _components[id] = created;
    return created;
  }

  bool get isPristine =>
      draft.isEmpty &&
      openSections.isEmpty &&
      selectedTabs.isEmpty &&
      _components.values.every((state) => state.isPristine);

  /// Applies [edit] and redraws every view of this revision.
  void change([VoidCallback? edit]) {
    edit?.call();
    notifyListeners();
  }
}

/// View states outlive the rows and panes that show them, so a new revision can take over earlier edits.
class NativeSurfaceViewStates {
  final _surfaces = <(String, String), Map<(int, String), NativeSurfaceViewState>>{};

  /// The state of one revision of a surface, identified by session and surface ID.
  /// A new one starts from the view it replaces [inPlace], or the nearest earlier revision.
  NativeSurfaceViewState of(
    (String, String) surface,
    (int, String) revision,
    Map<String, SurfaceComponent> components, {
    NativeSurfaceViewState? inPlace,
  }) {
    final revisions = _surfaces.putIfAbsent(surface, () => {});
    return revisions.putIfAbsent(revision, () {
      (int, String)? earlier;
      for (final key in revisions.keys) {
        if (key.$1 < revision.$1 && key.$1 >= (earlier?.$1 ?? 0)) earlier = key;
      }
      return NativeSurfaceViewState.carry(inPlace ?? revisions[earlier], components);
    });
  }
}

final nativeSurfaceViewStatesProvider = Provider((ref) => NativeSurfaceViewStates());
