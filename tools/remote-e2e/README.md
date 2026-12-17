# Remote phone web app: emulated iPhone check

Runs the real daemon + the real Flutter web build behind an HTTPS host (`pf-remote.test`) and drives
it with a Playwright WebKit mobile profile (DPR 3, touch). Defaults to iPhone 12; set `PF_E2E_DEVICE`
to another Playwright device name. `iPhone 18 Pro` uses the iPhone 17 Pro descriptor because Playwright
has no iPhone 18 profile yet; its viewport dimensions match Apple's published 18 Pro display resolution.
Covers pairing, reload, daemon restart (update), lost credential, offline panel, offline launch recovery, compression, service
worker, page pinning and tap coordinates.

The daemon runs with a fresh temporary `PI_FRAME_HOME`, `HOME`, `USERPROFILE`, and Pi session directory,
so the test cannot read the developer's Pi sessions. The browser run emulates WebKit/touch; it cannot
reproduce physical iOS Safari's URL bar, keyboard viewport behaviour, or device GPU. Confirm those on
a physical phone. By default Playwright uses the visible browser viewport; set `PF_E2E_FULL_SCREEN=1`
to render at the device's full logical screen size and produce native-resolution PNG dimensions (without
Safari chrome).

## Run

```bash
pnpm --filter @piframe/agentd run build:bundle          # daemon bundle
(cd apps/pi_frame && flutter build web --release --no-web-resources-cdn --pwa-strategy=none)
npm install --prefix ~/.pf-e2e playwright               # once (outside the pnpm workspace)
npx --prefix ~/.pf-e2e playwright install webkit        # once
node tools/remote-e2e/remote-iphone-e2e.mjs             # ENGINE=chromium to use Chromium
```

Playwright is looked up in `~/.pf-e2e` (override with `PF_E2E_DIR`). Requires `openssl` on PATH. Screenshots go to `tools/remote-e2e/shots/` (override with `PF_E2E_SHOTS`). `PF_E2E_DEVICE` selects a Playwright device descriptor; the default is `iPhone 12`. Use `PF_E2E_DEVICE='iPhone 18 Pro'` to use the 17 Pro geometry alias, and `PF_E2E_FULL_SCREEN=1` for the full logical display viewport.
Exit code is non-zero if any check fails.

## Measurement report

```bash
pnpm run measure:iphone                                  # same builds and Playwright install as above
PF_MEASURE_DEVICES='iPhone 12' PF_MEASURE_RUNS=1 pnpm run measure:iphone   # a quick single run
```

`measure-iphone.mjs` measures launch and session-open times on the iPhone 12, 18 Pro and 18 Pro Max profiles, at
full-screen viewports, behind a simulated tunnel. It prints a median table per profile, with first launch, repeat
launch, return to app, tap to messages and pane switches while a reply streams, all taken from the app's timing marks in
the daemon log. For the streamed reply the daemon is restarted with the fake Pi (`tools/fake-pi`, its `fast-stream`
scenario), so no model is called. It is a report, not
a gate, and its numbers compare builds on this machine, not iPhones. Settings: `PF_MEASURE_DEVICES`, `PF_MEASURE_RUNS`
(default 3), `PF_MEASURE_RTT_MS` (80), `PF_MEASURE_DOWN_MBPS` (20), `PF_MEASURE_UP_MBPS` (5) and
`PF_MEASURE_TIMEOUT_MS` (60000). It also prints the requests each launch made; `PF_MEASURE_LIST_REQUESTS=1` lists
them. Playwright's WebKit on Windows keeps no HTTP cache between page loads: `PF_MEASURE_ENGINE=chromium` measures
the browser cache, and checks that a repeat launch asks only for the page and that a new build loads the new app. The tunnel defaults are an assumption, not a measurement. Details:
[docs/pr-verification.md](../../docs/pr-verification.md#measurement-report).

`remote-env.mjs` is the shared setup for both scripts: the real daemon, the HTTPS host and the forward proxy. It takes an
optional simulated link `{ rttMs, downMbps, upMbps }`. The bandwidth is shared across connections, and each connection
sends through one ordered queue, so large downloads are never cut off.
