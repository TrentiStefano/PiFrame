import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/pcp_client.dart';
import '../../data/daemon/remote_mode_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/agent_status.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/surface_submission.dart';
import '../../domain/session/visual_proposal.dart';
import '../../ui/frame_dialog.dart';
import '../../ui/frame_snack_bar.dart';
import 'native_surface_drafts.dart';
import 'native_surface_view_state.dart';

const _confirmationWidth = 640.0;

/// What the confirmation was closed with: a choice between revisions, or the message to send.
sealed class _Answer {}

final class _Chose extends _Answer {
  _Chose(this.useLatest, this.latestRevision);

  final bool useLatest;

  /// The newest revision when the user chose; a newer one asks again.
  final int latestRevision;
}

final class _Send extends _Answer {
  _Send(this.message, this.data, {required this.knownSubmissions, this.knownRevision, this.streamingBehavior});

  final String message;
  final Map<String, Object> data;

  /// What the user was told, for the daemon to compare with what there is.
  final int knownSubmissions;
  final int? knownRevision;

  /// How the confirmed message reaches Pi; null sends an ordinary prompt.
  final String? streamingBehavior;
}

/// What the daemon said when it refused a send this client had not caught up with.
typedef _Told = ({String? toolCallId, int submissions, int latestRevision, bool unconfirmed});

/// Validates the form of [view] and, when it holds, asks to send it. Every view of a surface submits this way.
Future<void> submitSurfaceForm(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required GeneratedSurface surface,
  required NativeSurfaceViewState view,
  required String intent,
  GeneratedSurface? newest,
}) async {
  if (view.submitting) return;
  final fields = surface.components.values.whereType<SurfaceTextField>();
  if (fields.any(view.draft.isInvalid)) {
    view.change(() => view.draft.showValidation = true);
    return;
  }
  view.submitting = true;
  try {
    await submitNativeSurface(
      context,
      ref,
      sessionId: sessionId,
      surface: surface,
      view: view,
      intent: intent,
      newest: newest,
    );
  } finally {
    view.submitting = false;
  }
}

/// Asks to send what a custom visual proposed, frozen as it was when the user pressed PiFrame's row.
Future<void> submitVisualProposal(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required GeneratedSurface surface,
  required NativeSurfaceViewState view,
  required VisualProposal proposal,
  GeneratedSurface? newest,
}) async {
  if (view.submitting) return;
  view.submitting = true;
  try {
    await submitNativeSurface(
      context,
      ref,
      sessionId: sessionId,
      surface: surface,
      view: view,
      proposal: proposal,
      newest: newest,
    );
  } finally {
    view.submitting = false;
  }
}

/// What PiFrame saw of a visual that failed: [problem] as the daemon names it, [failure] as the card says it, and
/// the visual's own [error] text.
typedef VisualFix = ({String problem, String failure, String? error});

/// Shows the message a generated form or visual asks to send and sends it only when the user says so there.
/// The surface only supplies a form's [intent] or a visual's [proposal]: it cannot draw over this dialog or
/// activate it.
Future<void> submitNativeSurface(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required GeneratedSurface surface,
  required NativeSurfaceViewState view,
  String intent = '',
  VisualProposal? proposal,
  VisualFix? fix,
  GeneratedSurface? newest,
}) async {
  if (surface.surfaceId == null || surface.revision == null || surface.toolCallId == null) return;
  final strings = ref.read(appStringsProvider);
  // The row may scroll away while the dialog is open, so hold what sending needs.
  final session = ref.read(sessionStateFamily(sessionId).notifier);
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  final states = ref.read(nativeSurfaceViewStatesProvider);
  NativeSurfaceViewState viewOf(GeneratedSurface other) => other.toolCallId == surface.toolCallId
      ? view
      : states.of((sessionId, other.identity!), (other.revision!, other.toolCallId!), other.components);

  _Chose? chosen;
  _Told? told;
  while (true) {
    if (!rootContext.mounted) return;
    final answer = await showFrameDialogBuilder<_Answer>(
      context: rootContext,
      builder: (_) => _Confirmation(
        sessionId: sessionId,
        surface: surface,
        view: view,
        viewOf: viewOf,
        intent: intent,
        proposal: proposal,
        fix: fix,
        newest: newest,
        chosen: chosen,
        told: told,
      ),
    );
    switch (answer) {
      case null:
        return;
      case _Chose():
        chosen = answer;
      case _Send():
        final unanswered = view.unanswered;
        final submissionId =
            unanswered != null &&
                unanswered.message == answer.message &&
                unanswered.knownSubmissions == answer.knownSubmissions
            ? unanswered.submissionId
            : PcpClient.newCommandId('sub');
        try {
          await session.submitSurface(answer.message, {
            'submissionId': submissionId,
            ...answer.data,
            if (answer.knownSubmissions > 0) 'knownSubmissions': answer.knownSubmissions,
            'knownRevision': ?answer.knownRevision,
          }, streamingBehavior: answer.streamingBehavior);
          view.unanswered = null;
          return;
        } catch (error) {
          final conflict = error is PcpException ? error.detailsMap['surfaceConflict'] : null;
          if (conflict case {'submissions': final num submissions, 'latestRevision': final num latest}) {
            view.unanswered = null;
            told = (
              toolCallId: answer.data['toolCallId'] as String?,
              submissions: submissions.toInt(),
              latestRevision: latest.toInt(),
              unconfirmed: conflict['unconfirmed'] == true,
            );
            continue;
          }
          view.unanswered = (
            message: answer.message,
            knownSubmissions: answer.knownSubmissions,
            submissionId: submissionId,
          );
          if (rootContext.mounted) {
            FrameSnackBar.show(rootContext, message: strings.surfaceSubmissionFailed(error), isError: true);
          }
          return;
        }
    }
  }
}

