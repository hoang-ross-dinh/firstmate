#!/usr/bin/env bash
# Ring one tmux pane after the bus listener saved a new inbox note, so an idle
# firstmate session starts a turn and drains its wake queue and inbox.
# Usage: fm-bus-doorbell.sh <tmux-target> [<match>]
#   <tmux-target>  the pane to ring, for example example-session:0.0
#   <match>        optional text the pane title or current command must contain
# Exit: 0 the ring was sent, 1 the ring was skipped on purpose (one reason line
#       on stderr), 2 the ring could not be sent or the call was malformed.
#
# Only bin/bus-transports/tailscale.py calls this, and it ignores every result
# except to log the stderr line: the note and the wake are already saved, so a
# ring that does not happen only delays the pickup to the next typed turn.
#
# The line is a constant. It never carries a message id, kind or body, so a
# bus message cannot put text or terminal control bytes into the pane. It keeps
# the leading `: ` of the steering doorbell (bin/fm-task-inbox-lib.sh), the
# POSIX shell no-op, so the same line typed into a pane whose agent exited runs
# nothing. That steering line names a worker's inbox, which a main home does
# not have, so it cannot be reused here.
#
# Guards, in order, each skipping without typing anything:
#   - the target is a plain tmux target (no leading dash, no blanks or controls)
#   - tmux exists
#   - the target pane exists (never a prefix-matched neighbour)
#   - the pane title or current command contains <match>, when one is given
#   - the composer is `empty`, so Enter cannot submit someone's half-typed text
# There is no busy guard: tmux reports no native busy verdict, and the shared
# classifier (bin/fm-busy-lib.sh) needs a task record this pane does not have.
# A busy agent queues the typed line and reads it after its turn, which is the
# wake the ring exists to give.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-backend.sh
. "$SCRIPT_DIR/fm-backend.sh"

FM_BUS_DOORBELL_LINE=": Firstmate bus message waiting: drain your wake queue and inbox, then handle each item."

skip() {
  echo "doorbell skipped: $*" >&2
  exit 1
}

fail() {
  echo "doorbell failed: $*" >&2
  exit 2
}

pane=${1:-}
match=${2:-}

# A leading dash would read as a tmux option, and blanks or controls have no
# place in a target the operator typed into a config file.
case "$pane" in
  ''|-*|*[!A-Za-z0-9_.:%@=-]*) fail "the pane target is empty or not a plain tmux target" ;;
esac
case "$match" in
  *[[:cntrl:]]*) fail "the match text holds a control character" ;;
esac

command -v tmux >/dev/null 2>&1 || fail "tmux is not installed"
fm_backend_target_exists tmux "$pane" || skip "pane $pane does not exist"

if [ -n "$match" ]; then
  info=$(tmux display-message -p -t "$pane" '#{pane_title} #{pane_current_command}' 2>/dev/null) \
    || fail "tmux could not read pane $pane"
  case "$info" in
    *"$match"*) ;;
    *) skip "pane $pane title and command do not contain the match text" ;;
  esac
fi

state=$(fm_backend_composer_state tmux "$pane" 2>/dev/null) || state=unknown
[ "$state" = empty ] || skip "the composer of pane $pane is $state, not empty"

# The verdict after Enter is advisory here, as in the steering doorbell: only a
# failed keystroke is an error, because no verdict proves delivery.
verdict=$(fm_backend_send_text_submit tmux "$pane" "$FM_BUS_DOORBELL_LINE" 2 0.4 0.3 2>/dev/null) \
  || fail "the keystrokes did not reach pane $pane"
[ "$verdict" != send-failed ] || fail "the keystrokes did not reach pane $pane"
exit 0
