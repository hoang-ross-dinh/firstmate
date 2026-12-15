#!/usr/bin/env bash
# shellcheck disable=SC2034 # The FM_BOARD_* values are output globals read by sourcing callers.
# fm-board-owner-lib.sh - which recap file and item key hold a task's board entry.
#
# Sourced by bin/fm-tasks-axi.sh (add) and bin/fm-captain-hold.sh (hold), which
# both enforce the strict board rule when a task is created or held. The board is
# owned by the main home: a main home's task is keyed by its bare id in its own
# $DATA/recap.json, and a local secondmate's task is keyed "<mate>:<id>" in its
# parent home's recap file, the way bin/fm-recap-publish.sh collects it.
#
# fm_board_owner_resolve <home> <task-id>
#   Sets FM_BOARD_HOME (the home whose recap file holds the entry), FM_BOARD_KEY,
#   and FM_BOARD_RECAP. Returns 1 and sets FM_BOARD_ERROR when no local board
#   owner can be found: an unusable identity marker, a missing parent binding,
#   or a remote mate whose parent's recap file is on another host.
# fm_board_item <args...>
#   Runs bin/fm-board-item.sh on that recap file as the owning home, so the
#   strict check and the key form match what publish judges.
#
# No side effects on source.

_FM_BOARD_OWNER_DIR="$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)"
# shellcheck source=bin/fm-parent-channel-lib.sh
. "$_FM_BOARD_OWNER_DIR/fm-parent-channel-lib.sh"

FM_BOARD_HOME=
FM_BOARD_KEY=
FM_BOARD_RECAP=
FM_BOARD_ERROR=

# Home overrides that name the calling home's own directories. They must not
# follow the call into a parent home, which has its own data and config.
_fm_board_home_env() {  # <command args...>; runs with the owning home's env
  if [ "$FM_BOARD_HOME" = "${FM_HOME:-}" ]; then
    "$@"
  else
    env -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_STATE_OVERRIDE \
      FM_HOME="$FM_BOARD_HOME" "$@"
  fi
}

fm_board_owner_resolve() {  # <home> <task-id>
  local home=$1 id=$2 mate rc=0
  FM_BOARD_HOME=$home
  FM_BOARD_KEY=$id
  FM_BOARD_RECAP=
  FM_BOARD_ERROR=
  mate=$(fm_parent_channel_home_id "$home") || rc=$?
  case "$rc" in
    0)
      fm_secondmate_parent_record_parse "$home/.fm-secondmate-parent" \
        || { FM_BOARD_ERROR="the parent binding of this secondmate home is missing or unreadable"; return 1; }
      [ "$FM_SECONDMATE_PARENT_ROUTE" = local ] \
        || { FM_BOARD_ERROR="the board is owned by the parent home on another host, so this home cannot write its entry"; return 1; }
      FM_BOARD_HOME=$FM_SECONDMATE_PARENT_HOME
      FM_BOARD_KEY="$mate:$id"
      ;;
    1) ;;
    *) FM_BOARD_ERROR="the .fm-secondmate-home marker of this home is unusable"; return 1 ;;
  esac
  FM_BOARD_RECAP=$(_fm_board_home_env "$_FM_BOARD_OWNER_DIR/fm-recap-publish.sh" recap-path) \
    || { FM_BOARD_ERROR="cannot resolve the recap file of $FM_BOARD_HOME"; return 1; }
}

fm_board_item() {  # <fm-board-item.sh args after the recap path>
  _fm_board_home_env "$_FM_BOARD_OWNER_DIR/fm-board-item.sh" "$FM_BOARD_RECAP" "$@"
}
