## ADDED Requirements

### Requirement: Agent definition exists
The spawn SHALL refuse a Claude ship or scout worker with an agent when Claude Code can find no definition of that name.
The spawn SHALL NOT write to any location it checks.

#### Scenario: Definition found
- **WHEN** the user agents directory, the worker project, or an installed plugin holds `<name>.md`
- **THEN** the spawn continues to launch the worker

#### Scenario: Definition missing
- **WHEN** none of those locations holds `<name>.md`
- **THEN** the spawn refuses before any task record or worker exists
- **AND** the message names the agent, the places checked, and the one-line fix
- **AND** the Claude store and agents directories are unchanged

#### Scenario: No agent
- **WHEN** the spawn launches a Claude worker with no agent
- **THEN** the spawn does not look for an agent definition
