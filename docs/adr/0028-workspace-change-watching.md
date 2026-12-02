# ADR 0028: Workspace Change Watching (Attach-Gated, Status-Diffed, Non-Journaled)

- **Status:** Accepted
- **Confirmation Date:** 2026-12-02

## Context

The Git Changes pane refreshed only on its own triggers: the session's working directory being set, Pi touching a
file, the agent becoming idle, a Git action in the pane, or the Refresh button. Edits made in an editor, a terminal
or another Git client never reached it, so it was often out of date (#161). Users expect it to behave like the
source control panel of an IDE: updated shortly after any change, without a visible cost.

## Decision

pi-agentd watches repositories and sends `workspace.changed` (PCP spec 5.2); the client re-reads the status on it.
The logic lives in `apps/agentd/src/workspace/WorkspaceWatcher.ts`.

1. **Attach-gated.** A repository is watched while at least one connection is attached to one of its sessions. One
   watch per repository root, shared by all its sessions; it stops when the last one detaches or its connection closes.
   No new command: attaching is the subscription.
2. **One status read per burst.** The first file event starts a 400 ms window; the status is read once at its end. The
   window is not reset by further events, so a build that writes without pause still costs one read per window.
3. **Status-diffed.** The event is sent only when the read differs from the last one: the status (files, line counts,
   branch) plus each changed file's size and modification time, which catches an edit that keeps the line counts.
   Events from ignored files (build output, `node_modules`) therefore cost a read but send nothing. Inside `.git`, only
   `HEAD`, `index`, `packed-refs` and `refs/` count.
4. **Native watch where it is cheap, polling elsewhere.** Windows and macOS use Node's recursive `fs.watch`
   (ReadDirectoryChangesW and FSEvents: one kernel subscription per tree). Linux and WSL paths poll the status every
   2 s: Node's recursive watch on Linux adds one inotify watch per directory, `node_modules` included, and file events
   on `\wsl$` paths do not reach Windows reliably. A watch that errors falls back to polling.
5. **No feedback loop.** Every daemon Git process runs with `GIT_OPTIONAL_LOCKS=0`, so `git status` never rewrites
   the index, which would wake the watcher again (and can race the user's own Git commands).
6. **Non-journaled.** The event has `seq: 0`, carries only `rootPath`, and is never journaled or replayed: it is a
   nudge to re-read, and a client that attaches reads the status anyway.

## Consequences

- The pane follows changes from any program within about half a second on Windows and macOS, and 2 s on Linux and WSL.
- An idle repository costs nothing on Windows and macOS, and one `git status` every 2 s on Linux and WSL while a client
  is attached.
- A repository the user leaves open in a busy build costs a status read per settle window, but sends no events.

## Alternatives Rejected

- **Client-side polling and refresh on window focus:** simpler, but every open pane runs `git status` on a timer, and
  changes still show late.
- **Sending the full status in the event:** saves a round trip, but sends the file list to every attached client on
  every change, and duplicates `workspace.refresh`.
- **A recursive inotify watch on Linux:** fast, but costs one watch per directory and can exhaust the user's inotify
  limit in large repositories; a native watcher addon (as VS Code uses) is rejected for the same reasons as in ADR 0018.
