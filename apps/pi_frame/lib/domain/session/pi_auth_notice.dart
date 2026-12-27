/// What Pi reports while `/login` or `/logout` runs. The daemon's auth commands
/// (`apps/agentd/src/pi/contextLimitExtension.ts`) send each step as the text of a `ui.notify` event, and
/// `AuthCommands.test.ts` there pins the three shapes read here.
sealed class PiAuthNotice {
  const PiAuthNotice();

  factory PiAuthNotice.parse(String message) {
    final lines = message.trim().split('\n').map((line) => line.trim()).toList();
    if (lines.length == 2 && lines[0].startsWith(_codeLabel) && lines[1].startsWith(_openLabel)) {
      final url = _webUrl(lines[1].substring(_openLabel.length));
      final code = lines[0].substring(_codeLabel.length).trim();
      if (url != null && code.isNotEmpty) return PiAuthDeviceCode(code: code, url: url);
    }
    // A sign-in page is a line of its own; a link that only informs has a label in front of it.
    final url = _webUrl(lines.last);
    if (url != null) return PiAuthBrowserSignIn(url);
    return PiAuthMessage(message.trim());
  }

  static const _codeLabel = 'Code: ';
  static const _openLabel = 'Open: ';

  /// [text] as a web address, or null: nothing else is ever handed to the system to open.
  static Uri? _webUrl(String text) {
    if (text.contains(RegExp(r'\s'))) return null;
    final uri = Uri.tryParse(text);
    return uri != null && (uri.isScheme('https') || uri.isScheme('http')) && uri.host.isNotEmpty ? uri : null;
  }
}

/// The provider's sign-in page, to open in the browser now.
class PiAuthBrowserSignIn extends PiAuthNotice {
  final Uri url;
  const PiAuthBrowserSignIn(this.url);
}

/// A code the user types on the provider's page. Pi waits for it without asking anything else.
class PiAuthDeviceCode extends PiAuthNotice {
  final String code;
  final Uri url;
  const PiAuthDeviceCode({required this.code, required this.url});
}

/// Anything else, to show as it is.
class PiAuthMessage extends PiAuthNotice {
  final String text;
  const PiAuthMessage(this.text);
}