/// The values of an older form in the fields of the latest one, without touching either view's edits.
({NativeSurfaceDraft draft, List<String> dropped}) _carriedTo(
  GeneratedSurface latest,
  NativeSurfaceDraft latestDraft, {
  required GeneratedSurface from,
  required NativeSurfaceDraft draft,
}) {
  final carried = NativeSurfaceDraft.carry(latestDraft, latest.components);
  final dropped = <String>[];
  for (final (:component, :label, :value) in surfaceFieldValues(from.components.values, draft.value)) {
    final target = latest.components[component.id];
    if (target != null && target.runtimeType == component.runtimeType && NativeSurfaceDraft.fits(target, value)) {
      carried.update(target, value);
    } else {
      dropped.add(label);
    }
  }
  return (draft: carried, dropped: dropped);
}

/// The request the latest form makes: the same button's, or its first one. Null when it has no form to send.
String? _latestIntent(GeneratedSurface latest, String intent) {
  final intents = [for (final component in latest.components.values) ?submitIntent(component)];
  return intents.contains(intent) ? intent : intents.firstOrNull;
}

/// PiFrame's own dialog, above the app: a generated surface cannot imitate its place or its buttons.
/// It follows the session, so what arrives while it is open changes what it offers.
class _Confirmation extends ConsumerWidget {
  const _Confirmation({
    required this.sessionId,
    required this.surface,
    required this.view,
    required this.viewOf,
    required this.intent,
    required this.proposal,
    required this.fix,
    required this.newest,
    required this.chosen,
    required this.told,
  });

  final String sessionId;

  /// The form whose button was pressed.
  final GeneratedSurface surface;
  final NativeSurfaceViewState view;
  final NativeSurfaceViewState Function(GeneratedSurface) viewOf;
  final String intent;
  final VisualProposal? proposal;
  final VisualFix? fix;
  final GeneratedSurface? newest;
  final _Chose? chosen;
  final _Told? told;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(sessionStateFamily(sessionId));
    final tokens = context.tokens;
    final text = FrameText.of(context);
    var found = latestPublishedSurface(state, surface.identity!);
    // A surface opened from unloaded history has its latest revision only in the view that fetched it.
    if (newest != null && (found == null || newest!.revision! > found.revision!)) found = newest;
    final latest = found != null && found.revision! > surface.revision! ? found : surface;
    final latestRevision = max(latest.revision!, told?.latestRevision ?? 0);
    final outdated = latestRevision > surface.revision!;
    final choice = chosen?.latestRevision == latestRevision ? chosen : null;

    // A revision Pi replaced meanwhile has nothing left to fix.
    if (outdated && fix != null) {
      return FrameDialog<_Answer>(
        title: strings.surfaceSubmissionNewerTitle,
        maxWidth: _confirmationWidth,
        body: Text(strings.surfaceRepairReplaced(latestRevision)),
        actions: [FrameDialogAction(label: strings.cancel, role: FrameDialogActionRole.cancel)],
      );
    }

