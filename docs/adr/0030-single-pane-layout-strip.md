# ADR 0030: The Single-Pane Layout as an Edge-Swiped Strip

- **Status:** Accepted
- **Confirmation Date:** 2026-12-14
- **Extends:** ADR 0022 (one workspace window)

## Context

ADR 0022 shows one pane at a time below 900 px, switched by a pane selector, with the sessions list in a drawer. On an
iPhone the home-screen app has no system back gesture, so moving between the sessions list, the chat pane and the
companion panes takes taps only, and the app does not feel native. In a Safari tab, Safari owns both screen edges.

## Decision

In the single-pane layout, the sessions list, the chat pane, the repository pane and the third companion pane form one
ordered strip: **sessions list, chat, files, third pane**.

1. **The sessions list is a page, not a drawer.** It sits behind the chat, as in iOS Mail. Tapping a session slides
   its chat in from the right. Launch lands on the last open session's chat, or on the list when none was open. Wider
   layouts keep the drawer.
2. **Edge swipes move one step.** A swipe from the left edge goes one step back, a swipe from the right edge one step
   forward. The page follows the finger from a narrow edge zone, with the page below in parallax and dimmed. A release
   past half the width or a flick completes the move, anything else springs back. Horizontal scrolling inside a page
   is not taken over.
3. **Only in the home-screen app.** In a Safari tab, edge swipes are off and the browser history is left alone.
4. **Taps slide too.** A tap on the pane selector moves along the strip with the same spring as a completed swipe,
   starting in the next frame and interruptible.
5. **Covered pages do not swipe.** While a dialog, a UI request, an anchored menu, the context panel or the Agents
   sheet is open, edge swipes are off. The context panel and the Agents sheet close by being dragged toward their own
   edge.
6. **Keyboard.** A swipe from the composer closes the keyboard only when it completes; the draft is kept.

## Consequences

Every page change is reachable both by swipe and by tap. Panes keep their state across moves, as ADR 0022 requires; the
repository pane and the third pane load after the chat's first messages are drawn instead of at session open. Swipe
behaviour is covered by widget tests at iPhone sizes; final acceptance is on a real iPhone 12.

## Alternatives Rejected

- **Material drawer with an edge drag.** Keeps the sessions list over part of the chat, unlike iOS navigation.
- **Browser-history entries for each move.** Needed only in a Safari tab, which is not the target.
- **Instant switch on tap.** Breaks the sense that the panes are one strip.
