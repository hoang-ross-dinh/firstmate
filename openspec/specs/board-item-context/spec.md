# board-item-context Specification

## Purpose
A board item carries a context that the board shows beside the problem.
The options stay in the "Your call" panel.

## Requirements
### Requirement: Context field
The board item SHALL accept a context field of 600 characters or fewer, set with `fm-board-item.sh --context`, and `fm-recap-publish.sh` SHALL validate it.
WHEN the caller gives `--context -`, the script SHALL read the context from stdin.
WHEN the caller gives an empty context, the script SHALL store an empty text, and publish SHALL clear the stored context.
IF the context is longer than 600 characters, THEN the script SHALL exit 2 and write nothing, and publish SHALL reject a recap whose context is not a string of 600 characters or fewer.
Test: `tests/fm-board-item.test.sh` - test_context_sets_clears_and_reads_stdin_and_a_too_long_one_exits_2
Test: `tests/fm-recap-publish.test.sh` - test_a_bad_problem_or_option_publishes_nothing_and_names_the_field
Test: `tests/fm-recap-publish.test.sh` - test_context_is_stored_kept_cleared_and_restored_like_the_problem

#### Scenario: Context at the limit
- **WHEN** the caller gives a context of exactly 600 characters
- **THEN** the script stores it

#### Scenario: Context over the limit
- **WHEN** the caller gives a context of 601 characters
- **THEN** the script exits 2 and the recap file is unchanged

#### Scenario: Context left out of a later edit
- **WHEN** a later publish omits the context
- **THEN** the new revision keeps the last stored context

### Requirement: Board shows problem then context
WHEN an item has a problem or a context, the board SHALL show each under its own heading, Problem first then Context, above the "Your call" panel, and SHALL show no separate Options list.
The board SHALL keep showing the summary as before.
Test: `tests/fm-recap-publish.test.sh` - test_the_panel_shows_problem_then_context_under_their_own_headings_above_the_call_with_no_options_list
Test: `tests/fm-recap-publish.test.sh` - test_a_context_with_no_problem_shows_only_the_context_heading_and_no_context_shows_none

#### Scenario: Problem and context
- **WHEN** an item that waits on the captain has a problem, a context, and two options
- **THEN** the detail panel shows Problem, then Context, then the summary, then the "Your call" panel, and no heading reads Options

#### Scenario: Context only
- **WHEN** an item has a context and no problem
- **THEN** the detail panel shows the Context heading and no Problem heading

#### Scenario: Filter box
- **WHEN** the reader types a word that only the context holds
- **THEN** the board keeps the item in the filtered list
