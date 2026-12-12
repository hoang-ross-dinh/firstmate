## ADDED Requirements
### Requirement: One listing per home
WHEN the command collects a home, it SHALL read the tasks with one backlog listing that carries the blocker, body, hold, and link fields, and SHALL read a task again in full only when the listing cut its title or body.
Test: `tests/fm-recap-publish.test.sh` - test_a_backlog_is_read_in_one_listing_and_only_cut_tasks_are_shown

#### Scenario: One cut task
- **WHEN** a home holds three tasks and one of them has a body longer than the listing shows
- **THEN** the command makes one listing call and one full read, for the cut task only

### Requirement: Cells keep their text
The command SHALL collect a title or body that holds commas, quotes, backslashes, or newlines exactly as the backlog stores it, whether or not the listing cut it.
Test: `tests/fm-recap-publish.test.sh` - test_a_title_or_body_with_commas_quotes_or_newlines_is_collected_whole

#### Scenario: Multi-line body
- **WHEN** a body holds a comma, a quoted word, a backslash, and a blank line
- **THEN** the collected note equals that body

### Requirement: Shared collection
WHILE `FM_RECAP_COLLECT_CACHE` names a file, the first collection of a run SHALL fill the file and a later collection of the same run SHALL read it without reading any backlog.
Test: `tests/fm-recap-publish.test.sh` - test_a_collection_cache_makes_a_second_collect_read_no_backlog

#### Scenario: Second collect
- **WHEN** a check runs and then a publish runs with the same cache file
- **THEN** the publish makes no backlog call

## MODIFIED Requirements
### Requirement: Failed task detail read
IF the full read of a task whose listing cell was cut fails, THEN the command SHALL keep the task with the cells the listing gave.
Test: `tests/fm-recap-publish.test.sh` - test_a_cut_task_whose_show_call_fails_keeps_its_row_from_the_listing

#### Scenario: Detail read fails
- **WHEN** the listing returns a cut task "a" and the full read for "a" fails
- **THEN** the board still shows task "a" with its listed title and state
