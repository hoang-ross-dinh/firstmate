# recap-board-context-gate Specification

## Purpose
The Fleet Recap publish refuses a new open task that carries no context and warns about an existing thin one.
A task on the board then always tells the captain what it is, why it matters, and the ask.

## Requirements
### Requirement: New open task with no context is refused
IF a publish would put an open task on the board for the first time and the task's summary plus problem, each trimmed, hold fewer than 40 characters, THEN the publish SHALL name the task by its key and the missing field, append no iteration, build no board, and exit with status 1.
Test: `tests/fm-recap-publish.test.sh` - test_a_new_open_task_with_no_summary_or_problem_is_refused_and_nothing_is_written; test_a_new_open_task_under_the_character_floor_is_refused_after_trimming; test_one_thin_new_task_refuses_the_whole_publish_and_leaves_the_log_alone

#### Scenario: No summary and no problem
- **WHEN** a new queued task has an empty summary and no problem
- **THEN** the publish exits 1, names the task, says the summary and problem are both empty, and writes no log

#### Scenario: Under the floor after trimming
- **WHEN** a new queued task has a summary and a problem that hold 11 characters together after trimming
- **THEN** the publish exits 1 and names the count and the floor of 40

#### Scenario: One thin task among others
- **WHEN** a publish holds one new task with context and one new task without
- **THEN** the publish exits 1, names only the thin task, and records nothing

### Requirement: Existing thin task warns
WHILE an open task already has a revision in the log and its summary plus problem hold fewer than 40 characters, the publish SHALL print one warning line for the task on stderr and continue.
Test: `tests/fm-recap-publish.test.sh` - test_a_thin_task_already_on_the_board_warns_and_still_publishes

#### Scenario: Task from an earlier iteration
- **WHEN** a task published earlier with a five-character summary is published again
- **THEN** the publish exits 0, warns about the task, and records the next iteration

### Requirement: Context passes and done tasks are exempt
WHILE a task is done, or its summary alone or its problem alone holds 40 characters or more, the publish SHALL print no message for it.
Test: `tests/fm-recap-publish.test.sh` - test_a_summary_or_a_problem_of_enough_text_passes_without_a_warning

#### Scenario: Summary, problem, and done task
- **WHEN** one new task has only a long summary, one has only a long problem, and one is done with no text
- **THEN** the publish records all three and prints no warning

### Requirement: Every home is covered
The publish SHALL apply the same rule to a second-mate task keyed `<home>:<id>` and to a publish run from a second-mate home.
Test: `tests/fm-recap-publish.test.sh` - test_a_second_mate_task_is_refused_by_its_home_key_and_the_rule_runs_from_a_second_mate_home

#### Scenario: Second-mate task
- **WHEN** a new task keyed `side:t1` has no text
- **THEN** the publish exits 1 and names `side:t1`

#### Scenario: Publish from a second-mate home
- **WHEN** an empty new task is published from a second-mate home, then given a long summary
- **THEN** the first publish exits 1 and writes no log, and the second succeeds
