# BLE protocol v1

All multi-byte numbers are little endian. Keep the existing serial service, HELLO/READY/PING/PONG handshake and serial buffer credit acknowledgments.

| Packet | Bytes | Meaning |
| --- | --- | --- |
| Status | `43 01 state secondsLo secondsHi 00` | State codes 0 idle, 1 thinking, 2 reserved reading, 3 editing, 4 command, 5 waiting, 6 completed, 7 failed, 8 session offline |
| Fragment | `44 01 id[4] index total kindChoices ttl payload[10]` | 20 bytes; index starts at zero; `kindChoices = kind*16 + choiceCount`, kind 1 approval or 2 question; TTL seconds 1–120 |
| Clear | `45 01` | Invalidate remote offer and incomplete assembly |
| Reply | `52 id[4] choiceIndex` | Six bytes; zero-based selection |

Request content is operator-published ASCII with a terminating NUL. Up to 92 fragments fit in the bounded assembly buffer. Start a fresh assembly on fragment zero; invalidate assembly on any sequence mismatch. Only a complete request is actionable. Mac authorizes only the current ID and validates its request token against the server's still-pending RPC ID. IDs are random nonzero uint32 values without reuse within a session. The private local token is not transmitted over BLE.

A disconnect invalidates the remote offer without resolving the server approval. A five-second heartbeat timeout hides the request on Flipper. Fresh publication is required after reconnect. Mac expiry is authoritative; device TTL protects the UI when the host disappears. Response transmission is not an approval acknowledgment.

No raw server payloads are exported. Only allowlisted state/time and summaries explicitly supplied by the operator are sent. Secret-marked questions cannot be offered remotely. Unknown RPC request types remain Mac-only; nothing has a default acceptance response.
