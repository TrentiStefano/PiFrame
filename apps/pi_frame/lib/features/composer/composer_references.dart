import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/daemon/pcp_client.dart';
import '../../domain/session/session_state.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/surface_reference.dart';

enum ReferenceStaged { added, already, full, tooLarge }

/// The view references staged in one session's composer. Nothing is sent until the message is.
class ComposerReferences extends StateNotifier<List<SurfaceReference>> {
  ComposerReferences() : super(const []);

  /// A send that got no answer. The same message keeps its ID, so the daemon cannot deliver it twice.
  ({String message, String submissionId})? _unanswered;

  ReferenceStaged add(SurfaceReference reference) {
    if (state.any(reference.sameAs)) return ReferenceStaged.already;
    if (reference.tooLarge) return ReferenceStaged.tooLarge;
    if (state.length >= maxSurfaceReferences) return ReferenceStaged.full;
    state = [...state, reference];
    return ReferenceStaged.added;
  }

  void remove(SurfaceReference reference) => state = [...state.where((other) => other != reference)];

  void replace(SurfaceReference reference, SurfaceReference by) =>
      state = [for (final other in state) other == reference ? by : other];

  /// Hands [message] to [deliver] with its ID. The references in [sent] leave the composer once it is accepted.
  Future<void> send(
    String message,
    List<SurfaceReference> sent,
    Future<void> Function(String submissionId, {required bool retry}) deliver,
  ) async {
    final retry = _unanswered?.message == message;
    final submissionId = retry ? _unanswered!.submissionId : PcpClient.newCommandId('ref');
    try {
      await deliver(submissionId, retry: retry);
    } catch (_) {
      _unanswered = (message: message, submissionId: submissionId);
      rethrow;
    }
    _unanswered = null;
    if (mounted) state = [...state.where((reference) => !sent.contains(reference))];
  }
}

final composerReferencesProvider = StateNotifierProvider.family<ComposerReferences, List<SurfaceReference>, String>(
  (ref, sessionId) => ComposerReferences(),
);

/// The newest revision of [reference]'s view, when it is newer than the one staged and the reader has not chosen
/// between them yet. Null otherwise.
int? newerRevision(SessionState state, SurfaceReference reference) {
  final latest = latestPublishedSurface(state, reference.identity)?.revision ?? 0;
  return latest > reference.revision && latest > reference.keptAt ? latest : null;
}
