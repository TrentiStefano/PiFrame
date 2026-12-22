import 'package:pi_frame_protocol/pi_frame_protocol.dart';

/// The largest diagram PiFrame draws. The schema holds the same bounds for structured flowcharts.
const maxFlowNodes = 60;
const maxFlowEdges = 120;
const maxFlowGroups = 8;
const maxFlowLabel = 120;
const maxFlowEdgeLabel = 60;

enum FlowDirection { topDown, bottomUp, leftRight, rightLeft }

enum FlowShape { box, rounded, diamond, circle }

enum FlowLink { arrow, line, dotted, thick }

final class FlowNode {
  const FlowNode({required this.id, required this.label, this.detail = '', this.shape = FlowShape.box});

  final String id;
  final String label;
  final String detail;
  final FlowShape shape;
}

final class FlowEdge {
  const FlowEdge({required this.from, required this.to, this.label = '', this.kind = FlowLink.arrow});

  final String from;
  final String to;
  final String label;
  final FlowLink kind;
}

final class FlowGroup {
  const FlowGroup({required this.id, required this.label, required this.nodes});

  final String id;
  final String label;
  final List<String> nodes;
}

/// What the diagram renderer draws, from a structured flowchart or from Mermaid source.
final class FlowGraph {
  const FlowGraph({required this.direction, required this.nodes, required this.edges, this.groups = const []});

  final FlowDirection direction;
  final List<FlowNode> nodes;
  final List<FlowEdge> edges;
  final List<FlowGroup> groups;

  static FlowGraph fromComponent(SurfaceFlowchart chart) => FlowGraph(
    direction: switch (chart.direction) {
      'BT' => FlowDirection.bottomUp,
      'LR' => FlowDirection.leftRight,
      'RL' => FlowDirection.rightLeft,
      _ => FlowDirection.topDown,
    },
    nodes: [
      for (final node in chart.nodes)
        FlowNode(id: node.id, label: node.label, detail: node.detail, shape: FlowShape.values.byName(node.shape)),
    ],
    edges: [
      for (final edge in chart.edges)
        FlowEdge(from: edge.from, to: edge.to, label: edge.label, kind: FlowLink.values.byName(edge.kind)),
    ],
    groups: [for (final group in chart.groups) FlowGroup(id: group.id, label: group.label, nodes: group.nodes)],
  );
}

/// The rules of a flowchart that the schema cannot express. The worker checks the same ones.
/// Cycles, self-loops, repeated edges and unconnected nodes are ordinary diagrams.
bool isValidSurfaceDiagram(SurfaceComponent component) {
  if (component is! SurfaceFlowchart) return true;
  final SurfaceFlowchart(:nodes, :edges, :groups) = component;
  final known = {for (final node in nodes) node.id};
  if (known.length != nodes.length || {for (final group in groups) group.id}.length != groups.length) return false;
  if (edges.any((edge) => !known.contains(edge.from) || !known.contains(edge.to))) return false;
  final grouped = <String>{};
  return groups.every((group) => group.nodes.every((node) => known.contains(node) && grouped.add(node)));
}

/// Whether the first letter of [text] is from a right-to-left script.
bool isRightToLeft(String text) {
  for (final rune in text.runes) {
    if ((rune >= 0x0590 && rune <= 0x08FF) ||
        (rune >= 0xFB1D && rune <= 0xFDFF) ||
        (rune >= 0xFE70 && rune <= 0xFEFF)) {
      return true;
    }
    final lower = rune | 0x20;
    if ((lower >= 0x61 && lower <= 0x7A) || (rune >= 0x00C0 && rune < 0x0590)) return false;
  }
  return false;
}
