# PiFrame developer harness

Runs an isolated desktop PiFrame build, drives the app through `ext.piframe.*` Dart VM extensions, and saves real app screenshots. It uses no additional npm packages (Node 22+ required).

From the repository root:

```sh
pnpm harness start [--scenario hello-world] [--seed] [--size 1920x1032] [--device windows|macos|linux] [--run name] [--no-daemon-build] [--real-pi] [--profile]
pnpm harness seed [--run name]
pnpm harness scenarios
pnpm harness scenario <name> [--run name]
pnpm harness status [--run name]
pnpm harness call <extension> [json-params] [--run name]
pnpm harness tap <selector> [--run name]
pnpm harness tapAt <x> <y> [--run name]
pnpm harness rightClick <selector> [--run name]
pnpm harness doubleTap <selector> [--run name]
pnpm harness longPress <selector> [--run name]
pnpm harness drag <selector> <dx> <dy> [--run name]
pnpm harness hover <selector> [--run name]
pnpm harness type <text> [--into selector] [--run name]
pnpm harness key <name> [--ctrl --shift --alt --meta] [--run name]
pnpm harness scroll <selector> <dy> [--run name]
pnpm harness tree [--filter text] [--limit N] [--depth N] [--run name]
pnpm harness media [--text-scale 1.5] [--reduce-motion on|off|system] [--brightness light|dark] [--reset] [--run name]
pnpm harness state [--run name]
pnpm harness resize <width>x<height> [--run name]
pnpm harness shot [label] [--out path] [--run name]
pnpm harness record [label] [--duration ms] [--fps n] [--scale n] [--crop x,y,w,h] [--do "<command>"] [--out dir] [--run name]
pnpm harness reload|restart|rebuild [--daemon] [--run name]
pnpm harness logs [--lines 100] [--run name]
pnpm harness stop [--run name | --all]
```

`--size` and `resize` set the app's drawing area, not the outer window: the harness grows the window by its frame, so the default `1920x1032` renders and captures like a maximized window on a 1080p screen with the taskbar.

