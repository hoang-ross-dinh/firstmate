## Why
One board item call took about 46 seconds. It read every backlog twice, and each read ran one `show --full` call per task.
A call should take a few seconds.

## What Changes
- The backlog collection reads each home with one `tasks-axi list --fields` call.
- A task whose listed title or body tasks-axi cut is read again with `show --full`, in parallel.
- `bin/fm-board-item.sh` shares one collection between its strict check and its publish.
- The strict check and its refusal text stay as they were, so a refused edit still leaves the recap file unwritten.

## Impact
- Capabilities `recap-iteration-log` and `board-item-script` change.
- The collected rows, and so the board, stay byte-identical for the same backlog.
