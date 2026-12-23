import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

import 'export_clipboard.dart';

class BrowserExportClipboard implements ExportClipboard {
  const BrowserExportClipboard();

  /// Browsers offer the image clipboard to secure pages only.
  @override
  bool get copiesImages => web.window.isSecureContext && globalContext.has('ClipboardItem');

  @override
  Future<void> copyText(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  Future<void> copyImage(Future<Uint8List> png) async {
    // WebKit takes the item only during the press, with a promise for the picture that is still being drawn.
    final picture = png.then((bytes) => web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: 'image/png'))).toJS;
    final item = web.ClipboardItem(JSObject()..['image/png'] = picture);
    await web.window.navigator.clipboard.write([item].toJS).toDart;
  }
}

ExportClipboard platformExportClipboard() => const BrowserExportClipboard();
