import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/surface_diagram.dart';
import 'package:pi_frame/domain/session/surface_mermaid.dart';

FlowGraph _graph(String source) {
  final result = parseMermaid(source);
  expect(result, isA<MermaidGraph>(), reason: source);
  return (result as MermaidGraph).graph;
}

MermaidFailure _failure(String source) {
  final result = parseMermaid(source);
  expect(result, isA<MermaidFailure>(), reason: source);
  return result as MermaidFailure;
}

List<String> _edges(FlowGraph graph) => [
  for (final edge in graph.edges) '${edge.from}>${edge.to} ${edge.kind.name} ${edge.label}'.trim(),
];

void main() {
  test('reads the documented subset', () {
    final graph = _graph('''
%% how a request is served
graph LR
  api(API) --> cache{"Cache hit?"};
  cache -->|yes| done((Done))
  cache -- no --> db[Database]
  db -.-> cache
  db ==> log --- audit[Audit log]
  subgraph store [Storage layer]
    db
    log[Log]
  end
''');
    expect(graph.direction, FlowDirection.leftRight);
    expect(
      [for (final node in graph.nodes) '${node.id}=${node.label}:${node.shape.name}'],
      [
        'api=API:rounded',
        'cache=Cache hit?:diamond',
        'done=Done:circle',
        'db=Database:box',
        'log=Log:box',
        'audit=Audit log:box',
      ],
    );
    expect(_edges(graph), [
      'api>cache arrow',
      'cache>done arrow yes',
      'cache>db arrow no',
      'db>cache dotted',
      'db>log thick',
      'log>audit line',
    ]);
    expect(
      [for (final group in graph.groups) '${group.id}:${group.label}:${group.nodes.join(',')}'],
      ['store:Storage layer:db,log'],
    );
  });

  test('keeps cycles, self-loops, repeated links, disconnected parts and right-to-left labels', () {
    final graph = _graph('''
flowchart TD
  a[مرحبا] --> b --> a
  b --> b
  a --> b
  lonely
''');
    expect(graph.nodes.map((node) => node.id), ['a', 'b', 'lonely']);
    expect(graph.nodes.first.label, 'مرحبا');
    expect(_edges(graph), ['a>b arrow', 'b>a arrow', 'b>b arrow', 'a>b arrow']);
  });

  test('refuses links, scripts, styling, directives and HTML instead of ignoring them', () {
    for (final (line, construct) in [
      ('click a "https://example.test"', 'click'),
      ('click a callback', 'click'),
      ('href a "https://example.test"', 'href'),
      ('style a fill:#f00', 'style'),
      ('classDef hot fill:#f00', 'classDef'),
      ('class a hot', 'class'),
      ('linkStyle 0 stroke:#f00', 'linkStyle'),
      ('a:::hot --> b', ':::'),
      ('a[<b>bold</b>]', 'HTML'),
      ('a["<img src=x onerror=alert(1)>"]', 'HTML'),
      ('a -->|<a href=x>go</a>| b', 'HTML'),
      ('a[one<br/>two]', 'HTML'),
      ('a["#35; entity"]', 'entity'),
      ('a["`**markdown**`"]', 'markdown'),
    ]) {
      final failure = _failure('flowchart TD\n  a --> b\n  $line');
      expect(failure.reason, MermaidReason.unsupported, reason: line);
      expect(failure.construct, construct, reason: line);
      expect(failure.line, 3, reason: line);
    }
    final init = _failure("%%{init: {'theme':'dark', 'securityLevel':'loose'}}%%\nflowchart TD\n a");
    expect((init.reason, init.construct, init.line), (MermaidReason.unsupported, 'init', 1));
  });

  test('names the other diagram types and syntax it cannot draw', () {
    for (final header in ['sequenceDiagram', 'classDiagram', 'gantt', 'pie', 'stateDiagram-v2']) {
      final failure = _failure('$header\n  a: b');
      expect((failure.reason, failure.construct), (MermaidReason.diagramType, header));
    }
    for (final line in [
      'a & b --> c',
      'a --x b',
      'a --o b',
      'a <--> b',
      'a ~~~ b',
      'a ----> b',
      'a ---> b',
      'a ---o b',
      'a -.- b',
      'a === b',
      'a[[subroutine]]',
      'a[(database)]',
      'a>flag]',
      'a{{hex}}',
      'subgraph one\n subgraph two\n x\n end\n end',
      'subgraph one\n direction LR\n end',
      'subgraph one\n x\n end\n x --> one',
    ]) {
      expect(parseMermaid('flowchart TD\n$line'), isA<MermaidFailure>(), reason: line);
    }
  });

  test('refuses malformed sources as a whole', () {
    for (final source in [
      '',
      'flowchart',
      'flowchart XY\n a',
      'flowchart TD',
      'flowchart TD\n a -->',
      'flowchart TD\n --> b',
      'flowchart TD\n a[open',
      'flowchart TD\n a["open]',
      'flowchart TD\n a[x(y)]',
      'flowchart TD\n a b',
      'flowchart TD\n a -->|open b',
      'flowchart TD\n subgraph g\n a',
      'flowchart TD\n a\n end',
      'flowchart TD\n a[ ]',
      '---\ntitle: x\n---\nflowchart TD\n a',
    ]) {
      expect(parseMermaid(source), isA<MermaidFailure>(), reason: source);
    }
  });

  test('stops at the drawing bounds and stays quick on hostile input', () {
    final nodes = 'flowchart TD\n${[for (var i = 0; i < 61; i++) 'n$i'].join('\n')}';
    expect(_failure(nodes).reason, MermaidReason.tooLarge);
    expect(_failure('flowchart TD\n${'a-->b\n' * 121}').reason, MermaidReason.tooLarge);
    expect(_failure('flowchart TD\n a[${'x' * 121}]').reason, MermaidReason.tooLarge);
    final watch = Stopwatch()..start();
    for (final hostile in ['[', '-', '%', '"', '|', '<', ' ', 'a-- ', '(', 'subgraph ']) {
      parseMermaid('flowchart TD\na${hostile * (8000 ~/ hostile.length)}');
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
