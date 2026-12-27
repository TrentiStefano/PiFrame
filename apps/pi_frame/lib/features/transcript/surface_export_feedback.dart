import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/platform/file_save_service.dart';
import '../../ui/frame_snack_bar.dart';

/// Feedback that outlives the card the menu was opened on.
void tellExport(ScaffoldMessengerState? messenger, String message, {bool isError = false, SnackBarAction? action}) {
  if (messenger == null || !messenger.mounted) return;
  FrameSnackBar.show(messenger.context, messenger: messenger, message: message, isError: isError, action: action);
}

/// Makes a file and hands it over. A cancel says nothing and a failure says why.
Future<void> saveExport(
  ScaffoldMessengerState? messenger,
  FileSaveService service,
  AppStrings strings,
  String name,
  String extension,
  String mimeType,
  Future<Uint8List> Function() make,
) async {
  try {
    final bytes = await make();
    Future<FileSaveResult> hand() =>
        service.save(fileName: name, extension: extension, mimeType: mimeType, bytes: bytes);
    Future<void> report(FileSaveResult result) async {
      switch (result) {
        case FileSaveResult.saved:
          tellExport(messenger, strings.surfaceExportSaved(name));
        case FileSaveResult.cancelled:
          break;
        case FileSaveResult.needsGesture:
          tellExport(
            messenger,
            strings.surfaceExportReady(name),
            action: SnackBarAction(
              label: strings.surfaceExportSaveFile,
              onPressed: () => unawaited(
                hand().then(report).catchError((Object error) {
                  tellExport(messenger, strings.surfaceExportSaveFailed(name, '$error'), isError: true);
                }),
              ),
            ),
          );
      }
    }

    await report(await hand());
  } catch (error) {
    tellExport(messenger, strings.surfaceExportSaveFailed(name, '$error'), isError: true);
  }
}
