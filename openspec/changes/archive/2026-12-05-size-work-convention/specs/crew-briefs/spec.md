## ADDED Requirements

### Requirement: Split work section
WHEN a split worker starts, its brief SHALL name the files it owns, its siblings and each sibling's owned files.
IF a file has two owners, or a split lacks the worker's files or a sibling, or the brief is not a ship brief, THEN the scaffold SHALL refuse and write no brief.

#### Scenario: Split worker brief
- **WHEN** firstmate scaffolds a ship brief with `--split-owns` and two `--split-sibling` values
- **THEN** the brief has a "Split work" section with the worker's files, both siblings and each sibling's files

#### Scenario: Shared file with two owners
- **WHEN** a sibling lists a file that the worker also owns
- **THEN** the scaffold refuses and writes no brief

#### Scenario: Incomplete split
- **WHEN** firstmate passes `--split-owns` with no `--split-sibling`
- **THEN** the scaffold refuses
