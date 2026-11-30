## Why

Crew workers run on the default Claude Code system prompt plus a long brief that repeats the same standing coder and reviewer rules for every task.
The captain wants general Claude Code agents, one for coding and one for review, to be the main thread of such workers, so the standing rules and conventions live in one place.
Firstmate needs a way to name that agent per kind of work and to launch the worker under it.

## What Changes

- A dispatch profile may name an optional `agent`. Only the claude harness may name one, and bootstrap and the resolver report any other use as a configuration error.
- The resolver prints the chosen profile's `--agent`, and `fm-spawn.sh --agent` selects the agent through the `agent` key of the worker's firstmate-written Claude settings, not through a raw launch command.
- The task record keeps the agent, so a relaunch on the same harness keeps it.
- The launch grants the worker read access to `~/.config/harness/agents/`.
- `fm-brief.sh --agent` replaces the home's standing rule text with one conventions line. Workers with no agent keep today's brief.
- Second mates and the primary session never receive an agent.

Out of scope: the agent definitions and their setup script (a separate plugin), the live dispatch configuration, and the scratch test launch.

## Capabilities

### New Capabilities

- `crew-dispatch`: the optional main agent on a dispatch profile and how the spawn applies it.
- `crew-briefs`: the shorter instructions and the conventions directory access for a worker that runs a main agent.
