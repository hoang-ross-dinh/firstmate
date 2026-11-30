## Why

Dispatch rules name a model and an effort for each kind of work, and the captain wants two plain modes instead.
Coding and review workers also need their brief to point at the named agent and to keep internal company data off public destinations.

## What Changes

- A claude dispatch profile may set `mode`: `normal` resolves to sonnet at effort medium, and `high` resolves to opus at effort medium.
- A mode never combines with an explicit model or effort, and only the claude harness may set one. Bootstrap and the resolver report any other use as a configuration error.
- Profiles with an explicit model and effort keep working unchanged.
- The agent conventions line in a brief tells the worker to do the work through that agent.
- That conventions section also states that internal company data never goes to a public website, public search, or paste service.

Out of scope: the live dispatch configuration, agent definitions and convention files, agent or skill blocking, and the agent-missing check in the spawn.

## Capabilities

### Modified Capabilities

- `crew-dispatch`: the `mode` field on a dispatch profile.
- `crew-briefs`: the agent conventions section of a brief.
