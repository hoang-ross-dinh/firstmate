## Why

A waiting board item showed a summary, a problem, and options, but no place for the background a reader needs to choose.
The captain could not tell what a decision's options meant.
Separately, nothing stopped an item from reaching the board thin, without options, or with a local file path in its text.

## What Changes

- A board item gains a `context` field of 600 characters or fewer, set with `fm-board-item.sh --context` and validated by `fm-recap-publish.sh`.
- The board shows Problem, then Context, each under its own heading, above the "Your call" panel.
  The options stay only in that panel, so the board shows no separate Options list.
- A strict board rule is added but stays OFF by default.
  It is on only while `config/board-item-rule-strict` exists.
  It requires a problem and a context of 40 to 600 characters, complete options for an item that waits on the captain, and no local absolute path in the text.
- `fm-recap-publish.sh check` is the dry run that lists every open item the rule would refuse.

Out of scope: switching the strict rule on, and any change to the summary.

## Capabilities

### New Capabilities

- `board-item-context`: the context field and how the board shows it.
- `board-item-strict-rule`: the switched-off check on open items, its enforcement, and its dry run.
