# ADR 0032: Generated surfaces in answers

PiFrame will render standard controls and charts through a native declarative catalog and support isolated custom visuals for explanations and simulations beyond that catalog. Native components inherit PiFrame's theme and behavior, while custom visuals give Pi room to explain unfamiliar problems.

## Rendering

Prefer native Flutter components when the catalog covers the task. Adapt Alfred's A2UI catalog for PiFrame, including layout, text, data display, charts, forms and actions. Add dividers, icons, images, multiple selection, button groups, file trees, diffs, file references, checklists, Mermaid diagrams, timelines and flowcharts. Support line, bar, area, pie, donut, scatter and stacked charts. Render validated native components progressively.

For bespoke visuals, allow HTML, CSS, JavaScript, SVG and Canvas. Bundle pinned versions of D3.js, Chart.js, Mermaid, Three.js and KaTeX for local, on-demand loading. Supply the active theme and propagate theme changes while allowing meaningful visualization colors. Show a compact progress indicator until the complete custom visual passes validation.

Treat every custom visual as untrusted, including during replay. Isolate each instance from other surfaces, the filesystem, shell, credentials, cookies, session data and arbitrary network access. Only expose explicitly supplied data and a restricted, validated communication bridge. Enforce resource limits and provide a way to terminate a malfunctioning visual.

Target Windows, macOS, Linux, web and the iPhone home-screen app. Verify isolation on each platform before enabling execution there. Provide a native or static fallback wherever isolation is inadequate.

## Pi integration and scope

Load a bundled extension in main session workers without changing the user's Pi installation. Provide brief guidance and load component documentation and examples on demand. Expose `ui_render` for native surfaces, `ui_visualize` for custom visuals, `ui_update` for revisions and `ui_inspect` for definitions and committed state in scope.

- Main sessions support generation, local exploration and submission.
- Side conversations support interactive read-only visuals. Amend [ADR 0021](0021-side-conversations.md) only to allow PiFrame's own restricted rendering tools. Keep other extensions disabled and preserve tool restrictions, remote permissions and ephemeral storage. Keep all interactions within the side conversation.
- Read-only sessions allow local exploration of existing surfaces. They cannot invoke Pi or commit changes.
- Subagents and workflows receive no generated surface tools.

Show successful surfaces during generation. In the final answer, resolve references such as `{{surface:architecture}}` at their position in the prose and append any unreferenced successful surfaces once. Keep references out of displayed prose. Return validation and rendering diagnostics to Pi during generation for up to two automatic repair attempts. On failure, show a fallback with an optional retry. Opening history must never start a repair run.

## Submissions and history

Custom JavaScript can propose a structured action. PiFrame validates the proposal, displays the actual outgoing request in trusted controls and requires a user gesture there before dispatch. Scripts cannot trigger those controls or start a run. Local interactions require no such step.

Keep sorting, filtering, selections and other local interactions off the model path. Explicit submissions pair readable user messages with structured values. During an active run, default to a follow-up and offer steer and cancel. Cancel preserves edits. Generated controls can express intent but cannot grant permissions, execute commands directly or impersonate PiFrame approval dialogs.

Synchronize published revisions and submissions across clients. Keep drafts local, preserve edits across compatible updates, warn about conflicts and deduplicate submissions. When submitting a historical revision, offer the latest revision or an explicit new request using the older values. A fork inherits revisions through its branch point and evolves independently.

## Viewing and referencing surfaces

Follow [ADR 0024](0024-dense-transcript-and-quiet-chrome.md) for compact inline presentation. Give every surface a descriptive title and a concise text alternative for search, assistive technology, terminals and fallback rendering. Show the title inline when useful. Reveal compact controls on hover or keyboard focus and make them accessible by touch.

Expand only on request. Use a resizable companion pane on desktop, with an option to go fullscreen. On mobile, expand directly to fullscreen. Preserve zoom, selections and edits across modes. The expanded header lets users browse the session's surfaces by title, inspect revisions and jump to the originating message.

Offer a removable surface reference in the composer for the whole surface or a selection the component exposes, such as a chart interval or table rows. Include the relevant revision so the reference remains meaningful after updates.

## Editing and export

Provide Preview and Source views for custom code and native JSON. Keep edits local until explicitly saved as a revision or submitted to Pi. Support reset and run previews under the same isolation rules as generated visuals. Read-only contexts cannot save revisions or submit to the main session.

