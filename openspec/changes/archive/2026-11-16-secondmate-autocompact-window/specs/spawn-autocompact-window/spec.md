## ADDED Requirements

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
