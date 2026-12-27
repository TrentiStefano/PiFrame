# Generated surface iframe prototype

The web and iPhone prototype for [PiFrame #307](https://github.com/TrentiStefano/PiFrame/issues/307). It has two parts:

- a standalone Flutter web app that mounts a fixed, synthetic queue simulation (`apps/pi_frame/tool/generated_surface_web/`);
- an isolation self-test that runs arbitrary script against loopback listeners (`tools/generated-surface-web/probe/`).

The product backend built on it is [described below](#the-product-backend-324).

## The arrangement

The frame uses `srcdoc` and `sandbox="allow-scripts"`, which gives its document an opaque origin, and carries its own content security policy. Generated script runs in a **worker that the frame creates**. The frame holds only a fixed relay: it draws what the worker reports and never evaluates it.

The simulation in the Flutter prototype works this way. Running generated script directly in the frame, as the first prototype did, has two faults shown below: WebKit gives no enforceable deadline, and Chromium lets the script reach the network with WebRTC.

A worker has no document. It can compute, and it can draw on an `OffscreenCanvas` where the engine has one (the iPhone tested has it, Playwright's WebKit on Windows has none). It cannot use the DOM or SVG, so D3's SVG output, Mermaid and other DOM libraries do not run there. Spec #304 asks for HTML, CSS, JavaScript, SVG and Canvas. On the web PiFrame therefore supports canvas visuals only, and shows the fallback for the rest ([ADR 0032](../../adr/0032-generated-surfaces.md), decided on 2026-12-22).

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

Done once, on 2026-12-22, at commit `dd9b780f`: an iPhone 12 with iOS 26.7.3, as a home-screen app, over Tailscale. The maintainer ran it and reported the rows.

| Result | Script in the worker | Script in the frame |
| :--- | :--- | :--- |
| **reached** | none | WebRTC (STUN, TURN, peer), preconnect |
| no control | service worker | service worker, IndexedDB, Cache Storage, prefetch, popups, download |
| no such API | beacon, shared worker, WebRTC, parent, sibling, cookie, `localStorage` | `importScripts` |
| blocked | every other row | every other row |

- **Runaway work.** All four worker cases were stopped in time, with a host stall of 19 to 29 ms. Script on the frame's thread stalled the page for 1503 ms.
- **Touch.** Taps were counted through the worker and the circle followed the finger. The frame drew it: `OffscreenCanvas` is available, but drawing from inside the worker was not tried.
- **Download.** An unprotected download opens a full-screen preview on iOS, which ended the self-test. That run used a copy that skipped the control download, and the page now does the same, so on screen this row always reads "NO CONTROL".
- This is one device, one iOS version and one completed run. The Flutter prototype was not run on the phone.

To repeat it, you need Tailscale on the computer and the phone. The HTTPS page stays on your tailnet. `--probe-host` also opens UDP and TCP listeners on the computer's tailnet address while the server runs, so that WebRTC has somewhere to arrive.

1. `pnpm run setup` (once), then `tailscale ip -4` to get the computer's tailnet address.
2. `node tools/generated-surface-web/probe/server.mjs --probe-host <that address>`. If the firewall asks, allow Node on the private network, or the WebRTC rows read "NO CONTROL".
3. In a second terminal: `tailscale serve --bg --https=8443 http://127.0.0.1:8765`
4. On the iPhone, open `https://<computer>.<tailnet>.ts.net:8443/` in Safari. Choose Share, then **Add to Home Screen**, and open the app from its icon. The page must say "Running as a home-screen app".
5. Tap inside the box three times and drag. Expect a green **PASS: 3 taps** (a drag adds one) and the circle under your finger. Note the OffscreenCanvas line below it.
6. Tap **Run self-test** and keep the screen on for about two minutes, until it says "Finished". Leave the small box at the bottom on screen. Take screenshots of the whole table.
7. Read the table. Green **PASS** is blocked (or the deadline held), red **FAIL** is reached (or the deadline missed), yellow **NO CONTROL** and **UNAVAILABLE** prove nothing. FAIL is expected for `frame-thread` and for the frame's WebRTC and preconnect rows. Every `worker-` row must read PASS, and no worker row may read FAIL.
8. Clean up: `tailscale serve --https=8443 off`, then stop the server with Ctrl+C.

To try the Flutter prototype itself on the phone, build it as above, run `node tools/generated-surface-web/serve.mjs`, and point `tailscale serve` at the port it prints.

## Verdict per protection and target

"Chromium" is Chrome 159 on Windows. "WebKit" is Playwright's WebKit 27.2 on Windows, which is not Safari. The verdicts are for the worker arrangement with the header change below.

| Protection | Chromium web | WebKit | iPhone home-screen app |
| :--- | :--- | :--- | :--- |
| Parent DOM, credentials, storage, other surfaces | verified with limits: the paths probed | verified with limits: the paths probed | verified with limits: the paths probed |
| HTTP and WebSocket egress | verified with limits: a browser policy, no operating system rule | verified with limits: the same | verified with limits: the same |
| WebRTC egress | verified with limits: only because a worker has no API; **no protection for script with a document** | not verified: no control | verified with limits: as in Chromium; **no protection for script with a document** |
| preconnect, DNS | verified with limits: a worker has no element to ask; not measured | verified with limits: the same | verified with limits: the same; preconnect **escapes** from script with a document |
| Navigation, popups, frames, forms, downloads | verified with limits: needs `frame-src 'none'` | verified with limits: the same | verified with limits: a worker has no document; popups and downloads had no control |
| Bridge origin and instance binding, message flood | verified | verified | verified with limits: the message flood and the running bridge; forged messages were not sent |
| Deadline on runaway script | verified with limits: two seconds or more to free the processor | verified with limits: worker only; **none for script on the frame** | verified with limits: the same as WebKit |
| Memory budget | **not verified** (none exists) | **not verified** (none exists) | not verified |
| Touch and pointer interaction | verified with limits: pointer in the Flutter prototype | verified with limits: emulated touch | verified with limits: taps and drag in the self-test page |
| DOM, SVG or library visuals | **not supported** by this arrangement | **not supported** | **not supported** |

Android browsers, Firefox, Edge and Safari on macOS were not tried.

## The product backend (#324)

`apps/pi_frame/lib/data/surfaces/web_visual_sandbox_html.dart` is this arrangement in PiFrame: the frame is the constant
in `visual_frame_document.dart`, the page talks to it over a private message port, and the daemon sends
`frame-src 'none'`. Custom scripts are on by default (`SurfaceDeviceSettings.scriptExecution`) in a browser that
passes the check, and in the iPhone home-screen app.

The checks below run the product code on a page of its own (`apps/pi_frame/tool/visual_sandbox_probe`), served by the
daemon's static server. They start only headless browsers and loopback listeners, and need Google Chrome, the installed
Firefox (`PF_FIREFOX` to override) and the Playwright WebKit of the remote phone check.

```sh
pnpm --filter @piframe/agentd run build
node tools/generated-surface-web/product-check.mjs            # builds the page, then about 6 minutes, Windows only
```

Outcomes are recorded in [product-expected.json](../../../tools/generated-surface-web/product-expected.json)
(`--record` rewrites it). The quick part is in the repository gate: `apps/agentd/src/server/test/visualFrame.test.ts`
(the frame's script against a fake worker), `visualCsp.test.ts` (the daemon's header) and the Flutter tests
`visual_frame_link_test.dart` and `visual_browser_test.dart`.

Measured on Windows 11 with headless Chrome 159.0.8154.113, Firefox 162.0.1 and Playwright WebKit 27.2:

| Check | Chrome | Firefox | WebKit |
| :--- | :--- | :--- | :--- |
| Run-time check | passes | passes | fails (no `OffscreenCanvas` in the worker): fallback |
| Forbidden requests and reads from the worker | none succeeded | none succeeded | not run |
| Frame: opaque origin, no parent, cookies or storage, no navigation out | yes | yes | not run |
| Silent script | stopped after 5.0 s | stopped after 5.0 s | not run |
| Endless loop, before or after ready | stopped after 3.0 s | stopped after 3.1 s | not run |
| Flood, large or forged message, syntax error, nested worker | stopped within 0.4 s | stopped within 0.4 s | not run |
| Longest gap between page frames | 34 ms | 99 ms | not run |

"None succeeded" counts an attempt whose API is missing in the worker as not succeeding; each row is in
`product-expected.json`. A stopped visual's processor work ended with it.

A paused visual (#338) draws no frame for five seconds, is not taken for hung, and goes on when it is resumed, in Chrome
and Firefox. It was not checked on the iPhone.

The libraries a canvas visual may name (D3, Chart.js, Three.js, #326) load in the worker in Chrome and Firefox: each
draws, only the named one is there, no library address loads anything, and with all three nothing gets through. The
frame makes each a script of its own from text the page read from PiFrame's assets, so no policy changed.

**No browser limits the memory of one visual.** A script that keeps allocating while it keeps answering is not
detected: the browser's working set rose by about 1 GB (Chrome 712 to 1731 MB, Firefox 1002 to 2037 MB) until the
visual was stopped, then fell back. The page survived. With Chrome's JavaScript heap limited to 256 MB, filling it
took the visual down (`noResponse`) and left the page alive. Exhausting the computer's memory was not tried.

Not tested: Safari on a Mac, Edge, Android, iPad, macOS and Linux. Only desktop Chromium and Firefox and the iPhone
home-screen app are accepted.

### Check the iPhone (by hand)

Done once, on 2026-12-23, at commit `939452c3`: an iPhone 12 with iOS 26.7.3, as a home-screen app, over Tailscale. The
maintainer ran it and reported the rows. Every step passed at the first try.

| Step | On screen | Longest gap between page frames |
| :--- | :--- | :--- |
| Check browser | policy: yes, worker: yes (`engine: NO`: the iPhone was still off) | |
| Run orbit, switch theme | running, drawn by the worker, colours followed the theme | 43 ms |
| Endless loop | failed (noResponse after 3050 ms) | 24 ms |
| Run orbit again | running | 29 ms |
| Message flood | failed (tooManyMessages after 561 ms) | 20 ms |
| Allocation loop (300 MB, then a loop) | failed (noResponse after 3056 ms); iOS kept the page | 21 ms |
| Run orbit once more | running | 28 ms |

So the web backend is registered in the iPhone home-screen app, behind the same run-time check as on a computer. A
Safari tab on the iPhone and an iPad were not tried and show the fallback. The allocation step shows that the deadline
held, not that a memory limit exists. Libraries and touch were checked later, see below. Not
checked on the device: a long run, several visuals at once, sending the app to the background, and a visual inside PiFrame itself (this was the probe page).

To repeat it, you need Tailscale on the computer and the phone; the page stays on your tailnet and reads nothing.

1. Build the daemon and the page:

   ```sh
   pnpm --filter @piframe/agentd run build
   cd apps/pi_frame
   flutter build web --target tool/visual_sandbox_probe/main.dart --release --no-web-resources-cdn --pwa-strategy=none --output build/visual-sandbox-probe
   cd ../..
   ```

2. `node tools/generated-surface-web/product-serve.mjs --port 8765`
3. In a second terminal: `tailscale serve --bg --https=10443 http://127.0.0.1:8765`
4. On the iPhone open `https://<computer>.<tailnet>.ts.net:10443/` in Safari, choose Share, then **Add to Home
   Screen**, and open the app from its icon.
5. Tap **Check browser**. Required: `engine: yes, policy: yes, worker: yes`.
6. Tap **Run orbit**. Required: `Visual: running`, a dot circling, and a frame counter "drawn by the worker" that
   keeps rising. Tap **Switch theme**: the dot and text change colour. This is the bridge and drawing from the worker.
7. Tap **Endless loop**. Required: `failed (noResponse after about 3000 ms)`, and a longest gap between page frames well
   under 1000 ms. The page's buttons still respond.
8. Tap **Run orbit** again: it runs. Then **Message flood** (required: `failed (tooManyMessages ...)`) and
   **Allocation loop** (required: `failed (noResponse ...)`, and the page is not reloaded by iOS). Run orbit once more.
9. Tap **Run D3**, **Run Chart.js** and **Run Three.js** in turn. Required for each: `Visual: running`, and
   respectively a rising line, three bars and a turning cube. Drag the cube sideways with a finger: it stops turning
   by itself and follows the finger.
10. Note the iOS version and take a screenshot after steps 5 to 9.
11. Clean up: `tailscale serve --https=10443 off`, then stop the server with Ctrl+C.

### Check touch and proposals on the iPhone (by hand)

Done once, on 2026-12-23, at commit `18bd8b58`: the same iPhone 12 with iOS 26.7.3, as a home-screen app, over
Tailscale. The maintainer ran it and reported every step as passed: the browser check, the orbit, D3, Chart.js and
Three.js with the cube turned by a finger, the touch steps below, and an endless loop (stopped after 3052 ms). The
longest gap between page frames was 126 ms with a library and 341 ms in the touch run; the cause of the latter is not
known. The canvas also heard a `move` after the finger was lifted. Desktop Chromium did the same: Flutter reports a
hover there. It is fixed since, and `product-check.mjs` checks it; the fix was not repeated on the phone.

To repeat it, follow steps 1 to 5 above, then:

1. Tap **Run touch and proposal**. Required: `Visual: running` and a framed canvas with "Last: nothing yet".
2. Tap inside the canvas once. Required: `down 1`, `up 1`, a square under the finger, and the line
   `Proposal: Tapped point {"x":...,"y":...}` with the tapped position. No keyboard opens.
3. Start a drag inside the canvas and go up and down. Required: the page scrolls as it does outside the canvas, the
   canvas counts a `cancel` and hears nothing after it, the page does not zoom and no text or picture is selected.
4. Drag sideways inside the canvas. Required: `move` rises and the page does not navigate back.
5. Hold a finger on the canvas. Required: no menu, selection or magnifier.
6. Pinch and double-tap on the canvas. Required: the page does not zoom.
7. Note the iOS version and what differed.

## What #324 must do to rely on this

1. Keep execution off on every target whose column above is not verified. Safari on macOS was not tried. On the iPhone, first check the Flutter bridge and drawing from the worker on a device.
2. Run generated script only in a worker inside the sandboxed frame. Never put it on a thread with a document: not in WebKit (no deadline), not in Chromium (WebRTC).
3. In `setSecurityHeaders` (`apps/agentd/src/server/static.ts`), add `frame-src 'none'` to both the local and the remote policy. PiFrame's Flutter code mounts no other frame today; check that the web build still runs under it.
4. Keep `script-src 'unsafe-inline'` and `worker-src blob:` in those policies, or deliver surfaces another way: a `srcdoc` frame inherits the client's policy, so tightening it silently breaks the relay and its worker.
5. Keep the deciding deadline in the PiFrame page, remove the frame to stop its workers, and stop off-screen surfaces.
6. Keep the bridge checks and the message budget.
7. Say in the interface and the spec that there is no memory limit, and decide whether that is acceptable.
8. Offer canvas visuals only on the web, drawn on an `OffscreenCanvas` in the worker. Show the fallback for a visual that needs HTML or SVG, and where the browser has no `OffscreenCanvas`.