A saved edit is a revision of the daemon's, not of Pi's: nothing is added to the session file or the transcript. It is anchored to the last recorded entry of the branch, which gives forks, branches and deletion the same rules as recorded revisions. Saving is refused while Pi runs and against a base that is no longer the latest, so the daemon is the one place that numbers revisions. The Pi worker learns of saved edits by reading the daemon's store whenever it reads the branch, which needs no message to a running worker; it has to have inspected a user's revision before it may change it (see the [specification](../../packages/pcp-spec/spec.md#saving-an-edited-surface)). Unsent and unsaved edits live only in the client's memory.

Offer applicable actions in the overflow menu. Copy an image or source, save PNG or SVG, export tabular data as CSV, export definitions and data as JSON, or save an interactive HTML visual. Identify executable HTML clearly. Exclude credentials, private session metadata and privileged integrations.

## Preferences and lifecycle

Share generation mode and automatic repair preferences across clients. Keep script execution, reduced motion, preferred inline height and rendering resource limits local to each device. A shared preference cannot override local isolation requirements.

Default to Automatic generation. On request allows explicit natural-language requests and the `/visualize` command chip. Off disables generation. Existing surfaces remain available subject to execution preferences. Provide controls for custom JavaScript, reduced motion, automatic repairs and preferred inline height. Enable custom execution by default only where isolation is verified.

Respect system accessibility preferences, support keyboard navigation and expose accessible control names and state. Load historical surfaces lazily, pause off-screen animations, release idle rendering resources and preserve interaction state. Provide pause, resume and reset controls where appropriate.

A visual that leaves the screen is paused by PiFrame's own scripts around it, which hold its timers and frames, and is ended after 30 seconds or as soon as another visual needs its place. A frame in a browser ends with its view, so there it is ended at once. Ending a renderer loses what the program held, so a program can hand PiFrame one small JSON object to keep, which its next renderer is given back. PiFrame cannot save a program's memory for it: one that keeps nothing starts from the beginning. The object stays in the client and reaches neither the daemon nor Pi. Pausing saves work and is not a protection; ending the renderer is (see the [specification](../../packages/pcp-spec/spec.md#pause-and-state)).

## Compatibility and isolation

Adapt Alfred's renderer to a documented subset of A2UI v1.0 with a PiFrame catalog. Version PiFrame's surface schema independently and test conformance against fixtures. Preserve original revisions when migrating older definitions. Fall back to the saved summary if the renderer cannot interpret a version safely.

Prototype a shared sandbox interface over WebView2 on Windows, WKWebView on macOS, WebKitGTK on Linux and sandboxed iframes on web and the iPhone home-screen app. These are candidates pending platform tests. Test resource exhaustion and termination as well as access restrictions. A backend that fails isolation tests must use the fallback.

On Windows, the maintainer accepted browser-level network blocking on 2026-12-22, without an egress policy enforced by the operating system. The [Windows evidence](../../tools/surface_windows/README.md) covers what was tested. The condition is a self-test: PiFrame probes the network restrictions at startup and whenever the WebView2 Runtime version changes, and uses the fallback if any probe gets through or cannot run. A visual receives only the data explicitly supplied to it, which bounds what a leak could expose. This decision covers Windows only. The [Windows renderer](../../apps/surface_host_windows/README.md) holds that condition; its Job Object cannot restrict the clipboard, so a visual that writes it has the write removed and is stopped.

On macOS, a [prototype](../../tools/surface_macos/README.md) held against the same attacks on macOS 15 and 26 on 2026-12-28. It relies on settings of WebKit that are not public, which the maintainer has not decided on yet, so custom visuals stay off there.

On the web and in the iPhone home-screen app, the maintainer limited custom visuals to canvas drawings on 2026-12-22. Generated script runs only in a worker inside the sandboxed iframe, because the [web evidence](../prototypes/generated-surface-web/README.md) shows that script with a document can reach the network through WebRTC and, in WebKit, cannot be stopped. A worker has no document, so visuals that need HTML or SVG show the fallback there. No browser offers a memory limit. The maintainer accepted that on 2026-12-23: custom visuals are on by default in a browser that passes the run-time check, and a device setting turns them off. The iPhone home-screen app joined them on 2026-12-23, after its check on an iPhone 12 passed. A browser tab on the iPhone was not tested and shows the fallback.

## Persistence and transport

The daemon owns durable surface definitions, user edits saved as revisions and committed state under its data directory. Scope records by session and Pi entry, following the ownership pattern in [ADR 0031](0031-pinned-messages-on-the-daemon.md). Recover Pi-generated content from recorded tool calls where possible. Never edit Pi's session files. Delete associated records with the session while preserving independent forks. Side conversations retain surfaces only in memory.

Accept partial data changes, component replacement, targeted source edits where practical and complete regeneration. Check the base revision, validate the entire result and publish atomically. Reject conflicting updates without losing drafts. Refresh data only on explicit request through Pi or through updates during a run. Exclude background polling and independent workspace access.

Keep reconnect and history payloads small. Fetch large content separately through bounded transfers that respect the PCP frame limit. Start with 200 native components, 20 nesting levels, 1 MiB of custom source and 2 MiB of structured data per surface, and three active custom renderers per client. Profile and tune these budgets. Explain exceeded limits in diagnostics.

## Model context

Support Pi's tool-capable providers, including local models. Use concise schemas, examples and actionable validation errors. Prefer a simpler visual or prose if generation fails. Use supported Pi context hooks to replace repeated definitions with compact summaries where possible. Preserve recorded history and allow selective inspection. Measure actual model input, including tool arguments, before claiming savings.

## Consequences

- PiFrame provides this capability with the user's existing Pi installation and model provider. Pi chooses when a surface helps on any topic. Users can request one explicitly or disable generation.
- An answer can interleave prose with several generated surfaces. Each can expand into a desktop companion pane or a full-screen mobile view without losing local edits.
- Local exploration stays within the client. An explicit submission can send choices back to Pi. Existing permission and approval rules still apply.
- Reopening a session on any device restores its generated surfaces and their committed state. Users can explore past answers locally. Replaying history never submits an action.
- Pi can update a generated surface in place across answers. Keep its identity stable. Each answer shows its original revision inline with a subtle newer-version indicator when applicable. The expanded view defaults to the latest revision and lets users inspect earlier versions.
