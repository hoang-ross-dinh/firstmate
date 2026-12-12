# Stow cluster

`/stow-cluster` stows both main firstmates of a box-primary fleet and backs up the box home.
The captain starts it on the laptop main.
The skill `.agents/skills/stow-cluster/SKILL.md` owns the steps of both mains.
This page owns the flow, the config and the exit codes of the laptop pull.
[Stow cluster snapshot](stow-cluster-snapshot.md) owns the box half of the backup.
[Remote message bus](remote-message-bus.md) owns the task convention that carries the request.

## Rules

- Only the captain starts `/stow-cluster`.
  No launchd job, cron job or other scheduler starts it.
- The snapshot and the pull run only as steps of `/stow-cluster`.
  Nothing snapshots or pulls outside it.
- The bus carries one task and its answers.
  It never carries a command, a credential or backup data.
- The backup repo stays private.
  The box keeps its own beads store, and neither the snapshot nor the pull carries beads data.

## Flow

1. The laptop main runs its own `/stow`, including its second-mate sweep.
2. The laptop main sends the box main one task with `bin/fm-bus.sh send --kind task --op stow-cluster`.
3. The box main sends `ack`, runs its own `/stow`, and runs `bin/fm-stow-snapshot.sh push`.
4. The box main sends `done` with the body `sha=<commit>`, or `failed` with a short reason.
5. The laptop main runs `bin/fm-stow-pull.sh <commit>` and reports `done` with the full SHA.

## Box offline

When the box is offline, `send` exits 4 and keeps the task in the outbox under its id.
The laptop main finishes step 1 and reports "box part pending".
The task stays in `bin/fm-bus.sh open-tasks`.
When the box is back, it runs steps 3 and 4, and the laptop main runs step 5.
The laptop main then reports a normal `done` with the SHA.

## Config: `config/stow-cluster-backup`

The laptop home reads this file when it pulls.
Lines are `key=value`, and `#` starts a comment.
The file is parsed and never run.
It is not on the config inheritance allowlist.

| Key | Meaning |
| --- | --- |
| `remote` | The private backup repo. Required. |
| `branch` | The backup branch. Default `main`. |

The pull never prints the remote, because a URL can carry a credential.
The local copy is `data/stow-cluster/backup`.

## `bin/fm-stow-pull.sh <sha>`

The script fetches the backup branch and checks three things in order.
The reported commit must exist, it must be on the branch, and the branch tree must hold no forbidden path.
Only then does it update the local copy and print `ok <full-sha>`.
A forbidden path is a `.key` file, a `token` file name, a file name with both `beads` and `credential`, or a `.beads` folder.
The snapshot script uses the same rule (see [Stow-cluster snapshot](stow-cluster-snapshot.md)).
The check runs before any checkout, so a forbidden file never reaches the laptop.

| Exit | Meaning |
| --- | --- |
| 0 | The commit is on the branch and the copy is updated. |
| 2 | The argument is missing or is not 7 to 40 hex characters. |
| 3 | The config file or its `remote` line is missing, or a value is unusable. |
| 4 | The fetch failed, or the branch is missing. |
| 5 | The commit is not in the repo, or it is not on the branch. |
| 6 | The branch holds a forbidden path. |

## Example

```text
config/stow-cluster-backup
remote=ssh://git@example.invalid/backup/fleet.git
branch=main
```
