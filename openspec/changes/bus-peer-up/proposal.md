## Why
A listener that lost its link left unsent messages in the outbox, because nothing called the flush path. The home also had no sign that a peer came back after a real outage.

## What Changes
- Each time a stream connects, the listener resends the outbox of its pair with the original ids.
- WHEN the outage lasted `peer_up_after` or longer, the listener saves one `fmbus peer-up pair=<p> down=<time> resent=<n>` note and rings the doorbell.
- A shorter outage and a link break save no note.
- `config/fmbus` gains `peer_up_after` (minutes, default 3).
- Decision: both roles behave the same, and each stream measures the outage it saw. A server home gets one note for each pair.
- Decision: the clock starts when the listener notices the break, not at the last byte, so the length can run up to the silence limit short.

## Impact
- Capability `remote-message-bus` modified.
- Changed: `bin/bus-transports/tailscale.py`, `bin/fm-bus.sh`, the message bus docs, the configuration reference and tests.
- Out of scope: other transports, ids, the outbox format and other notifications.
