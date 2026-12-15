#!/usr/bin/env bash
# SSH adapter for bin/fm-mate.sh: one fm-on.sh call per verb, unchanged. It adds
# no retry and no status mapping, so the exit status is the one fm-on.sh and ssh
# return (255 = transport unavailable or completion unknown). fm-mate.sh owns
# route lookup, the exit-code contract and the environment this adapter reads.
#
# Usage (run by fm-mate.sh): ssh.sh <verb> <mate-id> [verb-args...]
#
# Verb arguments, after the mate id, and the host command each one runs:
#   steer [fire-and-forget-id]   fm-remote-secondmate-control.sh send-stdin <id> [...]
#   key <key>                    fm-remote-secondmate-control.sh key <id> <key>
#   state | route | observe      fm-remote-secondmate-control.sh <verb> <id>
#   capture <lines>              fm-remote-secondmate-control.sh capture <id> <lines>
#   launch <harness> <model> <effort> <backend> [traceparent]
#   relaunch <harness> <model> <effort>
#   retire [--force]
#   sync-code <commit>           fm-remote-secondmate-control.sh sync <id> <commit>
#   update-code                  fm-remote-secondmate-control.sh update <id>
#   ready [doctor-args...]       fm-remote-doctor.sh [doctor-args...]
#   read-replies <log> <offset> <prefix-sha256> <wait>   fm-remote-delta-read.sh
#   fetch-file <rel> <max-bytes>                         fm-remote-file.sh get
#   inherit generation|put|absent ...                    fm-remote-inherit.sh
#   handoff put <rel> <max-bytes> ...   fm-remote-file.sh put ...
#   handoff receive ...                 fm-backlog-receive.sh ...
#   provision                    fm-remote-home-provision.sh (manifest on stdin)
#   followup drain|drop ...      fm-public-followup-collect.sh <sub> ...
#   followup clear ...           fm-x-followup.sh --clear ...
#   stow-report                  fm-startup-memory-budget.sh report
#   extension-bind [bind-options...]   fm-extension.sh receive-transfer-bind ...
#   stop                         not supported yet: the host verb arrives with the
#                                Bosun migration step, so this exits 253
# The host command is always a basename in this checkout's bin/fm-*.sh namespace,
# which fm-on.sh checks. Stdin is the caller's stream only when fm-mate.sh got
# --stdin (FM_MATE_STDIN=1), as with fm-on.sh --stdin.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ON="$SCRIPT_DIR/fm-on.sh"
CTL=fm-remote-secondmate-control.sh

[ "$#" -ge 2 ] || { printf 'error: usage: ssh.sh <verb> <mate-id> [args...]\n' >&2; exit 254; }
verb=$1
id=$2
shift 2

# Two exec forms instead of an optional-flag array: bash 3.2 (macOS) rejects an
# empty array under set -u.
on() {
  if [ "${FM_MATE_STDIN:-0}" = 1 ]; then
    exec "$ON" --stdin "$id" "$@"
  fi
  exec "$ON" "$id" "$@"
}

case "$verb" in
  steer) on "$CTL" send-stdin "$id" "$@" ;;
  key) on "$CTL" key "$id" "$@" ;;
  state|route|observe) on "$CTL" "$verb" "$id" ;;
  capture) on "$CTL" capture "$id" "$@" ;;
  launch|relaunch) on "$CTL" "$verb" "$id" "$@" ;;
  retire) on "$CTL" retire "$id" "$@" ;;
  sync-code) on "$CTL" sync "$id" "$@" ;;
  update-code) on "$CTL" update "$id" "$@" ;;
  ready) on fm-remote-doctor.sh "$@" ;;
  read-replies) on fm-remote-delta-read.sh "$@" ;;
  fetch-file) on fm-remote-file.sh get "$@" ;;
  inherit) on fm-remote-inherit.sh "$@" ;;
  handoff)
    sub=${1:-}
    [ "$#" -ge 1 ] || { printf 'error: handoff needs put or receive\n' >&2; exit 254; }
    shift
    case "$sub" in
      put) on fm-remote-file.sh put "$@" ;;
      receive) on fm-backlog-receive.sh "$@" ;;
      *) printf 'error: unknown handoff step: %s\n' "$sub" >&2; exit 254 ;;
    esac
    ;;
  provision) on fm-remote-home-provision.sh "$@" ;;
  followup)
    sub=${1:-}
    [ "$#" -ge 1 ] || { printf 'error: followup needs drain, drop or clear\n' >&2; exit 254; }
    shift
    case "$sub" in
      drain|drop) on fm-public-followup-collect.sh "$sub" "$@" ;;
      clear) on fm-x-followup.sh --clear "$@" ;;
      *) printf 'error: unknown followup step: %s\n' "$sub" >&2; exit 254 ;;
    esac
    ;;
  stow-report) on fm-startup-memory-budget.sh report ;;
  extension-bind) on fm-extension.sh receive-transfer-bind "$@" ;;
  stop)
    printf 'error: verb stop is not supported on the ssh transport yet\n' >&2
    exit 253
    ;;
  *) printf 'error: unknown verb: %s\n' "$verb" >&2; exit 254 ;;
esac
