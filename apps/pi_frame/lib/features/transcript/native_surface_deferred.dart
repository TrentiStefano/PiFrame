import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/generated_surface.dart';
import '../../ui/frame_linear_progress.dart';
import 'surface_revisions.dart';

typedef SurfaceRevisionKey = ({String sessionId, String toolCallId, int revision});

/// A fetched revision is kept, as one that came with the history would be; a failed fetch is forgotten.
final deferredSurfaceProvider = FutureProvider.autoDispose.family<GeneratedSurface?, SurfaceRevisionKey>((
  ref,
  key,
) async {
  final surface = await loadSurfaceRevision(
    ref.watch(pcpClientProvider),
    key.sessionId,
    toolCallId: key.toolCallId,
    revision: key.revision,
  );
  if (surface != null && !surface.deferred) ref.keepAlive();
  return surface;
});

/// Fetches a named revision for something that is not showing it, such as an export. Null when it cannot be fetched.
Future<GeneratedSurface?> readDeferredSurface(ProviderContainer container, SurfaceRevisionKey key) async {
  final provider = deferredSurfaceProvider(key);
  if (container.read(provider).hasValue && container.read(provider).value == null) container.invalidate(provider);
  final held = container.listen(provider, (_, _) {});
  try {
    final loaded = await container.read(provider.future);
    return loaded == null || loaded.deferred ? null : loaded;
  } finally {
    held.close();
  }
}

/// A revision the history only named: it is fetched when something shows it, and drawn by [builder].
class DeferredSurface extends ConsumerWidget {
  const DeferredSurface({
    super.key,
    required this.sessionId,
    required this.surface,
    required this.builder,
    required this.placeholderHeight,
  });

  final String sessionId;
  final GeneratedSurface surface;
  final Widget Function(GeneratedSurface loaded) builder;

  /// The room kept while it is fetched.
  final double placeholderHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (sessionId: sessionId, toolCallId: surface.toolCallId!, revision: surface.revision!);
    final fetched = ref.watch(deferredSurfaceProvider(key));
    final loaded = fetched.valueOrNull;
    if (loaded != null && !loaded.deferred) return builder(loaded);
    final strings = ref.watch(appStringsProvider);
    final style = FrameText.of(context).label.copyWith(color: context.tokens.textMuted);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: placeholderHeight),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: fetched.isLoading
            ? [
                Text(strings.surfaceVisualLoading, style: style),
                const SizedBox(height: FrameSpace.x1),
                FrameLinearProgress(color: context.tokens.accent),
              ]
            : [
                Text(strings.surfaceVisualLoadFailed, style: style),
                TextButton(
                  onPressed: () => ref.invalidate(deferredSurfaceProvider(key)),
                  child: Text(strings.surfaceVisualRetry),
                ),
              ],
      ),
    );
  }
}
