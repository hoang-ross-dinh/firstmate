## Why

The crew auto-compact window reached claude ships and scouts only.
A secondmate launch carried no window, so a secondmate on a large-context model could run for days without compacting.

## What Changes

- A claude secondmate launch, on spawn and on relaunch, carries `CLAUDE_CODE_AUTO_COMPACT_WINDOW` from `config/claude-crew-autocompact-window`.
- The spawning (primary) home supplies the value, because a secondmate's own home holds no copy of the file.
- An absent file changes nothing, and an invalid file refuses the spawn as it does for ships.
- `--autocompact-window` stays refused on a secondmate, so the file is its only source and one value governs every claude worker.
- The value is not recorded in the secondmate's task record, so editing the file reaches the next relaunch, as it does for ships and scouts.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `spawn-autocompact-window`: a secondmate takes the configured window.

## Impact

- `bin/fm-spawn.sh`: the launch line no longer excludes a secondmate, and the header names the change.
- `docs/configuration.md`: the auto-compact section names secondmates.
- `tests/fm-spawn-dispatch-profile.test.sh` and `tests/fm-control-relaunch.test.sh`: spawn and relaunch assertions with synthetic values.
