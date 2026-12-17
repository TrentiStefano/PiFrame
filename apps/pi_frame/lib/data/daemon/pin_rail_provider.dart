import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../../domain/session/pin_rail.dart';
import 'daemon_providers.dart';
import 'pcp_client.dart';

/// A pin the daemon refused because this client is a paired device in view mode.
class PinRequiresControlMode implements Exception {
  const PinRequiresControlMode();
}

/// The pin rail of each session, kept by the daemon (ADR 0031, PCP spec 4.7).
final pinRailFamily = StateNotifierProvider.family<PinRailNotifier, PinRail, String>((ref, sessionId) {
  final client = ref.watch(pcpClientProvider);
  return PinRailNotifier(
    sessionId,
    client,
    ready: client == null ? null : ref.read(sessionStateFamily(sessionId).notifier).firstSnapshotDrawn,
  );
});

/// Loads a session's pin rail, follows the changes any client makes, and reloads after a snapshot (an attach or
/// a reconnect), since the change event is not journaled.
class PinRailNotifier extends StateNotifier<PinRail> {
  final String sessionId;
  final PcpClient? client;
  StreamSubscription<PcpEvent>? _events;
  StreamSubscription<PcpSnapshot>? _snapshots;

  /// [ready] completes once the chat has drawn the session's first messages: the first read waits for it, so it
  /// never competes with them (#233). Later snapshots (a reconnect) read the pins again at once.
  PinRailNotifier(this.sessionId, this.client, {Future<void>? ready}) : super(PinRail.empty) {
    final client = this.client;
    if (client == null) return;
    _events = client.events(sessionId).listen((event) {
      if (event is SessionPinsChangedEvent) state = PinRail.fromJson(event.payload);
    });
    var opened = ready == null;
    _snapshots = client.snapshots(sessionId).listen((_) {
      if (opened) unawaited(reload());
    });
    if (ready == null) {
      unawaited(reload());
    } else {
      unawaited(
        ready.then((_) {
          opened = true;
          if (mounted) unawaited(reload());
        }),
      );
    }
  }

  static Map<String, dynamic> _dataOf(Map<String, dynamic> response) =>
      response['data'] is Map<String, dynamic> ? response['data'] as Map<String, dynamic> : response;

  /// Reads the pin rail again; a failed read keeps the current one.
  Future<void> reload() async {
    final client = this.client;
    if (client == null) return;
    try {
      final response = await client.getPins(sessionId);
      if (mounted) state = PinRail.fromJson(_dataOf(response));
    } catch (_) {
      // An older daemon, or a dropped connection: the next snapshot reads them again.
    }
  }

  /// Pins or unpins the message with [entryId]. Throws [PinRequiresControlMode] when the daemon refuses a paired
  /// device in view mode; any other failure is rethrown.
  Future<void> setPinned(String entryId, {required bool pinned}) async {
    final client = this.client;
    if (client == null) return;
    try {
      final response = await client.setMessagePinned(sessionId, entryId, pinned: pinned);
      if (mounted) state = PinRail.fromJson(_dataOf(response));
    } on PcpException catch (error) {
      if (error.code == 'REMOTE_FORBIDDEN') throw const PinRequiresControlMode();
      rethrow;
    }
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    unawaited(_snapshots?.cancel());
    super.dispose();
  }
}
