import 'dart:math';

import 'surface_diagram.dart';

/// Where each part of a diagram goes, in the diagram's own coordinates.
final class FlowLayout {
  const FlowLayout({
    required this.width,
    required this.height,
    required this.nodes,
    required this.edges,
    required this.groups,
  });

  final double width;
  final double height;
  final Map<String, Rectangle<double>> nodes;

  /// The route of each edge, in the graph's edge order, from its `from` node to its `to` node.
  final List<List<Point<double>>> edges;
  final Map<String, Rectangle<double>> groups;
}

const _nodeGap = 24.0;
const _layerGap = 40.0;
const _labelledLayerGap = 48.0;
const _laneGap = 32.0;
const _groupPadding = 12.0;
const _groupTitle = 24.0;
const _margin = 24.0;
const _portGap = 16.0;
const _loopGap = 16.0;

/// The most places long edges may pass through. It bounds the work and keeps an unreadable tangle from being drawn.
const _maxWaypoints = 1500;
const _orderingPasses = 4;

/// A node, or a waypoint of an edge that spans several layers.
class _Slot {
  _Slot(this.layer, this.lane, this.across, this.along);

  final int layer;
  final int lane;

  /// Its size across the flow and along it.
  final double across;
  final double along;

  final before = <_Slot>[];
  final after = <_Slot>[];

  double order = 0;
  double acrossAt = 0;
  double alongAt = 0;

  /// Where its layer starts and ends along the flow.
  double layerStart = 0;
  double layerEnd = 0;
}

