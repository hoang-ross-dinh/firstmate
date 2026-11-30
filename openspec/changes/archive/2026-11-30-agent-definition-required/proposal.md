## Why

A spawn with `--agent <name>` on the Claude harness started a worker whose pane header read `@<name>` although no definition of that name existed anywhere Claude Code looks.
The worker ran on the default prompt and ignored the agent's required output rules.
The configuration doc already says a missing agent stops the worker at start, so the behavior must match it.

## What Changes

- The spawn reads the user agents directory, the worker project's `.claude/agents`, and the `agents/` directory of every plugin in `installed_plugins.json`.
- When none holds `<name>.md`, the spawn refuses before it launches anything.
  The message names the agent, lists the places checked, and gives the one-line fix.
- The spawn only reads those paths.
  The choice between a plugin and a copy in `~/.claude/agents` stays with the captain.
- A spawn without an agent, a secondmate, and other harnesses are unchanged.

## Capabilities

### Modified Capabilities

- `crew-briefs`: a worker that runs a main agent also needs an agent definition that Claude Code can find.
