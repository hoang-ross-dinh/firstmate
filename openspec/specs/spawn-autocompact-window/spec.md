# spawn-autocompact-window Specification

## Purpose
The `--autocompact-window` flag sets the Claude auto-compact window for one scout launch (a griller) or for one ship or scout relaunch.
A flag value takes precedence over the home's configured window.
A scout replays its recorded value on relaunch, and a ship takes the home's configured window.

## Requirements
### Requirement: Flag sets the window
WHEN `fm-spawn.sh` receives `--autocompact-window <tokens>` for a claude scout, it SHALL launch the worker with CLAUDE_CODE_AUTO_COMPACT_WINDOW set to that value.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_overrides_config

#### Scenario: Space and equals forms
- **WHEN** a claude scout spawns with `--autocompact-window 700000` or `--autocompact-window=700000`
- **THEN** the worker launches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=700000

### Requirement: Flag precedence over the config file
WHEN both the flag and `config/claude-crew-autocompact-window` give a value, `fm-spawn.sh` SHALL use the flag value.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_overrides_config

#### Scenario: Flag wins
- **WHEN** the config file holds 350000 and the flag gives 700000
- **THEN** the worker launches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=700000

### Requirement: Value range
IF the flag value is not an integer from 100000 to 1000000, THEN `fm-spawn.sh` SHALL refuse before any launch and name the flag.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_overrides_config

#### Scenario: Value too small
- **WHEN** a claude scout spawns with `--autocompact-window=99999`
- **THEN** the spawn exits non-zero, names `--autocompact-window`, and launches nothing

### Requirement: Claude harness only
IF the flag is given with a harness other than claude, THEN `fm-spawn.sh` SHALL refuse the spawn before any launch.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_refuses_non_claude_harness

#### Scenario: Other harness
- **WHEN** a scout resolves to a harness other than claude and the flag is given
- **THEN** the spawn exits non-zero with "--autocompact-window requires --harness claude"

### Requirement: No secondmate
IF the flag is given for a secondmate spawn, THEN `fm-spawn.sh` SHALL refuse the spawn.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_overrides_config

#### Scenario: Secondmate spawn
- **WHEN** a secondmate spawns with `--autocompact-window 700000`
- **THEN** the spawn exits non-zero and launches nothing

### Requirement: Flag value is recorded
WHEN the flag sets the window, `fm-spawn.sh` SHALL record the value in the task metadata.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_overrides_config

#### Scenario: Metadata line
- **WHEN** a claude scout spawns with `--autocompact-window 700000`
- **THEN** the task metadata holds `autocompact_window=700000`

### Requirement: Config value is not recorded
WHEN the window comes from the config file, `fm-spawn.sh` SHALL record no window value in the task metadata.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_autocompact_window_flag_overrides_config; `tests/fm-spawn-compact-adviser-disable.test.sh` - test_relaunch_replays_the_autocompact_window_flag

#### Scenario: Config only
- **WHEN** the config file holds 350000 and no flag is given
- **THEN** the task metadata holds no `autocompact_window` line

### Requirement: Relaunch replays the recorded value
WHEN a scout with a recorded window relaunches without the flag, `fm-spawn.sh` SHALL apply the recorded value over the config file value.
Test: `tests/fm-spawn-compact-adviser-disable.test.sh` - test_relaunch_replays_the_autocompact_window_flag

#### Scenario: Recorded and configured
- **WHEN** a scout records 700000, the config file holds 350000, and the scout relaunches
- **THEN** the worker relaunches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=700000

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

### Requirement: Relaunch onto another harness
WHEN a task with a recorded window relaunches onto a harness other than claude, `fm-spawn.sh` SHALL drop the recorded window.
Test: none

#### Scenario: Harness change
- **WHEN** a task recorded with 700000 relaunches on another harness
- **THEN** the worker launches without CLAUDE_CODE_AUTO_COMPACT_WINDOW

### Requirement: Secondmate takes the config window
WHEN `fm-spawn.sh` spawns or relaunches a claude secondmate and `config/claude-crew-autocompact-window` of the spawning home holds a window, it SHALL launch the secondmate with CLAUDE_CODE_AUTO_COMPACT_WINDOW set to that value.
IF the file is absent, THEN the secondmate launch SHALL carry no window variable.
The spawn SHALL NOT record the file's window in the secondmate's task metadata.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_secondmate_launch_carries_the_autocompact_window; `tests/fm-control-relaunch.test.sh` - test_secondmate_claude_relaunch_carries_the_autocompact_window

#### Scenario: Configured window
- **WHEN** the primary home's config file holds 350000 and a claude secondmate spawns or relaunches
- **THEN** the secondmate launches with CLAUDE_CODE_AUTO_COMPACT_WINDOW=350000 and its metadata holds no `autocompact_window` line

#### Scenario: Absent file
- **WHEN** the config file is absent and a claude secondmate spawns or relaunches
- **THEN** the launch carries no CLAUDE_CODE_AUTO_COMPACT_WINDOW

### Requirement: Window file is inherited
WHEN a secondmate home is synchronized, the config push SHALL copy `config/claude-crew-autocompact-window` from the primary home and SHALL remove the copy when the primary file is absent.
Test: `tests/fm-secondmate-harness.test.sh` - the 5a2 inheritance case

#### Scenario: Pushed and cleared
- **WHEN** the primary holds `300000` and the push runs, then the primary removes the file and the push runs again
- **THEN** the secondmate home first holds `300000` and then holds no file