Each run stores its isolated `PI_FRAME_HOME` under `~/.piframe-harness/<run>` (Windows: the user's home directory). Screenshots default to `scratch/harness/<run>/`. The default run is `default`.

Selectors use `key:<key>` for a widget key, `text:<text>` for visible text, and plain text as a text selector. Add `#N` for a specific matching index (for example `text:New session#2`). Dart VM extension parameter values are strings; this CLI JSON-encodes non-string values before sending them. `call` accepts a JSON object and prints the extension result. Tree entries retain covered rows, include button tooltips/labels, and report `truncated` when `--limit` or `--depth` caps traversal.

## Seed data and scenarios

`pnpm harness seed` creates isolated fixtures under that run's harness home; `pnpm harness start --seed` seeds before startup. It creates a dirty Git workspace (`fixtures/workspace`) with a staged, unstaged, and untracked change plus `feature/demo`, a second repository, five Pi session JSONL files (one with 150 messages and a linked `worker#…` child), one pinned session, and two MCP server entries. Seeding is repeatable. Git fixtures are skipped and reported when Git is unavailable. The seed command writes only under the safety-checked harness home.

`pnpm harness scenarios` lists the fake-pi scenario catalog. `pnpm harness start --scenario <name>` chooses the initial scenario. `pnpm harness scenario <name>` validates and changes the run's control file without restarting the app; fake-pi reads it on each prompt, so the next prompt uses the new scenario.

Examples:

```sh
pnpm harness start --seed --scenario edit-files
pnpm harness tree --filter notes.md --limit 80 --depth 12
pnpm harness scenario provider-error-after-reply
pnpm harness media --text-scale 1.4 --reduce-motion on --brightness dark
pnpm harness media --reset
pnpm harness drag key:sessions-sidebar-divider 80 0
pnpm harness tapAt 640 400
pnpm harness rightClick text:notes.md
```

Scenario user messages echo the prompt you send (`{{prompt}}`) with the current time (`{{now}}`).

fake-pi forks as Pi does: **Restart from here** on a later message of a session file opens a copy holding the
conversation before it.

In Git Bash on Windows, set `MSYS_NO_PATHCONV=1` before `pnpm harness type "/"`; otherwise the shell rewrites `/` to `C:/Program Files/Git/`.

Media overrides exist only in harness mode. A harness `reduce-motion on` or `off` wins over the OS setting and the app's "Reduce animations" preference. Runs start with `off` (animations on), and `--reset` returns to it. `reduce-motion system` follows the OS and app settings again, which is what you need to test the Settings toggle. `start` resets the app settings an earlier run saved in the run home: the language is set to English, and the saved theme and `reduced_motion_settings.json` are deleted, so every run starts in English with the default theme and animations on. `state` reports the effective media values and current harness overrides.

## Recording animations

`pnpm harness record <label>` captures a frame sequence into `scratch/harness/<run>/<time>-<label>/`: `frame-NNN.png`, `manifest.json` (frame times and the real frame rate), and, when ffmpeg is on PATH, `sheet.png` (up to 12 evenly spaced, numbered frames in one image) and `anim.gif`. Defaults: 2000 ms, 12 fps requested, scale 0.5. Each frame is a real screenshot, so the real rate is lower: about 10 fps at the default scale 0.5 and about 5-6 fps at `--scale 1` on a 1920x1032 run. Motion faster than ~150 ms shows as a few steps.

- `--do "<command>"` runs one harness command right after the first frame, e.g. `--do "tap key:composer-send-btn"`; its exit code and output go in the manifest.
- `--crop x,y,w,h` (logical pixels) crops the sheet and GIF; combine it with `--scale 1` to look closely at a spinner, border or small transition.

```sh
pnpm harness type "hello" --into key:composer-input-area
pnpm harness record send --duration 2500 --do "tap key:composer-send-btn"
pnpm harness record composer --scale 1 --crop 0,820,800,80
```

## Measuring frame times

`pnpm harness frames <label>` measures how smoothly the app draws: it collects every frame's build time (UI thread) and raster time (raster thread) for `--duration` ms (default 2000), then prints and saves to `scratch/harness/<run>/<time>-<label>-frames.json` the p50 and p90 of both, the worst frame, and `overBudget`: the frames whose build or raster alone took longer than a 60 Hz frame (16.7 ms).

- Start the run with `--profile` (`pnpm harness start --profile`): the default debug build is many times slower, and `frames` warns when it measures one. A profile build takes longer to build and has no hot reload, so `reload` and `restart` need a debug run.
- `--do "<command>"` runs one harness command first, so the numbers cover what it triggers, e.g. `--do "tap text:Workspace planning"`.

```sh
pnpm harness start --profile --seed --run perf
pnpm harness frames open-session --run perf --duration 2500 --do "tap text:Workspace planning"
```

Compare `buildP90Ms` and `overBudget` before and after a change: a lag report is red when they exceed the budget and green when the fix brings them under it.

## Feature → how to reach it

- Git Changes, file rows, staged/unstaged diffs: `start --seed`, open the seeded workspace, then `tree --filter notes.md`.
- Session list, pinned sessions, long-history paging, worker child: `start --seed`, then open the Sessions sidebar and select `Long history paging` or `Workspace planning`.
- MCP configuration: `start --seed`, Settings → Pi CLI → Manage MCP servers.
- Session tree / subagents: choose `session-tree` or `subagents`; seed also includes a linked `worker#fixture-child` session.
- Composer focus, editor/input states, question previews: use `ui-input`, `ui-editor`, `ui-question-preview`.
- Provider failures, retry exhaustion, aborts: use `provider-error`, `provider-error-after-reply`, `retry-exhausted`, `aborted-turn`.
- File edits, Todos, status widgets, rich content, transcript entries, high context, slash commands, and steer queue: use `edit-files`, `todos`, `ui-status-widgets`, `rich-content`, `transcript-entries`, `context-high`, `slash-commands`, and `steer-queue`.
- Review Changes: `start --seed`, open `Workspace implementation`, `scenario edit-files`, send a prompt, then `tap key:review-changes-btn`. fake-pi writes files only in folders that contain `.fake-pi-writable` (the seeded repositories do).
- Packages, Agents, MCP: fake-pi answers `pi list/install/remove/update` and `pi mcp list`, and a fake npm (`<home>/node_modules/npm/bin/npm-cli.js`) answers update checks offline. `pi-subagents` reports an update, so the startup update banner also appears.
- Text scale, reduced motion, brightness: `media`.
- Pane resizing and context menus: `drag key:sessions-sidebar-divider 80 0`, `rightClick text:<file name>`.
- Existing protocol coverage: `hello-world`, `tool-call`, `with-thinking`, `slow-stream`, `huge-output`, `parallel-tools`, `compaction`, `crash-mid-stream`, `malformed-line`, `retry-then-success`, `ui-confirm`, `ui-select-timeout`.

Safety model: by default, the harness creates a local fake-Pi launcher and sets `PI_FRAME_PI_PATH` to it; it never copies the user's PiFrame config. It sets `PI_CODING_AGENT_DIR` and `PI_CODING_AGENT_SESSION_DIR` beneath the harness home, and isolates `HOME`/`USERPROFILE`, preventing access to the user's normal Pi sessions. `--real-pi` disables fake-Pi enforcement and prints a loud warning; the Pi process still receives the isolated harness home and session directory. Process cleanup only targets supervisor/Flutter PIDs recorded as owned by that run and the daemon PID in that run's `runtime/daemon.json`; it never kills by process name. On Windows, the CLI refuses to launch against an already-running `apps/pi_frame/build/windows/x64/runner/Debug/PiFrame.exe` outside its own process tree.

### Copy and export

A harness run shows no save dialog and leaves your clipboard alone: the surface menu's entries write to
`~/.piframe-harness/<run>/.piframe/exports/` (saved files under their names, copies to `clipboard.png` and
`clipboard.txt`). Start with `pnpm harness start --seed --scenario native-surface-charts`, open
**Workspace implementation**, send any prompt, open a card's **…** button and tap
`key:surface-action-save-png`, `save-svg`, `save-csv`, `save-json`, `copy-image` or `copy-source`. Where a surface has
several charts, `key:surface-export-part-0` picks one.

`key:surface-action-save-html` on a custom visual opens its warning dialog; `key:frame-dialog-primary` writes the
file to the same folder.

The exported files are checked in real browsers, outside the gate, by `node tools/visual-export/check.mjs` (about two
minutes: headless Chrome, the installed Firefox and Playwright WebKit, nothing on the desktop). It writes examples with
the app's own export code (`apps/pi_frame/tool/visual_export/`) from the programs in `tools/visual-export/examples/`,
opens them from disk, watches every request and aims hostile programs at loopback listeners. `--keep` leaves the files
and screenshots, `--only chrome` picks a browser. Run it alone.

### Go through generated surfaces

`node tools/harness/surface-journey.mjs` builds the debug app, then goes through saved views, a conflict, a submission,
revisions, export, a side conversation, a fork, a stopped daemon, custom visuals and a narrow light window, in about a
minute. It stops at the first step that does not show what a reader would see, and leaves one capture per step in
`scratch/harness/journey/`. It deletes and rewrites the `journey` run.

### Replay a native surface

Start with `pnpm harness start --seed --scenario native-surface`, open **Workspace implementation** and wait for the
session to load. Send “What happens when the same request arrives twice?” and wait for **Completed**.
Use `pnpm harness tap key:surface-toggle-hit` to show “The database receives no query.” and repeat to hide it.
The session stays completed. Use chat search to find “bypass storage” in the text alternative. Capture either state with `pnpm harness shot native-detail`, then `pnpm harness stop`.

The managed main worker supplies `ui_render` and `ui_examples` through the same explicit extension path as context settings.
The real Pi smoke uses a loopback model fixture. Pi 1.8.0 accepts the tool's JSON schema and returns
structured `details`. A tool-capable model and Pi's `registerTool` API are required. No global installation is needed.
For a desktop run with `--real-pi`, use a fresh session in the isolated workspace. With Pi 1.8.0 the synthetic
**Workspace planning** history failed before reaching the loopback model. In a new session the model received
three requests for the examples, rendering and final reply. Revealing the detail and searching caused no
additional request. A cyclic root produced a tool diagnostic and the model could still answer in prose.
The view reads successful tool arguments, including calls in Pi history. See the [surface contract](../../packages/pcp-spec/spec.md#generated-surfaces).
Unsupported calls keep the standard tool display. Checkbox state lasts only while the widget is mounted.

### Read native charts

Start with `pnpm harness start --seed --scenario native-surface-charts`. Open **Workspace implementation** and
send "How did the checkout service do this week?" Wait for **Completed**. Read a value with
`pnpm harness hover key:surface-chart-latency-plot`, select it with `tap` on the same selector, and hide a
series with `tap key:surface-chart-latency-legend-2`. Check the charts in both themes
(`media --brightness light|dark`) and in a narrow pane (`resize 700x900`), then stop the run.

### Review a proposed change

Start with `pnpm harness start --seed --scenario native-surface-review`, open **Workspace implementation** and send any
prompt. Select a file with `tap key:surface-tree-tree-select-README.md`, close a folder with
`key:surface-tree-tree-folder-src`, select a hunk with `key:surface-diff-diff-hunk-0` and tick
`key:surface-field-todo-docs`. `key:surface-file-open-readme` shows the seeded README in the Files pane;
`key:surface-file-open-gone` names a missing file and reports it. `key:surface-field-send` shows the message with the
ticks. Check `resize 390x844` too.

### Edit a native form

Start with `pnpm harness start --seed --scenario native-surface-form`. Open **Workspace implementation**
and send "Set up a release rollout plan I can adjust." Wait for **Completed**. Edit
`key:surface-field-name`, choose a different region and verification step, and open the maintenance
date picker. Tap the disabled switch and check that its setting stays fixed.
Clear the plan name and choose **Check plan** to see a required-field error, then choose **Reset plan**.
Check the transcript stays at the same completed response. Capture the form with `pnpm harness shot`
and stop the run with `pnpm harness stop`.

For form submission, start with `pnpm harness start --seed --scenario surface-submission`, open **Workspace
implementation** and send any prompt. Change a field and tap `key:surface-field-send`: the confirmation shows the
whole message. Tap `key:surface-submission-send`; the next turn stays running for two minutes, so a second
`key:surface-field-send` offers **Queue follow-up**, **Steer now** and **Cancel**.

For conflicting submissions, start with `--scenario surface-conflicts`. The first prompt renders the form and the
second publishes its revision 2, so sending the form once (`key:surface-field-send`, then
`key:surface-submission-send`) plays both: the card then reads **Sent to Pi**, the same button warns that the
form was sent, and offers `key:surface-submission-latest` or `key:surface-submission-older`. Press the button
before sending anything, after a second ordinary prompt, to see the choice alone.

To check the expanded view, start with `--scenario native-surface-dashboard`, send any prompt, then tap
`key:surface-expand-<surfaceId>` (`tree --filter surface-expand` names it), `key:expanded-surface-fullscreen` and
`key:expanded-surface-close`; `resize 390x844` shows the narrow fullscreen view.

For custom visuals, start with `--scenario native-visual`, open **Workspace implementation** and send any prompt:
on Windows a canvas and a document visual run once the isolation self-test has passed on this device, and show their
fallback otherwise. `tap text:Show source` opens a program; the theme button in the title
bar switches between dark and light.

`--scenario native-visual-runaway` adds a canvas that
stops answering. `shot` cannot see a visual's own window (it is not part of Flutter's scene); capture the harness
window with `PrintWindow` and `PW_RENDERFULLCONTENT` instead.

For automatic repair, start with `--scenario surface-repair`, open **Workspace implementation** and send any prompt:
the first revision of a canvas fails, the run waits for the app's report, and a fixed revision follows.
`--scenario surface-repair-failed` ends its run with the broken revision, so nothing repairs it: its card offers
`key:surface-repair-ask`. Both need a
platform that runs the visual. That the report is bounded and reaches only its own run is covered by
`apps/agentd/src/commands/test/SurfaceRepair.test.ts` and `apps/agentd/src/pi/test/SurfaceRepair.test.ts`.

`node tools/harness/profile-visuals.mjs` measures a long chat of moving visuals in a profile build of the Windows app:
frame times while scrolling, expanding and passing over them, and the renderers alive with their memory. The results are
in the [helper's README](../../apps/surface_host_windows/README.md#evidence).

For proposals and canvas input, start with `--scenario native-visual-actions`, open **Workspace implementation** and
send any prompt: the drawing calls itself a harmless preview while the row above it suggests another action. Tap
`key:surface-proposal-review` to read it, then `key:surface-submission-send` or **Cancel**. The harness cannot click
into a visual's own window on Windows; `apps/surface_host_windows/test/boundaries.mjs` covers its input there.

For diagrams, start with `--scenario native-surface-diagrams`, open **Workspace implementation** and send any prompt:
a flowchart, a Mermaid source, a timeline and a sequence diagram that is shown as source. Select a node with
`tap key:surface-diagram-flow-node-cache`, zoom with `tap key:surface-diagram-flow-zoom-in` and pan with a drag on
`key:surface-diagram-flow-canvas`; `tap key:surface-expand-diagrams` expands the view.

For surface revisions, start with `pnpm harness start --seed --scenario surface-revisions` and open **Workspace
implementation**. Each prompt plays the next turn. Send one and wait for **Completed**, edit
`key:surface-field-owner`, then send a second: fake-pi updates the queue plan in the new answer, the edit carries
over and the first answer says a newer version exists. A third prompt replays a stale update, which fails and
leaves revision 2 in place. Capture with `pnpm harness shot` and stop the run with `pnpm harness stop`.

To check the list of a session's surfaces, start with `pnpm harness start --seed --scenario surface-navigator`, open
**Workspace implementation** and send any prompt: one prompt plays a long chat. `pnpm harness restart` reloads the app, so
only the last page of history is loaded. Then expand the queue plan (`tap key:surface-expand-queue`), step its
revisions with `key:surface-revision-previous`, open the list with `key:expanded-surface-title`, choose
`key:surface-navigator-cache-reads` and go to its answer with `key:expanded-surface-answer`.

### Choose when Pi draws views

Start with `pnpm harness start --seed --scenario native-surface`. Choose a mode in Settings → **Generated visuals**
(`tap "text:Generated visuals"`, then `tap "text:On request"` or `tap "text:Off"`). Open **Workspace
implementation**, type `/visualize ` and a subject into `key:composer-input-area` and tap `key:composer-send-btn`.
With the mode **Off** nothing is sent and a message says where to change it. Fake-pi ignores the mode, so the tools
a real worker offers are covered by `apps/agentd/src/pi/test/SurfaceGenerationMode.test.ts`.