    if (outdated && choice == null) {
      // A later revision of a visual is another program, which did not propose this.
      final usable = proposal == null && latest.revision == latestRevision && _latestIntent(latest, intent) != null;
      return FrameDialog<_Answer>(
        title: strings.surfaceSubmissionNewerTitle,
        maxWidth: _confirmationWidth,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FrameSpace.x3,
          children: [
            Text(strings.surfaceSubmissionNewer(surface.revision!, latestRevision)),
            if (!usable)
              Text(
                proposal == null
                    ? strings.surfaceSubmissionLatestUnavailable(latestRevision)
                    : strings.surfaceProposalLatestUnavailable(latestRevision),
              ),
          ],
        ),
        actions: [
          FrameDialogAction(label: strings.cancel, role: FrameDialogActionRole.cancel),
          FrameDialogAction(
            key: const ValueKey('surface-submission-older'),
            label: strings.surfaceSubmissionSendOlder,
            role: FrameDialogActionRole.cancel,
            value: _Chose(false, latestRevision),
          ),
          if (usable)
            FrameDialogAction(
              key: const ValueKey('surface-submission-latest'),
              label: strings.surfaceSubmissionUseLatest,
              role: FrameDialogActionRole.primary,
              value: _Chose(true, latestRevision),
            ),
        ],
      );
    }

    final useLatest = outdated && choice!.useLatest;
    final target = useLatest ? latest : surface;
    var draft = view.draft;
    var dropped = const <String>[];
    if (useLatest) {
      (:draft, :dropped) = _carriedTo(latest, viewOf(latest).draft, from: surface, draft: view.draft);
    }
    final incomplete = useLatest && target.components.values.whereType<SurfaceTextField>().any(draft.isInvalid);
    final submission = fix != null
        ? composeFixSubmission(
            title: target.title,
            surfaceId: target.surfaceId!,
            revision: target.revision!,
            toolCallId: target.toolCallId!,
            problem: fix!.problem,
            failure: fix!.failure,
            error: fix!.error,
            request: strings.surfaceRepairRequest,
            quoted: strings.surfaceRepairQuoted,
            wording: strings.surfaceRepairWording,
          )
        : proposal == null
        ? composeSurfaceSubmission(
            title: target.title,
            surfaceId: target.surfaceId!,
            revision: target.revision!,
            toolCallId: target.toolCallId!,
            components: target.components.values,
            intent: useLatest ? _latestIntent(latest, intent)! : intent,
            valueOf: draft.value,
            wording: strings.surfaceSubmissionWording,
            latestRevision: latestRevision,
          )
        : composeProposalSubmission(
            title: target.title,
            surfaceId: target.surfaceId!,
            revision: target.revision!,
            toolCallId: target.toolCallId!,
            proposal: proposal!,
            wording: strings.surfaceProposalWording,
            latestRevision: latestRevision,
          );
    final refused = told?.toolCallId == target.toolCallId ? told : null;
    final sent = max(
      surfaceSubmissionCount(state, surfaceId: target.surfaceId, toolCallId: target.toolCallId),
      refused?.submissions ?? 0,
    );

    final busy = state.isRunActive;
    final waiting = state.agentStatus == AgentStatus.awaitingUser;
    final viewOnly = !ref.watch(remoteModeProvider).canControl;
    final readOnly = state.readOnly || viewOnly;
    final note = switch (null) {
      _ when viewOnly => strings.surfaceSubmissionViewOnly,
      _ when readOnly => strings.surfaceSubmissionReadOnly,
      _ when incomplete => strings.surfaceSubmissionIncomplete(latestRevision),
      _ when waiting => strings.surfaceSubmissionAnswerFirst,
      _ when busy => strings.surfaceSubmissionBusy,
      _ => null,
    };
    final enabled = !readOnly && !waiting && !incomplete;
    _Send send(String? streamingBehavior) => _Send(
      submission.message,
      submission.data,
      knownSubmissions: sent,
      knownRevision: latestRevision > target.revision! ? latestRevision : null,
      streamingBehavior: streamingBehavior,
    );

    return FrameDialog<_Answer>(
      title: strings.surfaceSubmissionTitle,
      maxWidth: _confirmationWidth,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FrameSpace.x3,
        children: [
          const _Trust(),
          if (proposal != null) Text(strings.surfaceProposalTrust),
          if (fix?.error != null) Text(strings.surfaceRepairTrust),
          if (sent > 0)
            Semantics(
              liveRegion: true,
              child: Text(
                refused?.unconfirmed ?? false
                    ? strings.surfaceSubmissionUnconfirmed
                    : fix != null
                    ? strings.surfaceRepairRepeated(sent)
                    : proposal != null
                    ? strings.surfaceProposalRepeated(sent)
                    : strings.surfaceSubmissionRepeated(sent),
                key: const ValueKey('surface-submission-warning'),
                style: text.bodyLarge.copyWith(color: tokens.warning),
              ),
            ),
          if (dropped.isNotEmpty)
            Text(
              strings.surfaceSubmissionDropped(latestRevision, dropped.map((label) => '"$label"').join(', ')),
              key: const ValueKey('surface-submission-dropped'),
              style: text.bodyLarge.copyWith(color: tokens.warning),
            ),
          _SentMessage(submission.message),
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
            value: send('steer'),
            enabled: enabled,
          ),
        FrameDialogAction(
          key: const ValueKey('surface-submission-send'),
          label: busy
              ? strings.surfaceSubmissionFollowUp
              : sent > 0
              ? strings.surfaceSubmissionAnyway
              : strings.surfaceSubmissionSend,
          role: FrameDialogActionRole.primary,
          value: send(busy ? 'followUp' : null),
          enabled: enabled,
        ),
      ],
    );
  }
}

