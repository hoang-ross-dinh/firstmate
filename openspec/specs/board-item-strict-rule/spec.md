# board-item-strict-rule Specification

## Purpose
A switched-off check keeps open board items complete, and a dry run lists what it would refuse.

## Requirements
### Requirement: Strict rule is off until switched on
The strict board rule SHALL apply only WHILE the file `config/board-item-rule-strict` exists in the firstmate home.
WHILE the file is absent, `fm-board-item.sh` and `fm-recap-publish.sh publish` SHALL behave as before.
Test: `tests/fm-recap-publish.test.sh` - test_the_strict_rule_is_off_by_default_and_the_dry_run_lists_every_failing_open_item

#### Scenario: Rule off
- **WHEN** the file is absent and an open item has a thin problem
- **THEN** publish appends an iteration

### Requirement: Open item content
WHILE the rule is on, an open item SHALL hold a problem and a context of 40 to 600 characters each.
WHILE the rule is on and the item's task waits on the captain, the item SHALL hold 1 to 6 options, each with a term, a means, and a next.
WHERE an item is closed, the rule SHALL skip it.
Test: `tests/fm-recap-publish.test.sh` - test_a_switched_on_strict_rule_refuses_the_publish_whole_naming_each_item_and_field
Test: `tests/fm-recap-publish.test.sh` - test_a_waiting_item_needs_one_to_six_complete_options_and_a_clean_board_publishes_under_the_rule

#### Scenario: Thin problem and missing context
- **WHEN** an open item holds a nine-character problem and no context
- **THEN** the rule fails the item on both fields

#### Scenario: Waiting item with no options
- **WHEN** an item that waits on the captain holds no options
- **THEN** the rule fails the item on its options

#### Scenario: Done item
- **WHEN** an item's task is done and the item is empty
- **THEN** the rule does not list it

### Requirement: No local path in item text
WHILE the rule is on, the problem, context, and summary of an open item SHALL hold no local absolute path, meaning text that starts with `/Users/` or `~/`.
A local file an item refers to SHALL be a References entry: a link of kind report whose code is `<folder>/<file>` (64 characters or fewer) and whose text is the absolute path.
A URL that contains `/Users/` SHALL NOT count as a local path.
Test: `tests/fm-recap-publish.test.sh` - test_a_switched_on_strict_rule_refuses_the_publish_whole_naming_each_item_and_field
Test: `tests/fm-recap-publish.test.sh` - test_a_waiting_item_needs_one_to_six_complete_options_and_a_clean_board_publishes_under_the_rule

#### Scenario: Path in the problem
- **WHEN** an open item's problem holds `/Users/someone/file.md`
- **THEN** the rule fails the item and names the path

#### Scenario: URL with a Users segment
- **WHEN** an open item's summary holds an https URL with a `/Users/` segment
- **THEN** the rule does not fail the item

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

### Requirement: Dry run
`fm-recap-publish.sh check` SHALL list every open item that would fail the rule, whether or not the rule is on, and SHALL append no iteration and build no board.
WHEN no open item fails, the command SHALL exit 0.
IF an open item fails, THEN the command SHALL exit 1.
Test: `tests/fm-recap-publish.test.sh` - test_the_strict_rule_is_off_by_default_and_the_dry_run_lists_every_failing_open_item

#### Scenario: Dry run with the rule off
- **WHEN** the rule is off and three open items fail it
- **THEN** the command prints that the rule is off, lists the failing fields of the three items, and exits 1
