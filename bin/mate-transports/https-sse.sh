#!/usr/bin/env bash
# https-sse adapter for bin/fm-mate.sh: each verb is one op on the Bosun
# (bin/fm-bosun.py) over the bus client's mutual-TLS connection, through
# `fm-bus.sh mate-op`. The Bosun runs the same host commands the ssh adapter
# runs (bin/mate-transports/ssh.sh lists them), from a fixed op table. fm-mate.sh
# owns route lookup, the exit-code contract and the environment this adapter reads.
#
# Usage (run by fm-mate.sh): https-sse.sh <verb> <mate-id> [verb-args...]
#
# Route: config/fmbus must be a tailscale client config (role=client) whose url
# host equals the mate's registry host, else exit 254. The certificates in
# config/fmbus are the only credential; nothing else is sent.
#
# Exit status: the host command's own status. A Bosun refusal (unknown or
# disabled op, unregistered mate, bad argument) prints "bosun refused: <reason>"
# and exits 254. A Bosun that cannot be reached, or an answer that was lost,
# exits 255. FM_MATE_REQUEST_ID, when set, is the request id, so a resend of a
# write op replays the stored result; without it each call has a new id.
#
# Verbs that differ from a plain op:
#   ready [--fix --automatic] [--backend herdr|rex]
#       op ready, or op repair with --fix, in the Bosun's own home. No backend is "any".
#   provision        op provision with the registry home as the expected home;
#                    the Bosun chooses the home and only checks that value.
#   sync-code <commit>
#   update-code      op update-code --commit <this checkout's default-branch commit>
#       Both ask first with --ask-bundle. When the box lacks the commit, the host
#       exits 69 with "have: <root-head> <home-head>", and this adapter sends a
#       git bundle of the commit, thin against the heads it also has, with
#       --bundle-stdin. A bundle above 1048576 bytes is not sent: the adapter
#       sends the plain form, which fetches from the box's origin, and says to
#       push the commit to the fork when that fails. The adapter never pushes.
#   read-replies state/parent-replies.status <offset> <prefix-sha256> <wait>
#       Runs here, not on the box. The bus listener (tailscale.py listen) keeps a
#       byte copy of the mate's reply file in the spool
#       state/fmbus/replies/<id>/state/parent-replies.status, and this verb
#       creates that folder, which subscribes the mate. It runs
#       fm-remote-delta-read.sh against the spool. A break marker from the
#       listener gives the delta reader's continuity-broken result once, and the
#       folder moves aside to .broken-<id>-<epoch>, so a read from offset 0
#       subscribes again and gets a new copy. An empty
#       window exits 75 only when the listener's caught-up marker names the
#       spool size and is no older than the window start; otherwise it exits 76,
#       so a dead stream is never read as a caught-up channel. The Bosun repeats
#       caught-up every FM_BUS_KEEPALIVE seconds (30), so the caller's window
#       (FM_REMOTE_REPLY_WAIT_SECONDS, 55) must stay longer than that keepalive.
#   retire           op retire, which the Bosun keeps off until its config enables it.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME=${FM_HOME:?FM_HOME is required}
BUS="$SCRIPT_DIR/fm-bus.sh"
BUNDLE_MAX=1048576
BUNDLE_WANTED=69
REPLY_LOG=state/parent-replies.status

refuse() { printf 'error: %s\n' "$1" >&2; exit 254; }

[ "$#" -ge 2 ] || refuse "usage: https-sse.sh <verb> <mate-id> [args...]"
verb=$1
id=$2
shift 2

bus_get() { FM_HOME="$FM_HOME" "$BUS" get "$1" 2>/dev/null; }

