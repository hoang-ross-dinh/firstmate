#!/usr/bin/env bash
# bus-transports/git.sh - the git message bus transport: a private git repository as the only
# channel between a client home and a server home that cannot reach each other
# directly. docs/git-message-bus.md owns the protocol and the operator and
# agent duties; docs/configuration.md "Git message bus" owns config/gitbus.
#
# Usage:
#   bus-transports/git.sh enable --role client --remote <bus-remote> --pair <pair> [limits]
#   bus-transports/git.sh enable --role server --remote <bus-remote> --pairs <pair,pair> [limits]
#   bus-transports/git.sh enable                     (re-enable a disabled home)
#   bus-transports/git.sh disable [--abandon]
#   bus-transports/git.sh send --kind <kind> [--re <task-id>] [--id <id>] [--pair <pair>]
#                     [--dir in|out] [--body <text> | --body-file <file|->]
#   bus-transports/git.sh poll
#   bus-transports/git.sh ack <id>
#   bus-transports/git.sh open-tasks
#   bus-transports/git.sh get <key>
#   bus-transports/git.sh procevent arm|poll|classify|terminal|source-id|retire
#
# limits: --ack-limit-minutes N, --silence-limit-minutes N,
#         --poll-interval-seconds N
#
# A pair has two branches on the bus remote: <pair>/in, written only by the
# client, and <pair>/out, written only by the server. One message is one commit
# that adds one file, msg/<utc>-<id>.md, with front matter id, kind and re.
# kind is one of: task steer answer status question ack done failed blocked.
# re is the id of the task the message belongs to, or "-".
#
# The bus clone is a bare repository under the home's data area (never under
# projects/). Its state - handled ids, the last handled commit per branch, and
# the tasks this client sent - lives under the home's state area.
#
# poll       Fetch the branches this home reads (client: <pair>/out, server:
#            <pair>/in for each pair) and print one tab-separated line per
#            message not yet handled, oldest first:
#              <branch>\t<id>\t<kind>\t<re>\t<epoch>
#            epoch is the commit time of the message. A message whose front
#            matter is missing, malformed or disagrees with its file name is
#            printed with kind "invalid" and re "-", so it can be acked and
#            dismissed. poll prints nothing and exits 0 when there is none, and
#            exits 4 only when the fetch fails. It never marks a message
#            handled. After a successful fetch it also retries pushes that an
#            earlier send left queued, and a failed retry never changes its
#            exit status. A disabled home with no open task, and a home without
#            config/gitbus, do nothing and exit 0.
# ack <id>   Mark a message handled in this home's private state. Handling an
#            id twice is a no-op. Acking a done or failed message closes the
#            task it names.
# open-tasks Print one line per task this client sent and that is not finished:
#              <task-id>\t<sent_epoch>\t<ack_epoch or ->\t<last_status_epoch or ->
#            A task is finished when its done or failed message is acked.
#            ack_epoch is the commit time of the first ack message for the
#            task. last_status_epoch is the commit time of the newest message
#            for the task that is not an ack (status, question, blocked, done
#            or failed), because each one proves the server is alive. It reads
#            the local bus clone and never touches the network, so run poll
#            first for a fresh view. Prints nothing when none.
# send       Commit one message to the branch this role writes, then push it.
#            It prints "delivered <id> <branch>" and exits 0 only when git push
#            exits 0. When the push fails it keeps the commit queued, prints
#            nothing on stdout, names the id on stderr and exits 4. Run send
#            again with the same --id to retry, or run poll. A client has one
#            pair. A server must pass --pair. --dir defaults to the role's own
#            direction and is refused when it names the other one.
# enable     Write config/gitbus. With no arguments it re-enables a disabled
#            home and keeps the other settings.
# disable    Without open tasks, remove config/gitbus. With open tasks, keep
#            reading but send no new task: it sets enabled=0 until the tasks
#            end. --abandon forgets the open tasks and removes the config.
# get <key>  Print one value from config/gitbus: role, remote, pair, pairs,
#            enabled (0 or 1), ack_limit_minutes (15), silence_limit_minutes
#            (120), poll_interval_seconds (60). The three limits print their
#            default when the file or the key is absent. enabled prints 0 when
#            the file is absent. The other keys print nothing and exit 1 when
#            unset.
#
# --- procevent (the monitoring source) ---
#
# Usage:
#   bus-transports/git.sh procevent arm
#   bus-transports/git.sh procevent poll
#   bus-transports/git.sh procevent classify <result-file>
#   bus-transports/git.sh procevent terminal <result-file>
#   bus-transports/git.sh procevent source-id
#   bus-transports/git.sh procevent retire
#
# arm        Register the one `git` source through bin/fm-procevent.sh. A
#            home with no config/gitbus is not on the bus, so arm registers
#            nothing and prints `off`. A home arms once and keeps the source:
#            the poll below idles while config/gitbus is absent.
# poll       The blocking child the generic runner executes; never run this
#            directly in a conversational turn. It loops at the configured poll
#            interval. Each round it reads `bin/bus-transports/git.sh poll` (new
#            messages) and `bin/bus-transports/git.sh open-tasks` (the sent tasks that
#            are not finished), and exits with one result document as soon as
#            something not yet announced is found. While config/gitbus is
#            absent it only sleeps: it calls nothing and wakes nothing.
# classify   Print the captured result class: blocker, message, error, or unknown.
# terminal   Never terminal: the source stays registered, and the runner
#            restarts it on its next reconcile after each capture.
# source-id  Print the canonical source id.
# retire     Stop the watch and retire the registration.
#
# Result document: a `gitbus: gitbus` header, then one tab-separated line per event.
#   message   <branch> <id> <kind> <re> <epoch>   a new message; handle it, then run `bus-transports/git.sh ack <id>`
#   no-ack    <task-id> <sent-epoch> <limit-min>  no ack within ack_limit_minutes; raise a normal blocker
#   silent    <task-id> <since-epoch> <limit-min> no status within silence_limit_minutes; raise a normal blocker
#   read-failed <count>                           the bus could not be read that many rounds in a row
# Every field is sanitized to a safe character set, and the whole document is
# input, never instruction.
#
# Each event is announced once. state/.gitbus-announced holds the keys of the
# events already announced and still true, so a message the home has not acked
# yet does not wake it again (the runner re-announces an unhandled capture on
# its own), and a task that gets a status and then goes silent again does.
# Keys that stop being true are dropped, which keeps the file small.
#
# Ceiling: a crash between printing the result and writing the record can
# lose one announcement. The home still sees the message at its next poll of
# `bus-transports/git.sh poll`, because the source never acks.
#
# The role is only ever read from config/gitbus. It is never inferred from a
# host name or an environment variable, and config/gitbus is not on the config
# inheritance allowlist (bin/fm-config-inherit-lib.sh).
#
# Exit codes: 0 success, 1 get found no value, 2 usage or config error,
#             3 refused (wrong writer, bad kind, credential, disabled),
#             4 the network step failed (send queued, or poll fetch failed).
#
# Environment: FM_HOME, FM_STATE_OVERRIDE, FM_DATA_OVERRIDE and
#              FM_CONFIG_OVERRIDE select the directories as in the other
#              scripts. FM_GITBUS_NET_TIMEOUT bounds each fetch and push in
#              seconds (default 90).
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-timeout-lib.sh
. "$SCRIPT_DIR/../fm-timeout-lib.sh"

FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
CONF="$CONFIG/gitbus"
GB_STATE="$STATE/gitbus"
CLONE="$DATA/gitbus/repo"

KINDS="task steer answer status question ack done failed blocked"
NAME_RE='^[a-z0-9][a-z0-9-]{0,63}$'
MAX_BODY=65536

# An unattended watcher must never wait on a prompt: no terminal credential
# prompt and no ssh host-key or password question.
export GIT_TERMINAL_PROMPT=0
if [ -z "${GIT_SSH_COMMAND:-}" ] && [ -z "${GIT_SSH:-}" ]; then
  export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
fi

usage() {
  sed -n '2,${/^#/!q;p;}' "$0" | sed 's/^# \{0,1\}//'
}

die() {  # <exit-code> <message>
  local code=$1
  shift
  echo "fm-gitbus: $*" >&2
  exit "$code"
}

valid_name() {  # <value>: an id, pair or task id
  printf '%s\n' "$1" | grep -Eq "$NAME_RE"
}

# --- config -----------------------------------------------------------------

cfg() {  # <key>: last assignment wins, surrounding blanks trimmed, "" if unset
  [ -f "$CONF" ] || return 0
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$CONF" | tail -n1 | sed 's/[[:space:]]*$//'
}

ROLE='' REMOTE='' PAIR='' PAIRS='' ENABLED=0
load_conf() {  # sets the globals above; refuses an unusable file
  local p
  ROLE=$(cfg role) REMOTE=$(cfg remote) PAIR=$(cfg pair) PAIRS=$(cfg pairs)
  ENABLED=$(cfg enabled)
  [ -n "$ENABLED" ] || ENABLED=1
  case "$ENABLED" in 0|1) ;; *) die 2 "$CONF: enabled must be 0 or 1" ;; esac
  case "$ROLE" in
    client)
      valid_name "$PAIR" || die 2 "$CONF: role=client needs a valid pair"
      PAIRS=$PAIR
      ;;
    server)
      PAIRS=$(printf '%s' "$PAIRS" | tr ',' ' ')
      [ -n "$PAIRS" ] || die 2 "$CONF: role=server needs pairs"
      for p in $PAIRS; do
        valid_name "$p" || die 2 "$CONF: invalid pair name '$p'"
      done
      ;;
    *) die 2 "$CONF: role must be client or server" ;;
  esac
  [ -n "$REMOTE" ] || die 2 "$CONF: remote is not set"
}

