## ADDED Requirements

### Requirement: Strict rule inheritance
The config push SHALL copy `config/board-item-rule-strict` from the primary home to every secondmate home as a presence file.
WHEN the primary file is absent, the push SHALL remove the file from each secondmate home.
Test: `tests/fm-secondmate-harness.test.sh` - the 5a inheritance case

#### Scenario: Flag pushed
- **WHEN** the primary holds an empty `config/board-item-rule-strict` and the config push runs
- **THEN** the secondmate home holds the same empty file

#### Scenario: Flag cleared
- **WHEN** the primary removes the file and the config push runs
- **THEN** the secondmate home no longer holds the file
