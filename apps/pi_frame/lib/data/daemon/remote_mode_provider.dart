import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'daemon_providers.dart';
import 'pcp_client.dart';

/// This app's remote-access mode: [RemoteAccessMode.view] on a paired device that may only read and stop, which
/// hides the actions the daemon would refuse (PCP spec 3.1, 5.4).
final remoteModeProvider = StateNotifierProvider<RemoteModeNotifier, RemoteAccessMode>((ref) {
  return RemoteModeNotifier(ref.watch(pcpClientProvider));
});

/// Follows the client's remote-access mode, which the daemon sends in the welcome and on each change.
class RemoteModeNotifier extends StateNotifier<RemoteAccessMode> {
  StreamSubscription<RemoteAccessMode>? _changes;

  RemoteModeNotifier(PcpClient? client) : super(client?.remoteMode ?? RemoteAccessMode.local) {
    _changes = client?.remoteModeStream.listen((mode) => state = mode);
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }
}
