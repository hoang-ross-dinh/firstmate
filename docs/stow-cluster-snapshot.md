# Stow-cluster snapshot

The snapshot step backs up a box fleet to a private git repository.
`bin/fm-stow-snapshot.sh` is that step. It runs on the box main, after the box main finished its own `/stow`.
Only `/stow-cluster` calls it. No scheduler, cron job or launchd job starts it, and nothing snapshots outside `/stow-cluster`.
The laptop half is `bin/fm-stow-pull.sh`, which reads the same repository.

The script header owns the exact options and exit codes. This page owns the config and the safety rules.

## What the snapshot holds

The snapshot is an allowlist of harness context. It leaves out temporary work files.
For each home in the list, the snapshot holds:

- every regular file directly in `data/`, of any type. This covers the backlog, the memory files, the archives and the recap files.
- `data/fmbus/`, the bus state, whole.
- in every other `data/` folder (the task folders), only `*.md`, `*.json`, `*.py`, `*.sh`, `*.yaml`, `*.yml`, `*.java` and `*.bak` files, and any file named `req.txt`. Reports, briefs, metadata and small scripts live there.
- `config/`.
- from `state/`, only `branch-outcomes.jsonl` and the files under `terminal-outcomes/`, which hold the finished-work history.

It holds no `projects/` and no other part of `state/`.
A task-folder `.log`, `.class`, `.jar`, `.crt` or other `.txt` file is left out.
Any path under a package-install directory in a task folder is left out too: `site-packages`, `dist-packages`, `node_modules`, `.venv`, `venv`, `__pycache__`, `*.dist-info` and `*.egg-info`.
A folder that holds a `*.dist-info` or `*.egg-info` entry is a pip target folder whatever its name, and its whole tree is left out.
A task folder itself is never treated this way, so its reports stay.
Installed packages are mostly small `.py` files, so these folder rules are what keep them out.
The script counts the left-out files on stderr and does not list them.
A file over 1 MB is skipped and listed on stderr, except a file directly in `data/`, a file in `data/fmbus/` and the two `state/` history paths.
A backlog that lives in a beads store is not in the snapshot, because the box keeps its own beads store.

These path classes never enter the snapshot:

| Class | Rule | Example |
| --- | --- | --- |
| `key-file` | a name ending in `.key` | `data/fmbus/certs/box.key` |
| `token-file` | a name containing `token`, in any letter case | `config/service-token` |
| `beads-folder` | any `.beads` directory | `data/.beads/` |
| `beads-credential-key` | a name containing `beads` and `credential` | `data/.beads-credential-key` |

A nested `.git` directory and a symlink are skipped as well.
The bus private key sits at `data/fmbus/certs/<name>.key`, so a key file in `data/` is normal, and the copy step drops it instead of refusing.
`bin/fm-stow-paths-lib.sh` owns this predicate. The pull script calls the same function, so it never refuses a tree that the snapshot produced.
A name that contains only `credential`, such as the library file `credentials.py`, is not a class.
The token rule matches a name only. It cannot see a secret inside a file with an ordinary name.
Keep secrets out of notes.
The token rule errs toward exclusion, so a file such as `token-budget.md` is skipped too.
Each skipped path is listed on stderr, so a missing file is never silent.

## Config

Both files live in `config/` of the box main's home. The script parses them as data and never runs them.

```text
# config/stow-snapshot-homes
/srv/example/fleet/main
/srv/example/fleet/mates/alpha
```

```text
# config/stow-snapshot-remote
git@git.example.com:example/fleet-backup.git
```

- The homes file holds one absolute path per line. A line that starts with `#` is a comment.
- Two homes cannot share a base name, because the snapshot keeps each home under that name.
- The remote file holds one URL. The script never prints it and never writes it into the repository.
- The backup repository must be private and on a company host. The script cannot check that, so the captain owns it.

`push` refuses with exit 2, before it touches anything, when a file is missing or empty.
The message names the file.

## Commands

```sh
bin/fm-stow-snapshot.sh check   # verify the staged snapshot; exit 1 names the class and path
bin/fm-stow-snapshot.sh push    # stage, check, commit, push; print only the SHA
```

`push` does these steps in order:

1. Read both config files and refuse when one is missing.
2. Create the working repository at `state/stow-snapshot`, and point its remote at the configured URL.
3. Fetch the remote main and reset the stage to it, so the push builds on any commit made elsewhere. Drop stage paths that the remote does not have.
4. Rebuild the staged tree from the homes, applying the allowlist, the size cap and the forbidden classes. A file deleted in a home leaves the snapshot.
5. Run the check on the index. A forbidden path stops the run, and nothing is committed or pushed.
6. Make one commit, even when nothing changed, so every `/stow-cluster` run has its own SHA.
7. Push to the `main` branch, never with force, and print the full commit SHA on stdout.

Example run:

```text
$ bin/fm-stow-snapshot.sh push
fm-stow-snapshot: skipped [key-file] main/data/fmbus/certs/box.key
fm-stow-snapshot: skipped [too-large] main/data/task-one/export.json
fm-stow-snapshot: 2 path(s) skipped
fm-stow-snapshot: 412 work file(s) left out by the allowlist
9f2c1ab04d7e55c3a6f0b1e2d3c4a5b6c7d8e9f0
```

A refused check looks like this:

```text
$ bin/fm-stow-snapshot.sh check
fm-stow-snapshot: refused: key-file staged at homes/main/data/fmbus/certs/box.key
$ echo $?
1
```

## The call from /stow-cluster

The box main receives a task whose body starts with `op: stow-cluster` (see [Remote message bus](remote-message-bus.md)).
After it acks and finishes its own `/stow`, it runs `fm-stow-snapshot.sh push`.
It sends `done` with the printed SHA. If `push` exits non-zero, it sends `failed` with the stderr text.
The name `stow-cluster` is a label that selects a fixed routine. Nobody runs a message body as a command.
