## Why

A second mate gives a large coding task to one worker, and that worker runs long and edits many unrelated files.
A split across workers works only when each worker owns files that no sibling edits.
Today nothing sizes the task first, and a worker brief cannot name its siblings.

## What Changes

- A new agent-only skill `size-work` makes the second mate record a size verdict before the first worker starts.
- The verdict splits a task only at 13 points or more with 2 or more disjoint file areas, capped at 3 coders.
- `bin/fm-brief.sh` gains `--split-owns` and `--split-sibling`, which write a "Split work" section naming the worker's files, its siblings and each sibling's files.

Out of scope: any change to `bin/fm-spawn.sh`, any memory-file rule, and automatic splitting.

## Capabilities

### New Capabilities

- `size-work`: the size verdict, the split rule, the owner rule for shared files and the coder cap.

### Modified Capabilities

- `crew-briefs`: the split option of the ship brief.
