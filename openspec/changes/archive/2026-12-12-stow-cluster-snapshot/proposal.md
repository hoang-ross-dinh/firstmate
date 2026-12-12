## Why
A fleet that runs on a box needs a backup of its homes that the captain can restore on another machine.
The backup must never carry a key, a token or beads data, and it must run only when the captain starts `/stow-cluster`.

## What Changes
- `bin/fm-stow-snapshot.sh` with a `check` mode and a `push` mode.
- `push` stages each configured home's `data/` and `config/`, checks the staged tree, commits once, pushes to the configured backup remote and prints the commit SHA.
- The home list and the backup remote come from two config files and are never written into the repository.
- `docs/stow-cluster-snapshot.md` is the runbook.

## Impact
- New capability `stow-cluster-snapshot`.
- No scheduler, cron job or launchd job. Only `/stow-cluster` calls the script.
- The sibling pull step and the `/stow-cluster` skill call this script by name and are not changed here.
