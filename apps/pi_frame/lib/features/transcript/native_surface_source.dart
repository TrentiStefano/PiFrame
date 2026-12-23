import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_component_state.dart';
import '../../ui/code/code_block.dart';
import 'native_surface_view_state.dart';

/// How much source is drawn; the rest is reachable through copy.
const _shownSourceLength = 20000;

class _SourceState extends SurfaceComponentState {
  var shown = false;

  @override
  bool get isPristine => !shown;

  @override
  _SourceState copy() => _SourceState();
}

/// The program of a custom visual as selectable text, on request. It is only ever displayed here.
class VisualSource extends ConsumerWidget {
  const VisualSource({super.key, required this.source, required this.view, this.language = 'javascript'});

  final String source;
  final String language;
  final NativeSurfaceViewState view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final truncated = source.length > _shownSourceLength;
    return ListenableBuilder(
      listenable: view,
      builder: (context, _) {
        final state = view.component('_source', _SourceState.new);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => view.change(() => state.shown = !state.shown),
                child: Text(state.shown ? strings.surfaceVisualHideSource : strings.surfaceVisualShowSource),
              ),
            ),
            if (state.shown) ...[
              CodeBlock(code: truncated ? source.substring(0, _shownSourceLength) : source, language: language),
              if (truncated) ...[
                Text(
                  strings.surfaceVisualSourceTruncated(_shownSourceLength, source.length),
                  style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => unawaited(Clipboard.setData(ClipboardData(text: source))),
                    child: Text(strings.surfaceVisualCopySource),
                  ),
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}
