## Why

A firstmate home on a host that no other home can reach by SSH still needs to hand work to a second home and hear back.
A private git repository is reachable from both sides, but today nothing defines how to use it as a reliable channel.

## What Changes

- A new command `bin/fm-gitbus.sh` with `enable`, `disable`, `send`, `poll`, `ack`, `open-tasks` and `get`.
- A protocol of two single-writer branches per pair, one commit and one file per message, and idempotent receipt.
- A per-home `config/gitbus` that declares the role, is off when absent, and is never inherited.
- Operator and agent guidance for the client and server duties.

Out of scope: the monitoring source that wakes a home on a new message, the ack and silence timers, and any change to the parent firstmate.

## Capabilities

### New Capabilities

- `git-message-bus`: the branch layout, message format, delivery and receipt rules, the declared role and the safe disable.
