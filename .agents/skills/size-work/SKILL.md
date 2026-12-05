---
name: size-work
description: >-
  Load when a second mate takes a coding task, before it starts the first worker, and when a worker reports a split proposal.
user-invocable: false
metadata:
  internal: true
---

# size-work

A second mate sizes every coding task before the first worker starts.
The verdict decides whether one worker or several workers do the task.

## Size verdict

1. Estimate the task in story points from the code it touches.
2. List the file areas: groups of files that one worker can change without touching another group's files.
3. Record the verdict in the task note before the first worker starts: the estimate, the file areas, and `ONE` or `SPLIT into N`.

## Split rule

Split only when the estimate is 13 points or more and the task has 2 or more file areas with disjoint file sets.
Otherwise start one worker.
A split starts one worker per area.

## Running a split

- Give each worker its own backlog item and branch, with the task id as the branch name.
- Branch every worker from one commit, after current work is committed.
- Scaffold each brief with `bin/fm-brief.sh --split-owns` and one `--split-sibling` per other worker, so the worker reads its files, its siblings, and the files each sibling owns.
- Give every shared file, such as a spec and its generated code, exactly one owner.
  Other workers ask the second mate for a change to it, and the second mate relays the request to the owner.
- Review each worker at the task's tier.
  Run the full test suite once after the local merge.
- Merge locally in the order the split plan records.

## Worker split proposal

When a worker reports a split proposal, re-run the size verdict with it before starting more workers.

## Cap

A task has at most 3 coders.
When a split needs a 4th, ask the captain through the main firstmate before it starts.
