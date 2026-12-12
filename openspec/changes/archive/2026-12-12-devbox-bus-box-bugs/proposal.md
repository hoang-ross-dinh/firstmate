## Why
A server home run on a cloud box hit three faults. Re-running enable dropped the client certificate lines and broke the listener handshake. The listener looked for its inbox tool in a directory that does not hold it. A status message with no task could not be sent with `--re -`.

## What Changes
- `enable` on a tailscale server keeps `client_cert` and `client_key` unless new ones are passed.
- The listener defaults its inbox tool to `bin/fm-inbox.sh`, and `FM_BUS_INBOX` still overrides it.
- `send --re -` means no task on the tailscale transport, as it already does on the git transport.

## Impact
- Capability `remote-message-bus` modified.
- Docs: `docs/remote-message-bus-setup.md` no longer asks for a manual config edit or an inbox export.
- Out of scope: box recovery of systemd units, the two records per message, and wake changes.