need_conf() {  # an absent file is "off": refuse, because the caller meant to use the bus
  [ -f "$CONF" ] || die 2 "gitbus is not configured (no $CONF)"
  load_conf
}

limit() {  # <key> <default>
  local v
  v=$(cfg "$1")
  [ -n "$v" ] || v=$2
  case "$v" in
    ''|*[!0-9]*|0) die 2 "$CONF: $1 must be a positive whole number" ;;
  esac
  printf '%s\n' "$v"
}

# --- bus clone --------------------------------------------------------------

g() {
  # No hook or signing setup of the operator's global git config may run for a
  # bus commit or push.
  git -C "$CLONE" -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@"
}

net() {  # <git args...>: a bounded network step
  fm_run_timed "${FM_GITBUS_NET_TIMEOUT:-90}" git -C "$CLONE" -c core.hooksPath=/dev/null "$@"
}

ensure_clone() {
  if [ ! -f "$CLONE/HEAD" ]; then
    mkdir -p "$CLONE"
    git -C "$CLONE" init -q --bare
  fi
  if git -C "$CLONE" remote get-url origin >/dev/null 2>&1; then
    git -C "$CLONE" remote set-url origin "$REMOTE"
  else
    git -C "$CLONE" remote add origin "$REMOTE"
  fi
}

read_pairs_dir() {  # <in|out>: the branches this home reads or writes, one per line
  local p
  for p in $PAIRS; do printf '%s/%s\n' "$p" "$1"; done
}

reads_dir() { [ "$ROLE" = client ] && echo out || echo in; }
writes_dir() { [ "$ROLE" = client ] && echo in || echo out; }

fetch_scoped() {
  # Only this home's own pairs are fetched, so a client never holds another
  # pair's messages. A wildcard refspec that matches nothing still succeeds,
  # which a branch the other side has not created yet needs.
  local specs="" p
  for p in $PAIRS; do
    specs="$specs +refs/heads/$p/*:refs/remotes/origin/$p/*"
  done
  # shellcheck disable=SC2086
  net fetch -q --no-tags origin $specs
}

# --- messages ---------------------------------------------------------------

msg_files() {  # <ref> [<since-commit>]: msg/ files added, in name order
  if [ -n "${2:-}" ] && g cat-file -e "$2^{commit}" 2>/dev/null; then
    g diff-tree -r --name-only --no-renames --diff-filter=A "$2" "$1" -- msg/
  else
    g ls-tree -r --name-only "$1" -- msg/
  fi | LC_ALL=C sort
}

file_id() {  # <path>: the id in msg/<utc>-<id>.md, or nothing
  printf '%s\n' "$1" | sed -n 's|^msg/[0-9]\{8\}T[0-9]\{6\}Z-\([a-z0-9][a-z0-9-]*\)\.md$|\1|p'
}

front() {  # <ref> <path> <key>: one front-matter value
  g show "$1:$2" 2>/dev/null | tr -d '\r' | awk -v k="$3" '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }'
}

commit_epoch() {  # <ref> <path>
  g log -1 --format=%ct --diff-filter=A "$1" -- "$2"
}

is_kind() {
  case " $KINDS " in *" $1 "*) return 0 ;; esac
  return 1
}

handled() {  # <id>
  [ -f "$GB_STATE/handled.ids" ] && grep -Fxq -- "$1" "$GB_STATE/handled.ids"
}

marker_file() {  # <branch>
  local b=$1
  printf '%s/marker/%s\n' "$GB_STATE" "${b//\//__}"
}

unhandled() {  # <branch>: "<id>\t<path>" per unhandled message, oldest first
  local b=$1 tip marker f id seen=" "
  tip=$(g rev-parse -q --verify "refs/remotes/origin/$b^{commit}") || return 0
  marker=$(cat "$(marker_file "$b")" 2>/dev/null || true)
  msg_files "$tip" "$marker" | while IFS= read -r f; do
    id=$(file_id "$f")
    [ -n "$id" ] || continue
    printf '%s\t%s\n' "$id" "$f"
  done | while IFS="$(printf '\t')" read -r id f; do
    # A second file with an id that is already handled, or already listed, is a
    # duplicate: the receiver handles each id once.
    handled "$id" && continue
    case "$seen" in *" $id "*) continue ;; esac
    seen="$seen$id "
    printf '%s\t%s\n' "$id" "$f"
  done
}

# --- credential guard -------------------------------------------------------

CRED_RE='(glpat-[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|sk-ant-[A-Za-z0-9_-]{10,}|sk-[A-Za-z0-9]{32,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|[Aa]uthorization:[[:space:]]*(Bearer|Basic)[[:space:]]+[A-Za-z0-9._~+/=-]{12,}|://[^/[:space:]@]+:[^/[:space:]@]+@|(password|passwd|secret|token|api[_-]?key)[A-Za-z_-]*[[:space:]]*=[[:space:]]*[^[:space:]]{8,})'

# --- commands ---------------------------------------------------------------

