## Why

The strict board rule judges every open task of the backlogs.
Two new tasks that both lack an item deadlocked each other: creating the first was refused because of the second, and creating the second was refused because of the first.

## What Changes

- The enforcing check of `fm-board-item.sh` warns on stderr, naming each key, for an open task that has no entry in the file, and still refuses every failing item that has an entry.
- The `--help` text states the changed rule and the `--no-publish` route for several new items.

Out of scope: `fm-recap-publish.sh publish`, whose context gate and strict check keep refusing a task with no problem and context, and the dry run, which keeps listing every open task.

## Capabilities

### Modified Capabilities

- `board-item-strict-rule`: a task with no entry no longer refuses an edit of another item.
