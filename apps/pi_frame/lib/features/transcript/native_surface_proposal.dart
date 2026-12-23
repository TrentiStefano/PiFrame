import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/visual_sandbox.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_submission.dart';
import '../../domain/session/visual_proposal.dart';
import 'native_surface_submit.dart';
import 'native_surface_view_state.dart';

/// PiFrame's row for what a custom visual suggests. It only offers to read the request: it never opens, focuses or
/// announces anything by itself. A button that just changed ignores presses until it can have been read.
class NativeSurfaceProposal extends ConsumerStatefulWidget {
  const NativeSurfaceProposal({
    super.key,
    required this.sessionId,
    required this.surface,
    required this.view,
    required this.proposal,
    this.newest,
  });

  /// The newest revision, where the loaded chat may not hold it.
  final GeneratedSurface? newest;

  final String sessionId;
  final GeneratedSurface surface;
  final NativeSurfaceViewState view;

  /// The running instance's proposal; null keeps the row's place empty.
  final VisualProposal? proposal;

  @override
  ConsumerState<NativeSurfaceProposal> createState() => _NativeSurfaceProposalState();
}

class _NativeSurfaceProposalState extends ConsumerState<NativeSurfaceProposal> {
  Timer? _arming;

  @override
  void initState() {
    super.initState();
    _disarm();
  }

  @override
  void didUpdateWidget(NativeSurfaceProposal old) {
    super.didUpdateWidget(old);
    if (old.proposal != widget.proposal) _disarm();
  }

  @override
  void dispose() {
    _arming?.cancel();
    super.dispose();
  }

  void _disarm() {
    _arming?.cancel();
    _arming = widget.proposal == null ? null : Timer(visualProposalArmDelay, () => setState(() => _arming = null));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final surface = widget.surface;
    final sent = ref.watch(
      sessionStateFamily(
        widget.sessionId,
      ).select((state) => surfaceSubmissionCount(state, surfaceId: surface.surfaceId, toolCallId: surface.toolCallId)),
    );
    // What the button sends is what this build shows.
    final proposal = widget.proposal;
    final caption = text.label.copyWith(color: tokens.textMuted);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(FrameSize.rowForm),
      child: proposal == null
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: sent > 0 ? Text(strings.surfaceSubmitted(sent), style: caption) : null,
            )
          : Row(
              spacing: FrameSpace.x2,
              children: [
                Text(strings.surfaceProposalSuggested, style: caption),
                Expanded(
                  child: Text(
                    '“${proposal.label}”',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.body.copyWith(color: tokens.textPrimary),
                  ),
                ),
                if (sent > 0) Text(strings.surfaceSubmitted(sent), style: caption),
                TextButton(
                  key: const ValueKey('surface-proposal-review'),
                  onPressed: _arming != null
                      ? null
                      : () => unawaited(
                          submitVisualProposal(
                            context,
                            ref,
                            sessionId: widget.sessionId,
                            surface: surface,
                            view: widget.view,
                            proposal: proposal,
                            newest: widget.newest,
                          ),
                        ),
                  child: Text(strings.surfaceProposalReview),
                ),
              ],
            ),
    );
  }
}
