# board-item-script Specification

## Purpose
TBD - created by archiving change board-item-script. Update Purpose after archive.
## Requirements
### Requirement: Close an item
WHEN the caller gives `--close done` or `--close release`, the script SHALL store that value as the item close.
WHEN the caller gives `--clear-close`, the script SHALL store an empty close, and publish SHALL clear the stored value.
IF the value is neither `done` nor `release`, or `--close` and `--clear-close` are both given, THEN the script SHALL exit 2 and write nothing.
Test: `tests/fm-board-item.test.sh` - test_close_sets_done_or_release_and_clear_close_stores_an_empty_close
Test: `tests/fm-recap-publish.test.sh` - test_close_is_stored_kept_cleared_by_an_empty_string_and_a_bad_value_publishes_nothing

#### Scenario: Clear a close
- **WHEN** an item has close `release` and the caller gives `--clear-close` and publishes
- **THEN** the new revision of the item holds an empty close

#### Scenario: Bad close value
- **WHEN** the caller gives `--close keep`
- **THEN** the script exits 2 and the recap file is unchanged

### Requirement: Hold an item
WHEN the caller gives `--on-hold <text>`, the script SHALL store the text as the item On Hold text.
WHEN the text is empty, the script SHALL store an empty text so publish clears the mark.
IF the text is longer than 200 characters, THEN the script SHALL exit 2 and write nothing.
Test: `tests/fm-board-item.test.sh` - test_on_hold_sets_clears_and_refuses_over_200_characters

#### Scenario: Text at the limit
- **WHEN** the caller gives an on-hold text of exactly 200 characters
- **THEN** the script stores it

#### Scenario: Text over the limit
- **WHEN** the caller gives an on-hold text of 201 characters
- **THEN** the script exits 2 and the recap file is unchanged

### Requirement: Delete an item
WHEN the caller gives `--delete` for one item, the script SHALL remove the item from the recap file, print a note that the board keeps showing a backlog task while the task exists, and not publish.
IF `--delete` is given with `--new`, `--show`, or an edit flag, THEN the script SHALL exit 2 and write nothing.
Test: `tests/fm-board-item.test.sh` - test_delete_removes_the_item_from_the_file_prints_the_note_and_never_publishes
Test: `tests/fm-board-item.test.sh` - test_delete_is_refused_with_new_show_or_an_edit_flag_and_writes_nothing

#### Scenario: Delete with new
- **WHEN** the caller gives `--new` and `--delete`
- **THEN** the script exits 2 and the recap file is unchanged

### Requirement: Show an item
WHEN the caller gives `--show` for one item, the script SHALL print the item JSON and exit 0 without writing the file or calling publish.
Test: `tests/fm-board-item.test.sh` - test_show_prints_the_item_json_and_writes_and_publishes_nothing

#### Scenario: Show by theme
- **WHEN** the caller gives a theme and `--show`
- **THEN** the script prints that item JSON and the recap file is unchanged

### Requirement: One backlog read per edit
WHEN an edit runs the strict check and then publishes, the script SHALL give both one collection cache file and SHALL remove the file when it exits.
Test: `tests/fm-board-item.test.sh` - test_the_check_and_the_publish_share_one_backlog_read_cache_that_is_removed_after

#### Scenario: Edit with publish
- **WHEN** the caller edits an item and publish follows
- **THEN** the check and the publish receive the same cache path and the file is gone after the command
