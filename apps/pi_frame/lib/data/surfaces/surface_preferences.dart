import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../daemon/daemon_providers.dart';
import '../daemon/pcp_client.dart';

/// Who may start a generated visual (PCP spec 4.8). The names are the wire values.
enum SurfaceGenerationMode { automatic, onRequest, off }

/// The preferences every client shares, kept by the daemon.
@immutable
class SurfacePreferences {
  final SurfaceGenerationMode generation;
  final bool automaticRepair;

  const SurfacePreferences({this.generation = SurfaceGenerationMode.automatic, this.automaticRepair = true});

  factory SurfacePreferences.fromJson(Map<String, dynamic> json) => SurfacePreferences(
    generation:
        SurfaceGenerationMode.values.where((mode) => mode.name == json['generation']).firstOrNull ??
        SurfaceGenerationMode.automatic,
    automaticRepair: json['automaticRepair'] != false,
  );

  @override
  bool operator ==(Object other) =>
      other is SurfacePreferences && other.generation == generation && other.automaticRepair == automaticRepair;

  @override
  int get hashCode => Object.hash(generation, automaticRepair);
}

/// The shared preferences: read on each connection, then kept up to date with every client's changes.
class SurfacePreferencesNotifier extends StateNotifier<SurfacePreferences> {
  final PcpClient? client;
  StreamSubscription<PcpEvent>? _events;

  SurfacePreferencesNotifier(this.client) : super(const SurfacePreferences()) {
    _events = client?.events('@daemon').listen((event) {
      if (event is SurfacePreferencesChangedEvent) state = SurfacePreferences.fromJson(event.payload);
    });
  }

  void _apply(Map<String, dynamic> response) {
    final data = response['data'];
    if (mounted) state = SurfacePreferences.fromJson(data is Map<String, dynamic> ? data : response);
  }

  /// Reads them again; a failed read (an older daemon, a dropped connection) keeps the current ones.
  Future<void> reload() async {
    final client = this.client;
    if (client == null) return;
    try {
      _apply(await client.getSurfacePreferences());
    } catch (_) {}
  }

  /// Changes the shared preferences. Throws when the daemon refuses, and the state keeps the stored value.
  Future<void> set({SurfaceGenerationMode? generation, bool? automaticRepair}) async {
    final client = this.client;
    if (client == null) return;
    _apply(await client.setSurfacePreferences(generation: generation?.name, automaticRepair: automaticRepair));
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }
}

final surfacePreferencesProvider = StateNotifierProvider<SurfacePreferencesNotifier, SurfacePreferences>((ref) {
  final notifier = SurfacePreferencesNotifier(ref.watch(pcpClientProvider));
  ref.listen(connectionStateProvider, (_, connection) {
    if (connection.value == DaemonConnectionState.connected) unawaited(notifier.reload());
  }, fireImmediately: true);
  return notifier;
});
