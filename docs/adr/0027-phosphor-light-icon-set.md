# ADR 0027: Phosphor Light Icon Set

- **Status:** Accepted
- **Confirmation Date:** 2026-12-02
- **Stakeholder Decision Reference:** Spec #149 (grilling session, 2026-12-02)

## Context

PiFrame drew its icons from Material's outlined set. Those glyphs look generic and heavy next to the light typography
and quiet chrome of ADR 0024. Icons were also picked ad hoc wherever they were needed, so no single place said which
glyph meant "close" or "agent". A selected control showed that it was selected only through colour, because its icon
was the same glyph as when it was idle.

## Decision

Every icon in the app is a [Phosphor](https://phosphoricons.com) icon in the **Light** weight (MIT). The selected state is
the one exception: a control that is the current choice shows the **Fill** weight of the same glyph, so selection is
shown by shape as well as colour.

- Icons come from one list, `FrameIcons` in the theme package (`packages/pi_frame_theme/`). Entries are named by meaning
  (`close`, `copy`, `tree`), and each entry is a `FrameIcon` holding its `light` and `fill` glyphs.
- `FrameIconAction` and `FrameListRow` choose the weight from their own `selected` flag. Other controls pick `.light` or
  `.fill` from the `FrameIcon` directly.
- Status icons and icons that are not controls always stay Light, so Fill only ever means "selected".
- The weight changes by an instant glyph swap, with no crossfade.

The two fonts, `Phosphor-Light.ttf` and `Phosphor-Fill.ttf`, are bundled in `packages/pi_frame_theme/assets/fonts/` and
declared in that package's pubspec as the families `PhosphorLight` and `PhosphorFill`, the same way ADR 0017 bundles the
app's fonts. The MIT licence text sits next to them as `Phosphor-MIT.txt`. `FrameIcons` refers to each glyph by its font
codepoint with `fontPackage: 'pi_frame_theme'`, because the `phosphor_flutter` package is not used: its 2.1.0 release
(the latest) does not compile on current Flutter, since it subclasses `IconData`.

A Regular weight, shown on hover, is a possible later step. It would be a third field on `FrameIcon` and a change in the
two shared widgets, and it is not part of this decision.

## Consequences

One icon family and one place to change a glyph. Icons stay the same across custom themes, because theme files cannot
change the set. Light strokes are thinner, so dark-theme legibility has to be checked in real captures (DESIGN.md).

## Alternatives Rejected

- **Material icons (kept).** Heavier and generic next to the app's typography, and they carry no selected weight.
- **Lucide.** A consistent line set, but it has one weight. Selection would then only be colour, the problem this
  decision fixes.
- **Phosphor Regular for every icon.** Heavier than the quiet chrome of ADR 0024, and it leaves no lighter weight for
  the Fill contrast to lean on.
