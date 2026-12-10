## Why

A board item that asks several questions had one flat list of options.
The captain could not tell which option answered which question, and read the list as one choice.
Each question needs its own text, context and options, and the answer needs one pick per question.

## What Changes

- Add a `questions` field to the `fm-recap.v1` item: each question has an id, a text, a context, its own options, and an optional recommended option.
- The board shows one radio group per question and pre-selects the recommended option.
- The board queues one answer that holds the pick per question, such as "Q1 A, Q2 B", plus any free text.
- Publish refuses an item whose question has no context or whose option has no meaning, and names the item and the question.
- `bin/fm-board-item.sh` sets the questions from a JSON file with `--questions-file` and clears them with `--clear-questions`.

Out of scope: every other board behavior, and any item without questions, which renders and answers as before.

## Capabilities

### New Capabilities

- `recap-board-questions`: the questions field, its publish checks, its board layout, its answer, and the item command flags.

### Modified Capabilities

None.

## Impact

The publish script, the item script, the board template, the render test harness, and the two test files.
The iteration log gains an optional `questions` field on a revision. An older log reads as before.
