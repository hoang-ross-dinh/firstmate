## Why

Every worker is meant to run on the home's auto-compact window, and only a griller (a scout) gets a larger one.
Today a Claude ship can take the larger window by flag, a relaunch cannot correct it, promotion keeps it, and a new secondmate home never receives the home file.
Separately, a Claude ship spawned with no `--agent` runs on the default prompt even when the home wants every worker on one agent.

## What Changes

- A new Claude ship spawn refuses `--autocompact-window`. Scouts keep it.
- A ship or scout relaunch accepts `--autocompact-window` (through `fm-control relaunch`) and replaces the recorded value.
- A ship relaunch without the flag ignores a recorded window, drops it, and takes the home file. A scout relaunch still replays its record.
- `fm-promote` drops the recorded window.
- `claude-crew-autocompact-window` and the new `crew-default-agent` join the inherited config set.
- `config/crew-default-agent` names the agent a new Claude ship gets when no `--agent` is passed.

Out of scope: any subagent hook, any harness other than Claude, creating either file in any home, and any other window rule.

## Capabilities

### New Capabilities

- `crew-default-agent`: the home default main agent for a new Claude ship, and its inheritance.

### Modified Capabilities

- `spawn-autocompact-window`: ship refusal, relaunch correction, ship record drop, promotion drop, and inheritance.
