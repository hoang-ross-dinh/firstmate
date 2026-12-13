---
name: internal-tickets
description: "Captain's internal-ticket process: beads (bd) issues used the same way as tickets in the team's tracker, but kept on this machine. Use this skill whenever the captain asks for internal tickets, local tickets, beads, bd issues, 'track it locally', 'not in the tracker', or calls work 'my local work to try', and whenever you brief, steer, comment on, close, verify or report work tracked by a bead id. Also use it before running bd init anywhere. Not for ordinary team-tracker tickets: those follow the ticket process in the captain's own instructions."
---

# internal-tickets

## The idea

A bead is an internal ticket.
The captain wants the same discipline as the team tracker: a ticket before work, status in step with the work, a decision-level journey in comments, a final report, and a check before "finished".
Only the tool and the storage change.
Nothing leaves the machine, so beads data is internal data that stays local.

Company-specific details are not in this skill: the label values, the id prefix, the estimate field, the tracker move step and any separate-store rule.
They live in the private context files in `~/.config/harness/beads/`, starting with `context.md`.
Read every `*.md` there before any `bd` work.

## 1. The store

The environment variable `BEADS_DIR` names the store.
Every `bd` command, and every brief and steer for a bead-tracked task, uses it.
A worker in any worktree reaches the same store through it.

- If `BEADS_DIR` is unset, stop and ask the captain.
- Never run `bd init` in a project copy or in a firstmate home.
- Never read, move, retire or create beads in a per-repository `.beads` store unless the captain says so.

## 2. When to use beads instead of the team tracker

- When the captain asks for internal or local tickets, or calls the work local or a trial, create beads issues and no tracker ticket.
- Internal tickets default to local-only delivery: a committed, ready local branch, with no push or merge request.
  The captain can override this per ticket.
- If the captain later moves the work to the team tracker, create that ticket through the team's ticket skill (preview first) and record its key on the bead: `bd update <id> --external-ref <tracker>-<key>`.

## 3. Who does what

- The second mate that owns the project creates, updates, comments on and closes the beads.
  Firstmate reads them (`bd show`, `bd comments`) and does not write to a project copy.
- Before creating, show the captain the same preview a tracker ticket gets (title, Why, What changes, acceptance, estimate, dependencies) and wait for the word.
  A preview is cheap, and a wrong ticket wastes a worker run.
- Record each bead id in the firstmate backlog note or board item that tracks the work, so the work stays visible outside the project copy.

## 4. Tracker-to-beads mapping

| Tracker step | beads equivalent |
|---|---|
| Create ticket after preview | `bd create --title "<title>" --type task -p 2 --body-file <desc.md> --acceptance "<criteria>" -l <label> --json` |
| Description sections (Why, What changes, Sources, Out of scope) | Same sections in the `--body-file` text |
| Estimate | The context files name the unit and where it goes. `--estimate` counts minutes, not points. |
| Label | `-l <label>`, with values from the context files |
| Parent / epic | `--parent <bead-id>` |
| Link: A blocks B | `bd dep add <B> --blocked-by <A>` |
| Link: Relates | `bd dep add <B> <A> --type related` |
| Open | `open` (the default) |
| Start / In Progress | `bd update <id> --claim --json` when the worker starts |
| Ready for review | Stays `in_progress`. Post the iteration comment. |
| Accepted | `bd close <id> --reason "<outcome>" --json`, only after the captain approves the work or the branch lands |
| Invalid ticket | `bd update <id> --add-label invalid`, then `bd close <id> --reason "invalid: <why>"` |
| Comment | `bd comments add <id> -f <comment.md>` |
| Read | `bd show <id> --json`, `bd comments <id> --json` |

Use `--json` when a script reads the output.
Use `-f` or `--body-file` for multi-line text, because long inline strings break on quotes.

## 5. Comment rule

The bead holds the journey at decision level, so that the captain can read the bead alone and understand what happened and why:

- Comment in the same turn for a scope or design decision, a blocker raised or removed, a ready branch, or a review request.
- Post one iteration comment when code is ready for review: what changed, plus the checks and test results since the last comment.
- A single commit, a rebase or a status change gets no comment of its own.
  It goes into the next comment.
- After the bead closes, post the worker's work report as the final comment (SUMMARY, What Changed, Decisions Made, Issues Found, Next Steps).
- Write in outcome language, with no file names or internal paths, so the text can move to the team tracker unchanged.
- Second mates post directly. `bd` is a local command, so no permission fallback applies.

Put this comment duty in every brief and steer for a bead-tracked task.
Workers forget duties that their brief does not carry.

## 6. Check before "finished"

Before reporting a bead finished, run `bd show <id> --json` and `bd comments <id> --json`.
Confirm that the status is `closed` and that the iteration comments and the final report exist.
A second mate's report alone is not proof.

## 7. Upstream beads rules that do not apply

The beads project ships its own agent rules (`bd onboard`, "Landing the Plane").
These parts conflict with the captain's rules:

| Upstream rule | Captain rule that wins, and why |
|---|---|
| "Work is NOT complete until `git push` succeeds", "YOU must push" | Internal tickets are local-only. A push, merge request or merge needs the captain's word. A push to a shared branch can also deploy. |
| `bd dolt push` / `bd dolt pull` | No Dolt remote. Beads data is internal and stays on this machine. |
| "Clean up: clear stashes" | Never stash and never clear stashes. The stash stack is shared across worktrees, so a clear can destroy another session's work. |
| "Do NOT use external issue trackers" | The team tracker stays the team's tracker. Beads is only for the captain's internal tickets. |
| "Use bd for ALL task tracking" | The firstmate backlog and the board stay as they are. Beads tracks only internal tickets. |

Kept from upstream: `bd ready` to find unblocked work, `--claim` to start a bead, `--deps discovered-from:<id>` for work found during a task, and non-interactive shell flags (`cp -f`, `rm -f`) so that an agent never hangs on a prompt.
Never use `bd init --stealth` or `bd setup`: the first edits the global git config, and the second edits a project's agent instructions.

## 8. Work with phases

Use phases when one piece of work has several stages, each with its own tasks.
One epic holds the whole work item, one child epic holds each phase, and each task is a child of its phase.

1. Create the epic: `bd create --title "Example feature" --type epic --json`.
2. Create each phase under it: `bd create --title "Phase 1 - Foundation" --type epic --parent <epic> --json`.
3. Create each task under its phase: `bd create --title "<task title>" --parent <phase> --json`.
   Move an existing task with `bd update <task> --parent <phase>`.
   An empty string removes the parent.

- Ids are hierarchical: a phase is `<epic>.<n>`, and a task under a phase is `<epic>.<n>.<m>`.
- Order between tasks is a dependency, not a parent link: `bd dep add <later> --blocked-by <earlier>`, or `--deps <earlier>` at create time.
  The parent only groups.
- `bd children <epic>` lists the phases, and `bd children <phase>` lists the tasks of one phase.
  Both include closed beads.
- `bd ready` still returns only unblocked work, whatever the nesting.
- The firstmate backlog holds one tracker item that points at the epic id.
  Phases and tasks live only in beads.
