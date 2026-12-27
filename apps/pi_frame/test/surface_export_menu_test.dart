// What a reader can copy and save from a surface (#333), with a save target and a clipboard that stay in the test.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/platform/export_clipboard.dart';
import 'package:pi_frame/data/platform/file_save_service.dart';
import 'package:pi_frame/data/platform/file_save_service_stub.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/native_surface_port.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:xml/xml.dart';

import 'support/fake_visual_sandbox.dart';

const _session = 'session-private-7f3a';

class _Saved {
  _Saved(this.name, this.mimeType, this.bytes);

  final String name;
  final String mimeType;
  final Uint8List bytes;

  String get text => utf8.decode(bytes);
}

class _FakeSave implements FileSaveService {
  final files = <_Saved>[];
  var result = FileSaveResult.saved;
  Object? error;

  @override
  Future<FileSaveResult> save({
    required String fileName,
    required String extension,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    expect(fileName, endsWith('.$extension'));
    if (error case final error?) throw error;
    files.add(_Saved(fileName, mimeType, bytes));
    return result;
  }
}

class _FakeClipboard implements ExportClipboard {
  _FakeClipboard({this.copiesImages = true});

  @override
  final bool copiesImages;
  final texts = <String>[];
  final images = <Uint8List>[];
  Object? error;

  @override
  Future<void> copyText(String text) async {
    if (error case final error?) throw error;
    texts.add(text);
  }

  @override
  Future<void> copyImage(Future<Uint8List> png) async {
    final bytes = await png;
    if (error case final error?) throw error;
    images.add(bytes);
  }
}

const _hostile = '<script>alert("x")</script> & \'co\'';

final _latency = {
  'id': 'latency',
  'component': 'Chart',
  'kind': 'bar',
  'stacked': false,
  'label': _hostile,
  'xLabel': 'Day',
  'yLabel': 'ms',
  'categories': ['Mon', '</text>\u0001'],
  'series': [
    {
      'label': 'Median',
      'values': [120.25, 95],
    },
    {
      'label': 'Peak',
      'values': [310, null],
    },
  ],
};

final _servers = {
  'id': 'servers',
  'component': 'Table',
  'columns': [
    {'label': 'Server', 'kind': 'text', 'total': false},
    {'label': 'Ms', 'kind': 'number', 'total': true},
  ],
  'rows': [
    for (var index = 0; index < 30; index++)
      {
        'id': 'r$index',
        'cells': [index == 0 ? '=1+1' : 'server $index', index == 1 ? -5 : index * 1000.5],
      },
  ],
};

final _flow = {
  'id': 'flow',
  'component': 'Mermaid',
  'label': 'Request path',
  'summary': 'How a request travels.',
  'source': 'flowchart LR\n  a["Client <&>"] -->|"sends"| b{Gateway}\n  b --> c((Store))',
};

Map<String, dynamic> _definition(List<Map<String, Object?>> components, {String title = 'Latency: p95?'}) => jsonDecode(
  jsonEncode({
    'schemaVersion': 1,
    'title': title,
    'alternative': 'Numbers.',
    'message': {
      'version': '1.0',
      'createSurface': {
        'surfaceId': 'numbers',
        'catalogId': 'piframe:1',
        'components': [
          {
            'id': 'root',
            'component': 'Column',
            'children': [for (final node in components) node['id']],
          },
          ...components,
        ],
      },
    },
  }),
) as Map<String, dynamic>;

ToolExecutionState _call(Map<String, dynamic> args, {String tool = 'ui_render'}) => ToolExecutionState(
  toolCallId: 'call-private-91c2',
  toolName: tool,
  args: args,
  output: 'Saved',
  surfaceRevision: 1,
);

Widget _app(
  ToolExecutionState call, {
  required _FakeSave save,
  required _FakeClipboard clipboard,
  FrameTokens tokens = FrameTokens.dark,
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: [
    fileSaveServiceProvider.overrideWithValue(save),
    exportClipboardProvider.overrideWithValue(clipboard),
    ...overrides,
  ],
  child: MaterialApp(
    theme: ThemeData(extensions: [tokens]),
    home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(call, _session))),
  ),
);

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('surface-actions-numbers')));
  await tester.pumpAndSettle();
}

