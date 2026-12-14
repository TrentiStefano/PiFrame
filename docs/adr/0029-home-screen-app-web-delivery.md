# ADR 0029: Web Delivery to the Home-Screen App (Version-Stamped Files, No Service Worker, CanvasKit)

- **Status:** Accepted
- **Confirmation Date:** 2026-12-14

## Context

The home-screen app is the main way PiFrame is used on an iPhone, through remote access. It launches slowly. Every launch
revalidates each file of the web build over the tunnel (`Cache-Control: no-cache` with ETags), and the bootstrap check
runs before the app download starts. Commit `67eb888` removed Flutter's service worker, replacing it with one that
deletes itself, because after an update a stale cached app showed an empty page on the phone. The user guide promises
that the phone always runs the current version.

## Decision

1. **No service worker.** The daemon serves the large files of the web build (`main.dart.js`, CanvasKit, fonts) under
   URLs that carry the build version, with `Cache-Control: immutable` and a one-year lifetime. `index.html` stays
   `no-cache` and names the exact versioned URLs. A repeat launch makes one small request; the rest comes from the
   browser cache. A new build changes the URLs, so a stale app cannot be loaded.
2. **CanvasKit, not Wasm.** The web build is not built with `--wasm`, so iPhone Safari keeps the CanvasKit renderer.

## Consequences

The home-screen app needs the tunnel to launch, as before; it does not work offline. The self-deleting service worker
stays, so phones that installed an old one are cleaned up. Launch speed is measured against a baseline taken before the
change (app-reported launch marks in the daemon log, and a Playwright WebKit run behind a latency proxy); a service
worker is reconsidered only if version-stamped caching misses the launch target.

## Alternatives Rejected

- **A versioned service worker that loads from cache first.** Near-instant and offline-capable, but it brings back the
  mechanism that served a stale empty page after an update.
- **The Wasm renderer (skwasm).** Rejected by the maintainer for this feature. Its multi-threaded mode needs
  cross-origin isolation headers, which could break the pages the browser pane embeds.
