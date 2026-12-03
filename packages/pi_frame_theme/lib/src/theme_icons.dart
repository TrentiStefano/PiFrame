import 'package:flutter/widgets.dart';

/// One icon by meaning, in the two weights the app uses: [regular] at rest and
/// [fill] when it is the current choice (see DESIGN.md, Icons).
///
/// Both weights are the same Phosphor glyph, so a selected control changes
/// weight, not shape.
@immutable
class FrameIcon {
  final IconData regular;
  final IconData fill;

  const FrameIcon({required this.regular, required this.fill});

  /// The weight for a control: [fill] when [selected], otherwise [regular].
  IconData resolve({required bool selected}) => selected ? fill : regular;
}

// The Phosphor fonts (MIT, Phosphor Icons 2.1) are bundled in this package, in
// assets/fonts/, and declared in its pubspec like the app's other fonts (ADR
// 0027). The package they come from, phosphor_flutter, is not a dependency: its
// 2.1.0 release does not compile on current Flutter, because it subclasses
// IconData. The glyphs are referenced by codepoint, which is the same in every
// weight of the font.
const _regularFamily = 'PhosphorRegular';
const _fillFamily = 'PhosphorFill';
const _fontPackage = 'pi_frame_theme';

/// The app's icon list, named by meaning. Every icon in the app comes from
/// here, so changing a glyph is a change to one line.
abstract final class FrameIcons {
  static const refresh = FrameIcon(
    regular: IconData(0xe036, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe036, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const add = FrameIcon(
    regular: IconData(0xe3d4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3d4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  // Collapsing a pane points to its edge; the collapsed rail expands it with
  // the opposite caret (#169).
  static const collapse = FrameIcon(
    regular: IconData(0xe138, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe138, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const search = FrameIcon(
    regular: IconData(0xe30c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe30c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const clear = FrameIcon(
    regular: IconData(0xe4f8, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4f8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const close = FrameIcon(
    regular: IconData(0xe4f6, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4f6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const pin = FrameIcon(
    regular: IconData(0xe3e2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const folder = FrameIcon(
    regular: IconData(0xe24a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe24a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const folderOpen = FrameIcon(
    regular: IconData(0xe256, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe256, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronDown = FrameIcon(
    regular: IconData(0xe136, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe136, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronRight = FrameIcon(
    regular: IconData(0xe13a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe13a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const file = FrameIcon(
    regular: IconData(0xe23a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe23a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const settings = FrameIcon(
    regular: IconData(0xe270, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe270, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const edit = FrameIcon(
    regular: IconData(0xe3b4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3b4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const tree = FrameIcon(
    regular: IconData(0xe6da, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6da, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const copy = FrameIcon(
    regular: IconData(0xe1ca, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1ca, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const delete = FrameIcon(
    regular: IconData(0xe4a6, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4a6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const more = FrameIcon(
    regular: IconData(0xe1fe, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1fe, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );

  // #154 shared widgets and chrome
  static const menu = FrameIcon(
    regular: IconData(0xe2f0, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2f0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const columns = FrameIcon(
    regular: IconData(0xe546, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe546, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checkbox = FrameIcon(
    regular: IconData(0xe186, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe186, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checkboxEmpty = FrameIcon(
    regular: IconData(0xe45e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe45e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const radioChecked = FrameIcon(
    regular: IconData(0xeb08, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb08, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const radioUnchecked = FrameIcon(
    regular: IconData(0xe18a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe18a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const themeDark = FrameIcon(
    regular: IconData(0xe330, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe330, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const themeLight = FrameIcon(
    regular: IconData(0xe472, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe472, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const insights = FrameIcon(
    regular: IconData(0xe156, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe156, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const linkOff = FrameIcon(
    regular: IconData(0xe2e4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2e4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const gitBranch = FrameIcon(
    regular: IconData(0xe278, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe278, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const globe = FrameIcon(
    regular: IconData(0xe288, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe288, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const caretLeft = FrameIcon(
    regular: IconData(0xe138, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe138, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chevronUp = FrameIcon(
    regular: IconData(0xe13c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe13c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const chat = FrameIcon(
    regular: IconData(0xe168, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe168, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const addCircle = FrameIcon(
    regular: IconData(0xe3d6, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3d6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const collapseAll = FrameIcon(
    regular: IconData(0xe09a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe09a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const clearAll = FrameIcon(
    regular: IconData(0xe21e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe21e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stop = FrameIcon(
    regular: IconData(0xe46e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const terminal = FrameIcon(
    regular: IconData(0xe47e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe47e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const branchAction = FrameIcon(
    regular: IconData(0xe27e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe27e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const review = FrameIcon(
    regular: IconData(0xe34c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe34c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fetch = FrameIcon(
    regular: IconData(0xe1ac, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const pull = FrameIcon(
    regular: IconData(0xe03e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe03e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const push = FrameIcon(
    regular: IconData(0xe08e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe08e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const agent = FrameIcon(
    regular: IconData(0xe762, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe762, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const lock = FrameIcon(
    regular: IconData(0xe2fa, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2fa, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const info = FrameIcon(
    regular: IconData(0xe2ce, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2ce, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const warning = FrameIcon(
    regular: IconData(0xe4e0, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const error = FrameIcon(
    regular: IconData(0xe4e2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const download = FrameIcon(
    regular: IconData(0xe20c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe20c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const success = FrameIcon(
    regular: IconData(0xe184, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe184, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const history = FrameIcon(
    regular: IconData(0xe1a0, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const update = FrameIcon(
    regular: IconData(0xe030, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe030, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sparkle = FrameIcon(
    regular: IconData(0xe6a2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bug = FrameIcon(
    regular: IconData(0xe5f4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const save = FrameIcon(
    regular: IconData(0xe248, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe248, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const folderDelete = FrameIcon(
    regular: IconData(0xe254, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe254, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hidden = FrameIcon(
    regular: IconData(0xe224, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe224, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const link = FrameIcon(
    regular: IconData(0xe2e2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2e2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const scroll = FrameIcon(
    regular: IconData(0xeb7a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb7a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const maximize = FrameIcon(
    regular: IconData(0xe45e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe45e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const restore = FrameIcon(
    regular: IconData(0xe1cc, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1cc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const minimize = FrameIcon(
    regular: IconData(0xe32a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe32a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const check = FrameIcon(
    regular: IconData(0xe182, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe182, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sync = FrameIcon(
    regular: IconData(0xe094, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe094, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileTs = FrameIcon(
    regular: IconData(0xeb26, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb26, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileJs = FrameIcon(
    regular: IconData(0xeb24, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb24, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileCss = FrameIcon(
    regular: IconData(0xeb34, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb34, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileHtml = FrameIcon(
    regular: IconData(0xeb38, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb38, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const filePy = FrameIcon(
    regular: IconData(0xeb2c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb2c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileRs = FrameIcon(
    regular: IconData(0xeb28, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb28, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileCode = FrameIcon(
    regular: IconData(0xe914, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe914, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileImage = FrameIcon(
    regular: IconData(0xea24, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xea24, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fileCsv = FrameIcon(
    regular: IconData(0xeb1c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeb1c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const json = FrameIcon(
    regular: IconData(0xe860, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe860, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const diff = FrameIcon(
    regular: IconData(0xe27c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe27c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );

  // #151 transcript area
  static const chevronLeft = FrameIcon(
    regular: IconData(0xe138, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe138, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const back = FrameIcon(
    regular: IconData(0xe058, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe058, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const arrowDown = FrameIcon(
    regular: IconData(0xe03e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe03e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const scrollDown = FrameIcon(
    regular: IconData(0xe05c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe05c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const cancelled = FrameIcon(
    regular: IconData(0xe3de, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe3de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const stopCircle = FrameIcon(
    regular: IconData(0xe46e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe46e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const split = FrameIcon(
    regular: IconData(0xed3c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xed3c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hub = FrameIcon(
    regular: IconData(0xe408, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe408, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const send = FrameIcon(
    regular: IconData(0xe398, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe398, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const checklist = FrameIcon(
    regular: IconData(0xeadc, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeadc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const thinking = FrameIcon(
    regular: IconData(0xe74e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe74e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const usage = FrameIcon(
    regular: IconData(0xe158, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe158, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const navigate = FrameIcon(
    regular: IconData(0xeade, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeade, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const model = FrameIcon(
    regular: IconData(0xe610, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe610, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const conversation = FrameIcon(
    regular: IconData(0xe17c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe17c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const tool = FrameIcon(
    regular: IconData(0xe5d4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5d4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bolt = FrameIcon(
    regular: IconData(0xe2de, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const explore = FrameIcon(
    regular: IconData(0xea64, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xea64, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const factCheck = FrameIcon(
    regular: IconData(0xe198, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe198, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const plan = FrameIcon(
    regular: IconData(0xe6ec, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6ec, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const timer = FrameIcon(
    regular: IconData(0xe492, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe492, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const notes = FrameIcon(
    regular: IconData(0xe348, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe348, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const quote = FrameIcon(
    regular: IconData(0xe660, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe660, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const person = FrameIcon(
    regular: IconData(0xe4c2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4c2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const compact = FrameIcon(
    regular: IconData(0xe09e, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe09e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const openExternal = FrameIcon(
    regular: IconData(0xe5de, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe5de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const cost = FrameIcon(
    regular: IconData(0xe550, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe550, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const extension = FrameIcon(
    regular: IconData(0xe596, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe596, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const input = FrameIcon(
    regular: IconData(0xe428, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe428, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  // #152 workspace area
  static const forward = FrameIcon(
    regular: IconData(0xe06c, fontFamily: _regularFamily, fontPackage: _fontPackage), // ArrowRight
    fill: IconData(0xe06c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const undo = FrameIcon(
    regular: IconData(0xe038, fontFamily: _regularFamily, fontPackage: _fontPackage), // ArrowCounterClockwise
    fill: IconData(0xe038, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const wrapText = FrameIcon(
    regular: IconData(0xe960, fontFamily: _regularFamily, fontPackage: _fontPackage), // Paragraph
    fill: IconData(0xe960, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const textFields = FrameIcon(
    regular: IconData(0xe6ee, fontFamily: _regularFamily, fontPackage: _fontPackage), // TextAa
    fill: IconData(0xe6ee, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const addToChat = FrameIcon(
    regular: IconData(0xe16e, fontFamily: _regularFamily, fontPackage: _fontPackage), // ChatCircleText
    fill: IconData(0xe16e, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const preview = FrameIcon(
    regular: IconData(0xe220, fontFamily: _regularFamily, fontPackage: _fontPackage), // Eye
    fill: IconData(0xe220, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const unstage = FrameIcon(
    regular: IconData(0xe32c, fontFamily: _regularFamily, fontPackage: _fontPackage), // MinusCircle
    fill: IconData(0xe32c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const article = FrameIcon(
    regular: IconData(0xe0a8, fontFamily: _regularFamily, fontPackage: _fontPackage), // Article
    fill: IconData(0xe0a8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const commit = FrameIcon(
    regular: IconData(0xe27a, fontFamily: _regularFamily, fontPackage: _fontPackage), // GitCommit
    fill: IconData(0xe27a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const merge = FrameIcon(
    regular: IconData(0xe280, fontFamily: _regularFamily, fontPackage: _fontPackage), // GitMerge
    fill: IconData(0xe280, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const expandAll = FrameIcon(
    regular: IconData(0xe536, fontFamily: _regularFamily, fontPackage: _fontPackage), // ArrowsOutLineVertical
    fill: IconData(0xe536, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const newFolder = FrameIcon(
    regular: IconData(0xe258, fontFamily: _regularFamily, fontPackage: _fontPackage), // FolderPlus
    fill: IconData(0xe258, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const viewRows = FrameIcon(
    regular: IconData(0xe5a2, fontFamily: _regularFamily, fontPackage: _fontPackage), // Rows
    fill: IconData(0xe5a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const star = FrameIcon(
    regular: IconData(0xe46a, fontFamily: _regularFamily, fontPackage: _fontPackage), // Star
    fill: IconData(0xe46a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const bookmark = FrameIcon(
    regular: IconData(0xe0ea, fontFamily: _regularFamily, fontPackage: _fontPackage), // BookmarkSimple
    fill: IconData(0xe0ea, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const home = FrameIcon(
    regular: IconData(0xe2c2, fontFamily: _regularFamily, fontPackage: _fontPackage), // House
    fill: IconData(0xe2c2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const offline = FrameIcon(
    regular: IconData(0xe4f2, fontFamily: _regularFamily, fontPackage: _fontPackage), // WifiSlash
    fill: IconData(0xe4f2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const webSearch = FrameIcon(
    regular: IconData(0xe28c, fontFamily: _regularFamily, fontPackage: _fontPackage), // GlobeHemisphereWest
    fill: IconData(0xe28c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const play = FrameIcon(
    regular: IconData(0xe3d2, fontFamily: _regularFamily, fontPackage: _fontPackage), // PlayCircle
    fill: IconData(0xe3d2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const package = FrameIcon(
    regular: IconData(0xe390, fontFamily: _regularFamily, fontPackage: _fontPackage), // Package
    fill: IconData(0xe390, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const docs = FrameIcon(
    regular: IconData(0xe0e6, fontFamily: _regularFamily, fontPackage: _fontPackage), // BookOpen
    fill: IconData(0xe0e6, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const help = FrameIcon(
    regular: IconData(0xe3e8, fontFamily: _regularFamily, fontPackage: _fontPackage), // Question
    fill: IconData(0xe3e8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const leaf = FrameIcon(
    regular: IconData(0xe2da, fontFamily: _regularFamily, fontPackage: _fontPackage), // Leaf
    fill: IconData(0xe2da, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const pause = FrameIcon(
    regular: IconData(0xe3a0, fontFamily: _regularFamily, fontPackage: _fontPackage), // PauseCircle
    fill: IconData(0xe3a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const block = FrameIcon(
    regular: IconData(0xe3de, fontFamily: _regularFamily, fontPackage: _fontPackage), // Prohibit
    fill: IconData(0xe3de, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const cloud = FrameIcon(
    regular: IconData(0xe1aa, fontFamily: _regularFamily, fontPackage: _fontPackage), // Cloud
    fill: IconData(0xe1aa, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const user = FrameIcon(
    regular: IconData(0xe4c2, fontFamily: _regularFamily, fontPackage: _fontPackage), // User
    fill: IconData(0xe4c2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const code = FrameIcon(
    regular: IconData(0xe1bc, fontFamily: _regularFamily, fontPackage: _fontPackage), // Code
    fill: IconData(0xe1bc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );

  // #153 settings and composer
  static const browser = FrameIcon(
    regular: IconData(0xe0f4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const fullscreen = FrameIcon(
    regular: IconData(0xe0a2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0a2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hourglass = FrameIcon(
    regular: IconData(0xe2b2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2b2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const sliders = FrameIcon(
    regular: IconData(0xe432, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe432, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const eyedropper = FrameIcon(
    regular: IconData(0xe568, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe568, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const palette = FrameIcon(
    regular: IconData(0xe6c8, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6c8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const queue = FrameIcon(
    regular: IconData(0xe6ac, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe6ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const unfold = FrameIcon(
    regular: IconData(0xe140, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe140, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const listDashes = FrameIcon(
    regular: IconData(0xe2f4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2f4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const terminalWindow = FrameIcon(
    regular: IconData(0xeae8, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeae8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const at = FrameIcon(
    regular: IconData(0xe0ac, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0ac, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const tag = FrameIcon(
    regular: IconData(0xe478, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe478, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const paperclip = FrameIcon(
    regular: IconData(0xe39a, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe39a, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const uploadSimple = FrameIcon(
    regular: IconData(0xe4c0, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe4c0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const arrowCircleDown = FrameIcon(
    regular: IconData(0xe028, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe028, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const hardDrives = FrameIcon(
    regular: IconData(0xe2a0, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2a0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const devices = FrameIcon(
    regular: IconData(0xeba4, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xeba4, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const deviceMobile = FrameIcon(
    regular: IconData(0xe1e0, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe1e0, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const network = FrameIcon(
    regular: IconData(0xedde, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xedde, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const image = FrameIcon(
    regular: IconData(0xe2ca, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2ca, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const imageSquare = FrameIcon(
    regular: IconData(0xe2cc, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe2cc, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const imageBroken = FrameIcon(
    regular: IconData(0xe7a8, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe7a8, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const shieldCheck = FrameIcon(
    regular: IconData(0xe40c, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe40c, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const broadcast = FrameIcon(
    regular: IconData(0xe0f2, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe0f2, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
  static const desktop = FrameIcon(
    regular: IconData(0xe560, fontFamily: _regularFamily, fontPackage: _fontPackage),
    fill: IconData(0xe560, fontFamily: _fillFamily, fontPackage: _fontPackage),
  );
}
