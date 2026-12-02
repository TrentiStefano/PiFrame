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

  // #153 settings and composer
  static const link = FrameIcon(
    light: IconData(0xe2e2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronUp = FrameIcon(
    light: IconData(0xe13c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe13c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const article = FrameIcon(
    light: IconData(0xe0a8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0a8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const clearAll = FrameIcon(
    light: IconData(0xec54, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xec54, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stop = FrameIcon(
    light: IconData(0xe46c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stopCircle = FrameIcon(
    light: IconData(0xe46e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sync = FrameIcon(
    light: IconData(0xe094, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe094, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const restart = FrameIcon(
    light: IconData(0xe038, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe038, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const openExternal = FrameIcon(
    light: IconData(0xe5de, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const browser = FrameIcon(
    light: IconData(0xe0f4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fullscreen = FrameIcon(
    light: IconData(0xe0a2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fullscreenExit = FrameIcon(
    light: IconData(0xe09a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe09a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const back = FrameIcon(
    light: IconData(0xe058, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe058, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const forward = FrameIcon(
    light: IconData(0xe06c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe06c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const send = FrameIcon(
    light: IconData(0xe08e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe08e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const play = FrameIcon(
    light: IconData(0xe3d0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3d0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const check = FrameIcon(
    light: IconData(0xe182, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe182, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checkCircle = FrameIcon(
    light: IconData(0xe184, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe184, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const error = FrameIcon(
    light: IconData(0xe4e2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const info = FrameIcon(
    light: IconData(0xe2ce, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2ce, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const warning = FrameIcon(
    light: IconData(0xe4e0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const help = FrameIcon(
    light: IconData(0xe3e8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3e8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const lock = FrameIcon(
    light: IconData(0xe2fa, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2fa, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hourglass = FrameIcon(
    light: IconData(0xe2b2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2b2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const eye = FrameIcon(
    light: IconData(0xe220, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe220, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sliders = FrameIcon(
    light: IconData(0xe432, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe432, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const eyedropper = FrameIcon(
    light: IconData(0xe568, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe568, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const palette = FrameIcon(
    light: IconData(0xe6c8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6c8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const brain = FrameIcon(
    light: IconData(0xe74e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe74e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sparkle = FrameIcon(
    light: IconData(0xe6a2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const robot = FrameIcon(
    light: IconData(0xe762, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe762, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const lightning = FrameIcon(
    light: IconData(0xe2de, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const timer = FrameIcon(
    light: IconData(0xe492, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe492, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const queue = FrameIcon(
    light: IconData(0xe6ac, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const unfold = FrameIcon(
    light: IconData(0xe140, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe140, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const rows = FrameIcon(
    light: IconData(0xe5a2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const listDashes = FrameIcon(
    light: IconData(0xe2f4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const terminalWindow = FrameIcon(
    light: IconData(0xeae8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeae8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const code = FrameIcon(
    light: IconData(0xe1bc, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1bc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bracketsCurly = FrameIcon(
    light: IconData(0xe860, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe860, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileJs = FrameIcon(
    light: IconData(0xeb24, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb24, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const at = FrameIcon(
    light: IconData(0xe0ac, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const globe = FrameIcon(
    light: IconData(0xe288, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe288, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const tag = FrameIcon(
    light: IconData(0xe478, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe478, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const paperclip = FrameIcon(
    light: IconData(0xe39a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe39a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const uploadSimple = FrameIcon(
    light: IconData(0xe4c0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4c0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const downloadSimple = FrameIcon(
    light: IconData(0xe20c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe20c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const arrowCircleDown = FrameIcon(
    light: IconData(0xe028, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe028, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hardDrives = FrameIcon(
    light: IconData(0xe2a0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const devices = FrameIcon(
    light: IconData(0xeba4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeba4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const deviceMobile = FrameIcon(
    light: IconData(0xe1e0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1e0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const network = FrameIcon(
    light: IconData(0xedde, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xedde, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const wrench = FrameIcon(
    light: IconData(0xe5d4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5d4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const package = FrameIcon(
    light: IconData(0xe390, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe390, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const image = FrameIcon(
    light: IconData(0xe2ca, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2ca, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const imageSquare = FrameIcon(
    light: IconData(0xe2cc, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2cc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const imageBroken = FrameIcon(
    light: IconData(0xe7a8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe7a8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const shieldCheck = FrameIcon(
    light: IconData(0xe40c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe40c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const notePencil = FrameIcon(
    light: IconData(0xe34c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe34c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const broadcast = FrameIcon(
    light: IconData(0xe0f2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0f2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const puzzlePiece = FrameIcon(
    light: IconData(0xe596, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe596, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const desktop = FrameIcon(
    light: IconData(0xe560, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe560, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
}
