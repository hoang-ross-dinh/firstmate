## Why
The box backup held 165 MB in 13,330 files, almost all temporary work files from task folders.
The laptop pull also refused the snapshot, because library files named `credentials.py` matched its `credential` pattern, while the snapshot side forbids `credential` only together with `beads`.

## What Changes
- The snapshot stages an allowlist: `data/` files, `data/fmbus/` whole, small scripts and notes in other `data/` folders outside package-install directories, `config/`, and the finished-work history in `state/`.
- A file over 1 MB is skipped and listed, except `data/` files and `data/fmbus/` files.
- `bin/fm-stow-paths-lib.sh` holds the one forbidden-path predicate that the snapshot and pull scripts both call.

## Impact
- Capability `stow-cluster-snapshot` changes. The pull rule in `stow-cluster-skill` narrows from any `credential` name to `beads` plus `credential`.
- The backup repository history, the config files, the bus and the box are not changed.
