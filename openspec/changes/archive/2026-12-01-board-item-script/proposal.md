## Why

The first mate edited recap board items with a new inline snippet for each change.
Each snippet skipped the validation and the publish step of the board script.
The captain wants every board action to run through one script that gains operations over time.

## What Changes

- `bin/fm-recap-item.sh` is renamed `bin/fm-board-item.sh`, and its test, docs, and template hints follow.
- The script gains `--close`, `--clear-close`, `--on-hold`, `--delete`, and `--show`.
- The `fm-recap.v1` input accepts an empty `close`, so a close can be cleared.
- A Claude PreToolUse guard denies a hand-written write to the recap file and names the script.
- The bearings skill points the first mate at the script and asks for gradual improvement of the script.

Out of scope: any other recap schema change, and any hook or memory change outside the tracked guard.

## Capabilities

### New Capabilities

- `board-item-script`: the item operations of `bin/fm-board-item.sh`.
- `recap-write-guard`: the guard against hand-written recap file edits.
