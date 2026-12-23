import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_device_settings.dart';
import '../../domain/session/surface_component_state.dart';
import '../../domain/session/surface_diagram.dart';
import '../../domain/session/surface_flow_layout.dart';
import '../../domain/session/surface_mermaid.dart';
import '../../ui/code/code_block.dart';
import '../../ui/frame_focus.dart';
import 'native_surface_diagram_painter.dart';
import 'native_surface_view_state.dart';

const _nodeWidth = 168.0;
const _inlineHeight = FrameSpace.x12 * 10;
const _minHeight = FrameSpace.x12 * 2;

/// How much of a capped inline surface a diagram may take, so that there is room around it to scroll by.
const _cappedShare = 0.6;

/// How much of the window an expanded diagram may take.
const _expandedShare = 0.6;
const _zoomStep = 1.25;
const _minScale = 0.2;
const _maxScale = 2.0;

/// Wheel distance that changes the zoom by a factor of e.
const _wheelScale = 400.0;

/// Lays a diagram out around its labels, as it is drawn on screen and exported. Null when it is too large to draw.
FlowLayout? layoutDiagram(FlowGraph graph, TextStyle style, TextScaler scaler) {
  final width = scaler.scale(_nodeWidth);
  double height(FlowNode node) {
    final label = TextPainter(
      text: TextSpan(text: node.label, style: style),
      textDirection: isRightToLeft(node.label) ? TextDirection.rtl : TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: width - 2 * FrameSpace.x4);
    final height = label.height + 2 * FrameSpace.x3;
    label.dispose();
    return math.max(height, FrameSize.rowForm);
  }

  return layoutFlow(graph, {for (final node in graph.nodes) node.id: math.Point(width, height(node))});
}

/// The outline of a node. Every shape reaches the middle of each side of its box, where edges meet it.
ShapeBorder diagramNodeShape(FlowNode node, {required bool selected, required FrameTokens tokens}) {
  final side = BorderSide(color: selected ? tokens.accent : tokens.borderStrong, width: selected ? 2 : 1);
  final corner = BorderRadius.circular(tokens.radiusSm);
  return switch (node.shape) {
    FlowShape.box => RoundedRectangleBorder(side: side, borderRadius: corner),
    FlowShape.rounded => RoundedRectangleBorder(side: side, borderRadius: corner * 3),
    FlowShape.diamond => BeveledRectangleBorder(side: side, borderRadius: corner * 3),
    FlowShape.circle => StadiumBorder(side: side),
  };
}

/// The reader's viewport and selection in one diagram.
class SurfaceDiagramState extends SurfaceComponentState {
  /// Null while the whole diagram is shown, which is until the reader zooms.
  double? scale;

  /// The diagram point in the middle of the view, so that views of different sizes show the same place.
  math.Point<double>? centre;
  String? selected;
  bool showList = false;

  @override
  bool get isPristine => scale == null && selected == null && !showList;

  @override
  SurfaceDiagramState copy() => SurfaceDiagramState()
    ..scale = scale
    ..centre = centre
    ..selected = selected
    ..showList = showList;
}

/// A Flowchart or a Mermaid component. Mermaid source that cannot be read in full is shown as source.
class NativeSurfaceDiagram extends ConsumerStatefulWidget {
  const NativeSurfaceDiagram({super.key, required this.component, required this.view, required this.expanded});

  final SurfaceComponent component;
  final NativeSurfaceViewState view;
  final bool expanded;

  @override
  ConsumerState<NativeSurfaceDiagram> createState() => _NativeSurfaceDiagramState();
}

/// The place of everything in the viewport: its size, the scale in use and the diagram point at its centre.
typedef _Camera = ({Size size, double fit, double scale, Offset centre});

class _NativeSurfaceDiagramState extends ConsumerState<NativeSurfaceDiagram> {
  final _focus = FocusNode();
  MermaidResult? _parsed;
  FlowGraph? _graph;
  FlowLayout? _layout;
  (SurfaceComponent, TextStyle, TextScaler)? _laidOut;

