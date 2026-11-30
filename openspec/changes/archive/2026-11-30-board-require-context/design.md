## Context

`publish` composes one iteration from the backlog collection and the recap file, then appends it to the log and builds the board.
Every home runs the same script.
A task key is the bare id for the main home and `<home>:<id>` for a second-mate home.
The collection holds only work items, so the board schema has no non-task kind to exclude.
A done row is the only row the board already treats as finished.

## Decisions

### The body is summary plus problem

The body is the stored summary and problem, each trimmed, as the new revision will hold them.
The check reads the revision after the publish, so a `Report:` line lifted out of the summary does not count as context.
A body is empty when both are blank.
A body is near-empty when the two together hold fewer than 40 characters.

### The floor is 40 characters

The board already warns on a summary under 25 words, and that warning is waived when a task has a problem and options.
The floor is far below that warning, so it catches only stubs such as a title echo, "TBD", or "wip".
A one-sentence statement of what and the ask, such as "Decide whether to merge the parser fix.", is 40 characters.
A floor near that length refuses stubs and accepts any real sentence.
A higher floor would refuse brief but sound asks, and the 25-word warning already covers thin text.

### Refuse new, warn existing

A task is new when the log holds no revision for its key.
A new open task with a thin body is refused, because the captain said it must never reach the board.
An open task with an earlier revision is already on the board.
Refusing it would make the whole board unpublishable for a task that predates the rule, so the publish warns on stderr and continues.
A done task is exempt in both cases.
The check runs before the log append and before the board build, so a refusal leaves no partial state.

### No escape for the captain

The gate has no flag.
The one variable, `FM_RECAP_CONTEXT_GATE=off`, is tests only, like `FM_RECAP_COLLECT_FILE`.
Padding every older fixture would obscure what those tests assert.
The gate tests set the variable on, and the older tests leave it off.

### Refresh and restore are untouched

`refresh` reads the log only and adds no task.
`restore` writes a recap file and never publishes.
Neither can put a task on the board, so neither checks.
