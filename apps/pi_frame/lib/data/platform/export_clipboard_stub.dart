import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

import '../runtime/harness_mode.dart';
import 'export_clipboard.dart';
import 'harness_export_folder.dart';

class DesktopExportClipboard implements ExportClipboard {
  const DesktopExportClipboard();

  // The plugin has no way to put a picture on the Linux clipboard.
  @override
  bool get copiesImages => Platform.isWindows || Platform.isMacOS;

  @override
  Future<void> copyText(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  Future<void> copyImage(Future<Uint8List> png) async => Pasteboard.writeImage(await png);
}

/// A harness run leaves the clipboard of the person at the desk alone: what it copies goes to files.
class HarnessExportClipboard implements ExportClipboard {
  const HarnessExportClipboard();

  @override
  bool get copiesImages => true;

  @override
  Future<void> copyText(String text) => File('${harnessExportFolder()}/clipboard.txt').writeAsString(text);

  @override
  Future<void> copyImage(Future<Uint8List> png) async =>
      File('${harnessExportFolder()}/clipboard.png').writeAsBytes(await png);
}

ExportClipboard platformExportClipboard() =>
    isHarnessMode ? const HarnessExportClipboard() : const DesktopExportClipboard();
