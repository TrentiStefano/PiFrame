<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/design-evidence/icons/piframe-dark-1024.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/design-evidence/icons/piframe-light-1024.png">
    <img src="docs/design-evidence/icons/piframe-dark-1024.png" width="120" height="120" alt="PiFrame logo">
  </picture>
</p>

<h1 align="center">PiFrame</h1>

<p align="center">
  <strong>The desktop GUI for the <a href="https://github.com/earendil-works/pi">Pi Coding Agent</a>.</strong><br>
  Keep your Pi sessions, packages and models. Edit files, run commands and review Git diffs beside the conversation. Close the window and Pi keeps working.
</p>

<p align="center">
  <a href="https://github.com/TrentiStefano/PiFrame/releases/latest"><img src="https://img.shields.io/github/v/release/TrentiStefano/PiFrame?style=flat-square" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux-blue?style=flat-square" alt="Windows, macOS and Linux">
  <a href="docs/security.md"><img src="https://img.shields.io/badge/telemetry-none-success?style=flat-square" alt="No remote telemetry"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green?style=flat-square" alt="MIT License"></a>
</p>

<p align="center">
  <a href="https://trentistefano.github.io/PiFrame/"><strong>Website</strong></a> ·
  <a href="https://github.com/TrentiStefano/PiFrame/releases/latest"><strong>Download</strong></a> ·
  <a href="docs/install.md">Install guide</a> ·
  <a href="docs/user-guide.md">User guide</a> ·
  <a href="docs/troubleshooting.md">Troubleshooting</a>
</p>

<p align="center">
  <a href="https://trentistefano.github.io/PiFrame/">
    <img src="website/assets/video/piframe-promo-poster.jpg" alt="PiFrame workspace with repository files, Pi chat and Git changes. Open the website to watch the tour." width="100%">
  </a>
  <br>
  <sub>Recorded from the real app. <a href="https://trentistefano.github.io/PiFrame/">Watch the 30-second desktop and web tour on the website</a>.</sub>
</p>

---

## PiFrame 1.7.0 preview

