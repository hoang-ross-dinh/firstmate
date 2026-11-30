## Why

The Fleet Recap board lists each open task as a row, and a long task summary makes the row taller than the screen.
The captain cannot scan the list when a few rows fill the page.

## What Changes

- The row summary shows at most 3 lines and ends with an ellipsis when it is longer.
- The task detail panel keeps the full summary and problem.
- The text filter still matches words in the hidden part of a summary.

Out of scope: the blocked-by line and the On Hold line stay unclamped.

## Capabilities

### Modified Capabilities

- `recap-board-views`: the row summary height cap.
