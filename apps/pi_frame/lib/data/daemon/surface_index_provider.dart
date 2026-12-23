import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/surface_index.dart';
import 'daemon_providers.dart';

/// The surfaces of one session, read while something shows them and dropped with it. A snapshot (an attach or a
/// reconnect, possibly on another branch) reads them again; [ref.invalidate] does after a new publication.
final surfaceIndexProvider = FutureProvider.autoDispose.family<SurfaceIndex, String>((ref, sessionId) async {
  final client = ref.watch(pcpClientProvider);
  if (client == null) return const SurfaceIndex([]);
  final snapshots = client.snapshots(sessionId).listen((_) => ref.invalidateSelf());
  ref.onDispose(() => unawaited(snapshots.cancel()));
  final response = await client.listSurfaces(sessionId);
  return SurfaceIndex.fromJson(response['data'] as Map<String, dynamic>? ?? response);
});
