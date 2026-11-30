# recap-board-text-filter Specification

## Purpose
The Fleet Recap board has a text filter box beside its filter buttons.
The captain finds a task by typing words or pasting a ticket code instead of scanning the rows.

## Requirements
### Requirement: Text filters the rows
WHEN text is entered in the filter box, the board SHALL show only tasks whose title, summary, problem, theme, link code, or link text contains the text as a case-insensitive substring, on every keystroke and on paste.
Test: `tests/fm-recap-publish.test.sh` - test_the_filter_box_matches_title_summary_problem_theme_and_every_link_field_ignoring_case

#### Scenario: A code that only a link chip carries
- **WHEN** the captain pastes `zed-6169` and only one task has `ZED-6169`, in a link chip
- **THEN** the board shows that task and no other

#### Scenario: Link text
- **WHEN** the captain types a word from a link's text
- **THEN** the board shows the task that has the link

#### Scenario: No match
- **WHEN** no task contains the text
- **THEN** the board says no tasks match this text

### Requirement: Every word must match
WHEN the text holds several words, the board SHALL show only tasks that contain every word.
Test: `tests/fm-recap-publish.test.sh` - test_the_filter_box_needs_every_word_and_filters_only_inside_the_active_button

#### Scenario: Words from two fields
- **WHEN** the captain types a link code and a word from the summary of the same task
- **THEN** the board shows that task

#### Scenario: One word with no match
- **WHEN** the captain types one matching word and one word no task contains
- **THEN** the board shows no task

### Requirement: Text applies inside the active button
WHILE the box has text, the board SHALL apply it only to the rows of the active filter button.
Test: `tests/fm-recap-publish.test.sh` - test_the_filter_box_needs_every_word_and_filters_only_inside_the_active_button

#### Scenario: Waiting button
- **WHEN** the Waiting on you button is active and the text matches a waiting task and a task that is not waiting
- **THEN** the board shows only the waiting task

#### Scenario: Button change keeps the text
- **WHEN** the captain clicks another filter button while the box has text
- **THEN** the board applies the same text to the rows of that button

### Requirement: Buttons count their matches
WHILE the box has text, each filter button SHALL show the count of tasks that match the text in that button.
Test: `tests/fm-recap-publish.test.sh` - test_each_button_counts_its_matching_tasks_only_while_the_box_has_text

#### Scenario: Counts with text
- **WHEN** the text matches two open tasks, one of them changed and one waiting
- **THEN** the buttons read Open (2), Changed in this iteration (1), Waiting on you (1), and All (2)

#### Scenario: Counts with no text
- **WHEN** the box is empty
- **THEN** each button shows its plain count

### Requirement: Esc and the clear button empty the box
WHEN the captain presses Esc in the box, or uses the clear button, the board SHALL clear the text and restore the rows of the active button.
Test: `tests/fm-recap-publish.test.sh` - test_escape_or_the_clear_button_clears_the_text_and_restores_the_rows

#### Scenario: Esc with an open panel
- **WHEN** a task panel is open and the captain presses Esc in the box that has text
- **THEN** the board clears the text and leaves the panel open

#### Scenario: Esc with an empty box
- **WHEN** a task panel is open and the box is empty
- **THEN** Esc closes the panel

### Requirement: Text persists across a reload
WHEN the page reloads, the board SHALL restore the filter text with the saved button choice, and WHILE the page has no session storage, the board SHALL start with an empty box.
Test: `tests/fm-recap-publish.test.sh` - test_the_filter_text_survives_a_reload_like_the_button_choice

#### Scenario: Reload with text
- **WHEN** the captain reloads a board whose box held `gadget` with the Waiting on you button active
- **THEN** the box holds `gadget` and the board shows the matching waiting tasks

### Requirement: A data refresh keeps the box
WHEN the board data refreshes, the board SHALL keep the filter text, the cursor position, and the focus of the box, even while the box has focus.
Test: `tests/fm-recap-publish.test.sh` - test_a_data_refresh_keeps_the_filter_text_and_the_cursor

#### Scenario: Refresh with the cursor in the box
- **WHEN** new board data arrives while the cursor sits inside the text
- **THEN** the board applies the data, the text and cursor are unchanged, and the box keeps focus
