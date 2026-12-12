#!/usr/bin/env bash
# fm-box-recover.sh - bring the processes of a firstmate box back after a restart.
#
# Usage:
#   fm-box-recover.sh status          print "<name>: up|down" per process; exit 1 if any is down
#   fm-box-recover.sh start           start only the processes that are down; exit 1 if any stays down
#   fm-box-recover.sh units [--cron]  print systemd user unit text, or cron @reboot lines, that run `start` at boot
#   fm-box-recover.sh -h | --help
#
# Processes, in start order: session (the firstmate session), bus (fm-bus.sh
# serve), listener (fm-bus.sh listen), board (the Recap board) and forwards
# (the tailnet forwards of the bus and the board). The bus and the listener count
# as up while the systemd unit fm-bus@serve or fm-bus@listen is active, and start
# then launches nothing for them. docs/box-recovery.md owns the
# runbook and the config contract.
#
# Config: ${FM_HOME:-<repo root>}/config/box-recovery, or the file named by
# FM_BOX_RECOVER_CONF. One `<process>.check=<shell command>` or
# `<process>.start=<shell command>` per line, `#` starts a comment. A check
# command exits 0 when the process is up. The file is parsed, never sourced.
#
# The session and the board have no default start command: how the captain
# launches the harness and the board differs per box, so a box without that
# line reports the process as down and `start` names the missing line.
#
# Never exposes a port: a configured command that mentions funnel or an
# all-interfaces bind is refused before it runs.
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
FM_HOME=${FM_HOME:-$ROOT}
CONF=${FM_BOX_RECOVER_CONF:-$FM_HOME/config/box-recovery}
# Seconds to wait for a started process to report up. Tests set 0.
SETTLE=${FM_BOX_RECOVER_SETTLE:-10}
LOCK_DIR=${FM_BOX_RECOVER_LOCK:-${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/fm-box-recover.lock}

PROCS="session bus listener board forwards"

usage() {
  sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

die() {
  printf 'fm-box-recover: %s\n' "$*" >&2
  exit 2
}

# A systemd unit that runs the bus (docs/remote-message-bus-setup.md) owns the
# process, so the tmux session below is only the fallback for a box with no unit.
# `activating` counts as running: Restart=always spends the delay between two
# attempts in that state, and calling it down would start a second service on
# the same port. `systemctl is-active` queries the system manager, and a missing
# systemctl or an unknown unit prints nothing, which reads as not running.
unit_running() {  # <instance>: shell text, exit 0 while fm-bus@<instance> runs
  printf 'case $(systemctl is-active fm-bus@%s 2>/dev/null) in active|activating) true ;; *) false ;; esac' "$1"
}

# Defaults cover only what firstmate itself ships (bus, listener) and the
# Tailscale forwards. Each long-running process gets its own detached tmux
# session so a boot-time unit can exit while the process keeps running and an
# operator can attach to read its output.
default_cmd() {  # <process> <check|start>
  case "$1.$2" in
    session.check) echo 'tmux has-session -t =firstmate' ;;
    bus.check) echo "$(unit_running serve) || tmux has-session -t =fm-box-bus" ;;
    # The start command repeats the unit test: the unit can become active
    # between the check and this line, and it must still never launch a second one.
    bus.start) echo "$(unit_running serve) || tmux new-session -d -s fm-box-bus \"\$FM_ROOT/bin/fm-bus.sh\" serve" ;;
    listener.check) echo "$(unit_running listen) || tmux has-session -t =fm-box-listener" ;;
    listener.start) echo "$(unit_running listen) || tmux new-session -d -s fm-box-listener \"\$FM_ROOT/bin/fm-bus.sh\" listen" ;;
    board.check) echo 'exec 3<>/dev/tcp/127.0.0.1/3000' ;;
    # The forwards listen on the tailnet only: `tailscale serve`, never funnel.
    forwards.check) echo 'tailscale serve status | grep -Eq "(localhost|127.0.0.1):8443" && tailscale serve status | grep -Eq "(localhost|127.0.0.1):3000"' ;;
    forwards.start) echo 'tailscale serve --bg --tcp=443 tcp://localhost:8443 && tailscale serve --bg --tcp=3000 tcp://localhost:3000' ;;
  esac
}

