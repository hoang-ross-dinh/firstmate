## Why

A restart refused to type `/exit` into a worker whose Claude composer was empty.
The user's custom status line opens with the agent glyph and the working directory.
That row sat below the real empty box and became the bottom-most bare composer candidate.
The real box never won, so the detector could not read the composer as empty.

## What Changes

- The footer zone below the composer accepts free-text status line rows, but only when Claude's own mode-hint row ends the run.
- The footer zone accepts one glyph-led row, and only when the glyph is the proven composer glyph and a path follows it.
- A path is `~/` or an absolute path with a second `/`, so a slash-command popup row never matches.
- In tmux cursor mode, the bare candidate moves to that glyph row only when the cursor is on it.
- A status line run that does not end on the mode-hint row refuses, so activity text is never read as empty.

Out of scope: status lines of other harnesses and any change to the typed-text (pending) reading.

## Capabilities

### New Capabilities

- `composer-detection`: how the detector reads a Claude composer that has a custom status line below it.

## Impact

- `bin/fm-composer-lib.sh` (the footer zone locator and the tmux cursor candidate).
- `tests/fm-composer-lib.test.sh` adds `test_claude_custom_statusline_under_the_composer` with synthetic screens.
