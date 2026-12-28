# Release readiness of generated surfaces

What was checked end to end for [#340](https://github.com/TrentiStefano/PiFrame/issues/340), on which target, and what
is still open. Checked on 2026-12-27 on Windows 11 with Pi 1.10.0 unless a row says otherwise. The Mac rows are from
2026-12-27 and 2026-12-28, see [On a Mac](#on-a-mac).

**Verdict:** native views and forms are ready on every target that is built. Custom visuals are ready on Windows, in
Chrome and Firefox on a computer and in the iPhone home-screen app. They stay off on macOS and Linux until
[#309](https://github.com/TrentiStefano/PiFrame/issues/309) and
[#325](https://github.com/TrentiStefano/PiFrame/issues/325) are done.

## By target

| | Windows app | Web, Chrome and Firefox on a computer | iPhone home-screen app | macOS app, arm64 | Linux app |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Native views, forms, history | real app, below | widget and daemon tests; not tried in a browser | not tried on the phone; the web tests | real app, below | widget tests in CI; the app was not run |
| Isolation of custom visuals | `egress`, `libraries` and `boundaries` pass | `product-check.mjs` matches its expected results | by hand on 2026-12-23, not repeated | not verified, so none runs | not verified, so none runs |
| Termination | endless loops, memory and message floods, killed processes | endless loops and message floods; **no memory limit** | endless loop, flood and 300 MB by hand | none runs | none runs |
| Fallback | text summary, reason and source (widget tests) | same | same | seen in the real app; it is what every custom visual shows | widget tests; it is what every custom visual shows |
| Accessibility | names, targets, contrast, large text, Tab reach and reduced motion in widget tests; **no screen reader** | same tests; not tried in a browser | not tried with VoiceOver | same tests; VoiceOver and Reduce motion by hand | same tests; not tried |
| Performance | [measured](../../apps/surface_host_windows/README.md#evidence) for #338: 2 of 1420 frames over 16.7 ms with 20 moving visuals | longest gap between page frames reported by `product-check.mjs` | longest gap 43 ms with a drawing, 341 ms in one touch run, cause unknown | not measured | not measured |

Details: [Windows helper](../../apps/surface_host_windows/README.md),
[web and iPhone](../prototypes/generated-surface-web/README.md).

## The journey

`node tools/harness/surface-journey.mjs` goes through the real Windows app with fake Pi and passes all eleven steps:
saved views, an older form's choice of values, a local edit and its confirmation, the submission, revisions, export, a
side conversation that leaves the session file unchanged, a fork made before an update, a prompt sent while the daemon
is gone, custom visuals, and the light theme at 664 px. It checks that a visual's controls are there; that it draws was
read from the captures.

`test/e2e/src/surface_journey_e2e.spec.ts` and `surface_submission_e2e.spec.ts` do the same against the daemon, in the gate:

| Fault or limit | Result |
| :--- | :--- |
| Connection dropped, cut inside a frame, or repeating every frame | the answer and its views arrive whole, once |
| Visual of 1 MiB of program and 2 MiB of data | listed by name, read whole, no frame over 4 MiB |
| Daemon restart, then the parent chat deleted | a fork keeps its own revision |
| Submission repeated, or made from an old revision | accepted once; the old one needs the reader's choice |
| Prompt sent right behind the reattach after a restart | reaches the saved chat |

Two faults were found this way and fixed, each with a regression test:

- The first prompt after a daemon restart could be refused with "Session not found", because it arrived before the
  daemon had reopened the chat.
- A prompt that failed while the daemon restarted vanished from the chat when the app reconnected. It now stays, with
  its reason and the button to send it again.

## On a Mac

`surface-journey.mjs` passed all eleven steps with the real macOS app, a debug build with fake Pi, on GitHub's
`macos-15` arm64 computer ([run](https://github.com/TrentiStefano/PiFrame/actions/runs/52142627734)). Its step for custom
visuals checks the fallback there.

A person then used the packaged app on an arm64 MacBook, with a real Pi and a real sign-in. Two test builds were made
from `main`; the second ([run](https://github.com/TrentiStefano/PiFrame/actions/runs/52162312593)) has the fixes below.

| Tried by hand | Result |
| :--- | :--- |
| Charts from a real model, saved from the expanded view | works |
| The menu of a chart in the chat | closed at once in the first build; works since [#370](https://github.com/TrentiStefano/PiFrame/pull/370) |
| Pi open in Terminal in the same project | the chat is read-only, and writable again once Pi is closed, since [#369](https://github.com/TrentiStefano/PiFrame/pull/369) |
| VoiceOver through a chart and a form | names are read out |
| Reduce motion in System Settings | menus and the expanded view do not move |

These are one person's reports, without captures. An Intel Mac was not tried.

Custom visuals are off in the app. Their isolation was tried apart from it, in a
[prototype](../../tools/surface_macos/README.md) with its own results and limits.

## Models

`node tools/scripts/check-surface-models.mjs` asks for a chart, a form, a simulation, an update in place and an answer
that needs no view. A refused call is one PiFrame rejected with a reason; the model then tries again.

| Model | Tasks done | Refused calls |
| :--- | :--- | :--- |
| `anthropic/claude-haiku-5-5`, four runs | 5 of 5 each time | one or two in most charts, forms and simulations: a `false` field left out, or malformed arguments |
| `openai-codex/gpt-6-luna`, one run | 5 of 5 | 1: an update named a component that did not exist |
| A local model | **not tested** | the server on the test computer needs a token |

These are few runs of short prompts: they show that the declarations work, not how often. The declaration now says that
a `false` field must be written too. In the three runs after that change no table was refused, but most charts and every
form still were, once.

## Outstanding

- Custom visuals on macOS and Linux: #309, #325. On macOS the maintainer first has to accept settings of WebKit that
  are not public ([prototype](../../tools/surface_macos/README.md#limits)). The Linux app was not run for this record.
- No local model was tested.
- No screen reader was used except VoiceOver on the Mac. The iPhone was not tried again since 2026-12-23, so paused
  visuals and reduced motion are unchecked there.
- Safari on a Mac, Edge, Android and iPad were not tried; custom visuals do not run in browsers that were not accepted.
- A browser does not limit a visual's memory.
- Leaving out a `false` field costs small models a call. PiFrame could read it as `false`.
- After a daemon restart a fork is missing from the sidebar and shows its id as its title. A chat without views does the
  same, so it is not part of this feature.
- A daemon that was stopped by force can fail to start while another program has its old process id; [#366](https://github.com/TrentiStefano/PiFrame/pull/366) has the fix.
