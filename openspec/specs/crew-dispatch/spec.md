# crew-dispatch Specification

## Purpose
TBD - created by archiving change agent-dispatch-field. Update Purpose after archive.
## Requirements
### Requirement: Main agent per work kind
A crew dispatch rule MAY name a Claude Code agent, and a Claude worker launched under that rule SHALL run that agent as its main thread.
The spawn SHALL select the agent through the worker's firstmate-written Claude settings and SHALL NOT express it as a raw launch command.

#### Scenario: Rule names an agent
- **WHEN** firstmate spawns a worker under a rule whose profile has `"agent": "fm-coder"` and `"harness": "claude"`
- **THEN** the worker's Claude settings contain `"agent": "fm-coder"`
- **AND** the launch command carries no `--agent` flag
- **AND** the task record holds `agent=fm-coder`

#### Scenario: No agent named
- **WHEN** firstmate spawns a Claude worker under a profile with no `agent`
- **THEN** the worker's settings carry no agent key
- **AND** the task record holds no `agent=` line

#### Scenario: Agent on a non-Claude harness
- **WHEN** a profile names an `agent` and its harness is not claude
- **THEN** the dispatch resolver and bootstrap report a configuration error
- **AND** a spawn with `--agent` on that harness launches nothing

#### Scenario: Malformed agent name
- **WHEN** a profile's `agent` is empty, not a string, or holds a character other than a letter, digit, dot, underscore, or dash
- **THEN** the dispatch resolver and bootstrap report a configuration error

#### Scenario: Relaunch keeps the agent
- **WHEN** firstmate relaunches a worker that runs an agent on the claude harness
- **THEN** the replacement worker runs under the same agent

#### Scenario: Relaunch onto another harness
- **WHEN** firstmate relaunches a worker that runs an agent onto a harness other than claude
- **THEN** the replacement worker runs no agent and its record holds no `agent=` line

#### Scenario: Second mate
- **WHEN** firstmate spawns a second mate with `--agent`
- **THEN** the spawn refuses and launches nothing

### Requirement: Resolver carries the agent
The dispatch resolver SHALL print the chosen profile's agent as `--agent` on its `profile:` line.

#### Scenario: Chosen profile has an agent
- **WHEN** the resolver chooses a profile with `"agent": "fm-coder"`
- **THEN** its `profile:` line ends with `--agent 'fm-coder'`

