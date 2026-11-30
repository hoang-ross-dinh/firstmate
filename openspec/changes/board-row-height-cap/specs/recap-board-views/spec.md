## ADDED Requirements

### Requirement: Row summary height cap
WHEN a task summary is longer than 3 lines, the board SHALL show 3 lines in the row, ending with an ellipsis.
Test: `tests/fm-recap-publish.test.sh` - test_a_long_row_summary_is_clamped_while_the_full_text_stays_in_the_detail_panel_and_the_filter

#### Scenario: Long summary
- **WHEN** the list shows a task whose summary is longer than 3 lines
- **THEN** the row shows 3 lines ending with an ellipsis

#### Scenario: Other row lines
- **WHEN** the row shows a blocked-by line or an On Hold line
- **THEN** the board does not clamp those lines

### Requirement: Full summary in the detail panel
WHEN the captain opens a task, the detail panel SHALL show the full summary and problem.
Test: `tests/fm-recap-publish.test.sh` - test_a_long_row_summary_is_clamped_while_the_full_text_stays_in_the_detail_panel_and_the_filter

#### Scenario: Open a clamped task
- **WHEN** the captain opens a task whose row summary is clamped
- **THEN** the panel shows the whole summary and the problem

### Requirement: Filter matches hidden summary text
WHEN the filter text matches only the hidden part of a summary, the board SHALL still list that task.
Test: `tests/fm-recap-publish.test.sh` - test_a_long_row_summary_is_clamped_while_the_full_text_stays_in_the_detail_panel_and_the_filter

#### Scenario: Word in the hidden part
- **WHEN** the captain types a word that appears only after the third line of a summary
- **THEN** the board lists that task
