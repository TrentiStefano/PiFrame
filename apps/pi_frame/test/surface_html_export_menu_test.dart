// "Save as HTML" of a custom visual (#334): who is offered it, what the reader is told before a file is written, and
// what becomes of a cancel, a failure, a deferred visual and one that cannot run on its own. The file itself is
// covered by surface_html_export_test.dart and, in real browsers, by tools/visual-export/check.mjs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/platform/file_save_service.dart';
import 'package:pi_frame/data/surfaces/visual_export_assets.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/surface_html_export.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _FakeSave implements FileSaveService {
  final files = <(String, String, Uint8List)>[];
  var result = FileSaveResult.saved;
  Object? error;

  @override
  Future<FileSaveResult> save({
    required String fileName,
    required String extension,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    if (error case final error?) throw error;
    if (result == FileSaveResult.saved) files.add((fileName, mimeType, bytes));
    return result;
  }

  String get text => utf8.decode(files.single.$3);
}

/// The app's assets without what "pnpm install" builds: the host scripts from their source, and a library or licence
/// as a comment that names its own path.
class _ExportBundle extends CachingAssetBundle {
  final asked = <String>[];

  @override
  Future<ByteData> load(String key) async {
    asked.add(key);
    const host = 'assets/visual_export/';
    final bytes = key.startsWith(host)
        ? File('../surface_host_windows/web/${key.substring(host.length)}').readAsBytesSync()
        : utf8.encode('// $key');
    return ByteData.sublistView(bytes);
  }
}

const _session = 'session-private-7f3a';
const _source = 'onmessage = ({data}) => postMessage({type:"ready"});';

Map<String, dynamic> _visual({String kind = 'canvas', List<String>? libraries, String source = _source}) => {
  'schemaVersion': 1,
  'title': 'Orbit: a/b',
  'alternative': 'A planet.',
  'visual': {
    'surfaceId': 'numbers',
    'kind': kind,
    'source': source,
    'data': {'period': 4},
    'libraries': ?libraries,
  },
};

ToolExecutionState _call(Map<String, dynamic> args, {String tool = 'ui_visualize'}) => ToolExecutionState(
  toolCallId: 'call-private-91c2',
  toolName: tool,
  args: args,
  output: 'Saved',
  surfaceRevision: 1,
);

const _assets = (
  host: StandaloneHost(canvasPage: '<head></head>', canvasScript: 'canvasHost();', documentScript: 'docHost();'),
  libraries: <StandaloneLibrary>[],
);

Widget _app(
  ToolExecutionState call,
  _FakeSave save, {
  FrameTokens tokens = FrameTokens.dark,
  bool realAssets = false,
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: [
    fileSaveServiceProvider.overrideWithValue(save),
    // Custom scripts are off: exporting runs nothing.
    visualExecutionAllowedProvider.overrideWithValue(false),
    if (!realAssets) visualExportAssetsProvider.overrideWithValue((_) async => _assets),
    ...overrides,
  ],
  child: MaterialApp(
    theme: ThemeData(extensions: [tokens]),
    home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(call, _session))),
  ),
);

final _entry = find.byKey(const ValueKey('surface-action-save-html'));
final _confirm = find.byKey(const ValueKey('frame-dialog-primary'));
final _cancel = find.byKey(const ValueKey('frame-dialog-cancel'));

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('surface-actions-numbers')));
  await tester.pumpAndSettle();
}

