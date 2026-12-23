import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_index.dart';
import '../../ui/frame_linear_progress.dart';
import '../../ui/frame_list_row.dart';
import '../../ui/frame_search_field.dart';

/// The surfaces of one session, searchable by title, in place of the expanded view's body.
class SurfaceNavigator extends ConsumerStatefulWidget {
  const SurfaceNavigator({
    super.key,
    required this.index,
    required this.current,
    required this.onChosen,
    required this.onRetry,
    required this.onDismiss,
  });

  final AsyncValue<SurfaceIndex> index;

  /// The identity of the surface the view shows.
  final String current;

  final ValueChanged<ListedSurface> onChosen;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  @override
  ConsumerState<SurfaceNavigator> createState() => _SurfaceNavigatorState();
}

class _SurfaceNavigatorState extends ConsumerState<SurfaceNavigator> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final muted = text.body.copyWith(color: tokens.textSecondary);
    Widget note(String value) => Padding(
      padding: const EdgeInsets.all(FrameSpace.x3),
      child: Text(value, style: muted),
    );

    return Column(
      key: const ValueKey('surface-navigator'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(FrameSpace.x2),
          child: FrameSearchField(
            keyPrefix: 'surface-navigator-search',
            strings: strings,
            hintText: strings.surfaceSearchHint,
            autofocus: true,
            onChanged: (value) => setState(() => _query = value),
            onDismiss: widget.onDismiss,
          ),
        ),
        Expanded(
          child: switch (widget.index) {
            AsyncValue(:final value?) => _list(value, strings, note),
            AsyncError() => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                note(strings.surfaceListFailed),
                TextButton(onPressed: widget.onRetry, child: Text(strings.surfaceListRetry)),
              ],
            ),
            _ => Align(
              alignment: Alignment.topCenter,
              child: FrameLinearProgress(color: tokens.accent),
            ),
          },
        ),
      ],
    );
  }

  Widget _list(SurfaceIndex index, AppStrings strings, Widget Function(String) note) {
    final found = index.search(_query);
    if (found.isEmpty) return note(strings.surfaceSearchNone);
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2),
      children: [
        for (final surface in found)
          FrameListRow(
            key: ValueKey('surface-navigator-${surface.identity}'),
            name: surface.title,
            secondary: strings.surfaceListDetail(surface.surfaceId, surface.revisions.length),
            selected: surface.identity == widget.current,
            // The background of a selected row does not show on the light theme's pane.
            trailing: surface.identity == widget.current
                ? Icon(
                    FrameIcons.check.regular,
                    key: const ValueKey('surface-navigator-current'),
                    size: FrameSize.iconSm,
                    color: context.tokens.accent,
                  )
                : null,
            minHeight: FrameSize.paneHeader,
            onTap: () => widget.onChosen(surface),
          ),
        if (index.truncated) note(strings.surfaceListTruncated),
      ],
    );
  }
}
