## Why

The row emoji of a Fleet Recap item is free-form text with no tie to the backlog state.
The `close` field only matters for an answer and never touches the emoji.
A done mark on the recap line therefore stayed on the board after the task returned to an open state, and an open task looked finished.

## What Changes

- The board strips the done marks (check mark, heavy check mark, ballot box with check) from the emoji of a task whose state is not done.
- The strip applies to the row and to the detail heading.
- Other emojis, such as the red, yellow, and green priority marks, stay, and the priority sort is unchanged.
- A done task keeps its emoji.

Out of scope: the recap schema, the stored emoji, and the `close` field.

## Capabilities

### New Capabilities

- `recap-board-done-emoji`: when the board shows a done emoji.