Future<void> _ask(WidgetTester tester) async {
  await _openMenu(tester);
  await tester.tap(_entry);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _payload(String page) {
  const open = '<script type="application/json" id="piframe-visual">';
  final start = page.indexOf(open) + open.length;
  return jsonDecode(page.substring(start, page.indexOf('</script>', start))) as Map<String, dynamic>;
}

class _Revisions extends PcpClient {
  _Revisions(this.definition) : super(port: 1, token: 'test');

  final Map<String, dynamic> definition;
  var fail = false;

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Future<Map<String, dynamic>> getSurface(String sessionId, {required String toolCallId, required int revision}) async {
    if (fail) throw StateError('gone');
    return {
      'data': {'toolName': 'ui_visualize', 'definition': definition},
    };
  }
}

void main() {
  testWidgets('the reader is told it is a program before anything is written, and cancel writes nothing', (
    tester,
  ) async {
    final save = _FakeSave();
    await tester.pumpWidget(_app(_call(_visual()), save));
    await _openMenu(tester);
    expect(find.descendant(of: _entry, matching: find.text('Save as HTML (runs a program)…')), findsOneWidget);
    await tester.tap(_entry);
    await tester.pumpAndSettle();
    for (final said in ['program written by the model', 'outside PiFrame', 'proposals', 'theme changes', 'repair']) {
      expect(find.textContaining(said), findsOneWidget);
    }
    expect(find.textContaining('WebRTC'), findsNothing, reason: 'a canvas program runs in a worker');
    await tester.tap(_cancel);
    await tester.pumpAndSettle();
    expect(save.files, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('the file is named for the visual, holds the current theme and nothing private', (tester) async {
    for (final (tokens, dark) in [(FrameTokens.dark, true), (FrameTokens.light, false)]) {
      final save = _FakeSave();
      await tester.pumpWidget(_app(_call(_visual()), save, tokens: tokens));
      await tester.pumpAndSettle();
      await _ask(tester);
      await tester.tap(_confirm);
      await tester.pumpAndSettle();
      expect((save.files.single.$1, save.files.single.$2), ('Orbit a b.html', 'text/html'));
      final payload = _payload(save.text);
      expect((payload['theme'] as Map)['dark'], dark);
      expect(payload['source'], _source);
      expect(payload['data'], {'period': 4});
      for (final private in [_session, 'call-private-91c2', 'numbers', 'surfaceId', 'toolCallId']) {
        expect(save.text, isNot(contains(private)));
      }
      expect(find.text('Saved Orbit a b.html'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a web page program is warned about what a browser cannot block', (tester) async {
    await tester.pumpWidget(_app(_call(_visual(kind: 'document', libraries: ['mermaid'])), _FakeSave()));
    await _ask(tester);
    expect(find.textContaining('WebRTC'), findsOneWidget);
    expect(find.textContaining('Included libraries: Mermaid'), findsOneWidget);
  });

  testWidgets('a cancelled save says nothing and a failed one says why', (tester) async {
    final save = _FakeSave()..result = FileSaveResult.cancelled;
    await tester.pumpWidget(_app(_call(_visual()), save));
    await _ask(tester);
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    save.error = StateError('disk full');
    await _ask(tester);
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not save Orbit a b.html'), findsOneWidget);
    expect(find.textContaining('disk full'), findsOneWidget);
    expect(save.files, isEmpty);
  });

  testWidgets('a canvas program with a library that needs a document is not exported, and the reader is told why', (
    tester,
  ) async {
    final save = _FakeSave();
    await tester.pumpWidget(_app(_call(_visual(libraries: ['katex'])), save));
    await _ask(tester);
    expect(find.textContaining('KaTeX'), findsWidgets);
    expect(find.textContaining('The file would not work'), findsOneWidget);
    expect(_confirm, findsNothing);
    await tester.tap(_cancel);
    await tester.pumpAndSettle();
    expect(save.files, isEmpty);
  });

  testWidgets('a native surface and a visual of another version are not offered it', (tester) async {
    final native = {
      'schemaVersion': 1,
      'title': 'Words',
      'alternative': 'Words.',
      'message': {
        'version': '1.0',
        'createSurface': {
          'surfaceId': 'numbers',
          'catalogId': 'piframe:1',
          'components': [
            {'id': 'root', 'component': 'Text', 'text': 'Only words.'},
          ],
        },
      },
    };
    final newer = {
      ..._visual(),
      'schemaVersion': 9,
      'visual': {'surfaceId': 'numbers', 'source': _source},
    };
    for (final (tool, args) in [('ui_render', native), ('ui_visualize', newer)]) {
      await tester.pumpWidget(_app(_call(args, tool: tool), _FakeSave()));
      await tester.pumpAndSettle();
      await _openMenu(tester);
      expect(find.byKey(const ValueKey('surface-action-copy-source')), findsOneWidget);
      expect(_entry, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a visual the history only named is loaded first, and a failed load writes nothing', (tester) async {
    final client = _Revisions(_visual())..fail = true;
    final save = _FakeSave();
    final call = _call({
      'schemaVersion': 1,
      'title': 'Orbit: a/b',
      'alternative': 'A planet.',
      'deferred': true,
      'visual': {'surfaceId': 'numbers'},
    });
    await tester.pumpWidget(_app(call, save, overrides: [pcpClientProvider.overrideWithValue(client)]));
    await tester.pumpAndSettle();
    await _ask(tester);
    expect(find.textContaining('the surface could not be loaded'), findsOneWidget);
    expect(_confirm, findsNothing);

    client.fail = false;
    await _ask(tester);
    await tester.tap(_confirm);
    await tester.pumpAndSettle();
    expect(_payload(save.text)['source'], _source);
  });

  // The real libraries and licences come from "pnpm install", which the Flutter job of CI does not run: they are
  // checked in tools/guardrails/test/visual-libraries.test.mjs. The host scripts are the committed Windows ones.
  test('a file is written from the host scripts and each library with its licence, all assets of the app', () async {
    final bundle = _ExportBundle();
    final read = await loadVisualExportAssets(VisualLibrary.values, bundle);
    expect(read.host.canvasScript, contains('load-worker'));
    expect(read.host.documentScript, contains('window.postMessage = '));
    expect(read.host.canvasPage, contains('</head>'));
    for (final host in [read.host.canvasScript, read.host.documentScript]) {
      expect(host.toLowerCase(), isNot(contains('</script')));
      expect(host, isNot(contains('<!--')));
    }
    expect([for (final library in read.libraries) library.name], ['D3', 'Chart.js', 'Mermaid', 'Three.js', 'KaTeX']);
    for (final (index, library) in read.libraries.indexed) {
      final path = 'assets/visual_libraries/${VisualLibrary.values[index].name}';
      expect(library.code, '// $path.js');
      expect(library.licence, '// $path.LICENSE.txt');
    }
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final key in bundle.asked) {
      expect(pubspec, contains('- ${key.substring(0, key.lastIndexOf('/') + 1)}'), reason: key);
    }
  });
}
