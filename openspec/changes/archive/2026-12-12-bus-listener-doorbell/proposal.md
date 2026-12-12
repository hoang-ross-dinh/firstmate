## Why
An idle firstmate session on either side of the bus does not wake from a saved note and a queued wake. The listener runs as a service, so the session hook is not available to it. A tmux ring after each new note starts the turn that drains the inbox.

## What Changes
- The listener of a client home or a server home rings a configured tmux pane after it saves a new note and the cursor.
- The ring is one fixed line and one Enter. It carries no message text.
- `config/fmbus` gains `doorbell_pane` and `doorbell_match`. `fm-bus.sh enable` takes `--doorbell-pane` and `--doorbell-match`, keeps them on a re-run, and `status` prints the pane.
- Guards: new note only, pane exists, optional match, composer empty, at most one ring per 5 seconds. Every problem logs one line and never blocks the note or the cursor.
- Decision: no busy guard. tmux reports no native busy verdict and the shared classifier needs a task record. A busy agent queues the line and reads it after its turn.
- Decision: the steering doorbell line names a worker inbox, so the ring uses a new constant line in the same `: ` no-op style.

## Impact
- Capability `remote-message-bus` modified.
- New file `bin/fm-bus-doorbell.sh`. Changed: `bin/bus-transports/tailscale.py`, `bin/fm-bus.sh`, the setup guide, the configuration reference and tests.
- Out of scope, follow-ups: the box recovery script and units, two records per message, an automatic reply to `op: ping`.
