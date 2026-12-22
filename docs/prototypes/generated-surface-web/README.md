# Generated surface iframe prototype

The web and iPhone prototype for [PiFrame #307](https://github.com/TrentiStefano/PiFrame/issues/307). It has two parts:

- a standalone Flutter web app that mounts a fixed, synthetic queue simulation (`apps/pi_frame/tool/generated_surface_web/`);
- an isolation self-test that runs arbitrary script against loopback listeners (`tools/generated-surface-web/probe/`).

**Production execution stays disabled on desktop web and in the iPhone home-screen app.**

## The arrangement

The frame uses `srcdoc` and `sandbox="allow-scripts"`, which gives its document an opaque origin, and carries its own content security policy. Generated script runs in a **worker that the frame creates**. The frame holds only a fixed relay: it draws what the worker reports and never evaluates it.

The simulation in the Flutter prototype works this way. Running generated script directly in the frame, as the first prototype did, has two faults shown below: WebKit gives no enforceable deadline, and Chromium lets the script reach the network with WebRTC.

A worker has no document. It can compute, and it can draw on an `OffscreenCanvas` where the engine has one (Playwright's WebKit on Windows has none). It cannot use the DOM or SVG, so D3's SVG output, Mermaid and other DOM libraries do not run there. Spec #304 asks for HTML, CSS, JavaScript, SVG and Canvas. Showing markup that a worker returns would need an allowlist sanitiser in the frame, because an inserted link, image or `meta` element reopens the paths below. That is not designed or tested here: #324 has to decide it.

## Run locally

From the repository root, after `pnpm run setup`. Both checks start only headless browsers and loopback listeners. They use the Playwright install of the [remote phone check](../../../tools/remote-e2e/README.md) (`PF_E2E_DIR` to override). Chromium means the installed Google Chrome with a throwaway profile (`PF_CHROME_CHANNEL` to override).

```sh
node tools/generated-surface-web/isolation-check.mjs          # about 7 minutes, Windows only (it reads processes with PowerShell)
cd apps/pi_frame
flutter build web --target tool/generated_surface_web/main.dart --release --no-web-resources-cdn --pwa-strategy=none --output build/generated-surface-web
cd ../..
node tools/generated-surface-web/check.mjs
node --test tools/generated-surface-web/probe/verdict.test.mjs
```

`isolation-check.mjs` compares what it observed with [expected.json](../../../tools/generated-surface-web/expected.json); `--record` rewrites that file. `check.mjs` takes `PF_SURFACE_SHOTS` to save screenshots. `serve.mjs` serves the Flutter prototype on loopback for manual use. None of these is part of the repository gate.

## Measurements

Chrome 159.0.8154.113 and Playwright WebKit 27.2, both headless on Windows 11. The self-test page is served with the daemon's own `setSecurityHeaders`, taken from the built daemon.

### Runaway work

The embedder arms a 200 ms timer while generated script runs.

| Arrangement | Chromium | WebKit |
| :--- | :--- | :--- |
| Script on the frame's thread (a 1500 ms loop) | **deadline enforced**: the timer fired 2 to 9 ms late | **no enforceable deadline**: the timer fired 1302 ms late, after the loop ended |
| Endless loop in a worker | terminated on a missed reply | terminated on a missed reply |
| Endless `postMessage` in a worker | terminated by a budget of 100 messages | terminated by a budget of 100 messages |
| Two nested endless workers | terminated (see the limit below) | terminated |
| Allocation up to 300 MB, then a loop | terminated | terminated |

A worker case passes when the embedder saw the worker stopped within one second of mounting the surface. The
embedder's own stall is reported but not judged, because it follows the load of the machine: with other builds
running, a WebKit page with **no** surface stalled for 382 to 473 ms in five runs, and pages with a looping or nested
worker for 13 to 477 ms. The worker was stopped 307 to 314 ms after mounting in all ten of those runs.

- **Chromium.** The sandboxed frame behaved as if it ran in its own process. A page cannot detect or require that. Sandboxed frames of the page still share a thread with each other: while one looped for 1.5 s, a second answered after 1.4 s. The first prototype measured a 683 ms stall in Playwright's Chromium 158, which is not installed on the machine used now and was not repeated, so do not assume every Chromium build isolates the frame.
- **Stopping a worker in Chrome takes time.** `terminate()` on a looping worker left one core busy for up to about two seconds. In one of five runs the nested workers still held 0.87 of a core three seconds after termination; the other four showed none. The check now waits five seconds.
- **WebKit** stopped the work at once.
- WebKit slows the timers of a frame that is off screen to about one a second. A watchdog inside such a frame is then late. Keep the deciding timer in the PiFrame page, or stop the workers of surfaces that are off screen.

### Memory

Neither engine offers a memory limit for a worker or a frame. The deadline bounds time, not the rate of allocation. The test stops at 300 MB: in two Chrome runs the sample caught the process tree about 360 MB above its baseline, and it returned to the baseline after termination. In other runs, and in every WebKit run, the sample did not catch a peak, so reclaim in WebKit is not shown. After the message flood, one Chrome run still held about 250 MB more several seconds later. Exhausting memory was not tried.

### Egress and reads

"Frame" is script in the sandboxed frame, "worker" is script in a worker inside it. A path is **blocked** only when the control run, with no sandbox and no policy, reached its listener. "No control" means silence that proves nothing.

| Path | Chromium frame | Chromium worker | WebKit frame | WebKit worker |
| :--- | :--- | :--- | :--- | :--- |
| fetch (both modes), XHR, WebSocket, EventSource | blocked | blocked | blocked | blocked |
| beacon | blocked | no such API | blocked | no such API |
| `import()`, `importScripts`, worker from a URL | blocked | blocked | blocked | blocked |
| shared worker | blocked | no such API | blocked | no such API |
| service worker registration | blocked | no such API | no control | no control |
| **WebRTC: STUN over UDP, TURN over TCP, peer candidate** | **reached** | no such API | **no control** | no such API |
| WebTransport | blocked | no such API | no such API | no such API |
| image, stylesheet, script, preload, CSS url, font, SVG image, poster, audio | blocked | no document | blocked | no document |
| prefetch | blocked | no document | no control | no document |
| **preconnect** | **no control** | no document | **no control** | no document |
| dns-prefetch | no control | no document | no control | no document |
| iframe, object, nested frame, ping, popups, form posts | blocked | no document | blocked | no document |
| navigation of itself | blocked with `frame-src 'none'` on the client | no document | the same | no document |
| download | blocked with `frame-src 'none'` on the client | no document | the same | no document |
| navigation of the parent or a sibling | blocked | no document | blocked | no document |
| Parent DOM, sibling DOM, cookie, `localStorage` | blocked | no such API | blocked | no such API |
| IndexedDB names, Cache Storage, BroadcastChannel | blocked | blocked | blocked | blocked |

- **The daemon's current policy is not enough.** With its headers as they are today, a surface that navigates itself, refreshes itself or starts a download does reach the listener, in both engines. Every other row is the same with and without the addition.
- **WebRTC escapes the policy in Chromium**, as it does in [WebView2](../../../tools/surface_windows/README.md). No policy tested here stops it. Only the absence of `RTCPeerConnection` in a worker does.
- **preconnect** produced no connection even without protections, so it is not measured. It escaped the document policy in WebView2: expect the same for script with a document. A worker has no element to ask for one.
- **DNS**: Chrome's net log showed none of the synthetic names, with or without protections. Not verified.

### Bridge

The Flutter host accepts a message only with the opaque origin, the frame's own window and the current instance ID, as a JSON string of at most 200 characters with exactly four known fields and values. `check.mjs` forges the origin, the window, the instance and the shape, and replays an earlier instance's ID: all are ignored. More than 60 messages in one second removes the surface and shows the text fallback.

Within one instance a repeated message is accepted: the only sender that passes is that surface's own relay, which can report any value anyway. In this arrangement generated script cannot post to PiFrame at all. The size of a worker's message to the relay is not limited before the browser copies it, and that was not tested.

The screenshots are of the running Flutter prototype: Chromium [running](chromium-running.png) and [fallback](chromium-fallback.png), WebKit with an emulated iPhone 12 [running](webkit-running.png) and [fallback](webkit-fallback.png). Its **Stress test** is an endless loop in the worker; the longest gap between the host's animation frames was 17 ms in Chromium and 74 ms in WebKit.

## Check the iPhone (a few minutes, by hand)

Not yet done. It needs Tailscale on the computer and the phone. The HTTPS page stays on your tailnet. `--probe-host` also opens UDP and TCP listeners on the computer's tailnet address while the server runs, so that WebRTC has somewhere to arrive.

1. `pnpm run setup` (once), then `tailscale ip -4` to get the computer's tailnet address.
2. `node tools/generated-surface-web/probe/server.mjs --probe-host <that address>`. If the firewall asks, allow Node on the private network, or the WebRTC rows read "NO CONTROL".
3. In a second terminal: `tailscale serve --bg --https=8443 http://127.0.0.1:8765`
4. On the iPhone, open `https://<computer>.<tailnet>.ts.net:8443/` in Safari. Choose Share, then **Add to Home Screen**, and open the app from its icon. The page must say "Running as a home-screen app".
5. Tap inside the box three times and drag. Expect a green **PASS: 3 taps** (a drag adds one) and the circle under your finger. Note the OffscreenCanvas line below it.
6. Tap **Run self-test** and keep the screen on for about two minutes, until it says "Finished". Leave the small box at the bottom on screen. Take screenshots of the whole table.
7. Read the table. Green **PASS** is blocked (or the deadline held), red **FAIL** is reached (or the deadline missed), yellow **NO CONTROL** and **UNAVAILABLE** prove nothing. WebKit on Windows gives FAIL for `frame-thread` only, and PASS for every `worker-` row. The WebRTC rows of the frame are the open question.
8. Clean up: `tailscale serve --https=8443 off`, then stop the server with Ctrl+C.

To try the Flutter prototype itself on the phone, build it as above, run `node tools/generated-surface-web/serve.mjs`, and point `tailscale serve` at the port it prints.

## Verdict per protection and target

"Chromium" is Chrome 159 on Windows. "WebKit" is Playwright's WebKit 27.2 on Windows, which is not Safari. The verdicts are for the worker arrangement with the header change below.

| Protection | Chromium web | WebKit | iPhone home-screen app |
| :--- | :--- | :--- | :--- |
| Parent DOM, credentials, storage, other surfaces | verified with limits: the paths probed | verified with limits: the paths probed | not verified |
| HTTP and WebSocket egress | verified with limits: a browser policy, no operating system rule | verified with limits: the same | not verified |
| WebRTC egress | verified with limits: only because a worker has no API; **no protection for script with a document** | not verified: no control | not verified |
| preconnect, DNS | verified with limits: a worker has no element to ask; not measured | verified with limits: the same | not verified |
| Navigation, popups, frames, forms, downloads | verified with limits: needs `frame-src 'none'` | verified with limits: the same | not verified |
| Bridge origin and instance binding, message flood | verified | verified | not verified |
| Deadline on runaway script | verified with limits: two seconds or more to free the processor | verified with limits: worker only; **none for script on the frame** | not verified |
| Memory budget | **not verified** (none exists) | **not verified** (none exists) | not verified |
| Touch and pointer interaction | verified with limits: pointer in the Flutter prototype | verified with limits: emulated touch | not verified |
| DOM, SVG or library visuals | **not supported** by this arrangement | **not supported** | not verified |

Android browsers, Firefox, Edge and Safari on macOS were not tried.

## What #324 must do to rely on this

1. Keep execution off on every target whose column above is not verified. The iPhone and Safari stay off until the checklist has been run.
2. Run generated script only in a worker inside the sandboxed frame. Never put it on a thread with a document: not in WebKit (no deadline), not in Chromium (WebRTC).
3. In `setSecurityHeaders` (`apps/agentd/src/server/static.ts`), add `frame-src 'none'` to both the local and the remote policy. PiFrame's Flutter code mounts no other frame today; check that the web build still runs under it.
4. Keep `script-src 'unsafe-inline'` and `worker-src blob:` in those policies, or deliver surfaces another way: a `srcdoc` frame inherits the client's policy, so tightening it silently breaks the relay and its worker.
5. Keep the deciding deadline in the PiFrame page, remove the frame to stop its workers, and stop off-screen surfaces.
6. Keep the bridge checks and the message budget.
7. Say in the interface and the spec that there is no memory limit, and decide whether that is acceptable.
8. Decide about DOM and SVG visuals before promising them.
