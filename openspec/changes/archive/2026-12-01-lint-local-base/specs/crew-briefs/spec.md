## ADDED Requirements

### Requirement: Single-lint rule
WHEN `fm-brief.sh` scaffolds a ship or scout brief, the rules SHALL tell the worker to lint only its own changed files and never to start a second `bin/fm-lint.sh` while one is still running.

#### Scenario: Ship and scout briefs
- **WHEN** firstmate scaffolds a ship brief or a scout brief
- **THEN** both carry the single-lint rule
