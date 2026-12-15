#!/usr/bin/env bash
# fm-tasks-axi.sh - run tasks-axi against THIS home's backlog from any working directory.
#
# Usage: fm-tasks-axi.sh [<tasks-axi command> [args...]]
#        fm-tasks-axi.sh --help
#
# Every routine firstmate backlog read or mutation goes through this command
# rather than a bare `tasks-axi`; `fm-tasks-axi.sh <command> --help` prints
# tasks-axi's own help. Arguments reach tasks-axi as given, apart from one
# rewrite that keeps file arguments meaning what the caller meant: a relative
# value of `--to` or any `--*-file` flag (`--body-file`, `--relation-file`, ...)
# is made absolute against the caller's working directory, because tasks-axi
# starts from the backlog root instead. `--report` stays as given: tasks-axi
# stores it verbatim as a link, which lifecycle transitions record relative to
# that same root.
#
# `show` (including `view`) and `list` decode stored captain-hold reasons
# through bin/fm-hold-reason-lib.sh, which owns the field-only decoding contract.
# Decoded reasons use quoted strings so embedded line breaks remain intact.
#
# Why it exists: a bare `tasks-axi` resolves the tracked `.tasks.toml` paths
# against its working directory, so from the code root it forks the queue
# whenever the home lives elsewhere; docs/configuration.md ("Backlog backend")
# owns that rationale.
#
# Addressing is bin/fm-backlog-transition-lib.sh's fm_backlog_tasks_axi_addressing,
# the same resolution the lifecycle transitions use: tasks-axi runs from the
# configured data directory's parent, so that home's own `.tasks.toml` (or
# tasks-axi's built-in defaults, which keep the archive beside the backlog)
# supplies the adapter, done_keep, and the archive path; a markdown backlog is
# additionally pinned to `<data>/backlog.md` through TASKS_AXI_FILE. The
# environment carries the pin rather than a trailing --file so the no-command
# dashboard works too. A configured non-markdown adapter is addressed by that
# root alone, so an inherited TASKS_AXI_FILE is cleared for it.
#
# The data directory is FM_DATA_OVERRIDE, else $FM_HOME/data, else the code
# root's data/ (FM_HOME unset keeps the single-home layout unchanged).
#
# Refusals (exit 2, nothing run):
#   - tasks-axi missing from PATH;
#   - a caller-supplied --file, because this command owns the addressing and
#     tasks-axi would silently let the last --file win;
#   - `add` (or its `create` alias) with --start, so neither spelling places a
#     row In flight without the dispatch artifacts bin/fm-spawn.sh creates -
#     the task record, status file, and inbox that go with the row - which such
#     a row would lack, counting as live work nobody is doing that nothing
#     later would notice (`start <id>` stays a documented direct transition);
#   - a data directory that cannot be resolved, or whose backend configuration
#     cannot be read (bin/fm-tasks-axi-lib.sh owns that diagnostic);
#   - a markdown `<data>/backlog.md` that is itself a symlink, because the
#     first write would replace the link with a private copy, exactly the fork
#     this command exists to prevent. Lifecycle transitions refuse the same file.
# THE STRICT BOARD RULE. While config/board-item-rule-strict exists (see
# bin/fm-recap-publish.sh), `add` (or `create`) also writes the item's Fleet Recap
# board entry in the same step, so no item reaches the board without its text.
# It takes the board text as flags that tasks-axi itself does not know, with the
# names bin/fm-board-item.sh uses:
#   --summary <text>   required, 40 to 600 characters
#   --problem <text>   required, 40 to 600 characters
#   --context <text>   required, 40 to 600 characters
#   --theme <T>        optional, 1 to 16 characters, default the task id cut to 16
#   --option term=..,means=..[,next=..]   optional, repeatable
# A missing or short value is refused before anything is written, naming the flag
# (exit 2). The entry is written through `fm-board-item.sh --new ... --no-publish`
# into the recap file of the home that owns the board: this home's own, or, for a
# local secondmate home, the parent home's, under the key "<mate>:<id>"
# (bin/fm-board-owner-lib.sh). A remote secondmate home cannot reach that file, so
# its `add` is refused. When the entry cannot be written, the new row is removed
# with `tasks-axi rm` so no half-created item stays, and the exit status is 1.
# With --mint the id is read from tasks-axi's --json result, so the result is
# printed as JSON. While the rule is off the flags are not consumed and
# the command behaves exactly as without this section.
#
# Otherwise the exit status is tasks-axi's own, unless decoding a read fails;
# in that case the decoder's nonzero status is returned.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
# shellcheck source=bin/fm-tasks-axi-lib.sh disable=SC1091
. "$SCRIPT_DIR/fm-tasks-axi-lib.sh"
# shellcheck source=bin/fm-backlog-transition-lib.sh disable=SC1091
. "$SCRIPT_DIR/fm-backlog-transition-lib.sh"
# shellcheck source=bin/fm-hold-reason-lib.sh disable=SC1091
. "$SCRIPT_DIR/fm-hold-reason-lib.sh"
# shellcheck source=bin/fm-board-owner-lib.sh disable=SC1091
. "$SCRIPT_DIR/fm-board-owner-lib.sh"

