## Why

A worker was spawned by hand with `--dispatch-override` on a model and agent that differ from the dispatch rule for its kind of work.
The override reason was recorded, but nothing said that the launch departs from the rules, so the difference stayed unseen.

## What Changes

- WHEN `fm-spawn.sh` runs with `--dispatch-override` and `config/crew-dispatch.json` exists, it compares the final harness, model, effort, and agent with the expected profile.
- The expected profile is the recorded `clear` resolution for the brief, else the rules' `default` profiles.
- A difference adds `dispatch_mismatch=` to the task record and appends one `note:` status line that the parent mate relays to main.
- The spawn is never refused for a difference.

The comparison reads the resolver's task record instead of calling the resolver again, because the resolver needs a model provider key and sends the brief to the provider.

Out of scope: refusing a spawn, changing any dispatch rule, and harness-specific model naming beyond a plain string comparison.

## Capabilities

### Modified Capabilities

- `crew-dispatch`: an override is compared with the rules and any difference is recorded and flagged.
