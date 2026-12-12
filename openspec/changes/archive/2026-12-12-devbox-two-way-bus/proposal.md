## Why
The primary firstmate moves to a cloud box and the laptop keeps a satellite firstmate.
The two mains must hand tasks to each other over the existing bus, and each sender must own what it sends.

## What Changes
- Either main records a task it sends and receives ack, done and failed for it.
- A task may carry a `route=<mate>` hint, which the receiving main may ignore.
- A task may carry a local `requester` so a result returns to the mate that asked.
- A task body may start with `op: <name>`, and `fm-bus.sh op` reads the name.
- One pair, named `firstmate-local`, joins the two mains. `status` flags a second pair.
- The git transport keeps its one-way task flow and refuses route and requester.

## Impact
- Capability `remote-message-bus` modified.
- Docs: `docs/remote-message-bus.md`, `docs/remote-message-bus-setup.md`.
- Compatibility: an older service drops the `route` field, which is safe because a route is a hint.
