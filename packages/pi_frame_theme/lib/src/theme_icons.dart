import 'package:flutter/widgets.dart';

/// One icon by meaning, in the two weights the app uses: [light] at rest and
/// [fill] when it is the current choice (see DESIGN.md, Icons).
///
/// Both weights are the same Phosphor glyph, so a selected control changes
/// weight, not shape.
@immutable
class FrameIcon {
  final IconData light;
  final IconData fill;

  const FrameIcon({required this.light, required this.fill});

  /// The weight for a control: [fill] when [selected], otherwise [light].
  IconData resolve({required bool selected}) => selected ? fill : light;
}

// The Phosphor fonts ship with the app through the phosphor_flutter package
// (pinned in apps/pi_frame/pubspec.yaml; MIT). phosphor_flutter 2.1.0 cannot
// compile on the Flutter SDK in use, because it subclasses IconData, so the
// glyphs are referenced here by codepoint. Codepoints are the same in every
// weight of the font.
const _lightFamily = 'PhosphorLight';
const _fillFamily = 'PhosphorFill';
const _fontPackage = 'phosphor_flutter';

/// The app's icon list, named by meaning. Every icon in the app comes from
/// here, so changing a glyph is a change to one line.
abstract final class FrameIcons {
  static const refresh = FrameIcon(
    light: IconData(0xe036, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe036, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const add = FrameIcon(
    light: IconData(0xe3d4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3d4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const collapse = FrameIcon(
    light: IconData(0xec24, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xec24, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const search = FrameIcon(
    light: IconData(0xe30c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe30c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const clear = FrameIcon(
    light: IconData(0xe4f8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4f8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const close = FrameIcon(
    light: IconData(0xe4f6, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4f6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const pin = FrameIcon(
    light: IconData(0xe3e2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const folder = FrameIcon(
    light: IconData(0xe24a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe24a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const folderOpen = FrameIcon(
    light: IconData(0xe256, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe256, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronDown = FrameIcon(
    light: IconData(0xe136, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe136, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronRight = FrameIcon(
    light: IconData(0xe13a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe13a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const file = FrameIcon(
    light: IconData(0xe23a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe23a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const settings = FrameIcon(
    light: IconData(0xe270, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe270, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const edit = FrameIcon(
    light: IconData(0xe3b4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3b4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const tree = FrameIcon(
    light: IconData(0xe6da, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6da, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const copy = FrameIcon(
    light: IconData(0xe1ca, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1ca, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const delete = FrameIcon(
    light: IconData(0xe4a6, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4a6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const more = FrameIcon(
    light: IconData(0xe1fe, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1fe, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
}
