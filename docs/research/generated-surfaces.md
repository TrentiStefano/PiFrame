# Generated surfaces in PiFrame chat

## Problem Statement

When I ask Pi to explain a system, I often need to explore how its parts interact. When I ask it to propose changes, I need to select exactly what to act on. Prose and code blocks leave me switching tools, copying data and describing selections back to Pi. I want to explore an answer in the chat pane, continue working from it and still understand the original answer after the work changes.

## Solution

Let Pi interleave prose with interactive **generated surfaces** on any topic. For example, Pi can draw a request flow, let me change a queue limit and show the effect immediately. I can select a bottleneck and ask Pi about it, then choose which parts of a proposed fix to implement. Exploration stays local. PiFrame shows me what will be sent before a custom visual can involve Pi.

Use themed Flutter controls for common tasks and isolated custom visuals for bespoke graphics, animation and simulations. Ship this with PiFrame using the existing Pi installation and model provider. Preserve answers across devices and revisions while keeping side conversations ephemeral.

## User Stories

1. As a PiFrame user, I want Pi to choose a visual when it helps, so that everyday answers stay concise.
2. As a learner, I want explanations on any subject, so that I can explore a mathematical relationship as easily as a codebase.
3. As a user, I want natural-language requests and a discoverable `/visualize` command, so that I can explicitly ask for a visual.
4. As a user, I want to choose Automatic, On request or Off, so that I control when Pi generates interfaces.
5. As a local model user, I want the feature to use my existing provider, so that I need no separate service or manual extension setup.
6. As a reader, I want several visuals placed beside the paragraphs they explain, so that I can follow the argument in order.
7. As a reader, I want native content to appear progressively and custom visuals to show progress, so that I know generation is advancing.
8. As a developer, I want file trees, diffs and file references, so that I can review a proposed change in context.
9. As an analyst, I want sortable tables, filters and interactive charts, so that I can explore results without extra model calls.
10. As a learner, I want adjustable simulations, diagrams and 3D views, so that I can see cause and effect.
11. As a planner, I want forms and checklists, so that I can specify exactly which work Pi should do.
12. As a user, I want a readable record of submitted choices, so that I can understand the request later in PiFrame or a terminal.
13. As a user with a run in progress, I want to queue a follow-up, steer or cancel, so that I control interruptions without losing edits.
14. As a user, I want PiFrame to show and validate the actual outgoing action, so that generated code cannot misrepresent my intent.
15. As a repository owner, I want existing permissions to apply to every submission, so that a generated button cannot grant privileges.
16. As a desktop user, I want to expand a surface beside chat or use fullscreen, so that I can study details while continuing to ask questions.
17. As a mobile user, I want direct fullscreen expansion and touch controls, so that I can explore complex content on a small screen.
18. As a user, I want zoom, selection and edits preserved across viewing modes, so that I can switch without starting over.
19. As a user with a long session, I want to browse surfaces by title and jump to their answers, so that I can find past work.
20. As a user, I want Pi to update an existing surface, so that I can refine a diagram without rebuilding it from scratch.
21. As a reader, I want each answer to retain its original revision and indicate newer versions, so that its explanation remains accurate.
22. As a reviewer, I want the latest revision on expansion and access to earlier ones, so that I can compare changes.
23. As a user submitting an older form, I want to choose between current and historical values, so that I avoid accidental stale requests.
24. As a user, I want to refresh a dashboard through Pi, so that I can see new results without background polling.
25. As a user, I want to reference a surface or a selected node, interval or set of rows in the composer, so that I can ask precise follow-ups.
26. As a developer, I want to inspect and edit source or JSON, so that I can preview, reset, save a revision or ask Pi to incorporate changes.
27. As a presenter, I want to copy images and export PNG or SVG where supported, so that I can reuse a visual in a report.
28. As an analyst, I want CSV and JSON exports, so that I can reuse data and definitions.
29. As a developer, I want source copying and clearly identified executable HTML exports, so that I can reuse a visual outside PiFrame.
30. As a returning user, I want saved surfaces and committed state after restart or reconnect, so that my work survives the worker lifetime.
31. As a multi-device user, I want shared revisions and private drafts, so that another client cannot overwrite unfinished work silently.
32. As a user on an unreliable connection, I want duplicate submissions suppressed, so that a retry cannot repeat a request.
33. As a user forking a session, I want only revisions through the branch point, so that each branch can evolve independently.
34. As a side conversation user, I want interactive read-only explanations, so that I can explore a question without changing the main session.
35. As a read-only viewer, I want local exploration of saved answers, so that I can inspect them without invoking Pi or saving changes.
36. As a user, I want shared generation and repair preferences alongside device-specific rendering preferences, so that my phone can run a lighter view.
37. As a keyboard or screen reader user, I want accessible controls and a meaningful text alternative, so that I can understand and operate an answer.
38. As a user sensitive to motion, I want reduced motion and playback controls, so that I can explore at my own pace.
39. As a theme user, I want visuals to adapt when I switch themes, so that labels and controls remain readable.
40. As a user with a long transcript, I want off-screen work suspended, so that old simulations do not keep consuming resources.
41. As a user, I want bounded repair and a useful fallback, so that broken generation never leaves me waiting indefinitely.
42. As a user reopening an old session, I want compatible rendering or a preserved summary, so that upgrades do not silently change the meaning of an answer.
43. As a privacy-conscious user, I want isolation even during preview and replay, so that a custom visual cannot access my files, credentials or other sessions.

