## Decisions

- The script is extended, not replaced, and it keeps its validate-before-write style.
- An empty `close` is the way to clear it, as an empty `on_hold` already clears the hold. An omitted field keeps the last value, so no other form can clear it.
- `--delete` edits the file only. The board lists backlog tasks, so a task that still exists stays on the board, and the script prints that note.
- The guard reads the first word of a command. Text after a message command is prose, so it passes.
