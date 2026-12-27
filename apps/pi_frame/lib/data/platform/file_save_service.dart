import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'file_save_service_stub.dart' if (dart.library.js_interop) 'file_save_service_html.dart';
import 'home_screen_app.dart';

/// What became of a request to save a file. [needsGesture]: the browser wants a fresh press before it hands the file
/// over, so the same request is to be made again from a button.
enum FileSaveResult { saved, cancelled, needsGesture }

/// Hands a finished file to the reader: a save dialog on the desktop, a download in a browser, and the share sheet in
/// the iPhone home-screen app. Every export goes through it.
abstract interface class FileSaveService {
  /// [fileName] is already safe to use and ends with [extension]. A failure throws; it leaves no part of a file.
  Future<FileSaveResult> save({
    required String fileName,
    required String extension,
    required String mimeType,
    required Uint8List bytes,
  });
}

final fileSaveServiceProvider = Provider<FileSaveService>(
  (ref) => platformFileSaveService(homeScreenApp: ref.watch(homeScreenAppProvider)),
);
