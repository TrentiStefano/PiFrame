// The desktop save (#333, #334): the file gets the extension of its format when the typed name has none, and a file
// that is already there under that name is not replaced until the reader is asked about it.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/platform/file_save_service.dart';
import 'package:pi_frame/data/platform/file_save_service_stub.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('pf-save-'));
  tearDown(() => folder.deleteSync(recursive: true));

  final bytes = Uint8List.fromList(utf8.encode('new'));
  String path(String name) => '${folder.path}${Platform.pathSeparator}$name';
  List<String> names() => [for (final entry in folder.listSync()) entry.uri.pathSegments.last]..sort();

  /// A dialog that answers [typed] in turn and records what it was opened with.
  (IoFileSaveService, List<(String, String?)>) service(List<String?> typed) {
    final asked = <(String, String?)>[];
    return (
      IoFileSaveService(
        pickPath: (fileName, extension, {folder}) async {
          asked.add((fileName, folder));
          return typed.removeAt(0);
        },
      ),
      asked,
    );
  }

  Future<FileSaveResult> save(IoFileSaveService service, String extension) =>
      service.save(fileName: 'queue.$extension', extension: extension, mimeType: 'x/y', bytes: bytes);

  for (final extension in const ['png', 'svg', 'csv', 'json', 'html']) {
    test('a name typed without an extension gets .$extension', () async {
      final (saving, asked) = service([path('report.v2')]);
      expect(await save(saving, extension), FileSaveResult.saved);
      expect(names(), ['report.v2.$extension']);
      expect(asked, hasLength(1));
    });
  }

  test('a typed extension is kept, in any case', () async {
    final (saving, _) = service([path('Queue.HTML')]);
    await save(saving, 'html');
    expect(names(), ['Queue.HTML']);
  });

  test('a file under the completed name is asked about, with that name, and stays when the reader cancels', () async {
    File(path('queue.html')).writeAsStringSync('old');
    final (saving, asked) = service([path('queue'), null]);
    expect(await save(saving, 'html'), FileSaveResult.cancelled);
    expect(asked.last, ('queue.html', folder.path));
    expect(File(path('queue.html')).readAsStringSync(), 'old');
    expect(names(), ['queue.html']);
  });

  test('confirming the completed name in the dialog replaces the file', () async {
    File(path('queue.html')).writeAsStringSync('old');
    final (saving, _) = service([path('queue'), path('queue.html')]);
    expect(await save(saving, 'html'), FileSaveResult.saved);
    expect(File(path('queue.html')).readAsStringSync(), 'new');
  });
}
