## Why

A Claude worker launched with an agent gets `~/.config/harness/agents/` as an extra directory.
For an added directory that no saved workspace trust covers, Claude Code asks "Adding a new directory ... Is this a directory you created or one you trust?" at every launch, with the cursor on "No, exit".
Firstmate's keys cannot move that selection, so a worker with an agent waits on the dialog before it reads its brief.
Answering the dialog holds for one session only and saves nothing.

## What Changes

- The spawn reads the launching user's Claude store before it launches a Claude ship or scout worker with an agent.
  The worker may launch only when the store holds `hasTrustDialogAccepted` for the resolved conventions directory or a parent of it.
- When it does not, the spawn refuses before any task record or worker exists, and its message names the dialog and the one-time fix.
- The spawn never writes that trust and never answers the dialog with keys: saving trust for a directory is the captain's decision.
- A worker without an agent, and a secondmate, are unchanged.

Measured against Claude Code 2.1.332 with a copied config directory: the dialog rendered with no trust entry and was skipped with `projects["<directory>"].hasTrustDialogAccepted = true`, for a git directory and a plain one.

Out of scope: the agent definitions and the live dispatch configuration.

## Capabilities

### Modified Capabilities

- `crew-briefs`: the conventions directory access of a worker that runs a main agent also needs saved Claude trust for that directory.
