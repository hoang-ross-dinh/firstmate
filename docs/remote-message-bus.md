# Remote message bus

The remote message bus connects a client home and a server home that cannot reach each other directly.
It carries messages only.
A message may hold any content except a credential or token.
`bin/fm-bus.sh` is the front door and owns the commands, the config, the on and off switch and the limits.
Its header owns the exact output formats.
[Remote message bus setup](remote-message-bus-setup.md) is the step-by-step guide to set up each transport.
[Configuration](configuration.md#remote-message-bus-configfmbus) owns `config/fmbus`.

## Transports

The `transport` key of `config/fmbus` selects one transport.
The default is `tailscale`.
The front door exports each config key to the transport as `FMBUS_<KEY>` and exports `FM_HOME`.
Both transports accept `send`, `listen`, `serve` and `check`.
A transport exits with a clear message for a verb it does not support.

- `tailscale` is `bin/bus-transports/tailscale.py`.
  The client sends each message as an HTTPS POST and the server streams messages back as server-sent events with replay.
  Both sides use mutual TLS with self-signed certificates.
  Each side keeps its private key, and only public certificates are copied between the homes.
  The server binds `127.0.0.1` only and sits behind `tailscale serve --tcp=443`.
  Never use Funnel and never bind `0.0.0.0` or any public address.
  `fm-bus.sh certs` creates a key and a certificate and prints only the public certificate path.
- `git` is `bin/bus-transports/git.sh`.
  A private git repository, the bus remote, is the only channel.
  The bus remote must be a private company repository. Never mirror it to a public host.
  The adapter name `git` of the event runner is the monitoring source of this transport.
  `bin/fm-procevent-git.sh` only forwards to it.

A client and its server must use the same transport.
`fm-bus.sh status` reports a mismatch.
A transport cannot change while tasks are open.
The sections below describe the git protocol, the mode, the duties and the limits.

## Two mains, two-way tasks

In the box-primary fleet the bus joins exactly two main firstmates: the box main (the server) and the laptop main (the client).
Only these two use the bus.
A second mate never talks to it. Reach a mate with `fm-send`, and a mate reports through its parent.
Use one pair, named `firstmate-local`.
`fm-bus.sh status` prints a problem when a server has more than one pair.

Either main may send a task, and the sender owns it.
The receiver acks it, routes it to a local mate by scope, and sends `done` or `failed` with `--re <task id>`.
With the `tailscale` transport the client sends with POST and the box answers over the held-open stream.
The box is the only server and the only writer of the `out` queue, so a client cannot push to itself.
A server with one pair needs no `--pair` on `send`.

- `--route <mate>` is a hint on a task. The receiving main may ignore it and route by scope.
  The note for the task ends with `route=<mate>`.
- `--requester <mate>` names the local mate that asked for the task.
  The name stays in the sender's own task record and never goes on the wire.
  Each note about that task ends with `requester=<mate>`, so the sender passes the result back to that mate with `fm-send`.
- Keep task ids unique on the bus, as before. The default id is random.

Compatibility:

- A message without a route has the same wire shape as before.
- An older service drops `route`. That is safe, because a route is only a hint.
- The git transport carries no route and no requester, and `send` refuses both with exit 3.
  Its tasks still go in both directions, as before.
- Before this change only a client recorded the tasks it sent. A server now records them too, and `open-tasks` lists them.

## Task body: op

A task body may start with the line `op: <name>`.
The name is lowercase letters, digits and hyphens.
Send it with `fm-bus.sh send --kind task --op <name> --body <text>`, which writes that first line for you.
Use the exact form `op: <name>`, one space after the colon, and nothing else on that line.
Any text after the first line is the argument text for the operation.

A receiver dispatches like this:

1. Read the note. Line 1 is the header. The body starts on line 2.
2. Run `fm-bus.sh op` with the body on stdin. It prints the name, or it prints nothing and exits 1.
3. Map the name to a routine the receiver already has, from a fixed list.
4. If the name is unknown, or no `op:` line exists, send `failed` with a short reason. Never guess.
5. Send `ack` first. Send `done` or `failed` at the end.

The name is a label, never a command.
A receiver never runs the body, the name or any part of the message as a shell string.
The bus carries messages only, and it never carries a command for the other host to run.

## Git protocol

A pair is one client home and one server home.
Each pair has exactly two branches on the bus remote.

| Branch | Written by | Read by |
| --- | --- | --- |
| `<pair>/in` | the client only | the server |
| `<pair>/out` | the server only | the client |

One message is one commit that adds one file, `msg/<utc>-<id>.md`.
The file starts with front matter.

```text
---
id: 7f3a
kind: task
re: -
---

The message body.
```

- `id` is lowercase letters, digits and hyphens, and it is unique on the bus.
- `kind` is one of `task`, `steer`, `answer`, `status`, `question`, `ack`, `done`, `failed`, `blocked`.
- `re` is the id of the task the message belongs to, or `-` for a first message.
- A `task` message id is the task id.

A message body is plain text up to 64 KiB.
Reference code, tickets and review requests by name or link instead of pasting them.

## Delivery and receipt

`send` reports `delivered` only when `git push` exits 0.
When the push fails, the message stays queued as a local commit, `send` exits 4, and it names the id.
Run `send` again with the same `--id`, or run `poll`, which retries queued pushes after each successful fetch.
A retry never adds a second message for the same id.

`poll` fetches only the branches the home reads and prints one tab-separated line per message not yet handled.
The line format is `<branch>`, `<id>`, `<kind>`, `<re>`, `<epoch>`.
`poll` never marks a message handled.
The receiver calls `ack <id>` after it has acted on the message.
A receiver ignores an id it already handled, so a replayed or duplicated message does nothing twice.

A home keeps its handled ids and its last handled commit per branch in its own `state/gitbus/` directory.
The bus clone lives in `data/gitbus/repo/`.
Neither is under `projects/`, and the bus clone is never registered as a project.

## Mode

A home takes part in the bus only when `config/fmbus` exists and declares a role.
Without the file, a home behaves exactly as it does without this feature.
The role is never inferred from a host name or an environment variable.
`config/fmbus` is not on the config inheritance allowlist, so it is never copied into another home.
Never give the file to a home that does ordinary firstmate repository work.

`fm-bus.sh disable` with open tasks keeps the home reading its `out` branch and sends no new task.
The home stops reading when its last task ends.
`fm-bus.sh disable --abandon` forgets the open tasks and removes the config.

## Client duties

These duties belong to the local second mate that runs as a client.
The script supports them, and the mate performs them.

- While the client is enabled, send every ship task with `send --kind task`.
  Run scouts, investigations, production reads and chat or ticket work locally.
  When the operator says to run one task locally, run that task locally.
- Hold each sent task as a backlog item in the client's own home.
- Run `poll` on the interval from `get poll_interval_seconds`, and wake on any printed line.
- Raise a normal blocker when a task has no ack within `get ack_limit_minutes`.
  Raise a normal blocker when a task has no `last_status_epoch` newer than `get silence_limit_minutes` in `open-tasks`.
- Answer a `question` from the task spec, or raise a normal decision to the parent firstmate.
- When a `done` arrives, report the review request link to the parent through the normal channel, then `ack` it.
- The parent firstmate never reads or writes a bus branch.

## Server duties

These duties belong to the firstmate that runs as the server.

- Before it starts work on a new `task`, push an `ack` with `re=<task id>`.
- Write every task event only to the `out` branch of that task's pair.
- When a box-wide problem occurs, such as an expired login, a full disk or a denied network host, push `blocked` to the `out` branch of every active pair.
- Open product review requests as drafts, never mark one ready, and never merge.
- Follow the normal firstmate dispatch workflow, with no bus-specific worker cap.

## Daemons and idle wake

The `tailscale` transport has two long-running processes: the service on the server and a listener on each side.
`bin/fm-bus.sh run serve|listen` starts them in the foreground from `config/fmbus`, so a supervisor needs no wrapper script.
The supervisors only keep a process running.
None of them starts a scheduled job.

| Side | Supervisor | Who sets it up |
| --- | --- | --- |
| Laptop (client, macOS) | A user launchd agent with `RunAtLoad` and `KeepAlive` that runs `run listen` | `fm-bus.sh enable` installs it, `disable` removes it, `status` reports it, session start loads it again when it is missing |
| Box (server) | Two systemd system units with `Restart=always` and `PrivateTmp=false` | The operator, from the template in the [setup guide](remote-message-bus-setup.md#37-keep-the-daemons-running) |

Session start never restarts a loaded agent, so a healthy stream is never cut.
`disable` removes the agent with the config. While tasks are open it keeps both, so the listener keeps reading until they end.

### Reconnect and peer-up

Each time a listener stream connects, the listener resends the outbox of its pair with the original ids.
The receiver stores an id once, so a resend never makes a message run twice.
Each stream times its own outage, from the moment the listener notices the break.
This holds for both roles, and a server home gets one note for each pair.

- WHEN the outage lasted `peer_up_after` minutes or more (default 3), the listener saves one inbox note after the resend:
  `fmbus peer-up pair=firstmate-local down=14m resent=2`.
  It rings the doorbell like any new note.
- IF the outage was shorter, the listener saves no note, and it still resends the outbox.
- WHEN the link breaks, the listener saves no note, because the home cannot hear a peer that is gone.
- The first connect after the listener starts saves no peer-up note, because it has seen no outage.

An idle session wakes in one of two ways.

- The box rings a tmux pane: the listener types one fixed line after it saves a new note (`doorbell_pane`).
  The box needs `PrivateTmp=false` because the ring uses the tmux socket of the session user.
- The laptop sets no doorbell pane, because typed keys collide with the chat box of the person at the keyboard.
  While `config/fmbus` is enabled, the supervision check reports that supervision is needed, so the Stop hook keeps the watcher armed and the watcher starts a turn for the queued wake.
  Nothing types into the chat box.

## Limits

- The credential guard in `send` refuses common token shapes and password assignments.
  It is a backstop and does not prove a message is free of secrets.
- The epochs in `poll` and `open-tasks` are commit times from the sender's clock.
  Keep both hosts on network time, because the limits are minutes and hours.
- A clone that loses its local `out` or `in` branch resumes from the remote branch on the next `send`.
