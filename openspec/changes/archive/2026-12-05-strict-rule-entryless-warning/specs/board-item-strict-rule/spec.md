## MODIFIED Requirements

### Requirement: Refusal on a failing board
WHILE the rule is on, IF any open item that has an entry in the file breaks it, THEN `fm-board-item.sh` SHALL refuse the edit and leave the file unwritten, and `fm-recap-publish.sh publish` SHALL publish nothing.
Each SHALL list every failing item key and field, and name the path for a path failure.
WHILE the rule is on, WHEN an open task has no entry in the file, `fm-board-item.sh` SHALL write a valid edit and SHALL warn on stderr naming the task key and each failing field.
`fm-recap-publish.sh publish` SHALL keep refusing a task that has no entry, so the task cannot reach the board without its problem and context.
Test: `tests/fm-recap-publish.test.sh` - test_a_switched_on_strict_rule_refuses_the_publish_whole_naming_each_item_and_field
Test: `tests/fm-recap-publish.test.sh` - test_the_enforcing_check_warns_for_a_task_with_no_entry_and_still_refuses_a_failing_entry
Test: `tests/fm-recap-publish.test.sh` - test_two_new_items_are_created_in_two_calls_and_the_last_publish_passes
Test: `tests/fm-board-item.test.sh` - test_a_strict_rule_refusal_leaves_the_file_unwritten_lists_the_failures_and_never_publishes

#### Scenario: Refused publish
- **WHEN** the rule is on and one open item fails
- **THEN** publish exits 1, the log is unchanged, and the output names the item and its failing fields

#### Scenario: Refused edit
- **WHEN** the rule is on and an edit leaves an open item that has an entry failing
- **THEN** the script exits 1 and the file is unchanged

#### Scenario: Two new items
- **WHEN** the rule is on, two open tasks have no entry, and `fm-board-item.sh --new` creates the first with a valid problem and context
- **THEN** the script writes the first entry, warns that the second task has no entry, and the later `--new` call for the second task writes it and publishes both