# Last assignment wins, so an operator line overrides a default and a later
# line overrides an earlier one. Parsed with read, not sourced, so a stray
# line in the file cannot run code.
conf_cmd() {  # <process> <check|start>
  local key="$1.$2" line k v found=""
  [ -r "$CONF" ] || { default_cmd "$1" "$2"; return; }
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    k=${line%%=*}
    [ "$k" = "$line" ] && continue
    v=${line#*=}
    [ "$k" = "$key" ] && found=$v
  done < "$CONF"
  if [ -n "$found" ]; then printf '%s\n' "$found"; else default_cmd "$1" "$2"; fi
}

refuse_unsafe() {  # <process> <command>
  case "$2" in
    *[Ff]unnel*|*0.0.0.0*|*'[::]'*)
      die "$1: refused, the command would expose a port beyond the tailnet: $2" ;;
  esac
}

run_cmd() {  # <command>: run with the repo root and home exported
  FM_ROOT=$ROOT FM_HOME=$FM_HOME bash -c "$1" >/dev/null 2>&1
}

is_up() {  # <process>
  local cmd
  cmd=$(conf_cmd "$1" check)
  [ -n "$cmd" ] || return 1
  refuse_unsafe "$1" "$cmd"
  run_cmd "$cmd"
}

cmd_status() {
  local p down=0
  for p in $PROCS; do
    if is_up "$p"; then echo "$p: up"; else echo "$p: down"; down=1; fi
  done
  return $down
}

wait_up() {  # <process>
  local i=0
  while :; do
    is_up "$1" && return 0
    [ "$i" -ge "$SETTLE" ] && return 1
    sleep 1
    i=$((i + 1))
  done
}

cmd_start() {
  local p cmd failed=0
  # A boot unit and a cron line can fire together. A second start would see the
  # first one's process as down and launch it twice, so one start runs at a time.
  if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    if kill -0 "$(cat "$LOCK_DIR/pid" 2>/dev/null)" 2>/dev/null; then
      echo "another fm-box-recover start is running"; return 0
    fi
    # The owner died without cleaning up, for example after a power loss.
    rm -rf "$LOCK_DIR"; mkdir "$LOCK_DIR" 2>/dev/null || die "cannot take the lock $LOCK_DIR"
  fi
  echo $$ > "$LOCK_DIR/pid"
  trap 'rm -rf "$LOCK_DIR"' EXIT
  for p in $PROCS; do
    if is_up "$p"; then echo "$p: up"; continue; fi
    cmd=$(conf_cmd "$p" start)
    if [ -z "$cmd" ]; then
      echo "$p: down, no ${p}.start line in $CONF"; failed=1; continue
    fi
    refuse_unsafe "$p" "$cmd"
    echo "$p: down, starting"
    run_cmd "$cmd" || true
    if wait_up "$p"; then echo "$p: up"; else echo "$p: still down"; failed=1; fi
  done
  return $failed
}

cmd_units() {
  local self=$ROOT/bin/fm-box-recover.sh
  if [ "${1:-}" = "--cron" ]; then
    printf '@reboot FM_HOME=%s %s start >> %s/state/box-recover.log 2>&1\n' "$FM_HOME" "$self" "$FM_HOME"
    return 0
  fi
  # Type=oneshot with RemainAfterExit: the unit's job is to start the others,
  # and the processes live in their own tmux sessions, not in this unit's cgroup
  # tracking. enable-linger (docs/box-recovery.md) lets it run with no login.
  cat <<EOF
# ~/.config/systemd/user/fm-box-recover.service
[Unit]
Description=Bring the firstmate box processes back after a restart
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
Environment=FM_HOME=$FM_HOME
ExecStart=$self start

[Install]
WantedBy=default.target
EOF
}

case "${1:-}" in
  status) cmd_status ;;
  start) cmd_start ;;
  units) shift; cmd_units "$@" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
