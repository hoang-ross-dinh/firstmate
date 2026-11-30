## ADDED Requirements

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
