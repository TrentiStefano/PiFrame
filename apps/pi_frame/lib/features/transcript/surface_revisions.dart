import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/session_state.dart';

/// The revision that call [toolCallId] published, fetched from the daemon whether or not its history is loaded.
/// Null when the session does not hold it or cannot be asked. It reads only and changes nothing anywhere.
Future<GeneratedSurface?> loadSurfaceRevision(
  WidgetRef ref,
  String sessionId, {
  required String toolCallId,
  required int revision,
}) async {
  final client = ref.read(pcpClientProvider);
  if (client == null) return null;
  try {
    final response = await client.getSurface(sessionId, toolCallId: toolCallId, revision: revision);
    final data = response['data'] as Map<String, dynamic>? ?? response;
    if (data case {'toolName': final String toolName, 'definition': final Map<String, dynamic> definition}) {
      return GeneratedSurface.fromTool(
        ToolExecutionState(
          toolCallId: toolCallId,
          toolName: toolName,
          args: definition,
          output: '${definition['title']}',
          surfaceRevision: revision,
        ),
      );
    }
  } catch (_) {
    // The connection dropped or the history changed: the caller says it could not be opened.
  }
  return null;
}
