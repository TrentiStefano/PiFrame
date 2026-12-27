import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_composer.dart';
import '../../data/platform/link_service.dart';
import '../../domain/session/pi_auth_step.dart';
import '../../ui/frame_snack_bar.dart';

/// The sign-in page the session's running `/login` waits for; null when there is none.
final piAuthPageProvider = StateProvider.family<PiAuthPage?, String>((ref, sessionId) => null);

/// Runs [action] (`/login` or `/logout`) and acts on what Pi reports meanwhile: opens the provider's sign-in page,
/// keeps it in [PiAuthPanel] until the command ends, and shows every message. Each page opens once, and only while
/// the user's own command runs.
Future<void> runPiAuthCommand(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required Future<void> Function() action,
}) async {
  // Read now: the user may leave the session, and its composer, while signing in.
  final page = ref.read(piAuthPageProvider(sessionId).notifier);
  final links = ref.read(linkServiceProvider);
  final opened = <Uri>{};

  Future<void> open(PiAuthPage step) async {
    if (!opened.add(step.url) || await links.openExternal(step.url)) return;
    if (page.mounted && identical(page.state, step)) page.state = step.withOpenFailed;
  }

  void onEvent(PcpEvent event) {
    if (event is! AuthStepEvent || !page.mounted) return;
    switch (PiAuthStep.parse(event.payload)) {
      case final PiAuthPage step:
        page.state = step;
        // The user copies a device code before the page takes the screen.
        if (step.code == null) unawaited(open(step));
      case PiAuthMessage(:final text, :final failed):
        if (context.mounted) FrameSnackBar.show(context, message: text, isError: failed);
      case null:
        break;
    }
  }

  final subscription = ref.read(pcpClientProvider)?.events(sessionId).listen(onEvent);
  try {
    await action();
  } finally {
    unawaited(subscription?.cancel());
    if (page.mounted) page.state = null;
  }
}

/// The sign-in page of a running `/login`, above the prompt that waits for its code: where it is, how to open it again
/// and how to copy it. Empty when no login waits.
class PiAuthPanel extends ConsumerWidget {
  const PiAuthPanel({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(piAuthPageProvider(sessionId));
    if (page == null) return const SizedBox.shrink();
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final code = page.code;
    final instructions = page.instructions;

    void copy(String value) => unawaited(Clipboard.setData(ClipboardData(text: value)));
    void open() => unawaited(
      ref.read(linkServiceProvider).openExternal(page.url).then((opened) {
        final current = ref.read(piAuthPageProvider(sessionId).notifier);
        if (!opened && identical(current.state, page)) current.state = page.withOpenFailed;
      }),
    );

    return Padding(
      key: const ValueKey('pi-auth-panel'),
      padding: const EdgeInsets.only(bottom: FrameSpace.x3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FrameSpace.x1,
        children: [
          Text(
            code == null ? strings.composerLoginPage : strings.composerLoginDeviceCode(code, page.place),
            style: text.body.copyWith(color: tokens.textPrimary),
          ),
          if (page.openFailed)
            Text(strings.composerLoginBrowserFailed, style: text.label.copyWith(color: tokens.textPrimary)),
          if (instructions != null && instructions.isNotEmpty)
            Text(instructions, style: text.label.copyWith(color: tokens.textSecondary)),
          Tooltip(
            message: page.url.toString(),
            child: Text(
              page.url.toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.mono.copyWith(color: tokens.textSecondary),
            ),
          ),
          Wrap(
            spacing: FrameSpace.x2,
            children: [
              if (code != null)
                TextButton(
                  key: const ValueKey('pi-auth-copy-code'),
                  onPressed: () {
                    copy(code);
                    open();
                  },
                  child: Text(strings.composerLoginCopyCodeAndOpen),
                )
              else
                TextButton(
                  key: const ValueKey('pi-auth-open'),
                  onPressed: open,
                  child: Text(strings.composerLoginOpenPage),
                ),
              TextButton(
                key: const ValueKey('pi-auth-copy-link'),
                onPressed: () => copy(page.url.toString()),
                child: Text(strings.composerLoginCopyLink),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
