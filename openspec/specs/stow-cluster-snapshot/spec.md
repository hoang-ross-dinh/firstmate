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
WHEN `push` runs, the script SHALL stage, for each listed home under that home's base name: every regular file directly in `data/`, all of `data/fmbus/`, only the `*.md`, `*.json`, `*.py`, `*.sh`, `*.yaml`, `*.yml`, `*.java` and `*.bak` files and `req.txt` in every other `data/` folder, `config/`, and from `state/` only `branch-outcomes.jsonl` and `terminal-outcomes/`.
The script SHALL NOT stage `projects/` or any other part of `state/`, SHALL NOT stage any other file of a `data/` task folder, and SHALL NOT stage a path under `site-packages`, `dist-packages`, `node_modules`, `.venv`, `venv`, `__pycache__`, `*.dist-info` or `*.egg-info` in a task folder, nor a path under any folder that holds a `*.dist-info` or `*.egg-info` entry.
IF a file other than a `data/` file, a `data/fmbus/` file or a `state/` history file is over 1 MB, THEN the script SHALL skip it and SHALL list it on stderr.
WHEN a file is deleted in a home, the next snapshot SHALL NOT hold it.
Test: `tests/fm-stow-snapshot.test.sh` - test_the_allowlist_keeps_harness_context_and_leaves_out_task_work_files
Test: `tests/fm-stow-snapshot.test.sh` - test_a_pip_target_folder_with_any_name_is_left_out_and_its_neighbours_are_kept
Test: `tests/fm-stow-snapshot.test.sh` - test_the_one_megabyte_cap_skips_task_and_config_files_but_not_data_or_bus_files
Test: `tests/fm-stow-snapshot.test.sh` - test_a_second_push_adds_a_commit_and_drops_deleted_files

#### Scenario: Task folder with work files
- **WHEN** a home holds `data/task/report.md`, `data/task/run.log` and `data/task/venv/lib/site-packages/credentials.py`
- **THEN** the remote holds `report.md` and neither of the other two

#### Scenario: Large memory file
- **WHEN** a home holds a 2 MB `data/recap-iterations.jsonl` and a 2 MB `data/task/notes.md`
- **THEN** the remote holds the first file and the second is skipped and listed on stderr

### Requirement: One forbidden-path predicate for both sides
The snapshot script and the pull script SHALL classify forbidden paths with the same function in `bin/fm-stow-paths-lib.sh`.
The pull script SHALL NOT refuse a tree that the snapshot script produced.
A file name that contains `credential` without `beads` SHALL NOT be a forbidden class.
Test: `tests/fm-stow-snapshot.test.sh` - test_the_pull_accepts_what_the_snapshot_produces
Test: `tests/fm-stow-pull.test.sh` - test_library_files_named_credentials_are_not_refused

#### Scenario: Library file
- **WHEN** a backup tree holds `data/task/venv/lib/credentials.py`
- **THEN** the pull script exits 0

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
