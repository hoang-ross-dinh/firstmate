# fleet-seed Specification

## Purpose
The durable records of a firstmate fleet move once to a new machine through a seed folder. A builder collects the named records and refuses any key, token or config file, and a restore step places them without overwriting an existing file. The captain pushes the seed by hand to a private company repository.

## Requirements
### Requirement: Named inputs only
`bin/fm-seed-build.sh` SHALL take every home, every open task id and the memory folder as arguments, and SHALL NOT guess any of them.
IF an argument is missing, relative, or names a folder that does not exist, THEN the script SHALL exit 2 and SHALL create no seed.
Test: `tests/fm-seed-build.test.sh` - test_bad_arguments_are_refused_with_exit_2
Test: `tests/fm-seed-build.test.sh` - test_a_task_id_in_no_home_is_refused_before_any_seed_exists

#### Scenario: Unknown task id
- **WHEN** the caller names a task id that has no `data/<id>` folder in any named home
- **THEN** the script exits 2 and creates no seed

### Requirement: Records collected
`bin/fm-seed-build.sh` SHALL collect, for each named home, `data/charter.md`, `data/backlog.md`, `data/done-archive.md`, `data/captain.md`, `data/captain-shared.md`, `data/learnings.md` and `data/secondmates.md` when present, the `data/<id>` folder of each named task id, and every file of the named memory folder.
The script SHALL NOT collect any other file of a home.
Test: `tests/fm-seed-build.test.sh` - test_a_clean_seed_holds_the_named_records_and_a_manifest
Test: `tests/fm-seed-build.test.sh` - test_an_absent_optional_record_is_not_an_error
Test: `tests/fm-seed-build.test.sh` - test_two_named_homes_keep_their_own_records

#### Scenario: Clean seed
- **WHEN** the named homes hold only allowed files
- **THEN** the seed holds the named records, `MANIFEST.txt` lists each file and the count of each class, and the script exits 0

### Requirement: Forbidden paths stop the build
IF the finished seed tree holds a `.key` file, a token file, a `.env` file, a `.beads` folder, a beads credential key, or a `config/` or `state/` folder of a home, THEN `bin/fm-seed-build.sh` SHALL exit 1, name each file and its class, and remove the partial seed.
The script SHALL NOT read the content of a forbidden file.
Test: `tests/fm-seed-build.test.sh` - test_each_forbidden_class_is_refused_and_the_partial_seed_is_removed
Test: `tests/fm-seed-build.test.sh` - test_the_scan_of_the_finished_tree_gates_the_result_when_the_copy_step_fails
Test: `tests/fm-seed-build.test.sh` - test_the_scan_refuses_a_config_or_state_folder_in_the_seed
Test: `tests/fm-seed-build.test.sh` - test_a_failed_build_never_removes_a_source_or_the_outside_file

#### Scenario: Key file in a task folder
- **WHEN** a named task folder holds `box.key`
- **THEN** the script exits 1 with `refused: key-file at <path>` and no seed folder remains

### Requirement: Symlinks and nested git folders are skipped
`bin/fm-seed-build.sh` SHALL skip a symlink and a nested `.git` folder, SHALL list each skipped path on stderr, and SHALL count the skipped paths in the manifest.
Test: `tests/fm-seed-build.test.sh` - test_a_symlink_and_a_nested_git_folder_are_skipped_and_listed

#### Scenario: Symlink in a task folder
- **WHEN** a named task folder holds a symlink to a file outside it
- **THEN** the seed holds no copy of the target and the script exits 0

### Requirement: Seed folder is new
IF the seed folder is not empty, or lies inside a source folder, or contains one, THEN `bin/fm-seed-build.sh` SHALL exit 2 and SHALL NOT delete anything.
Test: `tests/fm-seed-build.test.sh` - test_the_seed_folder_must_be_new_or_empty_and_outside_the_sources

#### Scenario: Seed inside a home
- **WHEN** the seed folder is inside a named home
- **THEN** the script exits 2 and the home is unchanged

### Requirement: No push and no network
Neither `bin/fm-seed-build.sh` nor `bin/fm-seed-restore.sh` SHALL push, call the network, source a config file, or open a port.
The help of the builder SHALL say that the captain pushes the seed to a private company repository.
Test: `tests/fm-seed-build.test.sh` - test_the_script_does_not_push_use_the_network_or_open_a_port
Test: `tests/fm-seed-build.test.sh` - test_help_documents_the_no_push_rule_and_the_exit_codes
Test: `tests/fm-seed-restore.test.sh` - test_the_script_uses_no_network_and_sources_no_file

#### Scenario: Help text
- **WHEN** the caller runs `fm-seed-build.sh --help`
- **THEN** the output says the script does not push and lists the exit codes

### Requirement: Restore never overwrites
`bin/fm-seed-restore.sh` SHALL place each seed record in the matching named home, and SHALL leave an existing file unchanged unless the caller passes `--force`.
The script SHALL list each file skipped as already present and SHALL print the counts of placed, replaced, skipped and failed files.
WHEN every file was placed, replaced or skipped as planned, the script SHALL exit 0.
Test: `tests/fm-seed-restore.test.sh` - test_a_restore_into_empty_targets_places_every_file
Test: `tests/fm-seed-restore.test.sh` - test_an_existing_file_is_skipped_listed_and_counted
Test: `tests/fm-seed-restore.test.sh` - test_a_second_restore_skips_everything_and_still_succeeds
Test: `tests/fm-seed-restore.test.sh` - test_force_replaces_an_existing_file
Test: `tests/fm-seed-restore.test.sh` - test_force_replaces_a_symlink_without_writing_through_it
Test: `tests/fm-seed-restore.test.sh` - test_a_folder_where_a_file_belongs_is_a_failure_not_a_silent_skip

#### Scenario: Existing file
- **WHEN** a target home already holds `data/captain.md` and the caller omits `--force`
- **THEN** the file is unchanged, the output lists it as skipped, and the script exits 0

### Requirement: Missing target refused
IF a named target folder does not exist, THEN `bin/fm-seed-restore.sh` SHALL exit 2 with a message that names the folder, and SHALL place no file.
IF a home in the seed has no `--home`, or a `--home` is not in the seed, THEN the script SHALL exit 2.
Test: `tests/fm-seed-restore.test.sh` - test_a_missing_target_folder_is_refused_and_nothing_is_placed
Test: `tests/fm-seed-restore.test.sh` - test_home_names_must_match_between_the_seed_and_the_call

#### Scenario: Missing home folder
- **WHEN** one of two target home folders does not exist
- **THEN** the script exits 2 and neither home receives a file

### Requirement: Seed checked against its manifest
IF a seed file is missing, extra or a symlink, or the seed has no manifest, THEN `bin/fm-seed-restore.sh` SHALL exit 3 and SHALL place no file.
Test: `tests/fm-seed-restore.test.sh` - test_an_invalid_seed_is_refused_before_anything_is_placed

#### Scenario: Half-cloned seed
- **WHEN** one seed file is missing from the clone
- **THEN** the script exits 3 and no target home changes
