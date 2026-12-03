## MODIFIED Requirements

### Requirement: Readiness checklist before a restart
The skill SHALL give a numbered Part A checklist that answers whether the restart is safe.
The checklist SHALL require that every live worker has committed work and is at a clean stop.
The skill SHALL state that a relaunch resumes a worker's own conversation or starts nothing, and that only `relaunch --fresh` starts a new conversation.
The checklist SHALL require a saved report or notes file for each griller.
The checklist SHALL require a copy of volatile board data out of the scratch directory.
Test: none

#### Scenario: Worker with uncommitted work
- **WHEN** a live worker's copy holds uncommitted changes
- **THEN** Part A tells the first mate to steer the worker to commit and to report the restart as not yet safe

### Requirement: Recovery checklist after a restart
The skill SHALL give a numbered Part B checklist with one action per item.
The checklist SHALL run session start once, read the startup network report, and ask the captain to load the SSH key when a fetch fails for authentication.
The checklist SHALL restore the board data and reconcile process-event listeners.
WHEN a mate recovers after a PC restart, the checklist SHALL tell it to relaunch each worker with open work through `bin/fm-control.sh relaunch` and to leave dated-hold workers until the hold ends.
The checklist SHALL steer each second mate to do the same for its own workers.
The checklist SHALL rebase worker copies onto the latest default branch before tests that launch a browser.
The checklist SHALL leave watcher arming to the Stop hook and SHALL decide on each cut-off griller.
Test: none

#### Scenario: Unloaded SSH key
- **WHEN** the network report shows a fetch failure with an SSH authentication error
- **THEN** Part B tells the first mate to ask the captain to run `ssh-add` and to rerun the network checks

#### Scenario: Worker on a dated hold
- **WHEN** a worker is on a hold that ends on a later date
- **THEN** Part B tells the mate to leave it and to relaunch it through the same command when the hold ends
