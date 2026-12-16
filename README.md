# Claude Bro

A floating chat panel for macOS that runs your own Claude Code CLI, with full Hebrew (RTL) support and session sync between Macs.

> Built with AI coding agents (Claude Code and others). I led the product, architecture and review.

## The problem

Claude Code lives in a terminal or an editor. I wanted it one shortcut away above every app, in a panel that renders Hebrew correctly, and I wanted to pick up the same session on another Mac.

## Who it's for

Claude Code users on macOS, especially those who write in a right-to-left language or move between two machines.

## How it works

- A global shortcut opens a panel above all apps and Spaces.
- The panel starts the installed `claude` CLI in `stream-json` mode, so it uses your existing subscription, skills, MCP servers and settings, with no API key.
- Hebrew paragraphs get their natural direction and code, paths and URLs are isolated so they don't break inside Hebrew text.
- Session history lists sessions from every Claude Code client on the machine. Sessions can sync through a small Node server or any synced folder.

## Key decisions and why

- **Wrap the official CLI instead of calling the API.** The panel runs `claude` itself, so the user's subscription, skills and MCP servers work as they are.
- **Fork, don't share, a busy session.** Opening a session that another client holds uses `--fork-session` rather than writing to its file and corrupting it.
- **Two sync transports with one layout.** A zero-dependency sync server with a token per user, or any synced folder (Dropbox, iCloud Drive, Syncthing). Imports rewrite absolute paths so a session resumes on a Mac with a different username.
- **No Xcode needed.** The app builds with the Swift toolchain and a shell script (`build.sh`).

## Status

Version 0.4.0. Releases are built with `release.sh` and the app updates itself; the landing page is in `landing/`.

## Run it

```bash
./build.sh            # swift build, .app assembly, ad-hoc codesign
open build/ClaudeBro.app
```

Requires macOS 14+ (Liquid Glass needs macOS 26) and Claude Code CLI 2.x.

## License

MIT. See `LICENSE`.

---

## Reference (original README)


### Claude Bro ☕️

A floating, glass-morphism chat panel for macOS that runs **Claude Code** through
your existing account and CLI — with native notifications, full RTL (Hebrew)
support, and cross-machine session sync.

Sounds like *cold brew*. That's the point.

## What it does

- **Floating panel** (⌃⌥⌘C by default) above all apps and Spaces, drawn as
  Liquid Glass bubbles over a fully transparent window (macOS 26 `glassEffect`,
  with an `NSVisualEffectView` fallback).
- **Runs your Claude Code** — spawns the installed `claude` CLI in
  `stream-json` mode. Your subscription, your skills, your MCP servers, your
  settings. No API key.
- **Full RTL** — the UI is Hebrew-first; every paragraph gets its natural
  direction, and LTR runs (paths, code, URLs) are bidi-isolated so they never
  tear inside Hebrew text.
- **Quote & reply** — select any text in the transcript and quote it into your
  next message.
- **Images & files** — paste, drag, or attach. Images go inline as content
  blocks; files and folders become `@path` mentions.
- **Completions** — `@` for project files, `/` for your actual skills, commands
  and agents (sourced from the CLI's own `init` event, cached, with a
  filesystem fallback for fresh launches).
- **Status bar in the composer** — model and effort switchers (applied via
  `--resume`, context preserved), context-window usage, fast-mode and
  rate-limit indicators, connection state, detailed/compact transcript density.
- **Session history** — lists recent sessions from *every* Claude Code client
  on the machine (CLI, VS Code, desktop). Adopting a session another client
  holds open forks it (`--fork-session`) instead of corrupting its file.
- **Cross-machine sync (optional)** — two transports, same layout:
  - **Sync server** (`server/`): a zero-dependency Node service with per-user
    token isolation, deployable to Railway (or anywhere). Transcripts *and
    project files* are pushed at the end of every turn and pulled on focus or
    when adopting a session.
  - **Any synced folder** (Dropbox, iCloud Drive, Syncthing, a USB stick).

  Imports rewrite absolute paths automatically — home-directory swap, learned
  mappings (`path-mappings.json`), and longest-tail discovery — so sessions
  resume even when the two Macs have different usernames or mount points.
- **Native notifications** when a turn finishes while the panel isn't focused.

## Build

No Xcode required — just the Swift toolchain:

```bash
./build.sh            # swift build + .app assembly + ad-hoc codesign
open build/ClaudeBro.app
```

## Requirements

- macOS 14+ (Liquid Glass needs macOS 26)
- Claude Code CLI ≥ 2.x (the native install at `~/.local/bin/claude` is preferred)

## Configuration (`defaults write si.trabel.claudebro …`)

| Key | Meaning |
|---|---|
| `hotKey` | Override the shortcut, e.g. `"ctrl+opt+space"` |
| `claudePath` | Explicit path to the `claude` binary |
| `syncFolder` | The cross-machine sync folder |
| `activeHotKey` | (read-only) the shortcut actually bound |

## Architecture

```
Sources/ClaudeBro/
  main.swift          app lifecycle, status item, hotkey, focus-triggered sync
  FloatingPanel.swift borderless non-activating NSPanel
  ChatView.swift      SwiftUI UI: transcript, composer card, status bar
  ClaudeSession.swift claude CLI process + stream-json protocol
  Models.swift        stream-json event decoding
  Markdown.swift      RTL-aware markdown → NSAttributedString
  SelectableText.swift selectable transcript text (NSTextView)
  Composer.swift      input NSTextView: completions, paste/drag intake
  Completion.swift    @file and /skill completion engine
  Attachment.swift    image/file attachments
  SessionIndex.swift  shared-store session discovery (~/.claude/projects)
  SyncEngine.swift    cross-machine transcript mirroring + path rewriting
  Glass.swift         Liquid Glass surface modifier
  HotKey.swift        Carbon hotkey with availability probing
  Notifications.swift UNUserNotificationCenter bridge
  Snapshot.swift      --snapshot: offscreen UI renders for development
```
