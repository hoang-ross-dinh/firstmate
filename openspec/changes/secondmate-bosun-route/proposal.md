## Why
A second mate on the box is reached over ssh today.
The `https-sse` transport replaces that route with one service on the box, the Bosun, which runs a fixed table of host commands for the laptop main over the existing mutual-TLS bus connection.
The laptop main also needs the box mates' backlogs for the Fleet Recap board, and code sync needs a path that does not depend on a pushed fork.

## What Changes
- New service `bin/fm-bosun.py`. It serves the bus routes plus `POST /op` and `GET /replies`, listens on `127.0.0.1` only, and runs each op as one job through `fm-remote-entrypoint.sh`.
- The Bosun runs every op in its table except `retire`, which stays off until the operator enables it in the Bosun config.
- The listen port is `FM_BOSUN_LISTEN_PORT` (default 48000). `FM_BOSUN_PORT` (default 8000) is the port that the operator's private serve mapping exposes.
- New adapter `bin/mate-transports/https-sse.sh` for the `fm-mate.sh` front door. Each verb is one op, sent with `fm-bus.sh mate-op`.
- New host verb `stop` in `fm-remote-secondmate-control.sh`, and on the ssh adapter.
- New host forms `sync <id> <commit> --ask-bundle|--bundle-stdin` and `update <id> --commit <c> [--ask-bundle|--bundle-stdin]`. Exit 69 means the box lacks the commit.
- The bus listener keeps a byte copy of each subscribed mate's reply file, and `read-replies` reads that copy on the laptop.
- `fm-recap-publish.sh` copies an https-sse mate's backlog through `fetch-file` and shows its tasks on the board.
- The default pair name in the Bosun header, its unit example and tests is `firstmate-bosun`.
- Decision: the operation that exported the board files from the box is dropped. That move was a separate one-time task.

## Impact
- Capability `bosun` added.
- Capabilities `secondmate-transport`, `remote-message-bus` and `recap-iteration-log` modified.
- Changed: `bin/fm-bosun.py`, `bin/mate-transports/https-sse.sh`, `bin/mate-transports/ssh.sh`, `bin/fm-remote-secondmate-control.sh`, `bin/bus-transports/tailscale.py`, `bin/fm-bus.sh`, `bin/fm-recap-publish.sh`, `bin/fm-test-run.sh` and tests.
- Out of scope: any change on the box, any serve mapping or port change, the caller migration of later steps, and the documentation rewrite.
