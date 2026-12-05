# CodexLink

CodexLink is a Flipper Zero and macOS prototype for watching and eventually responding to Codex CLI activity.

Currently working on physical hardware: the Mac discovers the Flipper app, connects over Bluetooth LE, and exchanges HELLO, READY, PING and PONG. The Flipper displays “Ping received” and the Mac displays “Two-way test passed.”

The current terminal launcher opens the Bluetooth control window and runs the normal Codex CLI in the terminal. It does not yet relay Codex activity or approvals to the Flipper.

## Layout

- `flipper/` contains the external Flipper app source and manifest.
- `main.swift` and `Info.plist` define the macOS Bluetooth window.
- `codexlink` builds and launches the Mac window, then starts the Codex CLI.
- `build-flipper` replaces the single distributable `codexlink.fap`.
- `AGENTS.md` records project context and update rules for future Codex sessions.

## Run

Use `./codexlink` from this folder. Install the root `codexlink.fap` to `SD Card/apps/Bluetooth/` on the Flipper. Open the Flipper app, then connect it from the Mac window.

Build the Flipper app with `./build-flipper`. The script expects `ufbt` on PATH or the existing local uFBT installation. Set `UFBT_HOME` to a matching SDK if needed.