  /// The camera of the last build, which gestures and keys move.
  _Camera? _camera;

  /// Where a pan or pinch began.
  ({double scale, Offset centre, Offset focal})? _start;

  String get _id => widget.component.id;

  SurfaceDiagramState get _state => widget.view.component(_id, SurfaceDiagramState.new);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _prepare(TextStyle style, TextScaler scaler) {
    final key = (widget.component, style, scaler);
    if (_laidOut case (final component, final style, final scaler)
        when identical(component, key.$1) && style == key.$2 && scaler == key.$3) {
      return;
    }
    _laidOut = key;
    switch (widget.component) {
      case final SurfaceMermaid mermaid:
        final parsed = _parsed = parseMermaid(mermaid.source);
        _graph = parsed is MermaidGraph ? parsed.graph : null;
      case final SurfaceFlowchart chart:
        _graph = FlowGraph.fromComponent(chart);
      default:
        break;
    }
    final graph = _graph;
    if (graph == null) return;
    _layout = layoutDiagram(graph, style, scaler);
  }

  // Viewport.

  Offset _clamp(Offset centre, double scale, Size size) {
    final layout = _layout!;
    double along(double value, double view, double content) {
      final half = view / 2 / scale;
      return content <= 2 * half ? content / 2 : value.clamp(half, content - half);
    }

    return Offset(along(centre.dx, size.width, layout.width), along(centre.dy, size.height, layout.height));
  }

  /// A scale within the zoom range, which always reaches the whole diagram.
  double _bounded(double scale) {
    final double least = math.min(_minScale, _camera!.fit);
    return scale.clamp(least, _maxScale);
  }

  void _show(double scale, Offset centre) {
    final camera = _camera!;
    final next = _bounded(scale);
    final at = _clamp(centre, next, camera.size);
    widget.view.change(() {
      _state
        ..scale = next
        ..centre = math.Point(at.dx, at.dy);
    });
  }

  /// Zooms by [factor], keeping what is under [focal] where it is.
  void _zoom(double factor, [Offset? focal]) {
    final camera = _camera!;
    final from = focal == null ? Offset.zero : focal - camera.size.center(Offset.zero);
    final scale = _bounded(camera.scale * factor);
    _show(scale, camera.centre + from / camera.scale - from / scale);
  }

  void _fit() => widget.view.change(() {
    _state
      ..scale = null
      ..centre = null;
  });

