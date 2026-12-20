import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/features/transcript/transcript_selection.dart';

void main() {
  test('switching sessions clears the transcript selection, so it cannot seed the next session query', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(activeSessionIdProvider.notifier).state = 'first';
    container.read(transcriptSelectedTextProvider.notifier).state = 'parser';

    container.read(activeSessionIdProvider.notifier).state = 'second';

    expect(container.read(transcriptSelectedTextProvider), isNull);
  });
}
