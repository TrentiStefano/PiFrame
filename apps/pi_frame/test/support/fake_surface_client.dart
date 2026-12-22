import 'dart:async';

import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/surfaces/surface_preferences.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

/// A daemon that only keeps the shared generated-surface preferences.
class FakeSurfaceClient extends PcpClient {
  FakeSurfaceClient([Map<String, dynamic>? stored])
    : stored = {'generation': 'automatic', 'automaticRepair': true, ...?stored},
      super(port: 1, token: 'test');

  final Map<String, dynamic> stored;
  final changes = <Map<String, dynamic>>[];
  final _events = StreamController<PcpEvent>.broadcast();

  void changedByAnotherClient(Map<String, dynamic> preferences) {
    stored.addAll(preferences);
    _events.add(
      SurfacePreferencesChangedEvent(protocol: 1, id: 'e', ts: 0, sessionId: '@daemon', seq: 0, payload: {...stored}),
    );
  }

  @override
  Stream<PcpEvent> events(String sessionId) => _events.stream;

  @override
  Future<Map<String, dynamic>> getSurfacePreferences() async => {
    'data': {...stored},
  };

  @override
  Future<Map<String, dynamic>> setSurfacePreferences({String? generation, bool? automaticRepair}) async {
    final change = {'generation': ?generation, 'automaticRepair': ?automaticRepair};
    changes.add(change);
    stored.addAll(change);
    return getSurfacePreferences();
  }
}

/// The shared preferences as the app would hold them over [client], already being read.
SurfacePreferencesNotifier loadedSurfacePreferences(FakeSurfaceClient client) {
  final notifier = SurfacePreferencesNotifier(client);
  unawaited(notifier.reload());
  return notifier;
}
