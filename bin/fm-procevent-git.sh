#!/usr/bin/env bash
# fm-procevent-git.sh - pointer for the event runner. The adapter name "git"
# means the git bus transport. It holds no logic: bus-transports/git.sh owns it.
exec "$(dirname "${BASH_SOURCE[0]}")/bus-transports/git.sh" procevent "$@"
