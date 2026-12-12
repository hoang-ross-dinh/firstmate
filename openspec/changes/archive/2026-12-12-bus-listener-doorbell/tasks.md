## 1. Build
- [x] 1.1 Add `doorbell_pane` and `doorbell_match` to the keys, `enable`, `get` and `status`.
- [x] 1.2 Add `bin/fm-bus-doorbell.sh` with the pane, match and composer guards and the fixed line.
- [x] 1.3 Ring from the listener after the cursor is saved, for a new note only, at most once per 5 seconds.

## 2. Tests (fake tmux, no real pane)
- [x] 2.1 Both roles ring one fixed line and Enter. A hostile body never reaches the pane.
- [x] 2.2 A replayed id rings nothing. A burst gives one ring. No key means no tmux call.
- [x] 2.3 A missing pane, a failing tmux and a missing tmux keep the note and move the cursor.
- [x] 2.4 A pending composer and a wrong pane send no key. `enable` twice keeps the keys.

## 3. Docs
- [x] 3.1 Setup guide section 3.8 for both sides, the troubleshooting rows and the configuration rows.
