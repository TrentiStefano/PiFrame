import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../daemon/daemon_providers.dart';

/// One revision of a custom visual that failed to run here.
@immutable
class VisualFailureReport {
  const VisualFailureReport({
    required this.surfaceId,
    required this.revision,
    required this.toolCallId,
    required this.reason,
    this.message,
  });

  final String surfaceId;
  final int revision;
  final String toolCallId;

  /// A name the daemon knows (PCP spec, "Repair").
  final String reason;

  /// The visual's own error text. It is untrusted: the daemon cleans it.
  final String? message;

  Map<String, dynamic> toPayload() => {
    'surfaceId': surfaceId,
    'revision': revision,
    'toolCallId': toolCallId,
    'reason': reason,
    'message': ?message,
  };

  @override
  bool operator ==(Object other) => other is VisualFailureReport && mapEquals(other.toPayload(), toPayload());

  @override
  int get hashCode => Object.hash(surfaceId, revision, toolCallId, reason, message);

  @override
  String toString() => 'VisualFailureReport(${toPayload()})';
}

typedef VisualFailureReporter = void Function(String sessionId, VisualFailureReport report);

/// Tells the daemon. It alone decides whether the failure belongs to a run that can still repair it, so every
/// failure is reported; one that cannot be delivered is dropped.
final visualFailureReporterProvider = Provider<VisualFailureReporter>((ref) {
  final client = ref.watch(pcpClientProvider);
  return (sessionId, report) {
    if (client == null) return;
    unawaited(
      client.reportSurfaceFailure(sessionId, report.toPayload()).then<void>((_) {}).catchError((Object _) {}),
    );
  };
});