  void _onSignal(PointerSignalEvent event) {
    final keys = HardwareKeyboard.instance;
    final factor = switch (event) {
      PointerScrollEvent(:final scrollDelta) when keys.isControlPressed || keys.isMetaPressed => math.exp(
        -scrollDelta.dy / _wheelScale,
      ),
      PointerScaleEvent(:final scale) => scale,
      _ => null,
    };
    // A plain wheel is left to the chat.
    if (factor == null) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) => _zoom(factor, event.localPosition));
  }

  void _onScaleStart(ScaleStartDetails details) =>
      _start = (scale: _camera!.scale, centre: _camera!.centre, focal: details.localFocalPoint);

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final start = _start;
    final camera = _camera;
    if (start == null || camera == null) return;
    // One finger on a diagram that is shown whole changes nothing.
    if (_state.scale == null && details.scale == 1) return;
    final middle = camera.size.center(Offset.zero);
    final scale = _bounded(start.scale * details.scale);
    final under = start.centre + (start.focal - middle) / start.scale;
    _show(scale, under - (details.localFocalPoint - middle) / scale);
  }

  // Selection.

  /// Nodes as they are read: along the flow's lines, top to bottom and left to right.
  List<String> get _reading {
    final layout = _layout!;
    int compare(String a, String b) {
      final one = layout.nodes[a]!;
      final other = layout.nodes[b]!;
      final by = one.top.compareTo(other.top);
      return by != 0 ? by : one.left.compareTo(other.left);
    }

    return [...layout.nodes.keys]..sort(compare);
  }

  String? _next(int by) {
    final order = _reading;
    final at = order.indexOf(_state.selected ?? '');
    if (at < 0) return by > 0 ? order.first : order.last;
    return order[(at + by).clamp(0, order.length - 1)];
  }

  void _select(String? id) {
    widget.view.change(() => _state.selected = id);
    final camera = _camera;
    final box = _layout?.nodes[id];
    if (box == null || camera == null || _state.scale == null) return;
    // Bring a node chosen from the keyboard into a zoomed view.
    final centre = Offset(box.left + box.width / 2, box.top + box.height / 2);
    final visible = Rect.fromCenter(
      center: camera.centre,
      width: camera.size.width / camera.scale,
      height: camera.size.height / camera.scale,
    );
    if (!visible.contains(centre)) _show(camera.scale, centre);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final step = switch (key) {
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      _ => null,
    };
    if (step != null && HardwareKeyboard.instance.isShiftPressed) {
      // At the whole view there is nowhere to pan.
      if (_state.scale == null) return KeyEventResult.ignored;
      _show(_camera!.scale, _camera!.centre + step * (FrameSpace.x12 / _camera!.scale));
    } else if (step != null) {
      _select(_next(step.dx + step.dy > 0 ? 1 : -1));
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _zoom(_zoomStep);
    } else if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
      _zoom(1 / _zoomStep);
    } else if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      _fit();
    } else if (key == LogicalKeyboardKey.escape && _state.selected != null) {
      _select(null);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // Words.

  String _nodeName(String id) => _graph!.nodes.firstWhere((node) => node.id == id).label;

  String? _groupOf(String id) {
    for (final group in _graph!.groups) {
      if (group.nodes.contains(id)) return group.label;
    }
    return null;
  }

  /// Every node and connection, for screen readers and for reading without the drawing.
  String _list(AppStrings strings) {
    final graph = _graph!;
    return [
      '${strings.surfaceDiagramNodes}:',
      for (final node in graph.nodes)
        [
          node.label,
          if (node.detail.isNotEmpty) node.detail,
          if (_groupOf(node.id) case final group?) strings.surfaceDiagramGroup(group),
        ].join('. '),
      if (graph.edges.isNotEmpty) '${strings.surfaceDiagramConnections}:',
      for (final edge in graph.edges) strings.surfaceDiagramLink(_nodeName(edge.from), _nodeName(edge.to), edge.label),
    ].join('\n');
  }

  List<String> _connections(String id, AppStrings strings) => [
    for (final edge in _graph!.edges)
      if (edge.from == id && edge.to == id)
        strings.surfaceDiagramSelf(edge.label)
      else if (edge.from == id)
        strings.surfaceDiagramTo(_nodeName(edge.to), edge.label)
      else if (edge.to == id)
        strings.surfaceDiagramFrom(_nodeName(edge.from), edge.label),
  ];

  String? _failure(AppStrings strings) => switch (_parsed) {
    MermaidFailure(:final reason, :final line, :final construct) => switch (reason) {
      MermaidReason.diagramType => strings.surfaceDiagramBadType(construct),
      MermaidReason.unsupported => strings.surfaceDiagramUnsupported(line, construct),
      MermaidReason.malformed => strings.surfaceDiagramMalformed(line),
      MermaidReason.tooLarge => strings.surfaceDiagramTooLarge,
    },
    _ => null,
  };

  // Widgets.

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final (label, summary) = switch (widget.component) {
      SurfaceFlowchart(:final label, :final summary) ||
      SurfaceMermaid(:final label, :final summary) => (label, summary),
      _ => ('', ''),
    };
    final style = text.body.copyWith(color: tokens.textPrimary);
    final scaler = MediaQuery.textScalerOf(context);
    _prepare(style, scaler);
    final graph = _graph;
    final layout = _layout;
    final selected = graph != null && graph.nodes.any((node) => node.id == _state.selected) ? _state.selected : null;
    final source = widget.component is SurfaceMermaid ? (widget.component as SurfaceMermaid).source : null;
    final secondary = text.body.copyWith(color: tokens.textSecondary);

    return Column(
      spacing: FrameSpace.x2,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: text.label.copyWith(color: tokens.textPrimary)),
        Text(summary, style: secondary),
        if (graph == null || layout == null) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: FrameSpace.x2,
            children: [
              Icon(FrameIcons.warning.regular, size: FrameSize.icon, color: tokens.warning),
              Expanded(child: Text(_failure(strings) ?? strings.surfaceDiagramTooLarge, style: style)),
            ],
          ),
          if (source != null)
            CodeBlock(code: source, language: 'mermaid')
          else if (graph != null)
            SelectableText(_list(strings), style: secondary),
        ] else ...[
          _canvas(graph, layout, selected, style, scaler, strings),
          _controls(strings),
          if (selected == null)
            Text(strings.surfaceDiagramHint, style: text.label.copyWith(color: tokens.textMuted))
          else
            _details(selected, strings),
          if (_state.showList) Text(_list(strings), style: secondary),
        ],
      ],
    );
  }

  Widget _controls(AppStrings strings) {
    Widget button(String name, String label, VoidCallback? onPressed) => FrameFocusRing(
      child: TextButton(key: ValueKey('surface-diagram-$_id-$name'), onPressed: onPressed, child: Text(label)),
    );
    return Wrap(
      spacing: FrameSpace.x2,
      runSpacing: FrameSpace.x1,
      children: [
        button('zoom-in', strings.surfaceDiagramZoomIn, () => _zoom(_zoomStep)),
        button('zoom-out', strings.surfaceDiagramZoomOut, () => _zoom(1 / _zoomStep)),
        button('fit', strings.surfaceDiagramFit, _state.scale == null ? null : _fit),
        button(
          'list',
          _state.showList ? strings.surfaceDiagramHideList : strings.surfaceDiagramShowList,
          () => widget.view.change(() => _state.showList = !_state.showList),
        ),
      ],
    );
  }

  Widget _details(String id, AppStrings strings) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final node = _graph!.nodes.firstWhere((node) => node.id == id);
    final secondary = text.body.copyWith(color: tokens.textSecondary);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(node.label, style: text.bodyLarge.copyWith(color: tokens.textPrimary)),
          if (node.detail.isNotEmpty) Text(node.detail, style: secondary),
          if (_groupOf(id) case final group?) Text(strings.surfaceDiagramGroup(group), style: secondary),
          for (final line in _connections(id, strings)) Text(line, style: secondary),
        ],
      ),
    );
  }

  Widget _canvas(
    FlowGraph graph,
    FlowLayout layout,
    String? selected,
    TextStyle style,
    TextScaler scaler,
    AppStrings strings,
  ) {
    final tokens = context.tokens;
    final cap = ref.watch(surfaceDeviceSettingsProvider.select((settings) => settings.inlineHeight)).pixels;
    final double limit = widget.expanded
        ? math.max(_inlineHeight, MediaQuery.sizeOf(context).height * _expandedShare)
        : cap == null
        ? _inlineHeight
        : math.min(_inlineHeight, cap * _cappedShare);
    final zoomed = _state.scale != null;
    String named(String? id) => id == null ? '' : _nodeName(id);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final double natural = layout.height * math.min(1, width / layout.width);
        final double height = natural.clamp(math.min(_minHeight, limit), limit);
        final size = Size(width, height);
        final fit = [1.0, width / layout.width, height / layout.height].reduce(math.min);
        final scale = _state.scale ?? fit;
        final stored = _state.centre;
        final centre = _clamp(
          zoomed && stored != null ? Offset(stored.x, stored.y) : Offset(layout.width / 2, layout.height / 2),
          scale,
          size,
        );
        _camera = (size: size, fit: fit, scale: scale, centre: centre);
        final origin = size.center(Offset.zero) - centre * scale;

        return Semantics(
          container: true,
          label: _list(strings),
          value: selected == null ? strings.surfaceDiagramHint : named(selected),
          increasedValue: named(_next(1)),
          decreasedValue: named(_next(-1)),
          onIncrease: () => _select(_next(1)),
          onDecrease: () => _select(_next(-1)),
          child: FrameFocusRing(
            child: Focus(
              focusNode: _focus,
              onKeyEvent: _onKey,
              child: ExcludeSemantics(
                child: Listener(
                  onPointerSignal: _onSignal,
                  child: RawGestureDetector(
                    key: ValueKey('surface-diagram-$_id-canvas'),
                    behavior: HitTestBehavior.opaque,
                    gestures: {
                      ScaleGestureRecognizer: GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
                        () => ScaleGestureRecognizer(debugOwner: this),
                        (recognizer) => recognizer
                          // Until the reader zooms, a drag or a two-finger scroll belongs to the chat: the
                          // recognizer keeps its wider slop and leaves the trackpad alone. Afterwards it claims a
                          // drag before the chat does.
                          ..supportedDevices = {
                            PointerDeviceKind.touch,
                            PointerDeviceKind.stylus,
                            PointerDeviceKind.mouse,
                            if (zoomed) PointerDeviceKind.trackpad,
                          }
                          ..gestureSettings = zoomed
                              ? const DeviceGestureSettings(touchSlop: kTouchSlop / 3)
                              : MediaQuery.maybeGestureSettingsOf(context)
                          ..onStart = _onScaleStart
                          ..onUpdate = _onScaleUpdate,
                      ),
                    },
                    child: ClipRect(
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: 0,
                          minHeight: 0,
                          maxWidth: double.infinity,
                          maxHeight: double.infinity,
                          child: Transform(
                            transform: Matrix4.identity()
                              ..translateByDouble(origin.dx, origin.dy, 0, 1)
                              ..scaleByDouble(scale, scale, 1, 1),
                            child: SizedBox(
                              width: layout.width,
                              height: layout.height,
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: DiagramPainter(
                                        graph: graph,
                                        layout: layout,
                                        tokens: tokens,
                                        labelStyle: FrameText.of(context).caption.copyWith(color: tokens.textSecondary),
                                        textScaler: scaler,
                                        selected: selected,
                                      ),
                                    ),
                                  ),
                                  for (final node in graph.nodes)
                                    Positioned.fromRect(
                                      rect: Rect.fromLTWH(
                                        layout.nodes[node.id]!.left,
                                        layout.nodes[node.id]!.top,
                                        layout.nodes[node.id]!.width,
                                        layout.nodes[node.id]!.height,
                                      ),
                                      child: _node(node, node.id == selected, style, scaler),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _node(FlowNode node, bool selected, TextStyle style, TextScaler scaler) {
    final tokens = context.tokens;
    final shape = diagramNodeShape(node, selected: selected, tokens: tokens);
    return Material(
      color: tokens.surfaceElevated,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('surface-diagram-$_id-node-${node.id}'),
        // The diagram holds the focus and the semantics.
        canRequestFocus: false,
        excludeFromSemantics: true,
        onTap: () {
          _focus.requestFocus();
          _select(selected ? null : node.id);
        },
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x4),
            child: Text(
              node.label,
              textDirection: isRightToLeft(node.label) ? TextDirection.rtl : TextDirection.ltr,
              textAlign: TextAlign.center,
              textScaler: scaler,
              style: style,
            ),
          ),
        ),
      ),
    );
  }
}
