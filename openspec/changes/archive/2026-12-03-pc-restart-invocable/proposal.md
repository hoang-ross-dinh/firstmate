## Why

The captain's `/pc-restart` was refused with "This skill can only be invoked by Claude", because the skill sets `user-invocable: false`.
The `ahoy`, `afk`, `quiet` and `stow` skills already set `user-invocable: true` and keep `metadata.internal: true`, so agents still load them.

## What Changes

- `pc-restart` sets `user-invocable: true`. The description and `metadata.internal: true` stay unchanged.

Out of scope: every other skill, the description text and every other frontmatter field.

## Capabilities

### Modified Capabilities

- `pc-restart-skill`: the invocation flag of the skill.
