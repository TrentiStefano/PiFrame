import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The text of the single-line selection in the transcript, or null (#346). Ctrl/Cmd+F starts the chat search
/// query with it. The final answers report their selection here.
final transcriptSelectedTextProvider = StateProvider<String?>((ref) => null);

/// [selected] when it is one non-empty line; null otherwise, so a multi-line selection leaves the query as it is.
String? singleLineSelection(String? selected) {
  if (selected == null || selected.isEmpty || selected.contains('\n')) return null;
  return selected;
}
