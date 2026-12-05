## ADDED Requirements

### Requirement: Ship spawn refuses the flag
WHEN a Claude ship spawns with `--autocompact-window`, `fm-spawn.sh` SHALL refuse the spawn before any launch or record.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_ship_spawn_refuses_autocompact_window_flag

#### Scenario: Ship with the flag
- **WHEN** a Claude ship spawns with `--autocompact-window 700000`, with or without a config file
- **THEN** the spawn exits non-zero with "not accepted on a ship spawn" and launches nothing

### Requirement: Relaunch takes a corrective flag
WHEN a scout or ship relaunches through `fm-control.sh relaunch --autocompact-window <tokens>`, `fm-control.sh` SHALL launch the replacement with that value and record it in place of any earlier value.
IF the value is invalid, the task is a secondmate, or the replacement is not Claude, THEN `fm-control.sh` SHALL refuse before it stops the agent.
Test: `tests/fm-spawn-compact-adviser-disable.test.sh` - test_relaunch_flag_replaces_the_recorded_autocompact_window

#### Scenario: Flag on a ship or scout relaunch
- **WHEN** a task records 700000, the config file holds 350000, and the task relaunches with `--autocompact-window 400000`
- **THEN** the replacement launches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=400000 and the record holds one `autocompact_window=400000` line

### Requirement: Ship relaunch ignores a recorded window
WHEN a ship relaunches without the flag, `fm-spawn.sh` SHALL ignore a recorded window, drop it from the record, and apply the config file value.
Test: `tests/fm-spawn-compact-adviser-disable.test.sh` - test_ship_relaunch_ignores_a_recorded_autocompact_window

#### Scenario: Stale ship record
- **WHEN** a ship records 700000, the config file holds 350000, and the ship relaunches with no flag
- **THEN** the replacement launches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=350000 and the record holds no `autocompact_window` line

### Requirement: Promotion drops the window
WHEN a scout is promoted to a ship, `fm-promote.sh` SHALL remove the recorded window from the task record and keep every unrelated line.
Test: `tests/fm-task-delivery.test.sh` - test_promote_drops_the_recorded_autocompact_window

#### Scenario: Promoted griller
- **WHEN** a scout records `autocompact_window=700000` and is promoted
- **THEN** the ship record holds no `autocompact_window` line

### Requirement: Window file is inherited
WHEN a secondmate home is synchronized, the config push SHALL copy `config/claude-crew-autocompact-window` from the primary home and SHALL remove the copy when the primary file is absent.
Test: `tests/fm-secondmate-harness.test.sh` - the 5a2 inheritance case

#### Scenario: Pushed and cleared
- **WHEN** the primary holds `300000` and the push runs, then the primary removes the file and the push runs again
- **THEN** the secondmate home first holds `300000` and then holds no file

## MODIFIED Requirements

### Requirement: Relaunch replays the recorded value
WHEN a scout with a recorded window relaunches without the flag, `fm-spawn.sh` SHALL apply the recorded value over the config file value.
Test: `tests/fm-spawn-compact-adviser-disable.test.sh` - test_relaunch_replays_the_autocompact_window_flag

#### Scenario: Recorded and configured
- **WHEN** a scout records 700000, the config file holds 350000, and the scout relaunches
- **THEN** the worker relaunches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=700000

## REMOVED Requirements

### Requirement: Relaunch refuses the flag
**Reason**: A relaunch now accepts the flag so a wrong window can be corrected.
**Migration**: Use `fm-control.sh relaunch --autocompact-window <tokens>`.
