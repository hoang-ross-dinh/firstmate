#!/usr/bin/env bash
# fm-box-recover.sh: status and start act on stubbed process checks only, so no
# tmux, Tailscale or network is touched.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SCRIPT="$ROOT/bin/fm-box-recover.sh"
TMP_ROOT=$(fm_test_tmproot fm-box-recover)

# A fresh box per test: a process is "up" while its marker file exists, and a
# start command creates the marker and logs the call.
new_box() {  # <name>: sets BOX, CONF and S
  BOX="$TMP_ROOT/$1"
  S="$BOX/proc"
  CONF="$BOX/box-recovery"
  mkdir -p "$S"
  : > "$CONF"
  local p
  for p in session bus listener board forwards; do
    {
      echo "$p.check=test -f $S/$p.up"
      echo "$p.start=touch $S/$p.up; echo $p >> $S/starts.log"
    } >> "$CONF"
  done
}

run() {  # <args...>: stdout and stderr together
  env FM_HOME="$BOX" FM_BOX_RECOVER_CONF="$CONF" FM_BOX_RECOVER_SETTLE=0 \
    FM_BOX_RECOVER_LOCK="$BOX/lock" "$SCRIPT" "$@" 2>&1
}

test_status_reports_each_process_and_exits_1_when_one_is_down() {
  local out rc=0
  new_box status
  touch "$S/session.up" "$S/bus.up"
  out=$(run status) || rc=$?
  expect_code 1 "$rc" "a down process must fail status"
  assert_contains "$out" "session: up" "session is up"
  assert_contains "$out" "listener: down" "listener is down"
  assert_contains "$out" "forwards: down" "forwards are down"
  touch "$S/listener.up" "$S/board.up" "$S/forwards.up"
  rc=0
  out=$(run status) || rc=$?
  expect_code 0 "$rc" "all up must pass status"
  pass "status reports each process and exits 1 when one is down"
}

test_start_starts_only_what_is_down_and_a_second_run_starts_nothing() {
  local out rc=0
  new_box start
  touch "$S/session.up" "$S/board.up"
  out=$(run start) || rc=$?
  expect_code 0 "$rc" "start must pass when every start works"
  assert_equals $'bus\nlistener\nforwards' "$(cat "$S/starts.log")" "only the down processes start, in order"
  rm "$S/starts.log"
  out=$(run start) || rc=$?
  assert_absent "$S/starts.log" "a second start must start nothing"
  assert_contains "$out" "bus: up" "second run reports bus up"
  pass "start starts only what is down and a second run starts nothing"
}

test_start_reports_a_process_that_stays_down() {
  local out rc=0
  new_box stuck
  echo "bus.start=true" >> "$CONF"
  touch "$S/session.up" "$S/board.up"
  out=$(run start) || rc=$?
  expect_code 1 "$rc" "a process that stays down must fail start"
  assert_contains "$out" "bus: still down" "bus is named"
  assert_contains "$out" "listener: up" "later processes still start"
  pass "start reports a process that stays down"
}

test_start_names_a_missing_start_line() {
  local out rc=0
  new_box nostart
  grep -v '^board.start=' "$CONF" > "$CONF.new" && mv "$CONF.new" "$CONF"
  out=$(run start) || rc=$?
  expect_code 1 "$rc" "a missing start line must fail start"
  assert_contains "$out" "board: down, no board.start line" "the missing line is named"
  pass "start names a missing start line"
}

test_a_command_that_exposes_a_port_is_refused_and_not_run() {
  local out rc=0
  new_box unsafe
  echo "forwards.start=touch $S/ran; tailscale funnel 443" >> "$CONF"
  out=$(run start) || rc=$?
  expect_code 2 "$rc" "funnel must be refused"
  assert_contains "$out" "refused" "refusal is stated"
  assert_absent "$S/ran" "the refused command must not run"
  new_box unsafe2
  echo "bus.start=touch $S/ran; fm-bus.sh serve --bind 0.0.0.0" >> "$CONF"
  rc=0
  out=$(run start) || rc=$?
  expect_code 2 "$rc" "an all-interfaces bind must be refused"
  assert_absent "$S/ran" "the refused bind must not run"
  pass "a command that exposes a port is refused and not run"
}

test_a_running_start_blocks_a_second_one_and_a_dead_lock_is_taken_over() {
  local out
  new_box lock
  mkdir "$BOX/lock"
  echo $$ > "$BOX/lock/pid"
  out=$(run start)
  assert_contains "$out" "another fm-box-recover start is running" "a live owner blocks"
  assert_absent "$S/starts.log" "nothing starts while locked"
  echo 999999 > "$BOX/lock/pid"
  out=$(run start)
  assert_contains "$out" "bus: up" "a dead owner's lock is replaced"
  assert_absent "$BOX/lock" "the lock is released on exit"
  pass "a running start blocks a second one and a dead lock is taken over"
}

test_config_is_parsed_not_executed() {
  new_box parse
  echo "\$(touch $S/ran)" >> "$CONF"
  run status >/dev/null || true
  assert_absent "$S/ran" "a config line must not run as code"
  pass "config is parsed, not executed"
}

test_units_print_systemd_and_cron_text_for_start() {
  local out
  new_box units
  out=$(run units)
  assert_contains "$out" "ExecStart=$SCRIPT start" "unit runs start"
  assert_contains "$out" "WantedBy=default.target" "unit installs for the user session"
  assert_contains "$out" "Environment=FM_HOME=$BOX" "unit pins the home"
  out=$(run units --cron)
  assert_contains "$out" "@reboot FM_HOME=$BOX $SCRIPT start" "cron line runs start at boot"
  pass "units print systemd and cron text for start"
}

fm_test_run \
  test_status_reports_each_process_and_exits_1_when_one_is_down \
  test_start_starts_only_what_is_down_and_a_second_run_starts_nothing \
  test_start_reports_a_process_that_stays_down \
  test_start_names_a_missing_start_line \
  test_a_command_that_exposes_a_port_is_refused_and_not_run \
  test_a_running_start_blocks_a_second_one_and_a_dead_lock_is_taken_over \
  test_config_is_parsed_not_executed \
  test_units_print_systemd_and_cron_text_for_start