check_route() {
  local url host
  [ "$(bus_get transport || true)" = tailscale ] && [ "$(bus_get role || true)" = client ] \
    || refuse "mate $id uses transport https-sse, but $FM_HOME/config/fmbus is not a tailscale client config"
  url=$(bus_get url) || refuse "mate $id uses transport https-sse, but $FM_HOME/config/fmbus has no url"
  host=${url#https://}
  host=${host%%/*}
  host=${host%:*}
  [ -n "${FM_MATE_HOST:-}" ] && [ "$host" = "$FM_MATE_HOST" ] \
    || refuse "mate $id names host ${FM_MATE_HOST:-?}, but the bus url names host $host: one Bosun per host"
}

op() { # <op> <mate or empty> <id-suffix> [args...]; stdin is the op input
  local name=$1 mate=$2 suffix=$3
  shift 3
  if [ -n "${FM_MATE_REQUEST_ID:-}" ]; then
    FM_HOME="$FM_HOME" "$BUS" mate-op --op "$name" --mate "$mate" --id "$FM_MATE_REQUEST_ID$suffix" -- "$@"
  else
    FM_HOME="$FM_HOME" "$BUS" mate-op --op "$name" --mate "$mate" -- "$@"
  fi
}

ready() {
  local name=ready backend=any
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --fix|--automatic) name=repair; shift ;;
      --backend)
        [ "$#" -ge 2 ] || refuse "ready --backend needs a value"
        backend=$2
        shift 2
        ;;
      *) refuse "ready does not take $1 on the https-sse route" ;;
    esac
  done
  exec 0</dev/null
  op "$name" "" "" "$backend"
}

TMP=
cleanup() { [ -z "$TMP" ] || rm -rf -- "$TMP"; }

make_bundle() { # <commit> <out> <have>...; a thin bundle of <commit> against the haves this checkout knows
  local commit=$1 out=$2 common have
  shift 2
  common=$(git -C "$FM_ROOT" rev-parse --path-format=absolute --git-common-dir) || return 1
  # A bare repository that borrows this checkout's objects names the commit as a
  # ref, because git bundle refuses a raw commit id as an empty bundle.
  git init -q --bare "$TMP/repo" || return 1
  printf '%s/objects\n' "$common" > "$TMP/repo/objects/info/alternates"
  git -C "$TMP/repo" update-ref "refs/fm-bundle/$commit" "$commit" || return 1
  set -- "refs/fm-bundle/$commit"
  for have in $HAVES; do
    [ "$have" != - ] || continue
    git -C "$FM_ROOT" cat-file -e "$have^{commit}" 2>/dev/null || continue
    set -- "$@" "^$have"
  done
  git -C "$TMP/repo" bundle create "$out" "$@" 2>/dev/null
}

send_code() { # <op> <commit> [op-args...]: the ask, then the bundle or the plain form
  local name=$1 commit=$2 rc=0 bytes have
  shift 2
  TMP=$(mktemp -d "${TMPDIR:-/tmp}/fm-mate-bundle.XXXXXX") || refuse "cannot stage the code bundle"
  trap cleanup EXIT
  op "$name" "$id" -ask "$@" --ask-bundle < /dev/null > "$TMP/ask.out" || rc=$?
  if [ "$rc" -ne "$BUNDLE_WANTED" ]; then
    cat "$TMP/ask.out"
    return "$rc"
  fi
  have=$(sed -n 's/^have: //p' "$TMP/ask.out" | head -1)
  HAVES=$have
  if make_bundle "$commit" "$TMP/code.bundle"; then
    bytes=$(wc -c < "$TMP/code.bundle" | tr -d ' ')
    if [ "$bytes" -le "$BUNDLE_MAX" ]; then
      rc=0
      op "$name" "$id" -bundle "$@" --bundle-stdin < "$TMP/code.bundle" || rc=$?
      return "$rc"
    fi
    printf 'note: the code bundle for %s is %s bytes, above the %s-byte op cap; the box fetches from its origin instead\n' \
      "$commit" "$bytes" "$BUNDLE_MAX" >&2
  else
    printf 'note: the code bundle for %s could not be made here; the box fetches from its origin instead\n' "$commit" >&2
  fi
  rc=0
  op "$name" "$id" -origin "$@" < /dev/null || rc=$?
  [ "$rc" -eq 0 ] || printf 'note: if the box origin lacks %s, push the commit to the fork, then retry\n' "$commit" >&2
  return "$rc"
}

read_replies() { # <log> <offset> <prefix-sha256> <wait>
  local folder spool started rc=0 caught offset epoch size reason hash
  [ "$#" -eq 4 ] && [ "$1" = "$REPLY_LOG" ] || refuse "read-replies reads only $REPLY_LOG on the https-sse route"
  folder="$FM_HOME/state/fmbus/replies/$id"
  spool="$folder/$REPLY_LOG"
  mkdir -p "$folder/state" || refuse "cannot create the reply spool folder $folder"
  if [ -e "$folder/break" ]; then
    reason=$(head -c 120 "$folder/break" | head -1 | LC_ALL=C tr -c 'A-Za-z0-9._:\n-' '-')
    size=0
    [ ! -f "$spool" ] || size=$(LC_ALL=C wc -c < "$spool" | tr -d ' ')
    if [ -f "$spool" ]; then hash=$(shasum -a 256 "$spool" | awk '{print $1}'); else hash=$(printf '' | shasum -a 256 | awk '{print $1}'); fi
    printf 'schema=fm-remote-delta.v1\nstatus=continuity-broken\npath=%s\nfrom_offset=%s\nto_offset=%s\n' "$1" "$2" "$size"
    printf 'from_prefix_sha256=%s\nto_prefix_sha256=%s\n' "$3" "$hash"
    printf 'payload_sha256=%s\npayload_bytes=0\nreason=stream-%s\n\n' "$(printf '' | shasum -a 256 | awk '{print $1}')" "$reason"
    # The caller escalates the break and stops; its recovery restarts at offset 0.
    # Moving the copy aside lets that restart read a new copy from the box, as the
    # ssh route rereads the box file. A leading dot keeps the listener off it.
    mv -- "$folder" "$FM_HOME/state/fmbus/replies/.broken-$id-$(date +%s)" 2>/dev/null || true
    exit 0
  fi
  started=$(date +%s)
  FM_HOME="$folder" "$SCRIPT_DIR/fm-remote-delta-read.sh" "$@" || rc=$?
  [ "$rc" -eq 75 ] || exit "$rc"
  caught=$(head -1 "$folder/caught-up" 2>/dev/null || true)
  offset=${caught%% *}
  epoch=${caught#* }
  size=0
  [ ! -f "$spool" ] || size=$(LC_ALL=C wc -c < "$spool" | tr -d ' ')
  case "$offset$epoch" in ''|*[!0-9]*) exit 76 ;; esac
  [ "$offset" -eq "$size" ] && [ "$epoch" -ge "$started" ] || exit 76
  exit 75
}

case "$verb" in
  steer|key|state|route|observe|capture|launch|relaunch|stop|retire|ready|read-replies|fetch-file|\
  sync-code|update-code|inherit|handoff|provision|followup|stow-report|extension-bind) ;;
  *) refuse "unknown verb: $verb" ;;
esac
# A local read needs no Bosun, but the route must still be one this home can reach.
check_route

case "$verb" in
  key) op steer-key "$id" "" "$@" ;;
  ready) ready "$@" ;;
  read-replies) read_replies "$@" ;;
  provision)
    [ "$#" -eq 0 ] || refuse "provision takes its manifest on stdin only"
    op provision "$id" "" "${FM_MATE_HOME:?the registry names no home for $id}"
    ;;
  sync-code)
    [ "$#" -eq 1 ] || refuse "sync-code needs one commit"
    send_code sync-code "$1" "$1"
    ;;
  update-code)
    [ "$#" -eq 0 ] || refuse "update-code takes no argument"
    # shellcheck source=bin/fm-ff-lib.sh
    . "$SCRIPT_DIR/fm-ff-lib.sh"
    commit=$(primary_head_commit "$FM_ROOT") || refuse "cannot resolve this checkout's default-branch commit"
    send_code update-code "$commit" --commit "$commit"
    ;;
  *) op "$verb" "$id" "" "$@" ;;
esac