Finder _entry(String id) => find.byKey(ValueKey('surface-action-$id'));

String _labelOf(WidgetTester tester, String id) =>
    tester.widget<Text>(find.descendant(of: _entry(id), matching: find.byType(Text))).data!;

/// Drawing a picture finishes outside the test's clock.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  expect(done(), isTrue);
  await tester.pumpAndSettle();
}

/// Chooses [action], and the part at [part] where the surface has several.
Future<void> _choose(WidgetTester tester, String action, {int? part}) async {
  await _openMenu(tester);
  await tester.tap(_entry(action));
  await tester.pumpAndSettle();
  if (part != null) {
    await tester.tap(find.byKey(ValueKey('surface-export-part-$part')));
    await tester.pumpAndSettle();
  }
}

typedef _Pixels = ({int width, int height, Set<int> colours, int corner});

Future<_Pixels> _pixels(WidgetTester tester, Uint8List png) async => (await tester.runAsync(() async {
  final image = (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
  final data = (await image.toByteData())!;
  final colours = <int>{};
  for (var offset = 0; offset < data.lengthInBytes; offset += 4) {
    colours.add(data.getUint32(offset));
  }
  return (width: image.width, height: image.height, colours: colours, corner: data.getUint32(0));
}))!;

int _rgba(Color color) => ((color.toARGB32() & 0xFFFFFF) << 8) | 0xFF;

void main() {
  testWidgets('the menu stays open under a mouse, although its barrier takes the hover', (tester) async {
    final clipboard = _FakeClipboard();
    await tester.pumpWidget(_app(_call(_definition([_latency])), save: _FakeSave(), clipboard: clipboard));
    double opacity() => tester.widget<Opacity>(find.byKey(const ValueKey('surface-controls'))).opacity;
    final button = tester.getCenter(find.byKey(const ValueKey('surface-actions-numbers')));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: button);
    await tester.pumpAndSettle();
    await mouse.down(button);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_entry('copy-source'), findsOneWidget);
    expect(opacity(), 1);

    await mouse.moveTo(tester.getCenter(_entry('copy-source')));
    await mouse.down(tester.getCenter(_entry('copy-source')));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(clipboard.texts, hasLength(1));
    expect(_entry('copy-source'), findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('a surface of text offers its source and definition only, and says nothing private', (tester) async {
    final save = _FakeSave();
    final clipboard = _FakeClipboard();
    final args = _definition([
      {'id': 'words', 'component': 'Text', 'text': 'Only words.'},
    ]);
    await tester.pumpWidget(_app(_call(args), save: save, clipboard: clipboard));
    await _openMenu(tester);
    for (final absent in ['copy-image', 'save-png', 'save-svg', 'save-csv']) {
      expect(_entry(absent), findsNothing);
    }
    expect(_labelOf(tester, 'save-json'), 'Save as JSON (saved definition)');
    await tester.tap(_entry('copy-source'));
    await tester.pumpAndSettle();
    await _choose(tester, 'save-json');

    expect(jsonDecode(clipboard.texts.single), args);
    expect(jsonDecode(save.files.single.text), args);
    expect((save.files.single.name, save.files.single.mimeType), ('Latency p95.json', 'application/json'));
    for (final private in [_session, 'call-private-91c2']) {
      expect(save.files.single.text, isNot(contains(private)));
      expect(clipboard.texts.single, isNot(contains(private)));
    }
    expect(find.textContaining('Saved Latency p95.json'), findsOneWidget);
  });

  testWidgets('of several charts and tables the reader picks one, and CSV follows their filter', (tester) async {
    final save = _FakeSave();
    await tester.pumpWidget(_app(_call(_definition([_latency, _servers])), save: save, clipboard: _FakeClipboard()));
    await _openMenu(tester);
    expect(_labelOf(tester, 'save-csv'), 'Save as CSV…');
    await tester.tap(_entry('save-csv'));
    await tester.pumpAndSettle();
    expect(find.text('$_hostile (all values)'), findsOneWidget);
    await tester.tap(find.text('Table 1 (Server, Ms) (all rows)'));
    await tester.pumpAndSettle();
    expect(save.files.single.name, 'Latency p95 - Table 1 (Server, Ms).csv');
    final lines = utf8.decode(save.files.single.bytes.sublist(3)).split('\r\n');
    expect(lines.take(4), ['Server,Ms', "'=1+1,0.0", 'server 1,-5', 'server 2,2001.0']);
    // Every row, not only the page that is shown.
    expect(lines, hasLength(32));

    await tester.enterText(find.byType(TextField), 'server 2');
    await tester.pumpAndSettle();
    await _openMenu(tester);
    await tester.tap(_entry('save-csv'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table 1 (Server, Ms) (filtered)'));
    await tester.pumpAndSettle();
    expect(utf8.decode(save.files.last.bytes), contains('server 20,'));
    expect(utf8.decode(save.files.last.bytes), isNot(contains('server 3')));
  });

  testWidgets('one table says in the menu itself which rows it saves', (tester) async {
    await tester.pumpWidget(_app(_call(_definition([_servers])), save: _FakeSave(), clipboard: _FakeClipboard()));
    await tester.tap(find.byKey(const ValueKey('surface-table-servers-select-r2')));
    await tester.pumpAndSettle();
    await _openMenu(tester);
    expect(_labelOf(tester, 'save-csv'), 'Save as CSV (1 selected row)');
    expect(_entry('save-svg'), findsNothing);
  });

  testWidgets('SVG is a well-formed vector drawing with its text escaped and no reference out', (tester) async {
    final save = _FakeSave();
    await tester.pumpWidget(_app(_call(_definition([_latency, _flow])), save: save, clipboard: _FakeClipboard()));
    for (final part in [0, 1]) {
      await _choose(tester, 'save-svg', part: part);
    }
    final [chart, diagram] = save.files;
    expect(chart.mimeType, 'image/svg+xml');
    for (final file in save.files) {
      final document = XmlDocument.parse(file.text);
      final names = document.descendants.whereType<XmlElement>().map((element) => element.name.local).toSet();
      expect(names.difference({'svg', 'rect', 'path', 'line', 'circle', 'text', 'g', 'clipPath'}), isEmpty);
      for (final element in document.descendants.whereType<XmlElement>()) {
        for (final attribute in element.attributes) {
          expect(attribute.name.local, isNot(anyOf('href', 'src', startsWith('on'))));
          if (attribute.value.contains('url(')) expect(attribute.value, startsWith('url(#'));
        }
      }
      expect(file.text, isNot(contains('<script')));
      expect(file.text, isNot(contains('@font-face')));
    }
    String words(_Saved file) => XmlDocument.parse(file.text).findAllElements('text').map((e) => e.innerText).join('|');
    expect(words(chart), allOf(contains(_hostile), contains('</text>'), contains('Median'), contains('Mon')));
    expect(words(diagram), allOf(contains('Client <&>'), contains('Gateway'), contains('sends'), contains('Store')));
    // Bars are rectangles or paths in the accent colour, not a picture of them.
    expect(chart.text, contains('#${(FrameTokens.dark.accent.toARGB32() & 0xFFFFFF).toRadixString(16)}'));
  });

  testWidgets('the picture holds the whole table in the current theme, at twice its size', (tester) async {
    final pictures = <Uint8List>[];
    for (final tokens in [FrameTokens.dark, FrameTokens.light]) {
      final save = _FakeSave();
      await tester.pumpWidget(
        _app(_call(_definition([_servers])), save: save, clipboard: _FakeClipboard(), tokens: tokens),
      );
      await tester.pumpAndSettle();
      await _openMenu(tester);
      await tester.tap(_entry('save-png'));
      await _until(tester, () => save.files.isNotEmpty);
      pictures.add(save.files.single.bytes);
      final picture = await _pixels(tester, save.files.single.bytes);
      expect(picture.corner, _rgba(tokens.surface));
      expect(picture.colours, containsAll([_rgba(tokens.surfaceElevated), _rgba(tokens.textPrimary)]));
      // Thirty rows and the header, at least a form row each, at two pixels per point.
      expect(picture.height, greaterThan(31 * FrameSize.rowForm * 2));
    }
    expect(pictures.first, isNot(pictures.last));
  });

  testWidgets('a chart is copied as a picture with its bars', (tester) async {
    final clipboard = _FakeClipboard();
    await tester.pumpWidget(_app(_call(_definition([_latency])), save: _FakeSave(), clipboard: clipboard));
    await _openMenu(tester);
    await tester.tap(_entry('copy-image'));
    await _until(tester, () => clipboard.images.isNotEmpty);
    final picture = await _pixels(tester, clipboard.images.single);
    expect(picture.width, 1440);
    expect(picture.colours, containsAll([_rgba(FrameTokens.dark.accent), _rgba(FrameTokens.dark.warning)]));
    expect(find.text('Image copied'), findsOneWidget);
  });

  testWidgets('without an image clipboard Copy image is left out', (tester) async {
    await tester.pumpWidget(
      _app(_call(_definition([_latency])), save: _FakeSave(), clipboard: _FakeClipboard(copiesImages: false)),
    );
    await _openMenu(tester);
    expect(_entry('copy-image'), findsNothing);
    expect(_entry('save-png'), findsOneWidget);
  });

  testWidgets('a cancelled save says nothing, and a failed one says why', (tester) async {
    final save = _FakeSave()..result = FileSaveResult.cancelled;
    final clipboard = _FakeClipboard()..error = const FileSystemException('clipboard busy');
    final args = _definition([_servers]);
    final before = jsonEncode(args);
    await tester.pumpWidget(_app(_call(args), save: save, clipboard: clipboard));
    await _choose(tester, 'save-csv');
    expect(find.byType(SnackBar), findsNothing);

    save.error = const FileSystemException('disk full');
    await _choose(tester, 'save-csv');
    expect(find.textContaining('disk full'), findsOneWidget);
    expect(find.textContaining('Could not save Latency p95.csv'), findsOneWidget);

    await _choose(tester, 'copy-source');
    expect(find.textContaining('clipboard busy'), findsOneWidget);
    expect(jsonEncode(args), before);
  });

  testWidgets('a browser that wants a fresh press gets a button for it', (tester) async {
    final save = _FakeSave()..result = FileSaveResult.needsGesture;
    await tester.pumpWidget(_app(_call(_definition([_servers])), save: save, clipboard: _FakeClipboard()));
    await _choose(tester, 'save-csv');
    save.result = FileSaveResult.saved;
    await tester.tap(find.text('Save file'));
    await tester.pumpAndSettle();
    expect(save.files, hasLength(2));
    expect(save.files.last.bytes, save.files.first.bytes);
    expect(find.text('Saved Latency p95.csv'), findsOneWidget);
  });

  test('a save on disk writes the whole file, and nothing when it fails or is cancelled', () async {
    final folder = await Directory.systemTemp.createTemp('piframe-export');
    addTearDown(() => folder.delete(recursive: true));
    Future<FileSaveResult> save(String? path) =>
        IoFileSaveService(pickPath: (_, _, {folder}) async => path)
            .save(fileName: 'a.csv', extension: 'csv', mimeType: 'text/csv', bytes: Uint8List.fromList([1, 2]));
    List<String> names() => [for (final entry in folder.listSync()) entry.uri.pathSegments.lastWhere((s) => s != '')];

    expect(await save(null), FileSaveResult.cancelled);
    expect(names(), isEmpty);
    await Directory('${folder.path}/taken.csv').create();
    await File('${folder.path}/taken.csv/keep').writeAsString('x');
    await expectLater(save('${folder.path}/taken.csv'), throwsA(isA<FileSystemException>()));
    expect(names(), ['taken.csv']);
    await File('${folder.path}/old.csv').writeAsString('earlier');
    expect(await save('${folder.path}/old.csv'), FileSaveResult.saved);
    expect(await File('${folder.path}/old.csv').readAsBytes(), [1, 2]);
    expect(names(), unorderedEquals(['taken.csv', 'old.csv']));
  });

  testWidgets('a surface the history only named is loaded first, and a failed load is shown', (tester) async {
    final args = _definition([_servers]);
    final client = _Revisions(args);
    final save = _FakeSave();
    final clipboard = _FakeClipboard();
    final call = _call({
      'schemaVersion': 1,
      'title': 'Latency: p95?',
      'alternative': 'Numbers.',
      'deferred': true,
      'message': {
        'createSurface': {'surfaceId': 'numbers'},
      },
    });
    client.fail = true;
    await tester.pumpWidget(
      _app(call, save: save, clipboard: clipboard, overrides: [pcpClientProvider.overrideWithValue(client)]),
    );
    await tester.pumpAndSettle();
    await _openMenu(tester);
    expect(_entry('save-png'), findsNothing);
    await tester.tap(_entry('copy-source'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the surface could not be loaded'), findsOneWidget);
    expect(clipboard.texts, isEmpty);

    client.fail = false;
    await _choose(tester, 'copy-source');
    expect(jsonDecode(clipboard.texts.single), args);
    // Once it is here the menu offers what applies to it.
    await _openMenu(tester);
    expect(_entry('save-csv'), findsOneWidget);
  });

  testWidgets('a running canvas visual gives the picture its helper takes; a document does not', (tester) async {
    final png = Uint8List.fromList([137, 80, 78, 71]);
    for (final kind in ['canvas', 'document']) {
      final backend = _PictureSandbox(png);
      final save = _FakeSave();
      final clipboard = _FakeClipboard();
      final call = _call({
        'schemaVersion': 1,
        'title': 'Orbit',
        'alternative': 'A planet.',
        'visual': {
          'surfaceId': 'numbers',
          'kind': kind,
          'source': 'onmessage = () => {};',
          'data': {'period': 4},
        },
      }, tool: 'ui_visualize');
      await tester.pumpWidget(
        _app(
          call,
          save: save,
          clipboard: clipboard,
          overrides: [
            visualPlatformProvider.overrideWithValue(VisualPlatform.windows),
            verifiedVisualBackendsProvider.overrideWithValue({VisualPlatform.windows: backend}),
            visualExecutionAllowedProvider.overrideWithValue(true),
          ],
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      // Its progress bar never settles, so frames are pumped by hand until it says it is ready.
      await tester.tap(find.byKey(const ValueKey('surface-actions-numbers')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_entry('copy-source'), findsOneWidget);
      expect(_entry('save-png'), findsNothing, reason: 'not before it has drawn');
      await tester.tapAt(const Offset(790, 590));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      backend.channels.last.ready();
      await tester.pumpAndSettle();
      await _openMenu(tester);
      if (kind == 'document') {
        expect(_entry('save-png'), findsNothing);
      } else {
        expect(_entry('save-svg'), findsNothing);
        expect(_entry('save-csv'), findsNothing);
        await tester.tap(_entry('save-png'));
        await tester.pumpAndSettle();
        expect(save.files.single.bytes, png);
        await _openMenu(tester);
      }
      await tester.tap(_entry('copy-source'));
      await tester.pumpAndSettle();
      expect(clipboard.texts.single, 'onmessage = () => {};');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });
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
      'data': {'toolName': 'ui_render', 'definition': definition},
    };
  }
}

class _PictureSandbox extends FakeVisualSandbox {
  _PictureSandbox(this.png);

  final Uint8List png;

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    final channel = _PictureChannel(start, png);
    channels.add(channel);
    return channel;
  }
}

class _PictureChannel extends FakeVisualChannel implements NativeSurfacePort {
  _PictureChannel(super.start, this.png);

  final Uint8List png;

  @override
  Stream<NativeSurfaceEvent> get events => const Stream.empty();

  @override
  void place({required int x, required int y, required int width, required int height, required double scale}) {}

  @override
  void hide() {}

  @override
  void focus({required bool backwards}) {}

  @override
  Future<Uint8List?> snapshot() async => png;
}
