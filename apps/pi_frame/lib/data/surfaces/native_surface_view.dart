import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../domain/session/native_surface_port.dart';
import 'surface_scene.dart';

/// How long a view must stay put before its window returns: the window follows a moment behind the app's frames.
const _settleDelay = FrameMotionTokens.small;

/// Two renderings of the same pixels can differ by rounding, never by more.
const _channelTolerance = 4;

/// Where a window waits out of sight, as the helper parks it, still drawing at its real size.
const _parked = Offset(-32000, -32000);

/// Pixels of the edge left out of the comparison, where a fractional position is anti-aliased.
const _edge = 2;

/// The place of a native window in the app. The window is drawn above everything Flutter draws, so it is shown only
/// while this view is wholly visible, at rest, and the app's scene there is exactly what this view painted: any
/// dialog, menu, tooltip, pane or edge on top changes a pixel, and hides the window behind a still image of it.
/// Whatever cannot be checked hides it.
class NativeSurfaceView extends StatefulWidget {
  const NativeSurfaceView({super.key, required this.port, required this.label});

  final NativeSurfacePort port;
  final String label;

  @override
  State<NativeSurfaceView> createState() => _NativeSurfaceViewState();
}

class _NativeSurfaceViewState extends State<NativeSurfaceView> {
  final _painted = GlobalKey();
  final _focus = FocusNode(debugLabel: 'native surface');
  late final StreamSubscription<NativeSurfaceEvent> _events;
  late final AppLifecycleListener _lifecycle;
  Timer? _settle;
  Timer? _stillDue;
  Rect? _rect;
  Uint8List? _still;
  FrameTokens? _tokens;
  var _shown = false;
  var _checking = false;
  var _missed = false;
  var _away = false;

  /// The size a still image was last asked for while there was none, so that a failure is not asked for on every frame.
  Size? _asked;

  @override
  void initState() {
    super.initState();
    _events = widget.port.events.listen(_handle);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        // A window that draws no frames can no longer be checked.
        _away = state != AppLifecycleState.resumed && state != AppLifecycleState.inactive;
        if (_away) _hide();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback(_frame);
  }

  @override
  void dispose() {
    _hide();
    _settle?.cancel();
    _stillDue?.cancel();
    _lifecycle.dispose();
    unawaited(_events.cancel());
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tokens = context.tokens;
    // A still image shows the colors it was drawn with: the pattern stands in until the window is back.
    if (_tokens != null && (_tokens!.surface != tokens.surface || _tokens!.border != tokens.border)) {
      _still = null;
      _asked = null;
    }
    _tokens = tokens;
  }

