import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'export_clipboard_stub.dart' if (dart.library.js_interop) 'export_clipboard_html.dart';

/// The clipboard as exports use it.
abstract interface class ExportClipboard {
  /// Whether this platform can put a picture on the clipboard.
  bool get copiesImages;

  Future<void> copyText(String text);

  /// [png] is still being drawn when this is called: a browser takes the request only during the press itself.
  Future<void> copyImage(Future<Uint8List> png);
}

final exportClipboardProvider = Provider<ExportClipboard>((ref) => platformExportClipboard());
