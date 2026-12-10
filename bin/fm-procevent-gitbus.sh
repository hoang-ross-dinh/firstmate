#!/usr/bin/env bash
# Git message bus process-event adapter.
#
# Usage:
#   fm-procevent-gitbus.sh arm
#   fm-procevent-gitbus.sh poll
#   fm-procevent-gitbus.sh classify <result-file>
#   fm-procevent-gitbus.sh terminal <result-file>
#   fm-procevent-gitbus.sh source-id
#   fm-procevent-gitbus.sh retire
#
# arm        Register the one `gitbus` source through bin/fm-procevent.sh. A
#            home with no config/gitbus is not on the bus, so arm registers
#            nothing and prints `off`. A home arms once and keeps the source:
#            the poll below idles while config/gitbus is absent.
# poll       The blocking child the generic runner executes; never run this
#            directly in a conversational turn. It loops at the configured poll
#            interval. Each round it reads `bin/fm-gitbus.sh poll` (new
#            messages) and `bin/fm-gitbus.sh open-tasks` (the sent tasks that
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
#   message   <branch> <id> <kind> <re> <epoch>   a new message; handle it, then run `fm-gitbus.sh ack <id>`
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
# `fm-gitbus.sh poll`, because the source never acks.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG_DIR="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
GITBUS_CONFIG="$CONFIG_DIR/gitbus"
GITBUS="$SCRIPT_DIR/fm-gitbus.sh"
ANNOUNCED="$STATE/.gitbus-announced"

# shellcheck source=bin/fm-timeout-lib.sh
. "$SCRIPT_DIR/fm-timeout-lib.sh"

SOURCE_ID=gitbus
# Defaults of the shared contract with bin/fm-gitbus.sh; they only apply when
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
      printf 'gitbus: %s\n' "$SOURCE_ID"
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
  "$SCRIPT_DIR/fm-procevent.sh" register gitbus "$SOURCE_ID" \
    -- "$SCRIPT_DIR/fm-procevent-gitbus.sh" poll || exit 1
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
  retire)    shift; [ "$#" -eq 0 ] || usage; "$SCRIPT_DIR/fm-procevent.sh" retire "$SOURCE_ID" ;;
  ''|-h|--help|help) usage ;;
  *) die "unknown command: $1" ;;
esac
