## 1. Build
- [x] 1.1 Split the flush path into a function that takes an optional pair, and resend from the listener on each connect.
- [x] 1.2 Time the outage per stream and save the peer-up note at or above `peer_up_after`.
- [x] 1.3 Add `peer_up_after` to the keys, `get` and the exported variables.

## 2. Tests
- [x] 2.1 A reconnect resends with the original ids, for both roles and per pair.
- [x] 2.2 The 3 minute boundary and the setting, on a fake clock.
- [x] 2.3 A break, a short outage and the first connect save no note.

## 3. Docs
- [x] 3.1 Message bus overview, setup guide troubleshooting row and configuration row.