## Implementation Decisions

### Pi integration and answer placement

- Load a bundled extension in PiFrame-managed main workers without modifying global Pi settings. Expose `ui_render`, `ui_visualize`, `ui_update` and `ui_inspect` for native creation, custom creation, revisions and scoped inspection. Provide concise schemas and guidance with detailed examples on demand.
- Support tool-capable local and hosted models. Use supported context hooks to summarize repeated definitions by identity, title, type, revision and relevant state. Preserve Pi history, allow selective inspection and measure actual input including tool arguments. Permit simpler visuals or prose.
- Carry structured results through live events and restored history. Resolve explicit surface references in final prose, hide placement syntax and append unreferenced successful surfaces once in creation order. Keep the result visible outside collapsed step groups. Prevent duplicates as streaming yields to the final answer.
- Main sessions support the full feature. Amend ADR 0021 solely for PiFrame's restricted rendering tools in side conversations. Preserve the read-only tool boundary, remote permissions, in-memory lifetime and isolation from main history. Keep other extensions disabled there. Read-only sessions allow local exploration only. Exclude subagents and workflows.

### Rendering and isolation

- Prefer an Alfred-derived native Flutter renderer for a documented A2UI v1.0 subset. Version the PiFrame catalog and schema independently. Render validated native components progressively.
- Include columns, rows, grids, cards, tabs, accordions, dividers, text, Markdown, code, badges, icons, images, tables, statistics, progress bars, buttons and button groups. Include text fields, checkboxes, switches, single and multiple selection, sliders, date and time pickers, file trees, diffs, file references, checklists, Mermaid diagrams, timelines and flowcharts. Support line, bar, area, pie, donut, scatter and stacked chart variants.
- For bespoke visuals support HTML, CSS, JavaScript, SVG and Canvas. Load pinned local D3.js, Chart.js, Mermaid, Three.js and KaTeX bundles on demand. Show compact progress until the complete custom payload passes validation.
- Prototype a common isolation interface over WebView2 on Windows, WKWebView on macOS, WebKitGTK on Linux and sandboxed iframes on web and the iPhone home-screen app. These are candidates. Enable execution only after each backend demonstrates isolation, resource controls and termination. Otherwise provide a native, static or textual fallback.
- Treat generated, edited and historical content as untrusted. Deny direct file, shell, credential, cookie, session, cross-surface and arbitrary network access. Supply only explicit inputs through a restricted validated bridge. Keep generated content visually distinct from trusted confirmations.
- Start with 200 native components, 20 nesting levels, 1 MiB custom source and 2 MiB structured data per surface, and three active custom renderers per client. Profile and tune these engineering budgets. Report actionable limit errors. Reject malformed or cyclic definitions.
- When automatic repair is enabled, return bounded validation or rendering diagnostics to Pi during generation for at most two repair attempts. Preserve the last good revision on failure and provide a fallback with explicit retry where permitted. Replay never triggers repair or submission.

### Interaction and history

