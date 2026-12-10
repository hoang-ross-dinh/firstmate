# Git message bus

The git message bus connects a client home and a server home that cannot reach each other directly.
The only channel is a private git repository, the bus remote, that both sides can read and write.
`bin/fm-gitbus.sh` owns the commands, and its header owns the exact output formats.
[Configuration](configuration.md#git-message-bus-configgitbus) owns `config/gitbus`.

The bus carries messages only.
Product code never goes into the bus repository, and no message holds a credential or token.
Keep the bus repository private and never mirror it to a public host.

## Protocol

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

A home takes part in the bus only when `config/gitbus` exists and declares a role.
Without the file, a home behaves exactly as it does without this feature.
The role is never inferred from a host name or an environment variable.
`config/gitbus` is not on the config inheritance allowlist, so it is never copied into another home.
Never give the file to a home that does ordinary firstmate repository work.

`fm-gitbus.sh disable` with open tasks keeps the home reading its `out` branch and sends no new task.
The home stops reading when its last task ends.
`fm-gitbus.sh disable --abandon` forgets the open tasks and removes the config.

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
- Put no product code in the bus repository.
- Follow the normal firstmate dispatch workflow, with no bus-specific worker cap.

## Limits

- The credential guard in `send` refuses common token shapes and password assignments.
  It is a backstop and does not prove a message is free of secrets.
- The epochs in `poll` and `open-tasks` are commit times from the sender's clock.
  Keep both hosts on network time, because the limits are minutes and hours.
- A clone that loses its local `out` or `in` branch resumes from the remote branch on the next `send`.
