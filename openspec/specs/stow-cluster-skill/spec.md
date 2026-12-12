# stow-cluster-skill Specification

## Purpose
Stow both mains of a box-primary fleet from one captain command and back up the box home, with a verified pull on the laptop.
## Requirements
### Requirement: Captain-started only
`/stow-cluster` SHALL start only when the captain invokes it.
The skill, the pull script and the docs SHALL NOT install, name or depend on a scheduler, cron job or launchd job, and no snapshot or pull SHALL run outside `/stow-cluster`.
Check: the skill `.agents/skills/stow-cluster/SKILL.md` and `docs/stow-cluster.md` state the rule, and `bin/fm-stow-pull.sh` has no scheduling code.

#### Scenario: No schedule
- **WHEN** the captain has not invoked `/stow-cluster`
- **THEN** no stow, snapshot or pull runs

### Requirement: Laptop half
WHEN the captain runs `/stow-cluster` on the laptop main, the laptop main SHALL run its own `/stow`, including its second-mate sweep, before it sends anything.
The laptop main SHALL then send the box main exactly one task with `bin/fm-bus.sh send --kind task --op stow-cluster`, so the body starts with `op: stow-cluster`.
Check: skill Part A steps 1 and 2.

#### Scenario: Box online
- **WHEN** the box is online
- **THEN** the laptop stows first and the box receives one `op: stow-cluster` task

### Requirement: Box half
WHEN the box main receives an `op: stow-cluster` task, it SHALL send `ack`, run its own `/stow` including its second-mate sweep, run `bin/fm-stow-snapshot.sh push`, and send `done` with the body `sha=<commit>`.
IF the `/stow` or the snapshot fails, THEN the box main SHALL send `failed` with the failed step and a short reason that holds no path, URL, credential or customer data.
The box main SHALL NOT run the task body, the op name or any part of the message as a command.
Check: skill Part B steps 1 to 6.

#### Scenario: Snapshot fails
- **WHEN** the snapshot step exits non-zero
- **THEN** the box main sends `failed` with the step name and no SHA

### Requirement: Pull and verify
WHEN the laptop main receives `done` with `sha=<commit>`, it SHALL run `bin/fm-stow-pull.sh <commit>` and SHALL report `done` with the full SHA only when the script exits 0.
IF the script exits non-zero, THEN the laptop main SHALL report the exit code and the reason, and SHALL NOT report the box half as done.
Test: `tests/fm-stow-pull.test.sh` - test_a_present_sha_is_pulled_and_printed
Test: `tests/fm-stow-pull.test.sh` - test_an_abbreviated_sha_resolves_to_the_full_sha
Test: `tests/fm-stow-pull.test.sh` - test_a_second_pull_gets_the_newer_commit

#### Scenario: Commit present
- **WHEN** the reported commit is on the backup branch
- **THEN** the script prints `ok <full-sha>` and exits 0

### Requirement: Reported commit must be on the branch
IF the reported commit is not in the backup repo, or is not an ancestor of the backup branch tip, THEN `bin/fm-stow-pull.sh` SHALL exit 5 and SHALL NOT update the local copy.
Test: `tests/fm-stow-pull.test.sh` - test_an_unknown_sha_fails_with_exit_5
Test: `tests/fm-stow-pull.test.sh` - test_a_sha_off_the_branch_fails_with_exit_5

#### Scenario: Rewritten branch
- **WHEN** the backup branch was rewritten and the old commit is no longer on it
- **THEN** the script exits 5 with the reason "is not on branch"

### Requirement: Config at run time
The script SHALL read the backup remote and branch from `config/stow-cluster-backup` at run time, as data and never as code.
IF the file or its `remote` line is missing, THEN the script SHALL exit 3 and name the missing part.
IF the fetch fails, THEN the script SHALL exit 4, and no message SHALL print the remote.
The repository SHALL hold no real backup URL.
Test: `tests/fm-stow-pull.test.sh` - test_missing_or_incomplete_config_fails_with_exit_3
Test: `tests/fm-stow-pull.test.sh` - test_an_unreachable_remote_fails_with_exit_4_and_hides_the_url
Test: `tests/fm-stow-pull.test.sh` - test_config_is_parsed_not_executed

#### Scenario: No config
- **WHEN** `config/stow-cluster-backup` does not exist
- **THEN** the script exits 3 with "missing config file"

### Requirement: No keys or beads data
IF the backup branch tree holds a `.key` file, a file name with both `beads` and `credential` in it, or a `.beads` folder, THEN the script SHALL exit 6 before any checkout and SHALL NOT print the path.
Test: `tests/fm-stow-pull.test.sh` - test_a_forbidden_path_is_refused_before_checkout

#### Scenario: Key in the backup
- **WHEN** the branch holds `secrets/box.key`
- **THEN** the script exits 6 and the file is not checked out

### Requirement: Argument is data
The script SHALL accept only 7 to 40 hex characters as the commit, and SHALL exit 2 for any other value without running it.
Test: `tests/fm-stow-pull.test.sh` - test_a_bad_sha_is_a_usage_error

#### Scenario: Injected value
- **WHEN** the argument is `abc; touch pwned`
- **THEN** the script exits 2 and creates no file

### Requirement: Offline box
IF `send` exits 4 because the box is offline, THEN the laptop main SHALL finish its own `/stow`, report "box part pending" with the task id, and SHALL NOT send a second task.
WHEN the box later sends `done`, the laptop main SHALL pull, verify and report it as a normal `done` with the SHA.
Check: skill Part A steps 3 and 6.

#### Scenario: Box restarting
- **WHEN** the captain runs `/stow-cluster` while the box restarts, and the box later pushes snapshot `a1b2c3`
- **THEN** the laptop reports "box part pending" at once, and later reports `done` with `a1b2c3`

### Requirement: Internal skill
The skill SHALL live at `.agents/skills/stow-cluster/SKILL.md` with `user-invocable: true` and `metadata.internal: true`, and SHALL have no public counterpart.
Check: the skill front matter.

#### Scenario: Captain invokes the skill
- **WHEN** the captain types `/stow-cluster`
- **THEN** the harness loads the skill
