# recap-board-questions Specification

## Purpose
An item asks the captain several questions, each with its own context and options.
The board shows one radio group per question and queues one answer that holds the pick per question.
## Requirements
### Requirement: Questions field
WHERE an item defines `questions`, the board SHALL show one radio group per question, each with the question text, its context, and its own options.
The publish SHALL store the questions in one shape, keep them when the recap omits them, restore them, and clear them for an empty list.
A question holds an id, a text, a context, 1 to 6 options of term, means and next, and an optional recommended term.
Test: `tests/fm-recap-publish.test.sh` - test_questions_are_stored_in_one_shape_kept_when_omitted_cleared_and_restored
Test: `tests/fm-recap-publish.test.sh` - test_the_panel_shows_one_radio_group_per_question_with_its_text_context_and_options

#### Scenario: One group per question
- **WHEN** an item holds questions Q1 and Q2 with two options each
- **THEN** the panel shows a Q1 group and a Q2 group, each with its text, context and two options

### Requirement: One answer per item
WHEN the captain queues an answer on an item with questions, the board SHALL queue one answer that holds the pick per question, such as "Q1 A, Q2 B", and the free text.
The free-text box SHALL stay.
Test: `tests/fm-recap-publish.test.sh` - test_one_queued_answer_holds_the_pick_per_question_plus_free_text_and_the_recommendation_is_preselected

#### Scenario: Picks and free text
- **WHEN** the captain picks A for Q1 and B for Q2 and types a note
- **THEN** the queued answer holds the selection "Q1 A, Q2 B" and the note

### Requirement: Recommended option
WHERE a question names a recommended option, the board SHALL pre-select it.
Test: `tests/fm-recap-publish.test.sh` - test_one_queued_answer_holds_the_pick_per_question_plus_free_text_and_the_recommendation_is_preselected

#### Scenario: Recommended pre-selected
- **WHEN** Q1 recommends B and the captain changes only Q2
- **THEN** the queued answer holds "Q1 B" and the Q2 pick

### Requirement: Context is required
IF a question has no context text or an option of a question has no meaning, THEN the publish SHALL refuse the recap, write nothing, and name the item and the question.
IF a recommended term is not an option of its question, THEN the publish SHALL refuse the recap.
`fm-board-item.sh` SHALL refuse the same input with status 2 before it writes the file.
Test: `tests/fm-recap-publish.test.sh` - test_a_question_without_context_or_an_option_without_means_refuses_the_publish_and_names_the_item_and_question
Test: `tests/fm-board-item.test.sh` - test_a_bad_questions_file_exits_2_naming_the_question_and_writes_nothing

#### Scenario: Missing context
- **WHEN** question Q2 of item "a" has an empty context
- **THEN** the publish exits non-zero, names "task a" and "question Q2", and appends no iteration

### Requirement: Strict rule counts questions
WHILE the strict board rule is on, an item that waits on the captain and holds questions SHALL count as holding options.
Test: `tests/fm-recap-publish.test.sh` - test_a_waiting_item_with_questions_counts_as_having_options_under_the_strict_rule

#### Scenario: Waiting item with questions
- **WHEN** a waiting item holds questions and no options
- **THEN** the strict rule publishes it

### Requirement: Item command sets questions
`fm-board-item.sh` SHALL set the whole questions list from a JSON file with `--questions-file <path>` and clear it with `--clear-questions`.
An item edited with neither flag SHALL gain no questions field, and an item without questions SHALL render and answer as before.
Test: `tests/fm-board-item.test.sh` - test_questions_file_replaces_the_whole_list_and_clear_questions_empties_it
Test: `tests/fm-recap-publish.test.sh` - test_an_item_without_questions_keeps_the_flat_option_list_and_its_answer_shape

#### Scenario: Replace and clear
- **WHEN** `--questions-file` gives one question and `--clear-questions` follows in a later call
- **THEN** the item holds that question, and then holds an empty list