cmd_get() {
  local key=${1:-} v
  [ -n "$key" ] || die 2 "get needs a key"
  case "$key" in
    ack_limit_minutes) limit ack_limit_minutes 15 ;;
    silence_limit_minutes) limit silence_limit_minutes 120 ;;
    poll_interval_seconds) limit poll_interval_seconds 60 ;;
    enabled)
      if [ -f "$CONF" ]; then
        v=$(cfg enabled)
        printf '%s\n' "${v:-1}"
      else
        echo 0
      fi
      ;;
    role|remote|pair|pairs)
      v=$(cfg "$key")
      [ -n "$v" ] || exit 1
      printf '%s\n' "$v"
      ;;
    *) die 2 "unknown key '$key'" ;;
  esac
}

write_conf() {  # <enabled> <role> <remote> <pair-or-pairs> <limit-lines>
  local tmp
  mkdir -p "$CONFIG"
  tmp=$(mktemp "$CONFIG/.gitbus.XXXXXX")
  {
    echo "# Git message bus. Written by bus-transports/git.sh enable and disable."
    echo "enabled=$1"
    echo "role=$2"
    echo "remote=$3"
    if [ "$2" = client ]; then echo "pair=$4"; else echo "pairs=$4"; fi
    [ -z "$5" ] || printf '%s\n' "$5"
  } > "$tmp"
  mv -f "$tmp" "$CONF"
}

cmd_enable() {
  local role="" remote="" pair="" pairs="" lines="" p
  if [ "$#" -eq 0 ]; then
    [ -f "$CONF" ] || die 2 "enable needs --role, --remote and --pair or --pairs"
    load_conf
    # Keep every setting, including the limits; only the switch changes.
    local tmp
    tmp=$(mktemp "$CONFIG/.gitbus.XXXXXX")
    { grep -v '^[[:space:]]*enabled[[:space:]]*=' "$CONF" || true; echo "enabled=1"; } > "$tmp"
    mv -f "$tmp" "$CONF"
    echo "enabled"
    return 0
  fi
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || die 2 "$1 needs a value"
    case "$1" in
      --role) role=$2 ;;
      --remote) remote=$2 ;;
      --pair) pair=$2 ;;
      --pairs) pairs=$2 ;;
      --ack-limit-minutes) lines="$lines${lines:+$'\n'}ack_limit_minutes=$2" ;;
      --silence-limit-minutes) lines="$lines${lines:+$'\n'}silence_limit_minutes=$2" ;;
      --poll-interval-seconds) lines="$lines${lines:+$'\n'}poll_interval_seconds=$2" ;;
      *) die 2 "unknown enable option '$1'" ;;
    esac
    shift 2
  done
  case "$role" in
    client)
      [ -z "$pairs" ] || die 2 "a client takes --pair, not --pairs"
      valid_name "$pair" || die 2 "a client needs a valid --pair (lowercase letters, digits, hyphens)"
      ;;
    server)
      [ -z "$pair" ] || die 2 "a server takes --pairs, not --pair"
      [ -n "$pairs" ] || die 2 "a server needs --pairs"
      for p in $(printf '%s' "$pairs" | tr ',' ' '); do
        valid_name "$p" || die 2 "invalid pair name '$p'"
      done
      pair=$pairs
      ;;
    *) die 2 "--role must be client or server" ;;
  esac
  [ -n "$remote" ] || die 2 "enable needs --remote"
  # A credential in the remote URL would be stored in the config and in the bus
  # clone; ssh keys or a credential helper carry the login instead.
  if printf '%s\n' "$remote" | grep -Eq '://[^/@]*:[^/@]*@'; then
    die 3 "the remote must not embed a password or token"
  fi
  write_conf 1 "$role" "$remote" "$pair" "$lines"
  # Validate what was written (limits included) so a typo fails now.
  load_conf
  limit ack_limit_minutes 15 >/dev/null
  limit silence_limit_minutes 120 >/dev/null
  limit poll_interval_seconds 60 >/dev/null
  echo "enabled role=$role"
}

