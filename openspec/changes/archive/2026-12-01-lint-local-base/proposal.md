## Why

A local lint run diffed against `origin/main` even when local `main` carried commits ahead of upstream.
That pulled every ahead commit into the changed-file set and upgraded the run to the full source-aware lint, whose ShellCheck processes peak near 11 GB.
A second lint started in the same checkout while the first still ran stacked more processes on top.

## What Changes

- A local run takes its merge-base from local `main` first. CI keeps `origin/main` first.
- `FM_LINT_BASE=<rev>` names the base explicitly and wins when it resolves. An unresolvable value exits 2.
- One `bin/fm-lint.sh` run is active per checkout. A second run refuses with exit 75 and names the active pid.
- A lock left by a dead process is taken over. The lock is released on exit and on HUP, INT and TERM.
- The worker brief scaffold carries one rule: lint only your own changed files, and never start a second lint while one runs.

Out of scope: lint modes, the CI file-set selection, and detecting the branch a worktree was cut from (`FM_LINT_BASE` covers that case).

## Capabilities

### New Capabilities

- `lint-run`: base selection and the single-run guard of `bin/fm-lint.sh`.

### Modified Capabilities

- `crew-briefs`: the shared rules of a ship or scout brief.
