## Why
A fleet with a box main and a laptop main needs one captain command that stows both homes and backs up the box.
The captain must start it by hand, and it must still work when the box is offline.

## What Changes
- The internal `stow-cluster` skill gives the laptop main the steps to run its own `/stow`, send the box one `op: stow-cluster` bus task, and report the result.
- The same skill holds the fixed steps the box main follows for that op: ack, own `/stow`, snapshot, then `done` with the SHA or `failed` with a reason.
- `bin/fm-stow-pull.sh <sha>` pulls the backup repo named in `config/stow-cluster-backup` and proves the SHA is on the backup branch.
- `docs/stow-cluster.md` documents the flow, the config and the exit codes.

## Impact
- New capability `stow-cluster-skill`.
- The bus and the snapshot script are called by name and not changed.
- No scheduler, no new port, no new listener.
