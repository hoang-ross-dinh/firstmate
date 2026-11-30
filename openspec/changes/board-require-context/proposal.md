## Why

The Fleet Recap board is the captain's review surface, and a task row with no summary or problem gives the captain nothing to decide on.
The existing text warnings flag such a row after it is on the board.
The captain's rule is that a board task must carry its context, so an empty task must never reach the board.

## What Changes

- `fm-recap-publish.sh publish` refuses a publish that would put an open task on the board for the first time with an empty or near-empty body.
- The refusal names each such task by its key and the missing field, appends nothing, builds no board, and exits 1.
- A task that is already on the board with a thin body is reported with one warning line on stderr, and the publish continues.
- A done task is exempt.
- The rule runs in the one publish script, so the main home and every second-mate home are covered.

Out of scope: a flag or setting that lets a captain-facing publish skip the rule, and any change to the board page or its text warnings.
The tests-only variable `FM_RECAP_CONTEXT_GATE=off` follows the existing `FM_RECAP_*` tests-only knobs and keeps older fixtures unpadded.

## Capabilities

### New Capabilities

- `recap-board-context-gate`: the refusal and the warning for open tasks with no context.
