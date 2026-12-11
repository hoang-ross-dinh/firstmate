## Why
The git bus is slow to deliver and needs a shared repository.
A push-based transport over a private network lets a client and a server exchange messages at once without long polling.

## What Changes
- Add `bin/fm-bus.sh` as the front door and `bin/bus-transports/tailscale.py` as the default transport.
- Keep the git bus as `bin/bus-transports/git.sh`, the second transport.
- Rename `config/gitbus` to `config/fmbus` and add the `transport` key.

## Impact
- Capability `remote-message-bus` added, `git-message-bus` config references renamed.
- Docs: `docs/remote-message-bus.md`, configuration and scripts references.
