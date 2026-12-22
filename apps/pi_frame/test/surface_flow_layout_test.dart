import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/surface_diagram.dart';
import 'package:pi_frame/domain/session/surface_flow_layout.dart';

FlowGraph _graph(
  List<String> edges, {
  List<String> extra = const [],
  FlowDirection direction = FlowDirection.topDown,
  Map<String, List<String>> groups = const {},
}) {
  final ids = <String>{};
  final links = [for (final edge in edges) FlowEdge(from: edge.split('>')[0], to: edge.split('>')[1])];
  for (final link in links) {
    ids.addAll([link.from, link.to]);
  }
  return FlowGraph(
    direction: direction,
    nodes: [
      for (final id in {...ids, ...extra}) FlowNode(id: id, label: id),
    ],
    edges: links,
    groups: [for (final MapEntry(:key, :value) in groups.entries) FlowGroup(id: key, label: key, nodes: value)],
  );
}

FlowLayout _layout(FlowGraph graph) =>
    layoutFlow(graph, {for (final node in graph.nodes) node.id: const Point(100, 40)})!;

/// No two nodes may cover each other and everything must be inside the canvas.
void _expectDrawable(FlowGraph graph, FlowLayout layout) {
  final canvas = Rectangle<double>(0, 0, layout.width, layout.height);
  expect(layout.nodes.keys.toSet(), graph.nodes.map((node) => node.id).toSet());
  final boxes = layout.nodes.values.toList();
  for (var i = 0; i < boxes.length; i++) {
    expect(canvas.containsRectangle(boxes[i]), isTrue);
    for (var j = i + 1; j < boxes.length; j++) {
      expect(boxes[i].intersects(boxes[j]), isFalse, reason: '${boxes[i]} covers ${boxes[j]}');
    }
  }
  expect(layout.edges, hasLength(graph.edges.length));
  for (final path in layout.edges) {
    expect(path.length, greaterThanOrEqualTo(2));
    for (final point in path) {
      expect(canvas.containsPoint(point), isTrue, reason: '$point');
    }
  }
}

void main() {
  test('ranks a chain along the chosen direction', () {
    double x(FlowLayout layout, String id) => layout.nodes[id]!.left;
    double y(FlowLayout layout, String id) => layout.nodes[id]!.top;
    FlowLayout laid(FlowDirection direction) => _layout(_graph(['a>b', 'b>c'], direction: direction));
    final down = laid(FlowDirection.topDown);
    expect(y(down, 'a') < y(down, 'b') && y(down, 'b') < y(down, 'c'), isTrue);
    final up = laid(FlowDirection.bottomUp);
    expect(y(up, 'a') > y(up, 'b') && y(up, 'b') > y(up, 'c'), isTrue);
    final right = laid(FlowDirection.leftRight);
    expect(x(right, 'a') < x(right, 'b') && x(right, 'b') < x(right, 'c'), isTrue);
    final left = laid(FlowDirection.rightLeft);
    expect(x(left, 'a') > x(left, 'b') && x(left, 'b') > x(left, 'c'), isTrue);
  });

  test('draws cycles, self-loops, disconnected parts, repeated and long edges', () {
    for (final direction in FlowDirection.values) {
      final graph = _graph(
        ['a>b', 'b>c', 'c>a', 'b>b', 'a>b', 'b>a', 'a>d', 'c>d', 'e>f'],
        extra: ['lonely'],
        direction: direction,
      );
      _expectDrawable(graph, _layout(graph));
    }
  });

  test('keeps repeated edges apart', () {
    final layout = _layout(_graph(['a>b', 'a>b', 'b>a']));
    expect({for (final path in layout.edges) path.first.x.round()}.length, 3);
  });

  test('gives every edge its own place on a node, so an arrowhead belongs to one line', () {
    final layout = _layout(_graph(['api>cache', 'cache>reply', 'cache>db', 'db>cache', 'db>reply']));
    final ends = [
      for (final path in layout.edges) ...[path.first, path.last],
    ];
    expect({for (final end in ends) '${end.x.round()},${end.y.round()}'}, hasLength(ends.length));
  });

  test('never runs an edge behind a node it does not join', () {
    final random = Random(7);
    for (var round = 0; round < 40; round++) {
      final names = [for (var i = 0; i < 14; i++) 'n$i'];
      final graph = _graph(
        [for (var i = 0; i < 18; i++) '${names[random.nextInt(14)]}>${names[random.nextInt(14)]}'],
        extra: names,
        direction: FlowDirection.values[round % 4],
        groups: round.isEven
            ? const {}
            : {
                'g': ['n0', 'n1'],
              },
      );
      // Uneven sizes, so a layer is as tall as its tallest node.
      final layout = layoutFlow(graph, {
        for (final (index, node) in graph.nodes.indexed) node.id: Point(100, 30.0 + 20 * (index % 4)),
      })!;
      for (final (index, path) in layout.edges.indexed) {
        final edge = graph.edges[index];
        for (var i = 1; i < path.length; i++) {
          for (var step = 0; step <= 100; step++) {
            final point = path[i - 1] + (path[i] - path[i - 1]) * (step / 100);
            for (final MapEntry(key: id, value: box) in layout.nodes.entries) {
              if (id == edge.from || id == edge.to) continue;
              final inside =
                  point.x > box.left + 1 &&
                  point.x < box.right - 1 &&
                  point.y > box.top + 1 &&
                  point.y < box.bottom - 1;
              expect(inside, isFalse, reason: 'round $round: ${edge.from}>${edge.to} crosses $id');
            }
          }
        }
      }
    }
  });

  test('gives each group a box that holds its members and nothing else', () {
    final graph = _graph(
      ['a>b', 'b>c', 'c>d', 'a>e', 'e>d', 'a>d'],
      groups: {
        'one': ['b', 'c'],
        'two': ['e'],
      },
    );
    for (final direction in FlowDirection.values) {
      final turned = FlowGraph(direction: direction, nodes: graph.nodes, edges: graph.edges, groups: graph.groups);
      final layout = _layout(turned);
      _expectDrawable(turned, layout);
      for (final group in turned.groups) {
        final box = layout.groups[group.id]!;
        for (final MapEntry(key: id, value: node) in layout.nodes.entries) {
          expect(box.intersects(node), group.nodes.contains(id), reason: '${group.id} $id $direction');
        }
      }
      expect(layout.groups['one']!.intersects(layout.groups['two']!), isFalse);
    }
  });

  test('lays out the largest diagram quickly and refuses one whose edges span too far', () {
    final random = Random(1);
    final names = [for (var i = 0; i < maxFlowNodes; i++) 'n$i'];
    final graph = _graph([
      for (var i = 0; i < maxFlowEdges; i++) '${names[random.nextInt(60)]}>${names[random.nextInt(60)]}',
    ], extra: names);
    final watch = Stopwatch()..start();
    layoutFlow(graph, {for (final node in graph.nodes) node.id: const Point(100, 40)});
    final far = _graph([for (var i = 0; i < 59; i++) 'n$i>n${i + 1}', for (var i = 0; i < 61; i++) 'n0>n59']);
    expect(layoutFlow(far, {for (final node in far.nodes) node.id: const Point(100, 40)}), isNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('tells right-to-left text by its first letter', () {
    expect(isRightToLeft('12: مرحبا API'), isTrue);
    expect(isRightToLeft('שלום'), isTrue);
    expect(isRightToLeft('API مرحبا'), isFalse);
    expect(isRightToLeft('42'), isFalse);
  });
}
