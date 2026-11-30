## ADDED Requirements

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