/// A layered layout: layers follow the edges, cycles are turned around, and every group has a band of its own across
/// the flow so that its box can hold no other node. Null when the diagram is too tangled to draw.
/// [sizes] gives each node's width and height.
FlowLayout? layoutFlow(FlowGraph graph, Map<String, Point<double>> sizes) {
  final sideways = graph.direction == FlowDirection.leftRight || graph.direction == FlowDirection.rightLeft;
  final backwards = graph.direction == FlowDirection.bottomUp || graph.direction == FlowDirection.rightLeft;
  final layers = _layers(graph);
  final lanes = <String, int>{
    for (final (index, group) in graph.groups.indexed)
      for (final node in group.nodes) node: index + 1,
  };
  final slots = <String, _Slot>{
    for (final node in graph.nodes)
      node.id: _Slot(
        layers[node.id]!,
        lanes[node.id] ?? 0,
        sideways ? sizes[node.id]!.y : sizes[node.id]!.x,
        sideways ? sizes[node.id]!.x : sizes[node.id]!.y,
      ),
  };
  final all = [...slots.values];

  // Chain each edge through one slot per layer it crosses.
  final chains = <List<_Slot>>[];
  var waypoints = 0;
  for (final edge in graph.edges) {
    final from = slots[edge.from]!;
    final to = slots[edge.to]!;
    if (edge.from == edge.to) {
      chains.add([from]);
      continue;
    }
    final down = from.layer <= to.layer;
    final (upper, lower) = down ? (from, to) : (to, from);
    final chain = [upper];
    for (var layer = upper.layer + 1; layer < lower.layer; layer++) {
      if (++waypoints > _maxWaypoints) return null;
      final waypoint = _Slot(layer, upper.lane, 0, 0);
      all.add(waypoint);
      chain.add(waypoint);
    }
    chain.add(lower);
    for (var i = 1; i < chain.length; i++) {
      chain[i - 1].after.add(chain[i]);
      chain[i].before.add(chain[i - 1]);
    }
    chains.add(down ? chain : chain.reversed.toList());
  }

  final depth = all.fold(0, (most, slot) => max(most, slot.layer)) + 1;
  final rows = List.generate(depth, (_) => <_Slot>[]);
  for (final slot in all) {
    slot.order = rows[slot.layer].length.toDouble();
    rows[slot.layer].add(slot);
  }
  _orderRows(rows);

  // Across the flow: each lane is as wide as its fullest layer, and each layer centres in it.
  final laneCount = graph.groups.length + 1;
  final laneWidth = List.filled(laneCount, 0.0);
  double extent(Iterable<_Slot> row) =>
      row.fold(0.0, (sum, slot) => sum + slot.across) + max(0, row.length - 1) * _nodeGap;
  for (final row in rows) {
    for (var lane = 0; lane < laneCount; lane++) {
      laneWidth[lane] = max(laneWidth[lane], extent(row.where((slot) => slot.lane == lane)));
    }
  }
  final grouped = graph.groups.isNotEmpty;
  // A title sits above its group, which is across a sideways flow and along a vertical one.
  final titleAcross = grouped && sideways ? _groupTitle : 0.0;
  final titleAlong = grouped && !sideways ? _groupTitle : 0.0;
  final padding = grouped ? _groupPadding : 0.0;
  final laneStart = List.filled(laneCount, 0.0);
  var across = _margin;
  for (var lane = 0; lane < laneCount; lane++) {
    if (laneWidth[lane] == 0) continue;
    if (lane > 0) across += padding + titleAcross;
    laneStart[lane] = across;
    across += laneWidth[lane] + (lane > 0 ? padding : 0) + _laneGap;
  }
  final acrossSize = across - _laneGap + _margin;

  final labelled = graph.edges.any((edge) => edge.label.isNotEmpty);
  // Labels on a sideways flow need the room along it that their words take.
  final gap = !labelled ? _layerGap : (sideways ? _labelledLayerGap * 2 : _labelledLayerGap);
  var along = _margin + padding + titleAlong;
  for (final row in rows) {
    final thickness = row.fold(0.0, (most, slot) => max(most, slot.along));
    for (var lane = 0; lane < laneCount; lane++) {
      final members = [...row.where((slot) => slot.lane == lane)];
      var at = laneStart[lane] + (laneWidth[lane] - extent(members)) / 2;
      for (final slot in members) {
        slot
          ..acrossAt = at + slot.across / 2
          ..alongAt = along + thickness / 2
          ..layerStart = along
          ..layerEnd = along + thickness;
        at += slot.across + _nodeGap;
      }
    }
    along += thickness + gap;
  }
  final alongSize = along - gap + _margin + padding;

  Point<double> place(double across, double along) {
    final flow = backwards ? alongSize - along : along;
    return sideways ? Point(flow, across) : Point(across, flow);
  }

  Rectangle<double> boxOf(_Slot slot) {
    final centre = place(slot.acrossAt, slot.alongAt);
    final width = sideways ? slot.along : slot.across;
    final height = sideways ? slot.across : slot.along;
    return Rectangle(centre.x - width / 2, centre.y - height / 2, width, height);
  }

  final nodes = {for (final MapEntry(:key, :value) in slots.entries) key: boxOf(value)};
  final edges = _routes(graph, chains, nodes, place, sideways: sideways);
  final groups = <String, Rectangle<double>>{};
  for (final group in graph.groups) {
    var box = nodes[group.nodes.first]!;
    for (final id in group.nodes.skip(1)) {
      box = box.boundingBox(nodes[id]!);
    }
    groups[group.id] = Rectangle(
      box.left - _groupPadding,
      box.top - _groupPadding - _groupTitle,
      box.width + 2 * _groupPadding,
      box.height + 2 * _groupPadding + _groupTitle,
    );
  }

  // Loops and offset edges can reach past the outer nodes, so the canvas is measured from what is drawn.
  var bounds = Rectangle<double>(0, 0, sideways ? alongSize : acrossSize, sideways ? acrossSize : alongSize);
  for (final point in edges.expand((path) => path)) {
    bounds = bounds.boundingBox(Rectangle(point.x - _margin, point.y - _margin, 2 * _margin, 2 * _margin));
  }
  for (final box in groups.values) {
    bounds = bounds.boundingBox(box);
  }
  final shift = Point(-bounds.left, -bounds.top);
  Rectangle<double> moved(Rectangle<double> box) =>
      Rectangle(box.left + shift.x, box.top + shift.y, box.width, box.height);
  return FlowLayout(
    width: bounds.width,
    height: bounds.height,
    nodes: {for (final MapEntry(:key, :value) in nodes.entries) key: moved(value)},
    edges: [
      for (final path in edges) [for (final point in path) point + shift],
    ],
    groups: {for (final MapEntry(:key, :value) in groups.entries) key: moved(value)},
  );
}

/// The longest path to each node, once a depth-first walk has turned the edges that close a cycle.
Map<String, int> _layers(FlowGraph graph) {
  final next = {for (final node in graph.nodes) node.id: <String>[]};
  for (final edge in graph.edges) {
    if (edge.from != edge.to) next[edge.from]!.add(edge.to);
  }
  final forward = {for (final id in next.keys) id: <String>[]};
  final state = <String, bool>{};
  final finished = <String>[];
  // The graph is bounded to a few dozen nodes, so recursion stays shallow.
  void walk(String id) {
    state[id] = true;
    for (final to in next[id]!) {
      if (state[to] == true) {
        forward[to]!.add(id);
      } else {
        forward[id]!.add(to);
        if (!state.containsKey(to)) walk(to);
      }
    }
    state[id] = false;
    finished.add(id);
  }

  for (final id in next.keys) {
    if (!state.containsKey(id)) walk(id);
  }
  final layers = {for (final id in next.keys) id: 0};
  for (final id in finished.reversed) {
    for (final to in forward[id]!) {
      layers[to] = max(layers[to]!, layers[id]! + 1);
    }
  }
  return layers;
}

