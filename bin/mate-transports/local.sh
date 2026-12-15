#!/usr/bin/env bash
# Local adapter for bin/fm-mate.sh: a mate whose home is a folder on this machine.
# Each verb runs the command that the caller's local branch ran before the front
# door existed, so a local mate behaves as it did. A verb with no entry here is
# not moved yet and exits 253 (not supported on this transport), which a caller
# reads as "run my own local branch" and never as dead or failed.
# fm-mate.sh owns route lookup, the exit-code contract and the environment.
#
# Usage (run by fm-mate.sh): local.sh <verb> <mate-id> [verb-args...]
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

[ "$#" -ge 2 ] || { printf 'error: usage: local.sh <verb> <mate-id> [args...]\n' >&2; exit 254; }
verb=$1
id=$2
shift 2

case "$verb" in
  # Stop the agent and keep the home: the same control plane a local exit uses.
  stop) exec "$SCRIPT_DIR/fm-control.sh" "$id" exit ;;
  steer|key|state|route|observe|capture|launch|relaunch|retire|ready|read-replies|fetch-file|\
  sync-code|update-code|inherit|handoff|provision|followup|stow-report|extension-bind)
    printf 'error: verb %s is not supported on the local transport yet (mate %s)\n' "$verb" "$id" >&2
    exit 253
    ;;
  *) printf 'error: unknown verb: %s\n' "$verb" >&2; exit 254 ;;
esac