usage() {
  awk '
    NR == 1 { next }
    /^#/ { sub(/^# ?/, ""); print; next }
    { exit }
  ' "$0"
}

fail() {
  printf 'fm-tasks-axi: %s\n' "$*" >&2
  exit 2
}

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
esac

CALLER_DIR=$(pwd)

absolute_from_caller() {  # <path-value>
  case "$1" in
    ''|-|/*) printf '%s' "$1" ;;
    *) printf '%s/%s' "$CALLER_DIR" "$1" ;;
  esac
}

# The rule is read once, and only an add can be subject to it.
STRICT_ADD=0
case "${1:-}" in
  add|create) "$SCRIPT_DIR/fm-recap-publish.sh" strict-rule && STRICT_ADD=1 ;;
esac
B_SUMMARY=''; B_PROBLEM=''; B_CONTEXT=''; B_THEME=''
B_OPTIONS=()
board_flag_next=''
HAS_JSON=0
HAS_MINT=0

ARGS=()
path_value_next=0
for arg in "$@"; do
  if [ -n "$board_flag_next" ]; then
    case "$board_flag_next" in
      summary) B_SUMMARY=$arg ;;
      problem) B_PROBLEM=$arg ;;
      context) B_CONTEXT=$arg ;;
      theme) B_THEME=$arg ;;
      option) B_OPTIONS+=("$arg") ;;
    esac
    board_flag_next=''
    continue
  fi
  if [ "$STRICT_ADD" = 1 ]; then
    case "$arg" in
      --summary|--problem|--context|--theme|--option) board_flag_next=${arg#--}; continue ;;
      --summary=*) B_SUMMARY=${arg#*=}; continue ;;
      --problem=*) B_PROBLEM=${arg#*=}; continue ;;
      --context=*) B_CONTEXT=${arg#*=}; continue ;;
      --theme=*) B_THEME=${arg#*=}; continue ;;
      --option=*) B_OPTIONS+=("${arg#*=}"); continue ;;
      --json) HAS_JSON=1 ;;
      --mint) HAS_MINT=1 ;;
    esac
  fi
  if [ "$path_value_next" = 1 ]; then
    ARGS+=("$(absolute_from_caller "$arg")")
    path_value_next=0
    continue
  fi
  case "$arg" in
    --file|--file=*)
      fail "this command always addresses this home's backlog at $DATA; drop --file, or run tasks-axi directly for another backlog"
      ;;
    --start)
      case "${1:-}" in
        add|create)
          fail "add --start would place a row In flight with no dispatch record; add it Queued and let bin/fm-spawn.sh start it"
          ;;
      esac
      ARGS+=("$arg")
      ;;
    --to|--*-file)
      ARGS+=("$arg")
      path_value_next=1
      ;;
    --to=*|--*-file=*)
      ARGS+=("${arg%%=*}=$(absolute_from_caller "${arg#*=}")")
      ;;
    *)
      ARGS+=("$arg")
      ;;
  esac
done

command -v tasks-axi >/dev/null 2>&1 || fail "tasks-axi is not on PATH; run bin/fm-bootstrap.sh for the install command"

FM_BACKLOG_TRANSITION_ERROR=
if ! fm_backlog_tasks_axi_addressing "$DATA"; then
  fail "${FM_BACKLOG_TRANSITION_ERROR:-data directory cannot be resolved: $DATA}"
fi

if [ -n "$FM_BACKLOG_AXI_FILE" ]; then
  if [ -L "$FM_BACKLOG_AXI_FILE" ]; then
    fail "$FM_BACKLOG_AXI_FILE is a symlink; a tasks-axi write would replace it with a regular file and fork the backlog - make it this home's real file"
  fi
  export TASKS_AXI_FILE="$FM_BACKLOG_AXI_FILE"
else
  unset TASKS_AXI_FILE
fi

cd "$FM_BACKLOG_AXI_ROOT" || fail "cannot enter the backlog root $FM_BACKLOG_AXI_ROOT"

# The strict add. Everything the board entry needs is checked first, so the usual
# refusal costs nothing. Only an entry that fails afterwards rolls the row back.
chars() { jq -n --arg v "$1" '$v | length'; }  # jq counts characters, bash may count bytes

strict_add() {
  local flag value id out status=0 n
  [ -z "$board_flag_next" ] || fail "--$board_flag_next needs a value"
  for flag in summary problem context; do
    case $flag in summary) value=$B_SUMMARY ;; problem) value=$B_PROBLEM ;; *) value=$B_CONTEXT ;; esac
    [ -n "$value" ] || fail "the strict board rule is on: add needs --$flag <40 to 600 characters> for the board entry"
    n=$(chars "$value")
    { [ "$n" -ge 40 ] && [ "$n" -le 600 ]; } \
      || fail "the strict board rule is on: --$flag holds $n characters, it needs 40 to 600"
  done
  if [ "$HAS_MINT" = 1 ]; then
    id=''
    [ "$HAS_JSON" = 1 ] || ARGS+=(--json)
  else
    id=${ARGS[1]:-}
    [ -n "$id" ] || fail "add needs a task id"
  fi
  # The owner is resolved before the add, so a home without a local board stops here.
  fm_board_owner_resolve "$FM_HOME" "${id:-board-owner-probe}" || fail "$FM_BOARD_ERROR"

  out=$(tasks-axi "${ARGS[@]}") || status=$?
  if [ "$status" -ne 0 ]; then
    printf '%s\n' "$out"
    exit "$status"
  fi
  [ -n "$id" ] || id=$(jq -r '.task.id // empty' <<< "$out" 2>/dev/null)
  [ -n "$id" ] || fail "tasks-axi did not report the new task id, so no board entry was written"
  fm_board_owner_resolve "$FM_HOME" "$id" || fail "$FM_BOARD_ERROR"

  [ -n "$B_THEME" ] || B_THEME=$(printf '%.16s' "$id")
  local item=(--new "$FM_BOARD_KEY" --theme "$B_THEME" --summary "$B_SUMMARY" --problem "$B_PROBLEM"
    --context "$B_CONTEXT" --no-publish)
  for flag in ${B_OPTIONS[@]+"${B_OPTIONS[@]}"}; do item+=(--option "$flag"); done
  status=0
  err=$(fm_board_item "${item[@]}" 2>&1 >/dev/null) || status=$?
  if [ "$status" -ne 0 ]; then
    tasks-axi rm "$id" >/dev/null 2>&1 \
      && printf 'fm-tasks-axi: the board entry for %s failed, so the new row was removed:\n%s\n' "$id" "$err" >&2 \
      || printf 'fm-tasks-axi: the board entry for %s failed AND the new row could not be removed, remove it with: fm-tasks-axi.sh rm %s\n%s\n' "$id" "$id" "$err" >&2
    exit 1
  fi
  printf '%s\n' "$out"
  exit 0
}
[ "$STRICT_ADD" = 0 ] || strict_add

case "${1:-}" in
  show|view|list)
    set -o pipefail
    tasks-axi ${ARGS[@]+"${ARGS[@]}"} | fm_hold_reason_decode_stream
    exit $?
    ;;
esac
exec tasks-axi ${ARGS[@]+"${ARGS[@]}"}
