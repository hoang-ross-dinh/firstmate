#!/usr/bin/env bash
# fm-mate.sh - the second-mate front door: one command for every operation that
# reaches a second mate, whatever its transport. It is the only place that reads a
# mate's transport (the `transport:` field of its data/secondmates.md record) and
# picks the adapter in bin/mate-transports/<transport>.sh, the way bin/fm-bus.sh
# picks a bus transport. Callers name a verb and a mate id and never branch on
# where the mate lives.
#
# Usage:
#   fm-mate.sh [--stdin] [--budget <seconds>] [--id <request-id>] <verb> <mate-id> [verb-args...]
#
# --stdin forwards the caller's stdin as the verb's input. Without it, the verb
# reads /dev/null. --budget bounds one attempt with fm_run_timed (exit 124 means
# completion is unknown). --id names the request for idempotent replay on a
# transport that stores results; the local and ssh adapters accept and ignore it.
# stdout and stderr stay separate and pass through unchanged.
#
# Verbs: steer key state route observe capture launch relaunch stop retire ready
#        read-replies fetch-file sync-code update-code inherit handoff provision
#        followup stow-report extension-bind. Each adapter owns the argument shape
#        of its verbs; the ssh adapter's header lists them.
#
# Exit codes (one contract for every adapter):
#   0          success
#   1-123, 125-252  the host-side script's own status, passed through unchanged
#   124        the attempt reached its --budget; completion is unknown
#   253        this verb is not supported on this mate's transport; nothing ran
#   254        refusal: unknown verb, bad mate id, unknown or malformed route, or a
#              transport with no installed adapter; nothing ran
#   255        transport unavailable or completion unknown (ssh's own status)
# No fm-*.sh script exits 253 or 254 on purpose (checked by grep when this front
# door was added), so these two codes never collide with a host script status.
#
# The adapter receives FM_MATE_ID, FM_MATE_TRANSPORT, FM_MATE_HOST, FM_MATE_ROOT,
# FM_MATE_HOME, FM_MATE_STDIN (0 or 1) and FM_MATE_REQUEST_ID in its environment.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
REG="$DATA/secondmates.md"

# shellcheck source=bin/fm-secondmate-registry-lib.sh
. "$SCRIPT_DIR/fm-secondmate-registry-lib.sh"

refuse() { printf 'error: %s\n' "$1" >&2; exit 254; }
usage() {
  sed -n '2,/^set -eu/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
  exit 254
}

STDIN=0
BUDGET=
REQUEST_ID=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --stdin) STDIN=1; shift ;;
    --budget)
      [ "$#" -ge 2 ] || refuse "--budget needs a value"
      BUDGET=$2
      case "$BUDGET" in ''|*[!0-9]*|0) refuse "--budget must be a positive integer: $BUDGET" ;; esac
      shift 2
      ;;
    --id)
      [ "$#" -ge 2 ] || refuse "--id needs a value"
      REQUEST_ID=$2
      shift 2
      ;;
    --) shift; break ;;
    -*) refuse "unknown option: $1" ;;
    *) break ;;
  esac
done
[ "$#" -ge 2 ] || usage
VERB=$1
ID=$2
shift 2

case "$VERB" in
  steer|key|state|route|observe|capture|launch|relaunch|stop|retire|ready|read-replies|fetch-file|\
  sync-code|update-code|inherit|handoff|provision|followup|stow-report|extension-bind) ;;
  *) refuse "unknown verb: $VERB" ;;
esac
case "$ID" in ''|-*|*[!A-Za-z0-9._-]*) refuse "mate id must be a safe secondmate id: $ID" ;; esac

secondmate_registry_line_for_id "$REG" "$ID" \
  || refuse "no usable secondmate route for '$ID' in $REG (missing, duplicate or malformed)"
TRANSPORT=$SECONDMATE_REGISTRY_TRANSPORT
ADAPTER="$SCRIPT_DIR/mate-transports/$TRANSPORT.sh"
[ -f "$ADAPTER" ] && [ -x "$ADAPTER" ] \
  || refuse "no adapter is installed for transport '$TRANSPORT' (mate $ID)"

export FM_HOME FM_MATE_ID="$ID" FM_MATE_TRANSPORT="$TRANSPORT" FM_MATE_STDIN="$STDIN" \
  FM_MATE_HOST="$SECONDMATE_REGISTRY_HOST" FM_MATE_ROOT="$SECONDMATE_REGISTRY_ROOT" \
  FM_MATE_HOME="$SECONDMATE_REGISTRY_HOME" FM_MATE_REQUEST_ID="$REQUEST_ID"

if [ "$STDIN" -eq 0 ]; then
  exec < /dev/null
fi
if [ -n "$BUDGET" ]; then
  # shellcheck source=bin/fm-timeout-lib.sh
  . "$SCRIPT_DIR/fm-timeout-lib.sh"
  fm_run_timed "$BUDGET" "$ADAPTER" "$VERB" "$ID" "$@"
  exit $?
fi
exec "$ADAPTER" "$VERB" "$ID" "$@"