/// Sends an edited surface as the user's message, only when the user says so in PiFrame's confirmation. The same
/// choices as for a form: while Pi works it is queued or steers, and a question of Pi's is answered first.
Future<void> sendSurfaceEdit(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required String message,
}) async {
  final strings = ref.read(appStringsProvider);
  final session = ref.read(sessionStateFamily(sessionId).notifier);
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  final choice = await showFrameDialogBuilder<({String? streamingBehavior})>(
    context: rootContext,
    builder: (_) => _EditConfirmation(sessionId: sessionId, message: message),
  );
  if (choice == null) return;
  try {
    await session.sendPrompt(message, streamingBehavior: choice.streamingBehavior);
  } catch (error) {
    if (rootContext.mounted) {
      FrameSnackBar.show(rootContext, message: strings.surfaceSourceSendFailed(error), isError: true);
    }
  }
}

class _EditConfirmation extends ConsumerWidget {
  const _EditConfirmation({required this.sessionId, required this.message});

  final String sessionId;
  final String message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(sessionStateFamily(sessionId));
    final busy = state.isRunActive;
    final waiting = state.agentStatus == AgentStatus.awaitingUser;
    final viewOnly = !ref.watch(remoteModeProvider).canControl;
    final enabled = !state.readOnly && !viewOnly && !waiting;
    final note = switch (null) {
      _ when viewOnly => strings.surfaceSourceViewOnly,
      _ when state.readOnly => strings.surfaceSourceReadOnly,
      _ when waiting => strings.surfaceSubmissionAnswerFirst,
      _ when busy => strings.surfaceSubmissionBusy,
      _ => null,
    };
    return FrameDialog<({String? streamingBehavior})>(
      title: strings.surfaceSubmissionTitle,
      maxWidth: _confirmationWidth,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FrameSpace.x3,
        children: [const _Trust(), _SentMessage(message), if (note != null) Text(note)],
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

/// Says that this is PiFrame asking, not the surface.
class _Trust extends ConsumerWidget {
  const _Trust();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    spacing: FrameSpace.x2,
    children: [
      Icon(FrameIcons.shieldCheck.regular, size: FrameSize.icon, color: context.tokens.accent),
      Expanded(child: Text(ref.watch(appStringsProvider).surfaceSubmissionTrust)),
    ],
  );
}

/// Exactly what would be sent.
class _SentMessage extends StatelessWidget {
  const _SentMessage(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      key: const ValueKey('surface-submission-message'),
      padding: const EdgeInsets.all(FrameSpace.x3),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.accent),
      ),
      child: SelectableText(message, style: FrameText.of(context).monoBody.copyWith(color: tokens.textPrimary)),
    );
  }
}

/// The intent of a Button that asks to send the form, or null for a local one.
String? submitIntent(SurfaceComponent component) => switch (component) {
  SurfaceButton(action: SurfaceSubmit(:final intent)) => intent,
  _ => null,
};
