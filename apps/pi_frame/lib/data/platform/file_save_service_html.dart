import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'file_save_service.dart';

/// How long a download's address stays valid after the click that starts it.
const _downloadGrace = Duration(seconds: 30);

/// A download, except in the home-screen app of an iPhone or iPad, which has no downloads of its own: there the
/// system's share sheet saves the file.
class BrowserFileSaveService implements FileSaveService {
  const BrowserFileSaveService({required this.homeScreenApp});

  final bool homeScreenApp;

  @override
  Future<FileSaveResult> save({
    required String fileName,
    required String extension,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final parts = [bytes.toJS].toJS;
    final agent = web.window.navigator.userAgent;
    if (homeScreenApp && (agent.contains('iPhone') || agent.contains('iPad'))) {
      final file = web.File(parts, fileName, web.FilePropertyBag(type: mimeType));
      final data = web.ShareData(files: [file].toJS);
      if (web.window.navigator.canShare(data)) {
        try {
          await web.window.navigator.share(data).toDart;
          return FileSaveResult.saved;
        } catch (error) {
          final reason = '$error';
          if (reason.contains('AbortError')) return FileSaveResult.cancelled;
          if (reason.contains('NotAllowedError')) return FileSaveResult.needsGesture;
          rethrow;
        }
      }
    }
    final address = web.URL.createObjectURL(web.Blob(parts, web.BlobPropertyBag(type: mimeType)));
    final link = web.HTMLAnchorElement()
      ..href = address
      ..download = fileName;
    web.document.body!.append(link);
    link
      ..click()
      ..remove();
    Timer(_downloadGrace, () => web.URL.revokeObjectURL(address));
    return FileSaveResult.saved;
  }
}

FileSaveService platformFileSaveService({required bool homeScreenApp}) =>
    BrowserFileSaveService(homeScreenApp: homeScreenApp);
