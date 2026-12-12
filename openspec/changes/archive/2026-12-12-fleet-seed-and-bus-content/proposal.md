## Why
The bus is an internal channel that the company controls end to end, so a content filter on it only blocks real work.
The captain removed every content limit on bus messages except the credential rule.
The fleet also moves from one laptop to a cloud box, and the durable records must cross once without a key or token.

## What Changes
- The docs drop the "no product code" rule and the "summarize personal data" section. The bus carries any content except a credential or token.
- The kept rules stay: no credential or token in a message, a receiver never executes a body, the 64 KiB limit, and a private company repository for the git transport remote.
- `bin/fm-seed-build.sh` collects the durable records of named homes into a seed folder, scans the finished tree, and removes the seed on a hit.
- `bin/fm-seed-restore.sh` places a seed into the new homes and never overwrites a file without `--force`.
- `docs/fleet-seed.md` gives the captain-run steps around the two commands.

## Impact
- Capability `remote-message-bus` modified. New capability `fleet-seed`.
- Docs: `docs/remote-message-bus.md`, `docs/remote-message-bus-setup.md`, `docs/fleet-seed.md`.
- Neither script pushes, uses the network, reads config as code, or opens a port.
- Archived changes that mention the removed rule are history and stay unchanged.
