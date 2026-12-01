# lint-run Specification

## Purpose
Base selection and the single-run guard of `bin/fm-lint.sh`, created by archiving change lint-local-base.
## Requirements
### Requirement: Local base selection
WHEN `bin/fm-lint.sh` selects changed files outside CI, it SHALL take the merge-base from local `main` when `main` resolves, and from `origin/main` otherwise.
WHILE `GITHUB_ACTIONS` or `CI` is `true`, it SHALL try `origin/main` before `main`.
WHERE `FM_LINT_BASE` is set, it SHALL use that revision as the base in every context.
IF `FM_LINT_BASE` does not resolve, THEN `bin/fm-lint.sh` SHALL exit 2 and name the value.

#### Scenario: Local run with main ahead of upstream
- **WHEN** a developer runs `bin/fm-lint.sh` on a feature branch and both `main` and `origin/main` exist
- **THEN** the merge-base comes from `main`

#### Scenario: CI run
- **WHEN** CI runs `bin/fm-lint.sh --changed`
- **THEN** the merge-base comes from `origin/main`

#### Scenario: Explicit base
- **WHEN** `FM_LINT_BASE=release/x` is set and `release/x` resolves
- **THEN** the merge-base comes from `release/x`

#### Scenario: Unresolvable explicit base
- **WHEN** `FM_LINT_BASE` names a revision that does not resolve
- **THEN** the run exits 2 with a message naming the value

### Requirement: Single run per checkout
WHEN a second `bin/fm-lint.sh` run starts in a checkout while another run holds the lint lock, the second run SHALL exit 75 without starting ShellCheck and SHALL name the active pid.
IF the lock owner is no longer running, THEN the new run SHALL take over the lock.
The run SHALL release the lock on exit and on HUP, INT and TERM.

#### Scenario: Second run while one is active
- **WHEN** the lock names a live process
- **THEN** the new run exits 75 and leaves the lock in place

#### Scenario: Stale lock
- **WHEN** the lock names a process that has exited
- **THEN** the new run takes the lock, lints, and removes the lock on exit

#### Scenario: Signal
- **WHEN** a running lint receives TERM
- **THEN** the lock is removed