  /// Runs after every frame the app draws, without asking for one.
  void _frame(Duration _) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(_frame);
    _prepareStill();
    final rect = _wholeRect();
    if (rect == null) {
      _rect = null;
      return _hide();
    }
    if (rect != _rect) {
      _rect = rect;
      _hide();
      _settle?.cancel();
      _settle = Timer(_settleDelay, () {
        _settle = null;
        _askAgain();
      });
      return;
    }
    if (_settle != null) return;
    // One readback at a time: a frame drawn meanwhile is looked at afterwards.
    if (_checking) {
      _missed = true;
    } else {
      unawaited(_check(rect));
    }
  }

  /// Takes a still image ahead of the first time the window hides, also for a view that was never wholly visible: its
  /// window draws at its real size out of sight.
  void _prepareStill() {
    final box = context.findRenderObject();
    if (_still != null || _away || _stillDue != null || box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    // Not before the visual says it is ready.
    if (box.size == _asked || !Visibility.of(context)) return;
    _asked = box.size;
    if (!_shown) _place(_parked, box.size, View.of(context).devicePixelRatio);
    _stillDue = Timer(_settleDelay, () {
      _stillDue = null;
      unawaited(_keepStill());
    });
  }

  void _askAgain() {
    if (mounted) {
      WidgetsBinding.instance
        ..scheduleFrame()
        ..ensureVisualUpdate();
    }
  }

  /// Where the view is, or null while any part of it is outside the window or a scrolled area.
  Rect? _wholeRect() {
    final box = context.findRenderObject();
    if (_away || box is! RenderBox || !box.attached || !box.hasSize || !TickerMode.valuesOf(context).enabled) {
      return null;
    }
    final rect = box.localToGlobal(Offset.zero) & box.size;
    bool holds(Rect outer) => outer.inflate(0.5).intersect(rect) == rect;
    if (rect.isEmpty || !holds(Offset.zero & MediaQuery.sizeOf(context))) return null;
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final viewport = scrollable.context.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return null;
      if (!holds(viewport.localToGlobal(Offset.zero) & viewport.size)) return null;
      scrollable = scrollable.context.findAncestorStateOfType<ScrollableState>();
    }
    return rect;
  }

  Future<void> _check(Rect rect) async {
    _checking = true;
    final ratio = View.of(context).devicePixelRatio;
    var clear = false;
    try {
      clear = await _unobstructed(rect, ratio);
    } catch (_) {
      // What cannot be read back counts as covered.
      clear = false;
    }
    _checking = false;
    if (!mounted) return;
    if (_missed) {
      _missed = false;
      _askAgain();
    }
    if (rect != _rect || _settle != null || _away) return;
    if (clear) {
      _show(rect, ratio);
    } else {
      _hide();
    }
  }

  Future<bool> _unobstructed(Rect rect, double ratio) async {
    final scene = surfaceSceneKey.currentContext?.findRenderObject();
    final own = _painted.currentContext?.findRenderObject();
    if (scene is! RenderSurfaceScene || own is! RenderRepaintBoundary) return false;
    final drawn = scene.crop(scene.globalToLocal(rect.topLeft) & rect.size, ratio);
    if (drawn == null) return false;
    final images = await Future.wait([drawn, own.toImage(pixelRatio: ratio)]);
    try {
      final [app, mine] = [for (final image in images) (await image.toByteData())!.buffer.asUint32List()];
      return _samePixels(app, images[0].width, mine, images[1].width, images[1].height);
    } finally {
      for (final image in images) {
        image.dispose();
      }
    }
  }

  void _show(Rect rect, double ratio) {
    if (_shown) return;
    _shown = true;
    _place(rect.topLeft * ratio, rect.size, ratio);
    if (_focus.hasFocus) widget.port.focus(backwards: false);
  }

  /// [origin] is in physical pixels, [size] in logical ones.
  void _place(Offset origin, Size size, double ratio) => widget.port.place(
    x: origin.dx.round(),
    y: origin.dy.round(),
    width: (size.width * ratio).round(),
    height: (size.height * ratio).round(),
    scale: ratio,
  );

  void _hide() {
    if (!_shown) return;
    _shown = false;
    widget.port.hide();
    unawaited(_keepStill());
  }

  Future<void> _keepStill() async {
    final still = await widget.port.snapshot();
    if (still != null && mounted) setState(() => _still = still);
  }

  void _handle(NativeSurfaceEvent event) {
    switch (event) {
      case NativeSurfaceFocusLeft(backwards: true):
        _focus.previousFocus();
      case NativeSurfaceFocusLeft(backwards: false):
        _focus.nextFocus();
      case NativeSurfaceFocusLeft():
        _focus.requestFocus();
      case NativeSurfaceWheel(:final delta):
        _scroll(delta);
    }
  }

  /// Scrolls the nearest scrolled area that can still move that way.
  void _scroll(double delta) {
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final position = scrollable.position;
      final room = delta > 0 ? position.maxScrollExtent - position.pixels : position.pixels - position.minScrollExtent;
      if (room > 0 && position.axis == Axis.vertical) return position.pointerScroll(delta);
      scrollable = scrollable.context.findAncestorStateOfType<ScrollableState>();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final still = _still;
    return Focus(
      focusNode: _focus,
      onFocusChange: (focused) {
        if (focused && _shown) widget.port.focus(backwards: HardwareKeyboard.instance.isShiftPressed);
      },
      child: Semantics(
        container: true,
        label: widget.label,
        child: RepaintBoundary(
          key: _painted,
          // Opaque, and faintly patterned so that a plain panel over any part of it still changes pixels.
          child: CustomPaint(
            painter: _Pattern(tokens.surface),
            child: still == null
                ? const SizedBox.expand()
                : SizedBox.expand(child: Image.memory(still, fit: BoxFit.fill, gaplessPlayback: true)),
          ),
        ),
      ),
    );
  }
}

/// Compares two RGBA images of the same place, [width] pixels wide for [mine].
bool _samePixels(Uint32List app, int appWidth, Uint32List mine, int width, int height) {
  if ((appWidth - width).abs() > 1) return false;
  final columns = appWidth < width ? appWidth : width;
  final rows = app.length ~/ appWidth < height ? app.length ~/ appWidth : height;
  for (var y = _edge; y < rows - _edge; y++) {
    for (var x = _edge; x < columns - _edge; x++) {
      final a = app[y * appWidth + x];
      final b = mine[y * width + x];
      if (a == b) continue;
      for (var shift = 0; shift < 32; shift += 8) {
        if ((((a >> shift) & 0xFF) - ((b >> shift) & 0xFF)).abs() > _channelTolerance) return false;
      }
    }
  }
  return true;
}

/// The size of one square of the pattern.
const _cell = FrameSpace.x2;

/// How far the two colors of the pattern are apart in every channel: more than twice [_channelTolerance], so that no
/// plain color passes for both, and too little to be noticed.
const _patternStep = 10;

class _Pattern extends CustomPainter {
  const _Pattern(this.base);

  final ui.Color base;

  /// [base] a step towards the middle gray.
  ui.Color get accent {
    int step(double channel) {
      final value = (channel * 255).round();
      return value < 128 ? value + _patternStep : value - _patternStep;
    }

    return ui.Color.fromARGB(255, step(base.r), step(base.g), step(base.b));
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = base);
    final squares = Path();
    for (var y = 0.0; y < size.height; y += _cell * 2) {
      for (var x = 0.0; x < size.width; x += _cell * 2) {
        squares.addRect(Rect.fromLTWH(x, y, _cell, _cell));
      }
    }
    canvas
      ..clipRect(Offset.zero & size)
      ..drawPath(
        squares,
        Paint()
          ..color = accent
          ..isAntiAlias = false,
      );
  }

  @override
  bool shouldRepaint(_Pattern old) => old.base != base;
}
