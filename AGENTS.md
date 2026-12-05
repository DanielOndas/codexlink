# CodexLink project context

CodexLink pairs a Flipper Zero running Momentum firmware with a native macOS Bluetooth companion and a Codex CLI session. The Flipper app is in `flipper/`. The Mac companion is `main.swift`, `Info.plist`, and the `codexlink` launcher.

The currently proven milestone is Bluetooth discovery and two-way HELLO/READY/PING/PONG exchange on physical hardware. Live Codex status, questions, and approvals are still to be implemented. Never describe these future features as working yet.

## Updating the Flipper app

Run `./build-flipper` from this repository. It builds with uFBT, verifies that the generated FAP exists, and replaces the previous `codexlink.fap` in the repository root. Always replace the previous root FAP with the newly compiled one. Do not retain versioned FAP names, ZIP duplicates, or copies in `flipper/dist` or the SDK build output. There must be exactly one `codexlink.fap` in this repository after an update.

Before sharing, verify with `find . -name codexlink.fap -print`. Share the repository-root `codexlink.fap`. A copy that a user downloaded separately is outside this project and cannot be managed by this build.

Build against an SDK compatible with the user's installed Momentum version. The cached SDK used for the initial prototype was official firmware API 88.2. A successful compilation alone does not establish Momentum compatibility.

## Safety and interface

Maintain a Mac fallback for any pending approval. Never approve a request automatically after Bluetooth disconnects. Responses must be tied to the exact pending request before they can be used. The existing Bluetooth test does not implement approvals.

## Integration milestone (2026-12-05)

`session.py` now owns a Codex app-server stdio thread. Real status streaming and a real command-approval rejection have passed on this Mac. The updated Mac app also passed the original physical HELLO/READY/PING/PONG handshake with the already-installed Flipper app. The newly built FAP's status and remote-response flows still require installation and physical testing. Do not describe those BLE features as verified yet. Remote request details are explicitly published by the user with `/remote`; never automatically export arbitrary server parameters or credentials.
