## MODIFIED Requirements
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

## ADDED Requirements
### Requirement: One forbidden-path predicate for both sides
The snapshot script and the pull script SHALL classify forbidden paths with the same function in `bin/fm-stow-paths-lib.sh`.
The pull script SHALL NOT refuse a tree that the snapshot script produced.
A file name that contains `credential` without `beads` SHALL NOT be a forbidden class.
Test: `tests/fm-stow-snapshot.test.sh` - test_the_pull_accepts_what_the_snapshot_produces
Test: `tests/fm-stow-pull.test.sh` - test_library_files_named_credentials_are_not_refused

#### Scenario: Library file
- **WHEN** a backup tree holds `data/task/venv/lib/credentials.py`
- **THEN** the pull script exits 0
