import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_composer.dart';
import '../../data/platform/link_service.dart';
import '../../domain/session/pi_auth_notice.dart';
import '../../ui/frame_snack_bar.dart';

/// How long a step the user must act on stays visible: as long as the daemon waits for the sign-in.
const _authStepDuration = Duration(minutes: 10);

/// Runs [action] (`/login` or `/logout`) and acts on what Pi reports meanwhile: opens the provider's sign-in page,
/// shows a device code, and shows every other message. Listening only while the user's own command runs is what
/// keeps a replayed event, or another client's sign-in, from opening a page here.
Future<void> runPiAuthCommand(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required Future<void> Function() action,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  var lastSeq = ref.read(sessionStateFamily(sessionId)).lastAppliedSeq;
  // A code or link the user still needs is on screen; a message that comes meanwhile waits until the end.
  var stepShown = false;
  String? waiting;

  void onEvent(PcpEvent event) {
    if (event is! UiNotifyEvent || event.seq <= lastSeq || !context.mounted) return;
    lastSeq = event.seq;
    switch (PiAuthNotice.parse(event.message)) {
      case PiAuthBrowserSignIn(:final url):
        unawaited(
          _openSignIn(context, ref, url).then((opened) {
            if (!opened) stepShown = true;
          }),
        );
      case PiAuthDeviceCode(:final code, :final url):
        stepShown = true;
        _showDeviceCode(context, ref, code, url);
      case PiAuthMessage(:final text):
        if (stepShown) {
          waiting = text;
        } else if (text.isNotEmpty) {
          FrameSnackBar.show(context, message: text);
        }
    }
  }

  final subscription = ref.read(pcpClientProvider)?.events(sessionId).listen(onEvent);
  try {
    await action();
  } finally {
    unawaited(subscription?.cancel());
    if (stepShown && messenger.mounted) messenger.clearSnackBars();
    if (waiting case final text? when text.isNotEmpty && context.mounted) FrameSnackBar.show(context, message: text);
  }
}

Future<bool> _openSignIn(BuildContext context, WidgetRef ref, Uri url) async {
  final opened = await ref.read(linkServiceProvider).openExternal(url);
  if (!opened && context.mounted) {
    final strings = ref.read(appStringsProvider);
    FrameSnackBar.show(
      context,
      message: strings.composerLoginBrowserFailed,
      isError: true,
      action: SnackBarAction(
        label: strings.composerLoginCopyLink,
        onPressed: () => unawaited(Clipboard.setData(ClipboardData(text: url.toString()))),
      ),
    );
  }
  return opened;
}

void _showDeviceCode(BuildContext context, WidgetRef ref, String code, Uri url) {
  final strings = ref.read(appStringsProvider);
  FrameSnackBar.show(
    context,
    message: strings.composerLoginDeviceCode(code, '${url.host}${url.path}'),
    duration: _authStepDuration,
    action: SnackBarAction(
      label: strings.composerLoginCopyCodeAndOpen,
      onPressed: () {
        unawaited(Clipboard.setData(ClipboardData(text: code)));
        // The notice names the page too, so it still serves when no browser opens.
        unawaited(ref.read(linkServiceProvider).openExternal(url));
        // The action closes the notice, but the user may still need to read the code.
        if (context.mounted) _showDeviceCode(context, ref, code, url);
      },
    ),
  );
}