open_ids() {
  local f
  [ -d "$GB_STATE/open" ] || return 0
  for f in "$GB_STATE"/open/*; do
    [ -f "$f" ] || continue
    basename "$f"
  done
}

cmd_disable() {
  local abandon=0 n tmp
  [ "${1:-}" != --abandon ] || { abandon=1; shift; }
  [ "$#" -eq 0 ] || die 2 "unknown disable option '$1'"
  if [ ! -f "$CONF" ]; then
    echo "already off"
    return 0
  fi
  [ "$abandon" -eq 0 ] || rm -rf "$GB_STATE/open"
  n=$(open_ids | wc -l | tr -d ' ')
  if [ "$n" -eq 0 ]; then
    rm -f "$CONF"
    echo "disabled: config removed"
    return 0
  fi
  # Open tasks keep the home reading its inbound branch; only new tasks stop.
  tmp=$(mktemp "$CONFIG/.gitbus.XXXXXX")
  { grep -v '^[[:space:]]*enabled[[:space:]]*=' "$CONF" || true; echo "enabled=0"; } > "$tmp"
  mv -f "$tmp" "$CONF"
  echo "disabled: $n open task(s), still reading until they end"
}

cmd_send() {
  local kind="" re="-" id="" pair="" dir="" body="" body_file="" have_body=0
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || die 2 "$1 needs a value"
    case "$1" in
      --kind) kind=$2 ;;
      --re) re=$2 ;;
      --id) id=$2 ;;
      --pair) pair=$2 ;;
      --dir) dir=$2 ;;
      --body) body=$2; have_body=1 ;;
      --body-file) body_file=$2; have_body=1 ;;
      *) die 2 "unknown send option '$1'" ;;
    esac
    shift 2
  done
  need_conf
  # Every refusal below happens before the clone is touched, so a refused send
  # can never reach git push.
  [ -n "$kind" ] || die 2 "send needs --kind"
  is_kind "$kind" || die 3 "kind must be one of: $KINDS"
  [ "$re" = - ] || valid_name "$re" || die 3 "--re must be a task id or -"
  [ -z "$id" ] || valid_name "$id" || die 3 "--id must be lowercase letters, digits and hyphens"
  local want have
  want=$(writes_dir)
  have=${dir:-$want}
  [ "$have" = "$want" ] || die 3 "role $ROLE writes only <pair>/$want branches, not <pair>/$have"
  if [ "$ROLE" = client ]; then
    [ -z "$pair" ] || [ "$pair" = "$PAIR" ] || die 3 "this client belongs to pair $PAIR, not $pair"
    pair=$PAIR
  else
    [ -n "$pair" ] || die 2 "a server must pass --pair"
    case " $PAIRS " in *" $pair "*) ;; *) die 3 "pair $pair is not in this server's pairs" ;; esac
  fi
  if [ "$kind" = task ] && [ "$ENABLED" -eq 0 ]; then
    die 3 "gitbus is disabled: no new task is sent"
  fi
  if [ -n "$body_file" ]; then
    if [ "$body_file" = - ]; then body=$(cat); else body=$(cat "$body_file") || die 2 "cannot read $body_file"; fi
  fi
  [ "$have_body" -eq 1 ] || body=
  [ "${#body}" -le "$MAX_BODY" ] || die 3 "the message body is over $MAX_BODY bytes: reference code and data, do not paste them"
  if printf '%s\n' "$body" | grep -Eq "$CRED_RE"; then
    die 3 "the message body looks like it holds a credential or token"
  fi
  [ -n "$id" ] || id=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')

  local branch="$pair/$want" ref name utc tree blob parent commit idx now
  ref="refs/heads/$branch"
  ensure_clone
  # Best-effort catch-up so a clone that lost its local branch resumes the
  # remote one. A failed fetch is no reason to refuse a queued send.
  fetch_scoped 2>/dev/null || true
  if ! g rev-parse -q --verify "$ref" >/dev/null &&
    g rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
    g update-ref "$ref" "refs/remotes/origin/$branch"
  fi
  name=$(g ls-tree -r --name-only "$ref" -- msg/ 2>/dev/null | grep -E -- "-$id\\.md\$" | head -n1 || true)
  if [ -n "$name" ]; then
    # The id is already committed here: this is a retry, not a second message.
    [ "$(front "$ref" "$name" kind)" = "$kind" ] || die 3 "id $id already exists with another kind"
  else
    now=$(date +%s)
    utc=$(date -u +%Y%m%dT%H%M%SZ)
    name="msg/$utc-$id.md"
    idx=$(mktemp "${TMPDIR:-/tmp}/fm-gitbus-idx.XXXXXX")
    rm -f "$idx"
    parent=$(g rev-parse -q --verify "$ref" || true)
    if [ -n "$parent" ]; then
      GIT_INDEX_FILE=$idx g read-tree "$parent"
    fi
    blob=$(printf -- '---\nid: %s\nkind: %s\nre: %s\n---\n\n%s\n' "$id" "$kind" "$re" "$body" | g hash-object -w --stdin)
    GIT_INDEX_FILE=$idx g update-index --add --cacheinfo "100644,$blob,$name"
    tree=$(GIT_INDEX_FILE=$idx g write-tree)
    rm -f "$idx"
    # The caller's git identity is used when there is one; the bus clone needs a
    # fallback so a fresh host can still commit.
    if [ -z "$(g config user.email || true)" ]; then
      commit=$(GIT_AUTHOR_NAME=fm-gitbus GIT_AUTHOR_EMAIL=fm-gitbus@localhost \
        GIT_COMMITTER_NAME=fm-gitbus GIT_COMMITTER_EMAIL=fm-gitbus@localhost \
        g commit-tree "$tree" ${parent:+-p "$parent"} -m "bus: $kind $id")
    else
      commit=$(g commit-tree "$tree" ${parent:+-p "$parent"} -m "bus: $kind $id")
    fi
    g update-ref "$ref" "$commit" "${parent:-$(printf '0%.0s' $(seq 1 40))}"
    if [ "$kind" = task ]; then
      mkdir -p "$GB_STATE/open"
      printf '%s\n' "$now" > "$GB_STATE/open/$id"
    fi
  fi
  if net push -q origin "$ref:$ref" 2>/dev/null; then
    echo "delivered $id $branch"
    return 0
  fi
  echo "fm-gitbus: not delivered: message $id is queued on $branch; retry with: bus-transports/git.sh send --kind $kind --id $id" >&2
  return 4
}

flush_queued() {  # best effort: push each write branch that is ahead of the remote
  local b ref
  for b in $(read_pairs_dir "$(writes_dir)"); do
    ref="refs/heads/$b"
    g rev-parse -q --verify "$ref" >/dev/null || continue
    [ "$(g rev-parse "$ref")" != "$(g rev-parse -q --verify "refs/remotes/origin/$b" || true)" ] || continue
    net push -q origin "$ref:$ref" 2>/dev/null || true
  done
}

cmd_poll() {
  [ "$#" -eq 0 ] || die 2 "poll takes no argument"
  [ -f "$CONF" ] || return 0
  load_conf
  if [ "$ENABLED" -eq 0 ] && [ -z "$(open_ids)" ]; then
    return 0
  fi
  ensure_clone
  fetch_scoped 2>/dev/null || die 4 "fetch of $REMOTE failed"
  flush_queued
  local b id f tip kind re epoch fid
  for b in $(read_pairs_dir "$(reads_dir)"); do
    tip=$(g rev-parse -q --verify "refs/remotes/origin/$b^{commit}") || continue
    unhandled "$b" | while IFS="$(printf '\t')" read -r id f; do
      kind=$(front "$tip" "$f" kind)
      re=$(front "$tip" "$f" re)
      fid=$(front "$tip" "$f" id)
      if [ "$fid" != "$id" ] || ! is_kind "$kind" || ! { [ "$re" = - ] || valid_name "$re"; }; then
        kind=invalid
        re=-
      fi
      epoch=$(commit_epoch "$tip" "$f")
      printf '%s\t%s\t%s\t%s\t%s\n' "$b" "$id" "$kind" "$re" "$epoch"
    done
  done
}

cmd_ack() {
  local id=${1:-} b tip f hit="" kind re
  [ "$#" -eq 1 ] || die 2 "ack needs one id"
  valid_name "$id" || die 2 "invalid id"
  need_conf
  ensure_clone
  if ! handled "$id"; then
    for b in $(read_pairs_dir "$(reads_dir)"); do
      tip=$(g rev-parse -q --verify "refs/remotes/origin/$b^{commit}") || continue
      f=$(g ls-tree -r --name-only "$tip" -- msg/ | grep -E -- "-$id\\.md\$" | head -n1 || true)
      if [ -n "$f" ]; then hit=$b; break; fi
    done
    [ -n "$hit" ] || die 2 "no message $id on the branches this home reads"
    kind=$(front "refs/remotes/origin/$hit" "$f" kind)
    re=$(front "refs/remotes/origin/$hit" "$f" re)
    mkdir -p "$GB_STATE"
    printf '%s\n' "$id" >> "$GB_STATE/handled.ids"
    # The terminal message of a task ends the task.
    case "$kind" in
      done|failed) [ "$re" = - ] || rm -f "$GB_STATE/open/$re" ;;
    esac
  fi
  # The last handled commit moves to a branch tip only when nothing on that
  # branch is left unhandled, so no unseen message is ever skipped.
  for b in $(read_pairs_dir "$(reads_dir)"); do
    tip=$(g rev-parse -q --verify "refs/remotes/origin/$b^{commit}") || continue
    if [ -z "$(unhandled "$b")" ]; then
      mkdir -p "$GB_STATE/marker"
      printf '%s\n' "$tip" > "$(marker_file "$b")"
    fi
  done
}

cmd_open_tasks() {
  [ -f "$CONF" ] || return 0
  load_conf
  [ -f "$CLONE/HEAD" ] || [ -z "$(open_ids)" ] || true
  local id sent ref f k first last e hits
  ref="refs/remotes/origin/$PAIR/out"
  for id in $(open_ids); do
    sent=$(cat "$GB_STATE/open/$id")
    printf '%s\t%s\n' "$sent" "$id"
  done | LC_ALL=C sort -n | while IFS="$(printf '\t')" read -r sent id; do
    first=- last=-
    if [ -f "$CLONE/HEAD" ] && g rev-parse -q --verify "$ref" >/dev/null; then
      # git grep finds candidates cheaply; the front matter decides, so a body
      # line that merely looks like "re: <id>" counts for nothing.
      hits=$(g grep -l -E "^re: $id\$" "$ref" -- msg/ 2>/dev/null | sed "s|^$ref:||" || true)
      for f in $hits; do
        [ "$(front "$ref" "$f" re)" = "$id" ] || continue
        k=$(front "$ref" "$f" kind)
        e=$(commit_epoch "$ref" "$f")
        if [ "$k" = ack ]; then
          if [ "$first" = - ] || [ "$e" -lt "$first" ]; then first=$e; fi
        elif is_kind "$k"; then
          if [ "$last" = - ] || [ "$e" -gt "$last" ]; then last=$e; fi
        fi
      done
    fi
    printf '%s\t%s\t%s\t%s\n' "$id" "$sent" "$first" "$last"
  done
}


# --- procevent: the monitoring source ----------------------------------------
# The whole source runs in a subshell, so its helper names (usage, die, cmd_*)
# never replace this script's own. bin/fm-procevent-git.sh forwards here; the
# adapter name "git" means this transport.
pe_main() (
  set +e
  CONFIG_DIR="$CONFIG"
  GITBUS_CONFIG="$CONF"
  # FM_GITBUS_BIN is a test seam: the suite swaps the sibling reads for a stub.
  GITBUS="${FM_GITBUS_BIN:-$SCRIPT_DIR/git.sh}"
  ANNOUNCED="$STATE/.gitbus-announced"

  SOURCE_ID=git
  # Defaults of the shared contract with bin/bus-transports/git.sh; they only apply when
  # `get` prints something unusable.
  DEFAULT_INTERVAL=60
  DEFAULT_ACK_LIMIT=15
  DEFAULT_SILENCE_LIMIT=120
  # Sleep while config/gitbus is absent. Long, because nothing is waiting for it.
  IDLE_SECONDS=30
  # A git fetch can hang on a dead network. Bound every read so one hang cannot
  # stop the timers.
  READ_BOUND=30
  # Consecutive failed rounds before the source reports the bus as unreadable.
  MAX_READ_FAILURES=3

  usage() {
    awk '
      NR == 1 { next }
      /^#/ { sub(/^# ?/, ""); print; next }
      { exit }
    ' "${BASH_SOURCE[0]}"
    exit 2
  }
  die() { printf 'error: %s\n' "$1" >&2; exit 1; }

  positive_int() { case "${1-}" in ''|*[!0-9]*|0) return 1 ;; *) return 0 ;; esac }

  positive_number() {
    case "${1-}" in
      ''|*[!0-9.]*|*.*.*|.|*.) return 1 ;;
    esac
    [ "${1#*[1-9]}" != "$1" ]
  }

  # gitbus <args...>: one bounded call into the sibling command.
  gitbus() { fm_run_timed "$READ_BOUND" "$GITBUS" "$@" </dev/null; }

  # config_value <key> <default> <validator>
  config_value() {
    local v
    v=$(gitbus get "$1" 2>/dev/null) || v=
    if "$3" "$v"; then printf '%s\n' "$v"; else printf '%s\n' "$2"; fi
  }

  # message_events <poll-output>: "<key>\t<event line>" per well-formed message.
  # A line that is not exactly five fields with a numeric epoch is dropped, so a
  # bug in the sibling cannot inject a free-form line into the wake.
  message_events() {
    printf '%s\n' "$1" | awk -F'\t' -v OFS='\t' '
      NF == 5 && $5 ~ /^[0-9]+$/ {
        for (i = 1; i <= 4; i++) gsub("[^A-Za-z0-9._/@:+=-]", "_", $i)
        if ($4 == "") $4 = "-"
        print "m:" $1 ":" $2, "message", $1, $2, $3, $4, $5
      }'
  }

  # timer_events <open-tasks-output> <now> <ack-limit-min> <silence-limit-min>
  # A task with no ack is judged from its send time. An acked task is judged from
  # its newest status, or from its ack when it has sent none yet, so a status
  # resets the clock and a later silence is a new event.
  timer_events() {
    printf '%s\n' "$1" | awk -F'\t' -v OFS='\t' -v now="$2" -v al="$3" -v sl="$4" '
      NF == 4 && $2 ~ /^[0-9]+$/ {
        t = $1
        gsub("[^A-Za-z0-9._/@:+=-]", "_", t)
        if ($3 == "-") {
          if (now - $2 >= al * 60) print "t:no-ack:" t ":" $2, "no-ack", t, $2, al
        } else if ($3 ~ /^[0-9]+$/) {
          base = $3 + 0
          if ($4 ~ /^[0-9]+$/ && $4 + 0 > base) base = $4 + 0
          if (now - base >= sl * 60) print "t:silent:" t ":" base, "silent", t, base, sl
        }
      }'
  }

  # record_write <keys>: replace the announced record, atomically and privately.
  record_write() {
    local tmp
    mkdir -p "$STATE" || return 1
    tmp=$(umask 077; mktemp "$ANNOUNCED.XXXXXX") || return 1
    if printf '%s' "${1:+$1$'\n'}" > "$tmp"; then
      mv -f -- "$tmp" "$ANNOUNCED" && return 0
    fi
    rm -f -- "$tmp"
    return 1
  }

  cmd_poll() {
    [ "$#" -eq 0 ] || usage
    local interval ack_limit silence_limit now msgs tasks read_ok fails=0
    local events keys announced new_keys fresh
    while :; do
      # While no config/gitbus exists the home is not on the bus, so nothing is called.
      if [ ! -f "$GITBUS_CONFIG" ]; then
        sleep "$IDLE_SECONDS"
        continue
      fi
      interval=$(config_value poll_interval_seconds "$DEFAULT_INTERVAL" positive_number)
      ack_limit=$(config_value ack_limit_minutes "$DEFAULT_ACK_LIMIT" positive_int)
      silence_limit=$(config_value silence_limit_minutes "$DEFAULT_SILENCE_LIMIT" positive_int)
      now=$(date +%s)

      read_ok=1
      msgs=$(gitbus poll) || { read_ok=0; msgs=; }
      tasks=$(gitbus open-tasks) || { read_ok=0; tasks=; }
      if [ "$read_ok" -eq 1 ]; then fails=0; else fails=$((fails + 1)); fi

      events=$(
        message_events "$msgs"
        timer_events "$tasks" "$now" "$ack_limit" "$silence_limit"
        [ "$fails" -lt "$MAX_READ_FAILURES" ] || printf 'e:read-failed\tread-failed\t%s\n' "$fails"
      )
      keys=$(printf '%s\n' "$events" | awk -F'\t' 'NF { print $1 }' | sort -u)
      announced=$(cat "$ANNOUNCED" 2>/dev/null || true)

      # An event is new when its key was not announced before. The awk reads the
      # record first, then the events, and prints the unseen events without the key.
      fresh=$(awk -F'\t' -v OFS='\t' '
        NR == FNR { seen[$0] = 1; next }
        NF && !($1 in seen) { $1 = ""; sub(/^\t/, ""); print }
      ' <(printf '%s\n' "$announced") <(printf '%s\n' "$events"))

      # Keep every key still true. After a failed read the sub-reads that did not
      # run say nothing about their events, so the old record is kept whole.
      if [ "$read_ok" -eq 1 ]; then
        new_keys=$keys
      else
        new_keys=$(printf '%s\n%s\n' "$announced" "$keys" | awk 'NF' | sort -u)
      fi

      if [ -n "$fresh" ]; then
        printf 'git: %s\n' "$SOURCE_ID"
        printf 'at: %s\n' "$now"
        printf '%s\n' "$fresh"
        record_write "$new_keys" || true
        exit 0
      fi
      # Nothing new to announce, but keys that stopped being true still go.
      [ "$new_keys" = "$announced" ] || record_write "$new_keys" || true
      sleep "$interval"
    done
  }

  cmd_arm() {
    [ "$#" -eq 0 ] || usage
    if [ ! -f "$GITBUS_CONFIG" ]; then
      printf 'off: no config/gitbus\n'
      return 0
    fi
    "$SCRIPT_DIR/../fm-procevent.sh" register git "$SOURCE_ID" \
      -- "$SCRIPT_DIR/../fm-procevent-git.sh" poll || exit 1
    printf 'armed: %s\n' "$SOURCE_ID"
  }

  cmd_classify() {
    local file=${1-}
    [ -n "$file" ] || usage
    [ -f "$file" ] || die "result file does not exist: $file"
    awk -F'\t' '
      $1 == "no-ack" || $1 == "silent" { blocker = 1 }
      $1 == "message" { message = 1 }
      $1 == "read-failed" { error = 1 }
      END { print blocker ? "blocker" : message ? "message" : error ? "error" : "unknown" }
    ' "$file"
  }

  case "${1-}" in
    arm)       shift; cmd_arm "$@" ;;
    poll)      shift; cmd_poll "$@" ;;
    classify)  shift; cmd_classify "$@" ;;
    terminal)  shift; [ "$#" -eq 1 ] || usage; exit 1 ;;
    source-id) shift; [ "$#" -eq 0 ] || usage; printf '%s\n' "$SOURCE_ID" ;;
    retire)    shift; [ "$#" -eq 0 ] || usage; "$SCRIPT_DIR/../fm-procevent.sh" retire "$SOURCE_ID" ;;
    ''|-h|--help|help) usage ;;
    *) die "unknown command: $1" ;;
  esac
)

[ "$#" -gt 0 ] || { usage; exit 2; }
cmd=$1
shift
case "$cmd" in
  -h|--help|help) usage ;;
  enable) cmd_enable "$@" ;;
  disable) cmd_disable "$@" ;;
  send) cmd_send "$@" ;;
  poll) cmd_poll "$@" ;;
  ack) cmd_ack "$@" ;;
  open-tasks) cmd_open_tasks "$@" ;;
  get) cmd_get "$@" ;;
  procevent) pe_main "$@" ;;
  *) echo "fm-gitbus: unknown command '$cmd'" >&2; usage >&2; exit 2 ;;
esac
