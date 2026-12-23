# Windows renderer of custom visuals

`PiFrameSurfaceHost.exe` runs one visual written by a model, as a WebView2 window that is a native child of PiFrame's
window. The app starts one per visual and talks to it over its standard input and output
(`apps/pi_frame/lib/data/surfaces/windows_visual_sandbox.dart`). The model's source and data travel only over that
pipe. It runs only where the self-test below passed, and only while custom scripts are on in Settings.

## Build and packaging

`build.ps1` needs only the .NET Framework compiler. It takes the WebView2 SDK pinned by version and SHA-256 from the
NuGet cache, or downloads it. The Windows CMake build runs it and installs the result in `surface_host\` beside
`PiFrame.exe`; the installer and the release bundle check refuse a bundle without it. `-Probe` adds the switches that
lift protections for the probes below; the shipped build has none. Nothing is code signed: the repository has no
signing step.

## Libraries

A visual names bundled libraries, and the app sends their text with the program in the `load` command
(`tools/scripts/build-visual-libraries.mjs` builds them). Nothing is served or fetched: a `document` gets each as a
script added before its own, a `canvas` worker gets them in the same Blob as its program. No policy changed for them;
KaTeX's style sheet is constructed and its fonts are made from bytes, which are not requests.

## Self-test

`--self-test` runs hostile document and canvas scripts, served as payloads are, against loopback listeners: once
with no protection (the control: each path must arrive), then with the network layer alone and with both layers
(nothing may arrive). It passes or fails closed. The app caches only a pass, per Runtime version and helper build,
under `~/.piframe/visual_self_test.json`, and runs it after startup without blocking it. About 11 to 20 seconds.

## Protections

- Document layer: a CSP with `default-src 'none'` (canvas has no `script-src`, the model's script runs in a Blob
  worker), every request but the page refused, navigation, frames, windows, downloads and permissions canceled.
- Network layer: a proxy on a dead loopback port that also covers loopback, WebRTC without non-proxied UDP, no name
  resolution, no reputation service.
- Process: a Job Object ends the whole tree with the helper, caps memory at 512 MiB and processor use; a supervisor
  stops an unresponsive or flooding visual.
- Profile: one per visual in `%TEMP%`, removed with it, or by the next helper after a kill.
- Clipboard: see the limits below.

## Evidence

Windows 11, WebView2 Runtime 159.0.4402.78, on private desktops. Rebuild with `build.ps1` and
`build.ps1 -OutDir probe-bin -Probe`, then run each script through `test/private-desktop.ps1 -CommandLine`.

`test/egress.mjs` ends in `egress=pass`: no path of either kind reached a listener with the network layer alone or
with both. The document layer alone lets through download, preconnect, speculation rules, iframe, WebRTC
(STUN, TURN, peer), navigation and meta refresh: the network layer is what stops those. No control reached the
listener for a document's service worker, or a canvas's shared worker and STUN (the APIs are absent there), so
nothing is proven about them beyond their being unavailable.

`test/boundaries.mjs` (with `-OwnClipboard`, which gives it a clipboard apart from the user's; Windows refuses the
clipboard while the workstation is locked, so unlock it first) ends in
`boundaries=pass`: local files, storage and cookies refused; no file picker, permission, dialog or credential
prompt; no DNS lookup or reputation request in the net log; non-string messages emptied and long ones cut to be
refused; endless loops, memory and message floods stopped; a killed helper or parent leaves no process; its profile
goes with the next helper. It also gives a canvas mouse and keys through the browser's input protocol (the probe
build's `devtools` command): the page's relay (`web/canvas.js`) passes them to the worker as small messages, never `Tab`
or `Escape`, and the wheel only to a visual that asked for it and has the focus. The relay sends nothing to the app.

`test/libraries.mjs` ends in `libraries=pass`: every fixture of `native-visual-libraries` draws, only the named
libraries are there, no library address loads anything, and the 3D cube turns when dragged.

`test/memory.mjs`, private memory of the helper with its browser at 1200x640, 7 processes each: a small canvas, a
slider page and 2000 particles about 185 MiB; with their libraries, Chart.js 200 MiB, Three.js 207 MiB and Mermaid
304 MiB. The limit of 512 MiB per visual stays. A larger diagram or scene than the fixtures' takes more.

## Limits

- Network blocking is a setting inside the browser, not an operating system egress policy (accepted in ADR 0032).
- Clipboard: after a click, a script can write it (`document.execCommand('copy')`); no browser setting forbids it and
  Job Object UI limits stop WebView2 from starting. The helper empties what its browser wrote and stops the visual,
  and the visual's own copy keys do nothing. The written text exists for a moment, and clipboard history or another
  program could read it in that moment; what the user had on the clipboard is lost.
- A native window is above everything Flutter draws, so the app hides it unless its own pixels there are untouched,
  showing a still image or a pattern.
- Not checked on a visible desktop: a real click and typing in a canvas, real keyboard Tab and Esc, a screen reader, a real mouse wheel, and display
  scales other than 100% (covered by widget tests only).
