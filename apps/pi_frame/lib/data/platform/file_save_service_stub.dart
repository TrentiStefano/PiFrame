import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../runtime/harness_mode.dart';
import 'file_save_service.dart';
import 'harness_export_folder.dart';

/// Asks the reader where to save. Null when they cancelled.
typedef SavePathPicker = Future<String?> Function(String fileName, String extension);

Future<String?> _pickSavePath(String fileName, String extension) async => (await getSaveLocation(
  suggestedName: fileName,
  acceptedTypeGroups: [
    XTypeGroup(label: extension.toUpperCase(), extensions: [extension]),
  ],
))?.path;

/// Writes the whole file beside its destination first and then renames it over, so that a failed write leaves neither
/// a part of a file nor a damaged earlier one.
class IoFileSaveService implements FileSaveService {
  const IoFileSaveService({this.pickPath = _pickSavePath});

  final SavePathPicker pickPath;

  @override
  Future<FileSaveResult> save({
    required String fileName,
    required String extension,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final path = await pickPath(fileName, extension);
    if (path == null) return FileSaveResult.cancelled;
    final part = File('$path.${Random().nextInt(1 << 32)}.part');
    try {
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(path);
    } finally {
      if (part.existsSync()) await part.delete();
    }
    return FileSaveResult.saved;
  }
}

FileSaveService platformFileSaveService({required bool homeScreenApp}) => isHarnessMode
    // A harness run shows no dialog on the desktop.
    ? IoFileSaveService(pickPath: (fileName, _) async => '${harnessExportFolder()}/$fileName')
    : const IoFileSaveService();
