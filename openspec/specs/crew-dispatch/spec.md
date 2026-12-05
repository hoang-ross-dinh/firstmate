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


### Requirement: Two modes
A claude dispatch profile MAY set `mode` to `normal` or `high` instead of a model and an effort.
The dispatch resolver SHALL resolve `normal` to model `sonnet` with effort `medium`, and `high` to model `opus` with effort `medium`, before it prints the `profile:` line.
Which models a rule reaches SHALL come only from its configured `mode` or `model`.

#### Scenario: Normal mode
- **WHEN** the resolver chooses a profile with `"mode": "normal"`
- **THEN** its `profile:` line carries `--model 'sonnet' --effort 'medium'`

#### Scenario: High mode
- **WHEN** the resolver chooses a profile with `"mode": "high"`
- **THEN** its `profile:` line carries `--model 'opus' --effort 'medium'`

#### Scenario: Explicit model and effort
- **WHEN** a profile sets `model` and `effort` and no `mode`
- **THEN** the resolver prints them unchanged

#### Scenario: Invalid mode
- **WHEN** a profile sets a mode other than `normal` or `high`, sets a mode on a non-claude harness, or sets a mode together with `model` or `effort`
- **THEN** the dispatch resolver and bootstrap report a configuration error

### Requirement: Override mismatch is flagged
WHEN `fm-spawn.sh` runs with `--dispatch-override` and `config/crew-dispatch.json` exists, the spawn SHALL compare its final harness, model, effort, and agent with the expected profile as plain strings, where an expected field that is unset is unbound.
The expected profile SHALL be the recorded `clear` resolution for the brief, or the rules' `default` profiles when the record is not `clear`, and a match with any one default profile SHALL pass.
IF the launch differs, THEN the spawn SHALL add `dispatch_mismatch=` to the task record and append one `note:` status line for the parent mate to relay to main.
The spawn SHALL NOT refuse for a difference.
Test: `tests/fm-spawn-dispatch-profile.test.sh` - test_dispatch_override_differing_from_the_rule_is_flagged_not_refused

#### Scenario: Match
- **WHEN** the record is clear for `claude` `sonnet` `medium` agent `fm-coder` and the override launch is exactly that
- **THEN** the task record holds no `dispatch_mismatch=` line and no status line is appended

#### Scenario: Mismatch
- **WHEN** the record is clear for `claude` `sonnet` `medium` agent `fm-coder` and the override launch is `claude` `opus` `high` with no agent
- **THEN** the spawn launches the worker, the task record holds `dispatch_mismatch=` naming both launches, and exactly one `note:` status line is appended

#### Scenario: No clear rule
- **WHEN** the record is `escalate`, `error`, `ambiguous`, or `off` and the override launch matches none of the `default` profiles
- **THEN** the task record names the default profiles as the expectation and one `note:` status line is appended

#### Scenario: No config
- **WHEN** `config/crew-dispatch.json` is absent, or holds no `default` and the record is not clear
- **THEN** the spawn records no `dispatch_mismatch=` line and appends no status line
