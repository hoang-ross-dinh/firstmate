## ADDED Requirements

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
