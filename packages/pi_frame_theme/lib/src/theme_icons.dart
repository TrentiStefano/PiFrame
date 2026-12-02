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

  // #154 shared widgets and chrome
  static const menu = FrameIcon(
    light: IconData(0xe2f0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2f0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const columns = FrameIcon(
    light: IconData(0xe546, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe546, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checkbox = FrameIcon(
    light: IconData(0xe186, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe186, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checkboxEmpty = FrameIcon(
    light: IconData(0xe45e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe45e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const radioChecked = FrameIcon(
    light: IconData(0xeb08, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb08, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const radioUnchecked = FrameIcon(
    light: IconData(0xe18a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe18a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const themeDark = FrameIcon(
    light: IconData(0xe330, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe330, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const themeLight = FrameIcon(
    light: IconData(0xe472, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe472, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const insights = FrameIcon(
    light: IconData(0xe156, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe156, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const linkOff = FrameIcon(
    light: IconData(0xe2e4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2e4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const gitBranch = FrameIcon(
    light: IconData(0xe278, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe278, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const globe = FrameIcon(
    light: IconData(0xe288, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe288, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const caretLeft = FrameIcon(
    light: IconData(0xe138, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe138, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronUp = FrameIcon(
    light: IconData(0xe13c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe13c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chat = FrameIcon(
    light: IconData(0xe168, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe168, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const addCircle = FrameIcon(
    light: IconData(0xe3d6, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3d6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const collapseAll = FrameIcon(
    light: IconData(0xe09a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe09a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const clearAll = FrameIcon(
    light: IconData(0xe21e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe21e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stop = FrameIcon(
    light: IconData(0xe46e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const terminal = FrameIcon(
    light: IconData(0xe47e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe47e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const branchAction = FrameIcon(
    light: IconData(0xe27e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe27e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const review = FrameIcon(
    light: IconData(0xe34c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe34c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fetch = FrameIcon(
    light: IconData(0xe1ac, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const pull = FrameIcon(
    light: IconData(0xe03e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe03e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const push = FrameIcon(
    light: IconData(0xe08e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe08e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const agent = FrameIcon(
    light: IconData(0xe762, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe762, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const lock = FrameIcon(
    light: IconData(0xe2fa, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2fa, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const info = FrameIcon(
    light: IconData(0xe2ce, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2ce, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const warning = FrameIcon(
    light: IconData(0xe4e0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const error = FrameIcon(
    light: IconData(0xe4e2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const download = FrameIcon(
    light: IconData(0xe20c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe20c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const success = FrameIcon(
    light: IconData(0xe184, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe184, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const history = FrameIcon(
    light: IconData(0xe1a0, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const update = FrameIcon(
    light: IconData(0xe030, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe030, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sparkle = FrameIcon(
    light: IconData(0xe6a2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bug = FrameIcon(
    light: IconData(0xe5f4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const save = FrameIcon(
    light: IconData(0xe248, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe248, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const folderDelete = FrameIcon(
    light: IconData(0xe254, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe254, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hidden = FrameIcon(
    light: IconData(0xe224, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe224, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const link = FrameIcon(
    light: IconData(0xe2e2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const scroll = FrameIcon(
    light: IconData(0xeb7a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb7a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const maximize = FrameIcon(
    light: IconData(0xe45e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe45e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const restore = FrameIcon(
    light: IconData(0xe1cc, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1cc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const minimize = FrameIcon(
    light: IconData(0xe32a, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe32a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const check = FrameIcon(
    light: IconData(0xe182, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe182, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sync = FrameIcon(
    light: IconData(0xe094, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe094, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileTs = FrameIcon(
    light: IconData(0xeb26, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb26, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileJs = FrameIcon(
    light: IconData(0xeb24, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb24, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileCss = FrameIcon(
    light: IconData(0xeb34, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb34, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileHtml = FrameIcon(
    light: IconData(0xeb38, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb38, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const filePy = FrameIcon(
    light: IconData(0xeb2c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb2c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileRs = FrameIcon(
    light: IconData(0xeb28, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb28, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileCode = FrameIcon(
    light: IconData(0xe914, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe914, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileImage = FrameIcon(
    light: IconData(0xea24, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xea24, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileCsv = FrameIcon(
    light: IconData(0xeb1c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb1c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const json = FrameIcon(
    light: IconData(0xe860, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe860, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const diff = FrameIcon(
    light: IconData(0xe27c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe27c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );

  // #151 transcript area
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
  static const cancelled = FrameIcon(
    light: IconData(0xe3de, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stopCircle = FrameIcon(
    light: IconData(0xe46e, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const split = FrameIcon(
    light: IconData(0xed3c, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xed3c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hub = FrameIcon(
    light: IconData(0xe408, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe408, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const send = FrameIcon(
    light: IconData(0xe398, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe398, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checklist = FrameIcon(
    light: IconData(0xeadc, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeadc, fontFamily: _fillFamily, fontPackage: _fontPackage),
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
  static const cost = FrameIcon(
    light: IconData(0xe550, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe550, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const extension = FrameIcon(
    light: IconData(0xe596, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe596, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const input = FrameIcon(
    light: IconData(0xe428, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe428, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  );
  // #152 workspace area
  static const forward = FrameIcon(
    light: IconData(0xe06c, fontFamily: _lightFamily, fontPackage: _fontPackage), // ArrowRight
    fill: IconData(0xe06c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const undo = FrameIcon(
    light: IconData(0xe038, fontFamily: _lightFamily, fontPackage: _fontPackage), // ArrowCounterClockwise
    fill: IconData(0xe038, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const wrapText = FrameIcon(
    light: IconData(0xe960, fontFamily: _lightFamily, fontPackage: _fontPackage), // Paragraph
    fill: IconData(0xe960, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const textFields = FrameIcon(
    light: IconData(0xe6ee, fontFamily: _lightFamily, fontPackage: _fontPackage), // TextAa
    fill: IconData(0xe6ee, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const addToChat = FrameIcon(
    light: IconData(0xe16e, fontFamily: _lightFamily, fontPackage: _fontPackage), // ChatCircleText
    fill: IconData(0xe16e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const preview = FrameIcon(
    light: IconData(0xe220, fontFamily: _lightFamily, fontPackage: _fontPackage), // Eye
    fill: IconData(0xe220, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const unstage = FrameIcon(
    light: IconData(0xe32c, fontFamily: _lightFamily, fontPackage: _fontPackage), // MinusCircle
    fill: IconData(0xe32c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const article = FrameIcon(
    light: IconData(0xe0a8, fontFamily: _lightFamily, fontPackage: _fontPackage), // Article
    fill: IconData(0xe0a8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const commit = FrameIcon(
    light: IconData(0xe27a, fontFamily: _lightFamily, fontPackage: _fontPackage), // GitCommit
    fill: IconData(0xe27a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const merge = FrameIcon(
    light: IconData(0xe280, fontFamily: _lightFamily, fontPackage: _fontPackage), // GitMerge
    fill: IconData(0xe280, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const expandAll = FrameIcon(
    light: IconData(0xe536, fontFamily: _lightFamily, fontPackage: _fontPackage), // ArrowsOutLineVertical
    fill: IconData(0xe536, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const newFolder = FrameIcon(
    light: IconData(0xe258, fontFamily: _lightFamily, fontPackage: _fontPackage), // FolderPlus
    fill: IconData(0xe258, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const viewRows = FrameIcon(
    light: IconData(0xe5a2, fontFamily: _lightFamily, fontPackage: _fontPackage), // Rows
    fill: IconData(0xe5a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const star = FrameIcon(
    light: IconData(0xe46a, fontFamily: _lightFamily, fontPackage: _fontPackage), // Star
    fill: IconData(0xe46a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bookmark = FrameIcon(
    light: IconData(0xe0ea, fontFamily: _lightFamily, fontPackage: _fontPackage), // BookmarkSimple
    fill: IconData(0xe0ea, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const home = FrameIcon(
    light: IconData(0xe2c2, fontFamily: _lightFamily, fontPackage: _fontPackage), // House
    fill: IconData(0xe2c2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const offline = FrameIcon(
    light: IconData(0xe4f2, fontFamily: _lightFamily, fontPackage: _fontPackage), // WifiSlash
    fill: IconData(0xe4f2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const webSearch = FrameIcon(
    light: IconData(0xe28c, fontFamily: _lightFamily, fontPackage: _fontPackage), // GlobeHemisphereWest
    fill: IconData(0xe28c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const play = FrameIcon(
    light: IconData(0xe3d2, fontFamily: _lightFamily, fontPackage: _fontPackage), // PlayCircle
    fill: IconData(0xe3d2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const package = FrameIcon(
    light: IconData(0xe390, fontFamily: _lightFamily, fontPackage: _fontPackage), // Package
    fill: IconData(0xe390, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const docs = FrameIcon(
    light: IconData(0xe0e6, fontFamily: _lightFamily, fontPackage: _fontPackage), // BookOpen
    fill: IconData(0xe0e6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const help = FrameIcon(
    light: IconData(0xe3e8, fontFamily: _lightFamily, fontPackage: _fontPackage), // Question
    fill: IconData(0xe3e8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const leaf = FrameIcon(
    light: IconData(0xe2da, fontFamily: _lightFamily, fontPackage: _fontPackage), // Leaf
    fill: IconData(0xe2da, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const pause = FrameIcon(
    light: IconData(0xe3a0, fontFamily: _lightFamily, fontPackage: _fontPackage), // PauseCircle
    fill: IconData(0xe3a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const block = FrameIcon(
    light: IconData(0xe3de, fontFamily: _lightFamily, fontPackage: _fontPackage), // Prohibit
    fill: IconData(0xe3de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const cloud = FrameIcon(
    light: IconData(0xe1aa, fontFamily: _lightFamily, fontPackage: _fontPackage), // Cloud
    fill: IconData(0xe1aa, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const user = FrameIcon(
    light: IconData(0xe4c2, fontFamily: _lightFamily, fontPackage: _fontPackage), // User
    fill: IconData(0xe4c2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const code = FrameIcon(
    light: IconData(0xe1bc, fontFamily: _lightFamily, fontPackage: _fontPackage), // Code
    fill: IconData(0xe1bc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );

  // #153 settings and composer
  static const browser = FrameIcon(
    light: IconData(0xe0f4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fullscreen = FrameIcon(
    light: IconData(0xe0a2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hourglass = FrameIcon(
    light: IconData(0xe2b2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2b2, fontFamily: _fillFamily, fontPackage: _fontPackage),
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
  static const queue = FrameIcon(
    light: IconData(0xe6ac, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const unfold = FrameIcon(
    light: IconData(0xe140, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe140, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const listDashes = FrameIcon(
    light: IconData(0xe2f4, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const terminalWindow = FrameIcon(
    light: IconData(0xeae8, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xeae8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const at = FrameIcon(
    light: IconData(0xe0ac, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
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
  static const broadcast = FrameIcon(
    light: IconData(0xe0f2, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0f2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const desktop = FrameIcon(
    light: IconData(0xe560, fontFamily: _lightFamily, fontPackage: _fontPackage),
    fill: IconData(0xe560, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
}
