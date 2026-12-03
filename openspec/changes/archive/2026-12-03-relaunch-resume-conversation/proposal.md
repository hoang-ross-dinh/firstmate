## Why

A restart closed every worker window, and only some task records held a Claude conversation id.
For the other workers, a relaunch started a fresh worker from the instructions on disk and only printed a notice, so the worker lost its whole conversation without anyone choosing that.
A silent fresh start is a false action: the worker looks recovered, but its context is gone.

## What Changes

- A Claude relaunch whose record holds no conversation id resumes the newest conversation file of the worker's folder and records that id.
- A relaunch of a ship or scout whose conversation cannot be found or resumed starts no worker, leaves the record unchanged, and reports a decision to the owning mate with the worker, folder, and committed branch. This holds for every harness.
- `bin/fm-control.sh` makes that decision before it stops the old agent, so a live worker keeps running. `bin/fm-spawn.sh --relaunch` repeats it for direct callers.
- `--fresh` is the one explicit way to start a new conversation. A harness switch needs it, because a conversation cannot move between harnesses.
- The `pc-restart` skill tells a mate to relaunch each worker with open work through `bin/fm-control.sh relaunch` and to leave dated-hold workers until the hold ends.
- Secondmates keep relaunching from their charter and are not asked for a conversation.

Out of scope: a conversation finder for any harness other than Claude, and relaunching any real worker.

## Capabilities

### Modified Capabilities

- `spawn-claude-session-resume`: the fallback to a fresh conversation becomes a refusal with a decision, a folder finder is added, and `--fresh` is the explicit fresh start.
- `pc-restart-skill`: the readiness and recovery checklists state the new relaunch contract.

## Impact

- `bin/fm-relaunch-conversation-lib.sh` is new and owns the finder, the resumability check, and the decision text.
- `bin/fm-control.sh`, `bin/fm-spawn.sh`, `docs/configuration.md`, `docs/agent-control.md`, and `.agents/skills/pc-restart/SKILL.md`.
- `bin/fm-park.sh` and `bin/fm-approval-failover.sh` relaunch without `--fresh`, so a parked or failed-over worker with no conversation to resume now reports the refusal instead of starting fresh.
- `tests/fm-spawn-claude-session-resume.test.sh` is rewritten, and relaunch tests of other harnesses pass `--fresh`.
