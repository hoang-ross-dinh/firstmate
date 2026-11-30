## Why

The Fleet Recap board lists every open task, and the captain finds one by scanning the rows.
The captain wants to type a few words, or paste a ticket code, and see only the matching tasks.

## What Changes

- The board page gets a text filter box next to the four filter buttons, with an accessible label and a clear button.
- The box filters the rows on every keystroke and on paste, with no Enter.
- The text matches the title, summary, problem, theme, and every link code and link text of a task.
- The text filters only inside the active filter button, and each button shows its count of matching tasks while the box has text.
- Esc or the clear button empties the box, and the text persists across a reload like the button choice.
- A data refresh keeps the text, the cursor, and the focus.

Out of scope: matching task notes, hold reasons, or option text, fuzzy or ranked matching, and a search across iterations.

## Capabilities

### New Capabilities

- `recap-board-text-filter`: the filter box, its match rule, its scope, its counts, its clearing, and its persistence.
