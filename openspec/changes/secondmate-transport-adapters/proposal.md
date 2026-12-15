## Why
Every operation that reaches a second mate branches on where the mate lives. About 19 scripts call `bin/fm-on.sh` for a remote mate and keep a separate local branch for a local one. A new transport would need an edit in every caller.

## What Changes
- A route in `data/secondmates.md` may name its transport with an optional first field `transport:`. Absent, the transport is `local` for a home record and `ssh` for a host record.
- A front door, `bin/fm-mate.sh <verb> <mate-id> [args]`, reads the route and runs the adapter `bin/mate-transports/<transport>.sh`. It is the only reader of the transport field.
- The `ssh` adapter is today's `fm-on.sh` call for each verb, with the exit status unchanged.
- The `local` adapter holds a verb only when the caller's local branch moves without a behavior change. An unmoved verb exits 253, and the caller keeps its own local branch.
- One verb per commit, each caller's `fm-on.sh` call moves behind the front door.
- Exit codes: 253 means the transport does not support the verb, and 254 means a refusal. No host script exits 253 or 254 today.
- Decision: a caller still decides local versus remote with its existing check, so no local mate sees a change. The front door replaces only the remote call.

## Impact
- Capability `secondmate-transport` added.
- Changed: the registry parser, the callers of `fm-on.sh`, a new front door and two adapters, and their tests.
- Out of scope: the https-sse adapter, the Bosun, the pair rename and the Live Board move. No registry line changes.
