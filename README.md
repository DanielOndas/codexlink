# CodexLink

A macOS companion and Flipper Zero remote for a locally installed Codex CLI.

## Current milestone

CodexLink now uses `codex app-server --stdio` (tested with CLI **0.174.0**) rather than launching the normal Codex terminal UI. It has a plain interactive terminal prompt, streamed assistant replies, and a native Bluetooth/session control window. This is an experimental upstream protocol; its schemas were generated from the installed executable when implementing this client.

**Terminal difference:** normal Codex full-screen controls, slash commands, resume flags, attachments, and terminal tool-output streaming are not implemented. Start the regular `codex` command when you need those features. CodexLink starts a fresh thread in your current directory and inherits Codex's configured model, sandbox, and approval policy. It does not force approvals for commands that your policy already allows.

### Tested on this Mac

- A real app-server thread initialized, streamed `CODEXLINK_STATUS_OK`, and completed.
- A real command approval was received, rejected through its exact request ID, and Codex confirmed the command did not run.
- A simulated remote reply accepted a real, harmless Python print approval; Codex executed it and reported `CODEXLINK_APPROVED_OK`. This tested the Mac response path, not Bluetooth or the physical hold gesture.
- A real plan-mode question asked Blue/Green; the client answered Blue using the exact question ID, and Codex replied `Blue.`. Plan mode was selected by the test client; a user-facing plan-mode switch remains unfinished.
- Automated protocol safety tests cover wrong IDs, duplicates, expiry, server resolution, disconnect invalidation, secret questions, and content-free automatic status snapshots.
- The native Mac app compiled and passed code-signature verification. Its window was inspected while scanning and showing session recovery.
- The updated Mac app discovered and connected to the nearby physical Flipper and completed HELLO/READY/PING/PONG with the app already installed there.
- The updated Flipper FAP compiled for target 7, API **88.2**. Compilation does **not** establish compatibility with your installed Momentum firmware.

**The new FAP's live status, request pages, vibrations, held-button responses, and reconnect behavior have not been tested end to end on physical hardware.** The previous physical handshake remains the proven hardware milestone. Questions and approval rejection are verified through the real app-server on the Mac; Flipper answering is not hardware-verified.

## Try it

1. Use the source checkout at `~/gh/codexlink`. This workspace copy is retained for comparison; use the checkout for subsequent GitHub work.
2. Copy the single root `codexlink.fap` onto the Flipper at `SD Card/apps/Bluetooth/codexlink.fap`. Close the previous app before replacing it. Open CodexLink on the Flipper.
3. In Terminal, run `cd ~/gh/codexlink` and `./codexlink`. Python 3, Swift command-line tools, and a logged-in `codex` must be available on PATH.
4. Allow Bluetooth access if prompted. In CodexLink Control, wait for the dedicated CodexLink signal and click **Connect Flipper**. Confirm any pairing prompt on the Flipper. The device identifier is shown in the Mac window.
5. At `›`, type `Reply with exactly Hello from Codex. Do not call tools.` Watch the Mac activity and Flipper status. The expected progression is thinking → completed. Ask Codex to run a harmless command to exercise the running state. The client distinguishes editing from file-change events; it does not guess whether arbitrary shell commands are reading files.
6. Use `/quit` or Ctrl-C to stop the session. Closing the control window disconnects remote responses while leaving the terminal session usable.

If Bluetooth fails, check System Settings → Privacy & Security → Bluetooth and that the Flipper CodexLink app is open. Restart the Flipper app and search again. If the session fails, try `codex login status` and restart `./codexlink`. The session is unavailable when its local heartbeat is older than five seconds.

## Questions and approvals

Requests print their full server-provided details and a unique request token **in Terminal**. Review those details there. Mac answering always stays available:

```text
/approve TOKEN
/reject TOKEN
/answer TOKEN {"question_id":["Your answer"]}
```

Approvals authorize only this request, never future commands or the whole session. `/reject` sends a decline. Unsupported request types remain waiting and must be stopped with `/quit`; generic MCP elicitation and permission grants are not implemented.

### Publish a request to Flipper

Automatic BLE traffic contains only state and elapsed seconds. Raw commands, prompts, diffs, tokens, diagnostics, and server question text are never automatically exported. To make a request available on the Flipper, explicitly publish a safe, complete ASCII summary after reviewing the Mac details:

```text
/remote TOKEN Run the reviewed python print command in the temporary test directory. No files change.
/remote TOKEN Which color should the plan use?|Blue|Green
/remote TOKEN Continue with the plan?|Yes|No
```

**Never put API keys, login tokens, or credentials in a published summary or answer.** Publishing is manual in this milestone; automatic safe request-detail forwarding is unfinished. Questions support one non-secret question and one to four presets; arbitrary text entry and multiple simultaneous questions remain Mac-only. Custom presets can answer open-ended questions. The entire summary plus numbered answers must fit within 900 ASCII characters; oversized content is refused rather than silently truncated.

On the Flipper request screen:

- **OK:** next page, wrapping to the first. Read all pages and numbered answers.
- **Up / Down:** select an answer number (shown in the footer).
- **Hold Right for one full second:** send the selected answer; approval option 1 means approve once.
- **Left:** reject an approval immediately.
- **Hold Back:** exit the app. On the main screen, short Back also exits.

Remote offers expire after two minutes. Expiry, disconnect, closing the Mac window, or server resolution invalidates the response. The Mac request remains waiting after disconnect/expiry. Reconnection does not resend a previous offer; publish a fresh `/remote` summary if needed. No response is replayed. A request disappearing on the Flipper is not confirmation that Codex accepted the response; check Terminal.

## Builds and checks

```sh
./codexlink --check
python3 -m unittest discover -s tests -v
./build-flipper
find . -name codexlink.fap -print
```

The final command must list only `./codexlink.fap`. `build-flipper` replaces that file only after a successful build. Use `UFBT_HOME` pointing at an SDK compatible with your installed Momentum firmware. On this Mac the existing API 88.2 cache is at `/Users/daniel/Documents/ChatGPT/FLIPOS/.sdk`; from the GitHub checkout use:

```sh
UFBT_HOME="/Users/daniel/Documents/ChatGPT/FLIPOS/.sdk" ./build-flipper
```

BLE retains the existing compact `CDXLINK` / `C0D3` advertisement and serial GATT service. Status frames are six bytes; request fragments are twenty bytes with version, local request ID, ordered fragment index, count, kind, choices, and TTL. Responses are six bytes and accepted only for the exact active, unexpired ID. Writes are serialized with acknowledgments. Partial request transfers are not actionable. Device discovery and the app handshake identify the intended app; they are not cryptographic device authentication.

## Remaining work / physical acceptance

Install the new root FAP and verify state delivery, completed/input vibration, every request page, preset selection, short Right refusing to approve, a full-second hold approving exactly once, Left rejecting, and disconnect/reconnect while an approval is pending. Verify expired and interrupted transfers cannot act on a later request. Confirm Momentum compatibility on the actual device. Beep preferences, button text entry, automatic safe detail export, reading classification, fuller terminal controls, and an in-window request editor are unfinished.
