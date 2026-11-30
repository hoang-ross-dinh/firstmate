# crew-briefs Specification

## Purpose
TBD - created by archiving change agent-dispatch-field. Update Purpose after archive.
## Requirements
### Requirement: One source for standing rules
WHEN a worker runs a main agent, its brief SHALL carry only the standing lifecycle contract, the task, and one line pointing to the agent and its conventions directory.
The brief SHALL NOT repeat the home's standing coder or reviewer rule text.

#### Scenario: Agent worker
- **WHEN** firstmate scaffolds a brief with `--agent fm-coder` in a home that has a brief include
- **THEN** the brief contains `Conventions: from your agent (fm-coder) and ~/.config/harness/agents/.`
- **AND** the brief contains no text from the brief include

#### Scenario: Worker without an agent
- **WHEN** firstmate scaffolds a brief with no `--agent`
- **THEN** the brief keeps today's standing rule text and carries no conventions line

#### Scenario: Secondmate charter
- **WHEN** firstmate scaffolds a secondmate charter with `--agent`
- **THEN** the scaffold refuses

#### Scenario: Brief and spawn disagree
- **WHEN** a brief names an agent and the spawn runs a different agent or none
- **THEN** the spawn refuses before any endpoint exists

### Requirement: Conventions directory access
A worker running a main agent SHALL be able to read `~/.config/harness/agents/` without a permission prompt.

#### Scenario: Launch grants the directory
- **WHEN** the spawn launches a Claude worker with an agent
- **THEN** the launch command grants the conventions directory with `--add-dir`
- **AND** the directory exists

#### Scenario: No agent
- **WHEN** the spawn launches a Claude worker with no agent
- **THEN** the launch command carries no grant for the conventions directory