Message pins and the worktree picker are new since [1.6.0](https://github.com/TrentiStefano/PiFrame/releases/tag/v1.6.0). These screenshots show the running app with a demo session.

### Ask a side question

Type `/side Which tests cover this change?` or use `/btw`. PiFrame opens a read-only conversation with a snapshot of the session and access to workspace files. Bring an answer back with **Insert into composer**.

[![Ask a side question](website/assets/tour/side.png)](https://trentistefano.github.io/PiFrame/#side)

### Pin a message

Right-click a prompt or final answer and choose **Pin message**. Jump back from the bright marks on the scrollbar, even when the message is in older history. On a phone, long-press to pin and open the pin list in the chat header.

[![Pin a message](website/assets/tour/pins.png)](https://trentistefano.github.io/PiFrame/#pins)

### Review another worktree

Switch **Files** and **Git Changes** together to edit, stage or commit in another worktree. The agent and terminal stay in the session folder. To work there with Pi, open the checked-out branch in a new session.

[![Review another worktree](website/assets/tour/worktrees.png)](https://trentistefano.github.io/PiFrame/#worktrees)

### Keep working from your phone

Pair a browser for view or control access. The compact composer stays above the keyboard, long drafts scroll inside it, and tool steps start collapsed on small screens. In control mode you can attach files and photos.

<img src="website/assets/tour/compact.png" alt="Project search in the mobile web client" width="300">

## Why PiFrame?

**Use your existing Pi setup.**
PiFrame starts your installed `pi` (`pi --mode rpc`) and uses your existing config, providers, models, packages, skills and sessions. Sessions stay in Pi's own folder (`~/.pi/agent/sessions/`), so you can switch between the `pi` CLI and PiFrame at any time. PiFrame stores its own data in `~/.piframe/`. Changes to shared Pi settings and packages also affect the CLI. Uninstalling PiFrame leaves Pi and your sessions in place.

**Disconnect-safe.**
Pi runs inside a local background service (`pi-agentd`), not inside the window. Close the window mid-turn and the agent keeps working. Reopen PiFrame and it reconnects and catches up, using a local log of the session's events.

**Local and private.**
By default, the background service listens on `127.0.0.1` and requires a random per-install token. PiFrame sends no remote telemetry. Remote access is opt-in. Pi providers, package and update checks, Git remotes and pages opened in the browser can use the network. See [docs/security.md](docs/security.md).

**A real desktop app.**
Installers for Windows, macOS and Linux bundle everything PiFrame needs (Pi itself stays your own install). Repository, chat and Git live in one window, with an integrated terminal for PowerShell, bash, zsh or WSL. The interface is available in English and Italian.

---

## Features

All images are captures of the real app (demo profile and demo repository).

### Close the window, the agent keeps working
[![Disconnect-safe: close the window mid-turn and reopen it](website/assets/showcase/01-disconnect-safe/poster.jpg)](https://trentistefano.github.io/PiFrame/#disconnect-safe)

### Follow background agents
With a compatible package such as `@tintinweb/pi-subagents`, background agents appear as a tree with their model, cost and current activity. Open one to read its output, steer it, or stop it.

[![Background agents tree with model, cost and current step](website/assets/showcase/02-agents-tree/poster.jpg)](https://trentistefano.github.io/PiFrame/#agents-tree)

### Repository, chat and Git in one window
Browse and edit files, run commands in the integrated terminal and review Git changes alongside chat. On Windows, open the built-in browser to check a local preview. Collapse panels when you need more room.

[![Workspace with repository, chat and Git changes](website/assets/showcase/07-bento-workspace/poster.jpg)](https://trentistefano.github.io/PiFrame/#workspace)

### Review the diff before you commit
Side-by-side or unified diffs with syntax highlighting. Stage, unstage or discard files, write the commit and switch branches from the Git panel. Check incoming and outgoing commits before you sync.

| Review diff | Git: stage, commit, branch |
| :---: | :---: |
| [![Side-by-side diff review](website/assets/showcase/08-review-diff/poster.jpg)](https://trentistefano.github.io/PiFrame/#review-diff) | [![Git staging and commit](website/assets/showcase/09-git-desk/poster.jpg)](https://trentistefano.github.io/PiFrame/#showcase) |

### And more

| | |
| :---: | :---: |
| [![Add files from the repository to the chat](website/assets/showcase/10-repo-add-to-chat/poster.jpg)](https://trentistefano.github.io/PiFrame/#showcase) | [![Model, thinking level and context window](website/assets/showcase/13-model-context/poster.jpg)](https://trentistefano.github.io/PiFrame/#showcase) |
| **Add files to the chat** from the repository tree, with `@` mentions or by drag and drop. | **Model, thinking level and context window** per session, with live context usage and cost. |
| [![Composer with slash commands and steering](website/assets/showcase/15-composer/poster.jpg)](https://trentistefano.github.io/PiFrame/#showcase) | [![Light, dark and custom themes](website/assets/showcase/17-themes/poster.jpg)](https://trentistefano.github.io/PiFrame/#showcase) |
| **Composer:** `/` commands, attachments, and steering messages you can edit while the agent works. | **Themes:** light, dark, Rosé Pine, VS Code Dark Modern, a live theme editor, and VS Code theme import. |

### Remote access from your phone (opt-in)
Follow or control a session from a phone browser over Tailscale (or a temporary Cloudflare Quick Tunnel). Pair a device by scanning a one-time QR code that expires after a few minutes. Each device gets *view* or *control* rights. Remote access is off until you turn it on.

<p align="center">
  <img src="website/assets/showcase/18-remote/iphone-760.png" alt="PiFrame session on an iPhone" height="420">
  <img src="website/assets/showcase/18-remote/settings.png" alt="Remote access settings with QR pairing" height="420">
</p>

### Other details
- **Agent task list** with a compatible extension such as `@juicesharp/rpiv-todo` that updates as the agent plans and completes steps.
- **MCP servers:** see configured servers and their tools, and turn servers on or off.
- **Instruction files:** view, edit, or generate `AGENTS.md` with the agent.
- **Sessions sidebar** grouped by repository, with search and pinned sessions; a welcome screen with your recent sessions.
- **Command palette** (`Ctrl+K` / `Cmd+K`).
- **Desktop notifications** when a long turn finishes or the agent needs your input.
- **Update checks** for PiFrame, Pi and installed Pi packages, and first-run help to install Pi if it is missing.
- **Window position and size** are restored on the next launch.

---

## Download and install

Download the installer for your system from [**GitHub Releases**](https://github.com/TrentiStefano/PiFrame/releases/latest):

| System | Architecture | File | Notes |
| :--- | :--- | :--- | :--- |
| **Windows** | x64 | `PiFrame-Setup-<version>-windows-x64.exe` | Per-user install, no admin rights |
| **macOS** | Apple Silicon | `PiFrame-<version>-macos-arm64.dmg` | Drag to Applications; see the "How to open" note in the DMG |
| **macOS** | Intel | `PiFrame-<version>-macos-x64.dmg` | Same as above |
| **Linux** | x64 (Debian / Ubuntu) | `PiFrame-<version>-linux-amd64.deb` | `sudo apt install ./PiFrame-<version>-linux-amd64.deb` |

The installers include the PiFrame app, `pi-agentd` and the Node.js runtime it needs. You only need Pi itself.

### Requirements

1. **Pi Coding Agent 0.85.0 or later** on your `PATH`:
   ```bash
   npm install -g @earendil-works/pi-coding-agent
   pi --version
   ```
2. **A model provider** configured in Pi (for example with `/login`).

Installing, updating and removing PiFrame: [install guide](docs/install.md). Every feature, one by one: [user guide](docs/user-guide.md). Known problems and fixes: [troubleshooting guide](docs/troubleshooting.md).

### Recommended Pi packages

PiFrame works without these packages. Install the packages for the agent features you want to use.

#### Recommended for PiFrame workflows

| Package | What it adds | Install command |
| :--- | :--- | :--- |
| [@juicesharp/rpiv-todo](https://www.npmjs.com/package/@juicesharp/rpiv-todo) | Follow the agent’s task list as it works. | `pi install npm:@juicesharp/rpiv-todo` |
| [@juicesharp/rpiv-btw](https://www.npmjs.com/package/@juicesharp/rpiv-btw) | Ask a one-off question in the Pi CLI. PiFrame handles `/btw` and `/side` itself. | `pi install npm:@juicesharp/rpiv-btw` |
| [@juicesharp/rpiv-ask-user-question](https://www.npmjs.com/package/@juicesharp/rpiv-ask-user-question) | Answer structured questions with selectable options. | `pi install npm:@juicesharp/rpiv-ask-user-question` |
| [@tintinweb/pi-subagents](https://www.npmjs.com/package/@tintinweb/pi-subagents) | Run specialized subagents and follow workflows in the Agents pane. | `pi install npm:@tintinweb/pi-subagents` |

#### Other suggested packages

| Package | What it adds | Install command |
| :--- | :--- | :--- |
| [context-mode](https://www.npmjs.com/package/context-mode) | Search indexed output and keep large tool results out of the conversation. | `pi install npm:context-mode` |
| [pi-caveman](https://www.npmjs.com/package/pi-caveman) | Request shorter replies. | `pi install npm:pi-caveman` |
| [@dietrichgebert/ponytail](https://www.npmjs.com/package/@dietrichgebert/ponytail) | Encourage simpler solutions and reuse of existing code. | `pi install npm:@dietrichgebert/ponytail` |
| [pi-web-access](https://www.npmjs.com/package/pi-web-access) | Search the web and fetch page content. | `pi install npm:pi-web-access` |

Review third-party code before installing. Restart the Pi session or run `/reload` to load changes. These packages can also affect terminal sessions. PiFrame uses RPC mode, so some terminal interfaces are unavailable.

---

## Build from source

Use Node.js 22.19.0 or later, pnpm and the Flutter SDK with desktop support for your platform. See the [developer prerequisites](docs/pr-verification.md).

### 1. Clone & Install Dependencies
```bash
# Clone the repository
git clone https://github.com/TrentiStefano/PiFrame.git
cd PiFrame

# Install monorepo dependencies
pnpm install

# Build protocol packages and daemon bundle
pnpm build:all
```

### 2. Start the Daemon (`pi-agentd`)
```bash
# Production mode (connects to your real 'pi' CLI)
pnpm run:daemon

# Or local development mode (no LLM API key needed, uses fake-pi)
# On Windows PowerShell:
$env:PI_FRAME_PI_PATH = "$PWD/tools/fake-pi/dist/index.js"; pnpm run:daemon

# On macOS / Linux:
PI_FRAME_PI_PATH="$PWD/tools/fake-pi/dist/index.js" pnpm run:daemon
```

### 3. Run the app
```bash
cd apps/pi_frame

# Run natively on your desktop platform:
flutter run -d windows   # or 'macos' / 'linux'

# Or build for web (served via daemon origin):
flutter build web --no-web-resources-cdn
```

### 4. Standalone desktop build

To build the desktop executable yourself (for example `flutter build windows --release`), rebuild the daemon first with `pnpm build:agentd` (or `pnpm build:all`): the Windows build refuses a missing or outdated daemon bundle. CMake copies `apps/agentd/dist/pi-agentd.cjs` next to the executable; also copy `node.exe` there if the Node runtime is not already in that folder. Rebuilding the app does not stop a running daemon: let active Pi workers finish, then use **Settings → Daemon → Restart daemon**. If the app then cannot reach the daemon, or you get file-lock errors (`EBUSY`), see [docs/pr-verification.md](docs/pr-verification.md#build-and-release-problems).

### 5. Package the installers locally

The same scripts the release workflow runs build the installers into `dist/`:

- **Windows** (needs Inno Setup 6, for example `winget install JRSoftware.InnoSetup`): `pnpm run package:windows` builds the TypeScript packages, the daemon bundle, the Flutter Windows and web apps, the Node runtime with its licenses and `dist/PiFrame-Setup-<version>-windows-x64.exe`. Pass `-SkipBuild` to `tools/scripts/package-windows-installer.ps1` to repackage without rebuilding Flutter.
- **macOS** (on a Mac, with the Xcode Command Line Tools, Flutter and Node.js): `pnpm run package:macos` (or `bash tools/scripts/package-macos-dmg.sh [version] [architecture] [--skip-build|--build]`) builds the daemon bundle and the web and macOS apps, packages `PiFrame.app` with the Node runtime, signs it ad hoc and creates `dist/PiFrame-<version>-macos-<arch>.dmg` with `hdiutil`, fully offline. `--skip-build` reuses existing binaries; `--build` forces a full rebuild.
- **Linux**: after the release builds of the daemon (`pnpm build:agentd`), the Linux app and the web app, `bash tools/scripts/package-linux-deb.sh <version>` packages them as a `.deb`.

To check the interface without touching your own sessions, use the off-screen UI harness with Fake Pi: see [tools/harness/README.md](tools/harness/README.md).
---

## Architecture

```text
PiFrame app (Flutter: Windows, macOS, Linux; web build for remote access)
   │  PCP, PiFrame's local protocol: HTTP + WebSocket on 127.0.0.1, per-install token
   ▼
pi-agentd (Node.js background service)
   │  starts and supervises one Pi worker per session, logs their events,
   │  replays them when the window reconnects
   ▼
pi --mode rpc   (your own Pi install, one process per open session)
   │
   ▼
~/.pi/agent/sessions/   (session history, owned by Pi)
```

| Part | Does | Does not |
| :--- | :--- | :--- |
| **PiFrame app** | UI, layout, themes, diff and Git views | Run Pi sessions itself (it asks `pi-agentd`) |
| **pi-agentd** | Runs Pi workers, logs and replays session events, Git and file access for the workspace | Draw any UI |
| **Pi** | Models, tools, file changes, session history | Know that PiFrame exists (it is a normal RPC client) |

More detail: [docs/security.md](docs/security.md), [docs/pi-compatibility.md](docs/pi-compatibility.md), [docs/theming.md](docs/theming.md) and the architecture decision records in [docs/adr/](docs/adr/).

---

## Tests

```bash
# All TypeScript, protocol and Flutter tests
pnpm test

# Flutter tests only
cd apps/pi_frame && flutter test

# End-to-end tests with fault injection
pnpm test:e2e

# Smoke test against the real Pi CLI with a local mock model
pnpm smoke:real-pi
```

Before opening a pull request, run `pnpm run verify` (the same steps as the GitHub workflows, on your machine) or `pnpm run pr`. See [docs/pr-verification.md](docs/pr-verification.md). To drive the app off-screen with fake-pi, use the UI harness: [tools/harness/README.md](tools/harness/README.md).

---

## Troubleshooting

See [docs/troubleshooting.md](docs/troubleshooting.md). Common topics:
- **White or empty window on Windows** with virtual display drivers (USB Mobile Monitor, IddSampleDriver, Spacedesk) or several GPUs.
- **Remote access:** pairing, Tailscale and Cloudflare tunnels, and the phone web app.

---

## Repository layout

```text
PiFrame/
├── apps/
│   ├── pi_frame/        # Flutter app (Windows, macOS, Linux, web)
│   └── agentd/          # pi-agentd background service (TypeScript / Node.js)
├── packages/
│   ├── pcp-spec/        # PCP protocol specification and JSON Schemas
│   ├── pcp-ts/          # Generated TypeScript types and validators
│   ├── pi_frame_protocol/  # Generated Dart types for the app
│   └── pi_frame_theme/  # Theme engine (JSON themes with inheritance)
├── website/             # Project website (GitHub Pages)
├── docs/                # Install, user and troubleshooting guides, security, theming, ADRs
├── tools/               # fake-pi, fault-proxy, codegen, packaging and showcase scripts
└── test/e2e/            # End-to-end tests
```

---

## License

PiFrame is free and open source under the [MIT License](LICENSE). The installers also ship third-party software (the Node.js runtime and a few npm packages bundled into `pi-agentd`); their licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The music in the promo video is "Happy Beats – Business Moves Vol. 12" by Sascha Ende ([ende.app](https://ende.app)), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
