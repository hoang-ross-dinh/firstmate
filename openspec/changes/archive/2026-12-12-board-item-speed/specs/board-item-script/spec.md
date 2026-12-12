## ADDED Requirements
### Requirement: One backlog read per edit
WHEN an edit runs the strict check and then publishes, the script SHALL give both one collection cache file and SHALL remove the file when it exits.
Test: `tests/fm-board-item.test.sh` - test_the_check_and_the_publish_share_one_backlog_read_cache_that_is_removed_after

#### Scenario: Edit with publish
- **WHEN** the caller edits an item and publish follows
- **THEN** the check and the publish receive the same cache path and the file is gone after the command
