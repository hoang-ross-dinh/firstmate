# stow-cluster-snapshot Specification

## Purpose
Back up a box fleet to a private git repository as step four of /stow-cluster, without a key, a token or beads data.
## Requirements
### Requirement: Config is required
IF `config/stow-snapshot-homes` or `config/stow-snapshot-remote` is missing or empty, THEN `push` SHALL exit 2 with a message that names the file, before it creates the stage or contacts the remote.
IF a listed home is not an absolute path to a directory, or two listed homes share a base name, THEN `push` SHALL exit 2.
The script SHALL read both files as data and SHALL NOT run them as code.
Test: `tests/fm-stow-snapshot.test.sh` - test_push_refuses_missing_config_before_any_side_effect
Test: `tests/fm-stow-snapshot.test.sh` - test_push_refuses_a_bad_home_entry

#### Scenario: No remote configured
- **WHEN** `config/stow-snapshot-remote` does not exist and the captain's flow runs `push`
- **THEN** the exit code is 2, the message names `config/stow-snapshot-remote`, and no stage directory exists

### Requirement: Snapshot content
WHEN `push` runs, the script SHALL stage the `data/` and `config/` directories of each listed home under that home's base name.
The script SHALL NOT stage `projects/` or `state/`.
WHEN a file is deleted in a home, the next snapshot SHALL NOT hold it.
Test: `tests/fm-stow-snapshot.test.sh` - test_push_stages_data_and_config_prints_only_the_sha_and_skips_forbidden_paths
Test: `tests/fm-stow-snapshot.test.sh` - test_a_second_push_adds_a_commit_and_drops_deleted_files

#### Scenario: Two homes
- **WHEN** two homes each hold `data/` and `config/`
- **THEN** the remote tree holds `homes/<name>/data/...` and `homes/<name>/config/...` for both

### Requirement: Forbidden paths never enter the snapshot
The script SHALL NOT stage a name ending in `.key` (key-file), a name containing `token` in any letter case (token-file), a `.beads` directory (beads-folder), or a name containing `beads` and `credential` (beads-credential-key).
The script SHALL NOT stage a nested `.git` directory or a symlink.
WHEN the script skips a path, it SHALL list the class and the path on stderr.
Test: `tests/fm-stow-snapshot.test.sh` - test_push_stages_data_and_config_prints_only_the_sha_and_skips_forbidden_paths

#### Scenario: Bus key in data
- **WHEN** a home holds `data/fmbus/certs/box.key`
- **THEN** the push succeeds, the remote holds no `box.key`, and stderr has `skipped [key-file]`

### Requirement: Check names the class
WHEN `check` runs, IF the staged index holds a forbidden path, THEN the script SHALL print the class and the path on stderr and SHALL exit 1.
IF no stage exists or the index holds only allowed paths, THEN `check` SHALL exit 0.
Test: `tests/fm-stow-snapshot.test.sh` - test_check_names_each_forbidden_path_class
Test: `tests/fm-stow-snapshot.test.sh` - test_check_passes_a_clean_stage_and_an_absent_stage

#### Scenario: Staged token
- **WHEN** the index holds `homes/a/data/api-token.json`
- **THEN** `check` prints `token-file` and that path, and exits 1

### Requirement: The check gates the commit
WHEN `push` stages the snapshot, the script SHALL run the check on the index before it commits.
IF the check fails, THEN the script SHALL exit 1 and SHALL NOT commit or push.
Test: `tests/fm-stow-snapshot.test.sh` - test_the_check_gates_the_commit_when_the_copy_filter_fails

#### Scenario: Copy filter bug
- **WHEN** the copy filter lets a `.key` file through
- **THEN** `push` exits 1, prints no SHA, and the remote has no commit

### Requirement: One commit and one SHA per run
WHEN `push` succeeds, the script SHALL print the full commit SHA on stdout and nothing else, and SHALL make one commit even when no file changed.
Test: `tests/fm-stow-snapshot.test.sh` - test_push_stages_data_and_config_prints_only_the_sha_and_skips_forbidden_paths
Test: `tests/fm-stow-snapshot.test.sh` - test_a_second_push_adds_a_commit_and_drops_deleted_files

#### Scenario: No change
- **WHEN** `push` runs twice with no change in the homes
- **THEN** the two printed SHAs differ and both exist on the remote

### Requirement: Push never overwrites the remote
WHEN the stage has no commit and the remote branch exists, the script SHALL start from the remote history before it commits.
IF the remote branch holds a commit that the stage does not have, THEN `push` SHALL exit 1 and SHALL NOT force the push.
Test: `tests/fm-stow-snapshot.test.sh` - test_a_new_box_builds_on_the_existing_remote_history
Test: `tests/fm-stow-snapshot.test.sh` - test_a_diverged_remote_is_refused_not_overwritten

#### Scenario: New box
- **WHEN** the stage directory is lost and `push` runs
- **THEN** the new snapshot commit has the previous remote tip as its parent

### Requirement: The remote URL stays private
The script SHALL NOT print the remote URL, and SHALL mask a credential in any git message that it prints.
Test: `tests/fm-stow-snapshot.test.sh` - test_mask_hides_a_credential_in_a_url
Test: `tests/fm-stow-snapshot.test.sh` - test_an_unreachable_remote_fails_without_printing_the_url

#### Scenario: Unreachable remote
- **WHEN** the configured URL carries a password and the host is unreachable
- **THEN** `push` exits 1 and the password is absent from the output

### Requirement: No scheduler and no open port
The script SHALL NOT create or start a scheduler, cron or launchd job, and SHALL NOT open a port or bind an address.
Test: `tests/fm-stow-snapshot.test.sh` - test_the_script_installs_no_scheduler_and_opens_no_port

#### Scenario: Source scan
- **WHEN** the script text is searched for scheduler, tunnel and all-interfaces terms
- **THEN** the search finds nothing
