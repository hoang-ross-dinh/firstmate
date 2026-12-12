# Fleet seed

A fleet seed moves the durable records of a firstmate fleet from one machine to another, once.
Two scripts do the work, and the captain runs every step around them.
`bin/fm-seed-build.sh` collects the records on the old machine.
`bin/fm-seed-restore.sh` places them on the new machine.

The script headers own the exact options and exit codes. This page owns what moves, what never moves and the order of the steps.
Neither script pushes, uses the network, reads a config file as code, or opens a port.

## What moves

For each home that the captain names, the seed holds:

- `data/charter.md`.
- The backlog records, `data/backlog.md` and `data/done-archive.md`.
- The preference records `data/captain.md`, `data/captain-shared.md`, `data/learnings.md` and `data/secondmates.md`, each only when present.
- The open task folders that the captain names, as `data/<id>/`.

The seed also holds the Claude memory folder that the captain names.
The captain names every home, every open task id and the memory folder. The scripts never guess one.
A closed task folder stays on the old machine as an archive, and the new machine clones its project repositories fresh.

## What never moves

| Class | Rule | Example |
| --- | --- | --- |
| `key-file` | a name ending in `.key` | `data/example-task/box.key` |
| `token-file` | a name containing `token`, in any letter case | `data/example-task/service-token.json` |
| `env-file` | `.env`, `.env.*` or `*.env` | `data/example-task/.env` |
| `beads-folder` | any `.beads` directory | `data/example-task/.beads/` |
| `beads-credential-key` | a name containing `beads` and `credential` | `data/.beads-credential-key` |

Four more things are left out:

- `config/`, because it holds account pins that belong to one machine.
- `state/`, because it holds runtime files.
- Symlinks and nested `.git` folders. The builder skips them and lists each one on stderr.
- Any data file or task folder that the captain did not name.

A forbidden class stops the build.
The builder scans the finished seed tree, exits 1, names each file and class, and removes the partial seed.
It never reads the content of a forbidden file.
The scan matches names only. It cannot see a secret inside a file with an ordinary name, so keep secrets out of notes.

## The two commands

```sh
bin/fm-seed-build.sh --out /srv/example/seed --memory /srv/example/memory \
  --home example-main=/srv/example/fleet/main --home example-mate=/srv/example/fleet/mate \
  --task example-task
```

Example output:

```text
seed: /srv/example/seed
files: 11
manifest: /srv/example/seed/MANIFEST.txt
```

`MANIFEST.txt` lists every file with its class, and the count of each class, and the skipped paths.
A refused build looks like this:

```text
$ bin/fm-seed-build.sh --out /srv/example/seed ...
fm-seed-build: refused: key-file at homes/example-main/data/example-task/box.key
fm-seed-build: refused: a forbidden path is in the seed, see above
fm-seed-build: the partial seed was removed
$ echo $?
1
```

On the new machine:

```sh
bin/fm-seed-restore.sh --seed /srv/example/seed-clone \
  --home example-main=/srv/example/fleet/main --home example-mate=/srv/example/fleet/mate \
  --memory /srv/example/memory
```

Example output:

```text
skipped (already present): /srv/example/fleet/main/data/captain.md
placed: 10
replaced: 0
skipped (already present): 1
failed: 0
```

The restore step follows these rules:

1. Every target folder must exist. A missing one is refused and nothing is placed.
2. The seed must match its manifest. A missing file, an extra file or a symlink refuses the whole seed.
3. An existing file stays as it is and is listed as skipped. Only `--force` replaces it.
4. The exit status is 0 only when every file was placed, replaced or skipped as planned.

A second restore with the same seed skips every file and exits 0, so a repeat run is safe.

## The steps, in order

The captain runs these steps. The scripts cover only steps 2 and 5.

1. **Freeze.** On the old machine, finish or close every open task. Decide each uncommitted change: commit it or discard it. Stop every session that writes to the homes. A record that changes after the seed is built does not travel.
2. **Seed.** Run `bin/fm-seed-build.sh` with the homes, the open task ids and the memory folder. Read `MANIFEST.txt`. If the build exits 1, fix the named file and run it again.
3. **Push to the private repository.** The captain pushes the seed folder by hand to a private company repository. The seed holds internal records, so a public or personal repository is never allowed.
4. **Clone on the new machine.** Sign in to the private repository there, and clone it.
5. **Restore.** Create the empty home folders first, and run `bin/fm-seed-restore.sh` on the clone. Read the skipped list. Run it again with `--force` only for a file that the captain wants replaced.
6. **Verify.** Check that each home has its charter and backlog, that each named task folder is in place, and that the memory folder has its index. Then start the homes on the new machine and send one test task to each second mate.

The old homes stay on the old machine, stopped and not deleted, until the captain has verified the new machine.
