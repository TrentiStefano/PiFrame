import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/daemon/daemon_providers.dart';

/// The text of the single-line selection in the transcript, or null (#346). Ctrl/Cmd+F starts the chat search
/// query with it. The final answers report their selection here. A session switch clears it, so the selection
/// of one session never seeds the query of another.
final transcriptSelectedTextProvider = StateProvider<String?>((ref) {
  ref.listen<String?>(activeSessionIdProvider, (previous, next) {
    if (previous != next) ref.invalidateSelf();
  });
  return null;
});

/// [selected] when it is one non-empty line; null otherwise, so a multi-line selection leaves the query as it is.
String? singleLineSelection(String? selected) {
  if (selected == null || selected.isEmpty || selected.contains('\n')) return null;
  return selected;
}