- Filtering, sorting, animation and form edits are local. Custom scripts can propose actions only. PiFrame validates each proposal, displays the actual outgoing request in trusted controls and requires direct user activation there. Scripts cannot simulate consent, submit prompts or start runs. Existing tool permissions and approvals still apply.
- Pair a readable user message with structured values. During an active run default to a follow-up, offer steer and preserve input on cancel. Deduplicate retries across clients. Refresh only through explicit requests to Pi or agent updates during a run.
- Use stable surface identities and immutable revisions. Validate base revisions and complete proposed results before atomically applying partial data changes, component replacement, targeted source edits where practical or full regeneration. Preserve compatible drafts and surface conflicts. Keep unfinished edits local and synchronize published revisions and submissions.
- Each answer binds to its original revision inline. Indicate newer revisions discreetly. Expansion defaults to the latest with revision navigation. Before submitting older values, offer the latest revision or an explicit new request with the historical values.
- Following ADR 0031, the daemon owns durable definitions, committed state and saved edits keyed to session and Pi entry. Recover Pi-generated content from recorded calls where possible. Never edit Pi session files directly. Restore only active-branch history, fork independently through the branch point and remove associated data on deletion without breaking forks. Preserve originals across migrations. Fall back to the saved summary for unsupported versions.
- Define contracts in the PiFrame Communication Protocol (PCP) schema first and regenerate client types. Bound live events, snapshots and reconnect replay to the 4 MiB frame limit. Transfer larger content separately in bounded pieces with the same access checks.

### Presentation and preferences

- Follow ADRs 0022 and 0024. Use compact inline views, optional visible titles, hover, focus and touch controls. Require descriptive titles and text summaries for search, accessibility, terminals and fallback. Apply live theme tokens and allow meaningful visualization colors.
- Expand only on request. Provide a resizable desktop companion pane, desktop fullscreen and direct mobile fullscreen. Share zoom, selection and edits across modes. Provide a session navigator with titles, revisions and jump to originating message.
- Add removable composer references to a whole surface or exposed selection, bound to its revision. Provide Preview and Source for custom code and native JSON. Run previews under identical isolation rules. Keep edits local until saved or submitted. Respect read-only restrictions.
- Offer applicable image and source copying, PNG, SVG, CSV, JSON and clearly identified executable HTML export. Exclude credentials, private session metadata and privileged integrations.
- Share Automatic (default), On request and Off generation modes and automatic repair across clients. Support natural-language requests and the `/visualize` command chip. Off preserves access to prior surfaces subject to device policy. Keep script execution, reduced motion, preferred inline height and rendering limits per device. Default to custom execution only where verified.
- Respect system accessibility settings. Localize controls, expose keyboard navigation and semantics, load historical content lazily, pause off-screen work, release idle renderers and preserve state. Offer pause, resume and reset where applicable.

## Testing Decisions

Test observable results and permission boundaries. Prefer one end-to-end journey through the running Flutter app, the daemon and fake Pi, using the existing UI harness and remote web fault-injection patterns. Avoid assertions about private widget trees, internal caches or call sequences.

- Drive an answer containing prose, a native form and a simulation. Verify progressive placement, fallback, theme changes, selection references, expansion, accessible keyboard and touch interactions, source reset, export and local exploration without model traffic. Capture real Flutter evidence.
- Follow the pinned message and side conversation tests for entry identity, remote permissions and isolation. Submit while busy, retry across clients, edit concurrently, fork before an update, restart, page back, delete the parent and reopen the fork. Assert readable history, exactly one accepted submission, original inline revisions and correct latest expansion.
- Exercise main, side and read-only contexts, excluded workers and mixed device preferences. Verify no side data persists or mutates main history. Test generation modes, stale actions, two failed repairs and replay without model calls.
- At the protocol boundary, use schema fixtures and existing reconnect tests for version migration, missing references, invalid patches, resource limits and transfers near the frame limit. Confirm a failed update leaves the last good revision readable.
- At each platform boundary, test restricted access, action spoofing, resource exhaustion, termination and fallback for generation, source preview and replay. Record actual platform coverage. Test disabled JavaScript independently of generation.
- Profile long transcripts, renderer suspension and model input on representative local and hosted tool-capable providers. Record results before tuning budgets or claiming savings.

## Out of Scope

Generation by subagents or workflows, writes from side conversations, persistent side history, model calls from read-only sessions, direct changes to Pi history files, global Pi installation changes, separate model services, background polling, arbitrary workspace or network access, permission bypasses and compatibility with every third-party A2UI catalog.

## Further Notes

Deliver in seven independently verifiable phases. Each includes regression checks, applicable documentation, repository verification and real Flutter evidence for visible changes.

1. Prototype platform isolation and define versioned protocol contracts.
2. Integrate Pi tools, native rendering and inline answers.
3. Add submissions, persistence, refresh, conflict handling and revision history.
4. Integrate custom visual execution and pinned libraries.
5. Add expanded viewing, navigation, editing and export.
6. Connect surface references, preferences, explicit requests and side conversations.
7. Verify cross-platform security, accessibility, performance and recovery.
