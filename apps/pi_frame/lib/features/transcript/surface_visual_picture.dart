import 'dart:typed_data';

import '../../domain/session/surface_component_state.dart';

/// The running renderers of one revision that can give a picture of a custom visual, the latest last.
class VisualPictureState extends SurfaceComponentState {
  final takers = <Future<Uint8List?> Function()>[];

  /// A renderer is nothing the reader changed.
  @override
  bool get isPristine => true;

  @override
  VisualPictureState copy() => VisualPictureState();
}
