/// What Pi reports while the user's own `/login` or `/logout` runs: the payload of an `auth.step` event (PCP spec
/// 5.5), which reaches only the client that started it.
sealed class PiAuthStep {
  const PiAuthStep();

  /// Null for a step this version does not know, or whose address is not `https`: nothing else is ever opened.
  static PiAuthStep? parse(Map<String, dynamic> payload) {
    final message = payload['message'];
    switch (payload['step']) {
      case 'signIn':
        final url = _httpsUrl(payload['url']);
        final instructions = payload['instructions'];
        return url == null ? null : PiAuthPage(url: url, instructions: instructions is String ? instructions : null);
      case 'deviceCode':
        final url = _httpsUrl(payload['url']);
        final code = payload['code'];
        return url == null || code is! String || code.isEmpty ? null : PiAuthPage(url: url, code: code);
      case 'message' when message is String && message.isNotEmpty:
        return PiAuthMessage(message);
      case 'failed' when message is String && message.isNotEmpty:
        return PiAuthMessage(message, failed: true);
      default:
        return null;
    }
  }

  static Uri? _httpsUrl(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri != null && uri.isScheme('https') && uri.host.isNotEmpty ? uri : null;
  }
}

/// The provider's sign-in page. With a [code], the user types it on that page.
class PiAuthPage extends PiAuthStep {
  final Uri url;
  final String? code;
  final String? instructions;

  /// No browser opened the page.
  final bool openFailed;

  const PiAuthPage({required this.url, this.code, this.instructions, this.openFailed = false});

  PiAuthPage get withOpenFailed => PiAuthPage(url: url, code: code, instructions: instructions, openFailed: true);

  /// Where the page is, short enough to read: a sign-in address has a long query.
  String get place => '${url.host}${url.path}';
}

/// Text to show: progress, the result or, when it [failed], the reason.
class PiAuthMessage extends PiAuthStep {
  final String text;
  final bool failed;
  const PiAuthMessage(this.text, {this.failed = false});
}
