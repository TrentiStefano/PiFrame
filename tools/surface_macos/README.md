# macOS generated surface prototype

[Issue #308](https://github.com/TrentiStefano/PiFrame/issues/308) evaluates a WKWebView backend for custom visuals. It
runs on GitHub's Macs: nothing here is part of PiFrame, which keeps showing the fallback on macOS until
[#325](https://github.com/TrentiStefano/PiFrame/issues/325).

## Run it

On a Mac with Apple's Command Line Tools and Node 22, from the repository root:

```sh
tools/surface_macos/build.sh
node tools/surface_macos/test/egress.mjs --survey   # every way out, with each protection alone; add --lan for this computer's network address
node tools/surface_macos/test/names.mjs             # name lookups; needs sudo and asks for made-up names under example.com
node tools/surface_macos/test/boundaries.mjs        # everything else; overwrites the clipboard
```

The visual inside the running app needs Xcode and Flutter, and moves the mouse:

```sh
tools/surface_macos/preview.sh && node tools/surface_macos/test/preview.mjs
```

`preview.sh` adds the prototype's native code to the app's window class for one build and takes it out again. The page
is `apps/pi_frame/tool/macos_visual_probe/main.dart`, which drives the prototype through the app's own
`VisualSandboxSession`.

## What the prototype does

A visual runs in a `WKWebView` in the app's window. WebKit runs its code in a process of its own, in Apple's sandbox.
The page scripts and policies are those of the [Windows renderer](../../apps/surface_host_windows/README.md).

| Layer | What it is | Public setting |
| :--- | :--- | :--- |
| `policy` | the page's content security policy | yes |
| `rules` | a content rule list that refuses every load but the page | yes |
| `gates` | navigation, windows, file picker and capture refused | yes |
| `proxy` | external traffic goes to a proxy that is not there | yes, macOS 14 |
| `peer` | WebRTC off | **no** |
| `preconnect` | no connection made ahead of a load | **no** |
| `transport` | WebTransport and link hints off | **no** |
| `clipboard` | clipboard interfaces off, `execCommand` removed from every frame | **no** (the removal is) |

A supervisor ends the process of a visual that does not answer for 10 seconds, passes 512 MiB or floods the bridge. It
finds the process by a property that is not public. If any of these settings is missing, the visual does not start.

## Evidence

From one [run](https://github.com/TrentiStefano/PiFrame/actions/runs/52308776516) on GitHub's computers on 2026-12-28, where every check below passed: macOS 15.8.3 on Apple silicon
and on Intel, macOS 26.7.3 on Apple silicon. The app ran on macOS 15 on Apple silicon. "Unprotected" is the control: the
same page without any layer.

| Check | Result |
| :--- | :--- |
| Requests: fetch, XHR, WebSocket, EventSource, beacon, images, video, fonts, style sheets, scripts, workers, frames | all reach the listener unprotected; none with the product's layers, nor with `policy` or `rules` alone |
| Preconnect, navigation, meta refresh | pass `policy`, stopped by `rules` |
| WebRTC over STUN, TURN and a peer | stopped only by `peer` |
| WebTransport (macOS 26) | stopped by `policy` or `transport` |
| A clicked link | WebKit connects to its host before it asks the app, so `policy`, `rules` and `gates` do not stop it; `preconnect` or `transport` does, and `proxy` for an outside host |
| A clicked download link | no layer stops it alone; the product's layers together do |
| Name lookups | none with the product's layers, nor with the network layers (`proxy`, `peer`, `preconnect`, `transport`) alone |
| Files, cookies, local storage, IndexedDB, caches | refused |
| File picker, location, notifications, camera, screen, credentials, dialogs, printing, other URL schemes | refused or without effect |
| Clipboard | not read or written, also from a blank frame and from a `copy` event |
| Bridge | only short text arrives; objects, cycles and other handlers do not; a frame has no bridge |
| Two visuals | separate processes; neither hears the other's `BroadcastChannel` |
| Endless loop, in a page, a worker or while loading | ended after 11 to 13 s |
| Memory, canvases and WebGL textures over the limit | ended within 5 s; WebKit counts textures to the visual's own process |
| Message flood | ended within 2 s |
| Ended visual, or a killed app | the process is gone within about 0.1 s |

In the running app, with real mouse and key events: the slider and a text field take the mouse and the keyboard, the
theme changes in place, a PiFrame menu above the visual is drawn above it and takes the click, a canvas draws from its
worker, and the text returns when a frozen visual is ended. The app kept drawing meanwhile (longest gap 50 to 83 ms).

| | |
| :--- | :--- |
| ![A simulation in the dark theme](evidence/dark.png) | ![The same simulation after a change to the light theme](evidence/light.png) |
| ![A PiFrame menu above the visual](evidence/covered.png) | ![A canvas drawn by its worker](evidence/drawing.png) |
| ![The text fallback after a frozen visual was ended](evidence/stopped.png) The theme was changed while it was frozen; "exited" is the app's name for any ended visual | |

## Limits

- **Four layers and the way to find the process are not public.** An update of macOS can remove or change them. The
  prototype then refuses to start, but a setting that stays and stops working shows only in the probes. PiFrame is not
  in the App Store, whose rules forbid such settings.
- Blocking is a setting inside WebKit, not a rule of the operating system. Apple's App Sandbox without permission to
  connect was tried: WebKit then loads no page at all.
- The proxy does not cover this computer's own addresses, so there `policy` and `rules` are the protection.
- **No control**, so nothing is proven: prefetch, a font in a worker, `window.open` and a form to a new window. The
  WebRTC peer path has a control only on macOS 15, WebTransport only on macOS 26.
- WebKit alone does not end a looping program within 20 seconds, so the process has to be killed.
- All visuals share WebKit's graphics and network processes. Exhausting those was not tried beyond the checks above.
- A reader who copies text out of a visual with the keyboard gets whatever the visual puts there.
- macOS 12 to 14 were not tried: GitHub no longer has them. The proxy needs macOS 14.
- The Intel Mac has no working WebGL, so textures were measured only on Apple silicon.
- Not checked: VoiceOver, Tab leaving the visual, scrolling the chat over a visual, many visuals at once, the libraries.

## Packaging

- No helper program: the code is part of the app, so signing and the DMG do not change.
- The DMG is signed without the App Sandbox, as the preview was. A debug build has it, without permission to connect:
  by the App Sandbox check above WebKit loads nothing there, and visuals would show the fallback.

## Verdict

The isolation holds on macOS 15 and 26 for every path that has a control. Custom visuals can be considered on macOS 15
and later, documents as well as canvases, if the maintainer accepts the settings that are not public. **Nothing here
enables them.**

## What #325 must do to rely on this

1. Get that decision, and record it in [ADR 0032](../../docs/adr/0032-generated-surfaces.md).
2. Run a self-test in the app, as on Windows: at least STUN, a clicked link and a request against loopback listeners,
   once per macOS build, and the fallback if one gets through.
3. Keep the fallback on macOS versions that no probe has passed on.
4. Close the unchecked points above that the feature needs.
