import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_edit.dart';

/// A reader's edit of one surface. It stays in this client until it is saved or sent.
final class SurfaceSourceDraft {
  SurfaceSourceDraft(this.base, Map<String, dynamic> definition)
    : baseDefinition = definition,
      saved = surfaceSourceTexts(definition),
      texts = surfaceSourceTexts(definition),
      baseRevision = base.revision!,
      valid = definition,
      checked = surfaceSourceTexts(definition);

  /// The revision the edit started from.
  final GeneratedSurface base;
  final Map<String, dynamic> baseDefinition;
  final SurfaceSourceTexts saved;
  SurfaceSourceTexts texts;

  /// The revision a save names. It moves only when the reader chooses to save over a newer one.
  int baseRevision;

  /// The last edit that passed every check, which the preview shows.
  Map<String, dynamic> valid;

  /// The texts the latest finished check was about, and what it found.
  SurfaceSourceTexts checked;
  SurfaceSourceProblem? problem;

  /// Whether the source view is showing, and on which of its two sides.
  bool open = true;
  bool preview = false;
  bool saving = false;

  /// A newer revision the daemon refused a save for.
  int? conflict;
  String? failure;

  bool get dirty => texts != saved;
}

/// The edits of this client, one for each surface of a session. They outlive the views that show them.
final class SurfaceSourceDrafts extends ChangeNotifier {
  final _drafts = <(String, String), SurfaceSourceDraft>{};

  SurfaceSourceDraft? of(String sessionId, String identity) => _drafts[(sessionId, identity)];

  bool get anyDirty => _drafts.values.any((draft) => draft.dirty);

  void put(String sessionId, SurfaceSourceDraft draft) {
    _drafts[(sessionId, draft.base.identity!)] = draft;
    notifyListeners();
  }

  void remove(String sessionId, String identity) {
    if (_drafts.remove((sessionId, identity)) != null) notifyListeners();
  }

  void discardAll() {
    _drafts.clear();
    notifyListeners();
  }

  void change(VoidCallback edit) {
    edit();
    notifyListeners();
  }
}

final surfaceSourceDraftsProvider = ChangeNotifierProvider((ref) => SurfaceSourceDrafts());