/// Sorts each layer by where its neighbours sit, down then up, a fixed number of times.
void _orderRows(List<List<_Slot>> rows) {
  void sort(List<_Slot> row, List<_Slot> Function(_Slot) neighbours) {
    final wanted = <_Slot, double>{
      for (final slot in row)
        slot: neighbours(slot).isEmpty
            ? slot.order
            : neighbours(slot).fold(0.0, (sum, other) => sum + other.order) / neighbours(slot).length,
    };
    row.sort((a, b) {
      final by = wanted[a]!.compareTo(wanted[b]!);
      return by != 0 ? by : a.order.compareTo(b.order);
    });
    for (final (index, slot) in row.indexed) {
      slot.order = index.toDouble();
    }
  }

  for (var pass = 0; pass < _orderingPasses; pass++) {
    for (final row in rows.skip(1)) {
      sort(row, (slot) => slot.before);
    }
    for (final row in rows.reversed.skip(1)) {
      sort(row, (slot) => slot.after);
    }
  }
}

List<List<Point<double>>> _routes(
  FlowGraph graph,
  List<List<_Slot>> chains,
  Map<String, Rectangle<double>> nodes,
  Point<double> Function(double, double) place, {
  required bool sideways,
}) {
  // The edges on one side of a node share its width, in the order of where they lead, so that no two meet it at the
  // same point. A side is a node and whether the edge arrives there from the layer above.
  final sides = <(_Slot, bool), List<(double, int)>>{};
  for (final (index, chain) in chains.indexed) {
    if (chain.length < 2) continue;
    final down = chain.first.layer < chain.last.layer;
    final upper = down ? chain : chain.reversed.toList();
    sides.putIfAbsent((upper.first, false), () => []).add((upper[1].acrossAt, index));
    sides.putIfAbsent((upper.last, true), () => []).add((upper[upper.length - 2].acrossAt, index));
  }
  final ports = <(_Slot, int), double>{};
  for (final MapEntry(key: (slot, _), value: edges) in sides.entries) {
    edges.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final gap = min(_portGap, slot.across / (edges.length + 1));
    for (final (nth, (_, index)) in edges.indexed) {
      ports[(slot, index)] = (nth - (edges.length - 1) / 2) * gap;
    }
  }
  final loops = <String, int>{};

  return [
    for (final (index, edge) in graph.edges.indexed)
      () {
        if (edge.from == edge.to) {
          final nth = loops.update(edge.from, (count) => count + 1, ifAbsent: () => 0);
          return _loop(nodes[edge.from]!, nth, sideways: sideways);
        }
        // Every slanted part lies between two layers, so no edge can pass behind a node it does not join.
        final chain = chains[index];
        final down = chain.first.layer < chain.last.layer;
        final upward = down ? chain : chain.reversed.toList();
        final path = <Point<double>>[];
        for (final (position, slot) in upward.indexed) {
          final across = slot.acrossAt + (ports[(slot, index)] ?? 0);
          void add(double along) {
            final point = place(across, along);
            if (path.isEmpty || path.last != point) path.add(point);
          }

          add(position == 0 ? slot.alongAt + slot.along / 2 : slot.layerStart);
          add(position == upward.length - 1 ? slot.alongAt - slot.along / 2 : slot.layerEnd);
        }
        return down ? path : path.reversed.toList();
      }(),
  ];
}

/// A loop beside the node, on the side the flow does not use. Repeated loops nest outwards.
List<Point<double>> _loop(Rectangle<double> box, int nth, {required bool sideways}) {
  final reach = _nodeGap * 0.75 + nth * _loopGap / 2;
  if (sideways) {
    final left = box.left + box.width * 0.3;
    final right = box.left + box.width * 0.7;
    return [
      Point(left, box.bottom),
      Point(left, box.bottom + reach),
      Point(right, box.bottom + reach),
      Point(right, box.bottom),
    ];
  }
  final top = box.top + box.height * 0.25;
  final bottom = box.top + box.height * 0.75;
  return [
    Point(box.right, top),
    Point(box.right + reach, top),
    Point(box.right + reach, bottom),
    Point(box.right, bottom),
  ];
}
