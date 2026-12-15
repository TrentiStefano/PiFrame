# ADR 0031: Pinned Messages Are Kept by the Daemon

- **Status:** Accepted
- **Confirmation Date:** 2026-12-15
- **Extends:** ADR 0010 (multi-client concurrency), ADR 0021 (the daemon never writes the session file)

## Context

The user wants to pin important messages of a session (their own prompts and the agent's final answers) and reach them
without scrolling. Pins must survive reconnects and restarts and must point at a message that keeps its identity.

## Decision

The daemon keeps a session's pinned messages in a small file of its own under `~/.piframe/` on the daemon's machine, keyed
by the session id and by the entry id Pi gives the message in the session file. Clients read and change them through PCP,
so every client and paired device sees the same pins. A message can be pinned only once its turn has ended, when the
daemon can name it by its session-file entry id; ids made up while a message streams are never pinned.

## Consequences

The pin rail marks every user prompt of the current branch, including history a client has not loaded yet, so the
daemon sends the position and a short excerpt of each prompt together with the pins. A paired device in view mode reads
pins but cannot change them; a fork starts without pins, and deleting a session deletes its pins.

## Alternatives Rejected

- **Pi labels in the session file** (`pi.setLabel`). Pi already has entry labels, and the Pi terminal would show them,
  but writing them breaks ADR 0021, needs a running Pi worker (no pins on idle or read-only sessions) and adds entries
  to Pi's history.
- **Client-local storage, like pinned sessions.** Pins would not follow the user to another device, and the web build
  used for remote access has no local user-data folder.
