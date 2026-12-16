import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/transcript_grouping.dart';

/// The transcript grouper of one session, kept while its transcript is shown,
/// so a streamed fragment regroups only the running turn (#231).
final transcriptGrouperProvider = Provider.autoDispose.family<TranscriptGrouper, String>(
  (ref, sessionId) => TranscriptGrouper(),
);
