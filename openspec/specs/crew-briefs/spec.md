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

### Requirement: Conventions directory trust
A worker running a main agent SHALL reach its brief without an interactive trust question about the conventions directory.
The spawn SHALL refuse, and SHALL name the one-time fix, when the launching user's Claude store holds no saved trust that covers the conventions directory.
The spawn SHALL NOT write that trust.

#### Scenario: Trust saved
- **WHEN** the store holds trust for the conventions directory or a parent of it, and the spawn launches a Claude ship or scout worker with an agent
- **THEN** the spawn launches the worker

#### Scenario: Trust missing
- **WHEN** the store holds no trust that covers the conventions directory
- **THEN** the spawn refuses before any task record or worker exists
- **AND** the message names the "Adding a new directory" question and the one-time fix
- **AND** the store is unchanged

#### Scenario: No agent
- **WHEN** the spawn launches a Claude worker with no agent
- **THEN** the spawn does not check or create the conventions directory trust

### Requirement: Agent conventions section
WHEN `fm-brief.sh` scaffolds a brief with `--agent`, the `# Conventions` section SHALL tell the worker to do the coding or review through that agent.
The section SHALL state that internal company data never goes to a public website, public search, or paste service, even when a web research agent is available.
A brief scaffolded without `--agent` SHALL NOT carry that data line.

#### Scenario: Brief with an agent
- **WHEN** firstmate scaffolds a brief with `--agent fm-coder`
- **THEN** the conventions section names `fm-coder` and tells the worker to work through it
- **AND** it carries the internal-data line

#### Scenario: Brief without an agent
- **WHEN** firstmate scaffolds a brief without `--agent`
- **THEN** the brief carries no internal-data line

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

### Requirement: Single-lint rule
WHEN `fm-brief.sh` scaffolds a ship or scout brief, the rules SHALL tell the worker to lint only its own changed files and never to start a second `bin/fm-lint.sh` while one is still running.

#### Scenario: Ship and scout briefs
- **WHEN** firstmate scaffolds a ship brief or a scout brief
- **THEN** both carry the single-lint rule
