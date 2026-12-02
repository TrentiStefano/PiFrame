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

// The Phosphor fonts (MIT, Phosphor Icons 2.1) are bundled in this package, in
// assets/fonts/, and declared in its pubspec like the app's other fonts (ADR
// 0027). The package they come from, phosphor_flutter, is not a dependency: its
// 2.1.0 release does not compile on current Flutter, because it subclasses
// IconData. The glyphs are referenced by codepoint, which is the same in every
// weight of the font.
const _lightFamily = 'PhosphorLight';
const _fillFamily = 'PhosphorFill';
const _fontPackage = 'pi_frame_theme';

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

  // #151 transcript area
  static const chevronUp = FrameIcon(
    light: IconData(0xe13c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe13c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronLeft = FrameIcon(
    light: IconData(0xe138, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe138, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const back = FrameIcon(
    light: IconData(0xe058, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe058, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const arrowDown = FrameIcon(
    light: IconData(0xe03e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe03e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const scrollDown = FrameIcon(
    light: IconData(0xe05c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe05c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const error = FrameIcon(
    light: IconData(0xe4e2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const warning = FrameIcon(
    light: IconData(0xe4e0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const success = FrameIcon(
    light: IconData(0xe184, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe184, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const info = FrameIcon(
    light: IconData(0xe2ce, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2ce, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const cancelled = FrameIcon(
    light: IconData(0xe3de, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stop = FrameIcon(
    light: IconData(0xe46c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stopCircle = FrameIcon(
    light: IconData(0xe46e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const terminal = FrameIcon(
    light: IconData(0xe47e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe47e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const split = FrameIcon(
    light: IconData(0xed3c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xed3c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hub = FrameIcon(
    light: IconData(0xe408, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe408, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const agent = FrameIcon(
    light: IconData(0xe762, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe762, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const send = FrameIcon(
    light: IconData(0xe398, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe398, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checklist = FrameIcon(
    light: IconData(0xeadc, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeadc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const check = FrameIcon(
    light: IconData(0xe182, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe182, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const globe = FrameIcon(
    light: IconData(0xe288, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe288, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const thinking = FrameIcon(
    light: IconData(0xe74e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe74e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const usage = FrameIcon(
    light: IconData(0xe158, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe158, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const navigate = FrameIcon(
    light: IconData(0xeade, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeade, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const model = FrameIcon(
    light: IconData(0xe610, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe610, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const conversation = FrameIcon(
    light: IconData(0xe17c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe17c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const tool = FrameIcon(
    light: IconData(0xe5d4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5d4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bolt = FrameIcon(
    light: IconData(0xe2de, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const explore = FrameIcon(
    light: IconData(0xea64, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xea64, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const factCheck = FrameIcon(
    light: IconData(0xe198, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe198, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const plan = FrameIcon(
    light: IconData(0xe6ec, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6ec, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const insights = FrameIcon(
    light: IconData(0xeb58, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb58, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const timer = FrameIcon(
    light: IconData(0xe492, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe492, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const notes = FrameIcon(
    light: IconData(0xe348, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe348, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const quote = FrameIcon(
    light: IconData(0xe660, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe660, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const person = FrameIcon(
    light: IconData(0xe4c2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4c2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const compact = FrameIcon(
    light: IconData(0xe09e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe09e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const openExternal = FrameIcon(
    light: IconData(0xe5de, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const branch = FrameIcon(
    light: IconData(0xe278, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe278, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const cost = FrameIcon(
    light: IconData(0xe550, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe550, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sparkle = FrameIcon(
    light: IconData(0xe6a2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chat = FrameIcon(
    light: IconData(0xe168, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe168, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const extension = FrameIcon(
    light: IconData(0xe596, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe596, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const history = FrameIcon(
    light: IconData(0xe1a0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const download = FrameIcon(
    light: IconData(0xe20c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe20c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const input = FrameIcon(
    light: IconData(0xe428, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe428, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const save = FrameIcon(
    light: IconData(0xe248, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe248, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
}
