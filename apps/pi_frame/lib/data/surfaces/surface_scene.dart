import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Marks the app's whole scene, so that a view under a native window can read back what the app drew where it is.
final surfaceSceneKey = GlobalKey(debugLabel: 'surface scene');

class SurfaceScene extends SingleChildRenderObjectWidget {
  const SurfaceScene({super.key, super.child});

  @override
  RenderSurfaceScene createRenderObject(BuildContext context) => RenderSurfaceScene();
}

class RenderSurfaceScene extends RenderRepaintBoundary {
  /// What the app last drew inside [rect], or null before it drew anything.
  Future<ui.Image>? crop(Rect rect, double pixelRatio) => switch (layer) {
    final OffsetLayer drawn => drawn.toImage(rect, pixelRatio: pixelRatio),
    _ => null,
  };
}
