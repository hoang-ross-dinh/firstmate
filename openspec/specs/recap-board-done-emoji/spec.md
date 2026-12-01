# recap-board-done-emoji Specification

## Purpose
The Fleet Recap board shows a done emoji only on a task that is done.
The emoji is free-form recap text, so the board checks it against the task state.

## Requirements
### Requirement: Open task shows no done emoji
WHILE a task's state is not done, the board SHALL NOT show a done emoji on its row or in its detail heading, and SHALL keep every other emoji of the task.
Test: `tests/fm-recap-publish.test.sh` - test_an_open_task_never_shows_a_done_emoji_but_keeps_other_marks

#### Scenario: Open task with a done mark
- **WHEN** a queued task has a check-mark emoji in its recap line
- **THEN** its row and its detail heading show no emoji

#### Scenario: Priority mark with a done mark
- **WHEN** an open task carries a yellow priority mark and a heavy check mark
- **THEN** the row shows the yellow mark only

#### Scenario: Done task
- **WHEN** a done task has a check-mark emoji
- **THEN** its row and its detail heading show the emoji
