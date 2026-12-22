import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/pcp_client.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/agent_status.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_submission.dart';
import '../../ui/frame_dialog.dart';
import '../../ui/frame_snack_bar.dart';
import 'native_surface_drafts.dart';
import 'native_surface_view_state.dart';

/// How the confirmed message reaches Pi; a null [streamingBehavior] sends an ordinary prompt.
typedef _Choice = ({String? streamingBehavior});

const _confirmationWidth = 640.0;

/// Validates the form of [view] and, when it holds, asks to send it. Every view of a surface submits this way.
Future<void> submitSurfaceForm(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required GeneratedSurface surface,
  required NativeSurfaceViewState view,
  required String intent,
}) async {
  if (view.submitting) return;
  final fields = surface.components.values.whereType<SurfaceTextField>();
  if (fields.any(view.draft.isInvalid)) {
    view.change(() => view.draft.showValidation = true);
    return;
  }
  view.submitting = true;
  try {
    await submitNativeSurface(context, ref, sessionId: sessionId, surface: surface, draft: view.draft, intent: intent);
  } finally {
    view.submitting = false;
  }
}

/// Shows the message a generated form asks to send and sends it only when the user says so there.
/// The surface only supplies [intent]: it cannot draw over this dialog or activate it.
Future<void> submitNativeSurface(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required GeneratedSurface surface,
  required NativeSurfaceDraft draft,
  required String intent,
}) async {
  final GeneratedSurface(:surfaceId, :revision, :toolCallId) = surface;
  if (surfaceId == null || revision == null || toolCallId == null) return;
  final strings = ref.read(appStringsProvider);
  final submission = composeSurfaceSubmission(
    title: surface.title,
    surfaceId: surfaceId,
    revision: revision,
    toolCallId: toolCallId,
    components: surface.components.values,
    intent: intent,
    valueOf: draft.value,
    wording: strings.surfaceSubmissionWording,
  );
  // The row may scroll away while the dialog is open, so hold what sending needs.
  final session = ref.read(sessionStateFamily(sessionId).notifier);
  final rootContext = Navigator.of(context, rootNavigator: true).context;

  final choice = await showFrameDialogBuilder<_Choice>(
    context: context,
    builder: (_) => _Confirmation(sessionId: sessionId, message: submission.message),
  );
  if (choice == null) return;
  try {
    await session.submitSurface(submission.message, {
      'submissionId': PcpClient.newCommandId('sub'),
      ...submission.data,
    }, streamingBehavior: choice.streamingBehavior);
  } catch (error) {
    if (rootContext.mounted) {
      FrameSnackBar.show(rootContext, message: strings.surfaceSubmissionFailed(error), isError: true);
    }
  }
}

/// PiFrame's own dialog, above the app: a generated surface cannot imitate its place or its buttons.
class _Confirmation extends ConsumerWidget {
  const _Confirmation({required this.sessionId, required this.message});

  final String sessionId;
  final String message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final (busy, waiting, readOnly) = ref.watch(
      sessionStateFamily(sessionId)
          .select((s) => (s.isRunActive, s.agentStatus == AgentStatus.awaitingUser, s.readOnly)),
    );
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final note = switch (null) {
      _ when readOnly => strings.surfaceSubmissionReadOnly,
      _ when waiting => strings.surfaceSubmissionAnswerFirst,
      _ when busy => strings.surfaceSubmissionBusy,
      _ => null,
    };
    final enabled = !readOnly && !waiting;

    return FrameDialog<_Choice>(
      title: strings.surfaceSubmissionTitle,
      maxWidth: _confirmationWidth,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FrameSpace.x3,
        children: [
          Row(
            spacing: FrameSpace.x2,
            children: [
              Icon(FrameIcons.shieldCheck.regular, size: FrameSize.icon, color: tokens.accent),
              Expanded(child: Text(strings.surfaceSubmissionTrust)),
            ],
          ),
          Container(
            key: const ValueKey('surface-submission-message'),
            padding: const EdgeInsets.all(FrameSpace.x3),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.accent),
            ),
            child: SelectableText(message, style: text.monoBody.copyWith(color: tokens.textPrimary)),
          ),
          if (note != null) Text(note),
        ],
      ),
      actions: [
        FrameDialogAction(label: strings.cancel, role: FrameDialogActionRole.cancel),
        if (busy)
          FrameDialogAction(
            key: const ValueKey('surface-submission-steer'),
            label: strings.surfaceSubmissionSteer,
            role: FrameDialogActionRole.cancel,
            value: (streamingBehavior: 'steer'),
            enabled: enabled,
          ),
        FrameDialogAction(
          key: const ValueKey('surface-submission-send'),
          label: busy ? strings.surfaceSubmissionFollowUp : strings.surfaceSubmissionSend,
          role: FrameDialogActionRole.primary,
          value: (streamingBehavior: busy ? 'followUp' : null),
          enabled: enabled,
        ),
      ],
    );
  }
}

/// The intent of a Button that asks to send the form, or null for a local one.
String? submitIntent(SurfaceComponent component) => switch (component) {
  SurfaceButton(action: SurfaceSubmit(:final intent)) => intent,
  _ => null,
};
