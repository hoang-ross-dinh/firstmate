# crew-default-agent Specification

## Purpose
`config/crew-default-agent` names the main agent a new Claude ship runs when no `--agent` is passed, so one home default governs every ship.

## Requirements
### Requirement: Default main agent for a Claude ship
WHEN a Claude ship spawns without `--agent` and the home holds `config/crew-default-agent`, `fm-spawn.sh` SHALL run the named agent as the worker's main agent and record `agent=` in the task record.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_crew_default_agent_applies_to_a_claude_ship_only

#### Scenario: Ship with the file
- **WHEN** the file holds `fm-coder` and a Claude ship spawns with no `--agent`
- **THEN** the worker settings carry `agent` `fm-coder` and the task record holds `agent=fm-coder`

### Requirement: Unchanged cases
WHERE a spawn is a scout, a relaunch, a non-Claude harness, a raw launch command, or carries an explicit `--agent`, `fm-spawn.sh` SHALL NOT apply `config/crew-default-agent`.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_crew_default_agent_applies_to_a_claude_ship_only

#### Scenario: Scout and explicit agent
- **WHEN** the file holds `fm-coder`, a scout spawns, and a ship spawns with `--agent other-coder`
- **THEN** the scout record holds no `agent=` line and the ship record holds `agent=other-coder`

### Requirement: Malformed file refuses
IF `config/crew-default-agent` holds anything but a plain agent name when a Claude ship spawns, THEN `fm-spawn.sh` SHALL refuse before any record exists and name the file.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_crew_default_agent_applies_to_a_claude_ship_only

#### Scenario: Bad name
- **WHEN** the file holds `not a name!` and a Claude ship spawns
- **THEN** the spawn exits non-zero, names `config/crew-default-agent`, and writes no record

### Requirement: Default agent file is inherited
WHEN a secondmate home is synchronized, the config push SHALL copy `config/crew-default-agent` from the primary home and SHALL remove the copy when the primary file is absent.
Test: `tests/fm-secondmate-harness.test.sh` - the 5a2 inheritance case

#### Scenario: Pushed and cleared
- **WHEN** the primary holds `synthetic-coder` and the push runs, then the primary removes the file and the push runs again
- **THEN** the secondmate home first holds `synthetic-coder` and then holds no file
