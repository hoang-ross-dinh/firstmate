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

# --- the bus under systemd ----------------------------------------------------
# These cases use the DEFAULT bus and listener commands, so the config names only
# the other three processes. A fake systemctl and tmux sit first on PATH: the real
# ones are never reached, whatever this host runs.

# unit_box: a box whose bus and listener use the shipped defaults. A unit state
# lives in $S/unit-<instance>; when $S/unit-<instance>.seq exists its first line
# is taken per call (the last line stays), to move a unit between two calls.
unit_box() {  # <name>: sets BOX, CONF, S and FAKE
  BOX="$TMP_ROOT/$1"
  S="$BOX/proc"
  CONF="$BOX/box-recovery"
  FAKE="$BOX/fakebin"
  mkdir -p "$S" "$FAKE"
  : > "$CONF"
  local p
  for p in session board forwards; do
    {
      echo "$p.check=test -f $S/$p.up"
      echo "$p.start=touch $S/$p.up"
    } >> "$CONF"
  done
  touch "$S/session.up" "$S/board.up" "$S/forwards.up"
  cat > "$FAKE/systemctl" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$S/systemctl.log"
[ "\$1" = is-active ] || exit 64
u=\${2#fm-bus@}
if [ -s "$S/unit-\$u.seq" ]; then
  state=\$(head -n1 "$S/unit-\$u.seq")
  [ "\$(wc -l < "$S/unit-\$u.seq")" -le 1 ] || sed -i.bak 1d "$S/unit-\$u.seq"
elif [ -s "$S/unit-\$u" ]; then
  state=\$(cat "$S/unit-\$u")
else
  state=inactive
fi
echo "\$state"
[ "\$state" = active ]
SH
  cat > "$FAKE/tmux" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$S/tmux.log"
case "\$1" in
  has-session) test -f "$S/tmux-\${3#=}" ;;
  new-session) touch "$S/tmux-\$4" ;;
esac
SH
  chmod +x "$FAKE/systemctl" "$FAKE/tmux"
}

unit_run() {  # <args...>
  env PATH="$FAKE:$PATH" FM_HOME="$BOX" FM_BOX_RECOVER_CONF="$CONF" FM_BOX_RECOVER_SETTLE=0 \
    FM_BOX_RECOVER_LOCK="$BOX/lock" "$SCRIPT" "$@" 2>&1
}

test_an_active_bus_unit_counts_as_running_and_start_launches_nothing() {
  local out rc=0
  unit_box unit-active
  echo active > "$S/unit-serve"
  echo active > "$S/unit-listen"
  out=$(unit_run status) || rc=$?
  expect_code 0 "$rc" "active units must pass status"
  assert_contains "$out" "bus: up" "the active serve unit is the bus"
  assert_contains "$out" "listener: up" "the active listen unit is the listener"
  out=$(unit_run start) || rc=$?
  expect_code 0 "$rc" "start must pass with both units active"
  assert_absent "$S/tmux.log" "a second service must not be started beside an active unit"
  assert_grep "is-active fm-bus@serve" "$S/systemctl.log" "the serve unit name"
  assert_grep "is-active fm-bus@listen" "$S/systemctl.log" "the listen unit name"
  assert_no_regex '^(start|stop|restart|enable|disable|daemon-reload)' "$S/systemctl.log" "the script only asks, it never changes a unit"
  pass "an active bus unit counts as running and start launches nothing"
}

test_an_activating_bus_unit_is_not_started_twice() {
  local out rc=0
  unit_box unit-activating
  echo activating > "$S/unit-serve"
  echo activating > "$S/unit-listen"
  out=$(unit_run start) || rc=$?
  expect_code 0 "$rc" "units in a restart delay must pass start"
  assert_contains "$out" "bus: up" "activating counts as running"
  assert_absent "$S/tmux.log" "an activating unit must not get a second service"
  pass "an activating bus unit is not started twice"
}

test_a_bus_unit_that_is_not_running_falls_back_to_the_tmux_service() {
  local out state
  for state in inactive failed deactivating unknown; do
    unit_box "unit-$state"
    echo "$state" > "$S/unit-serve"
    echo "$state" > "$S/unit-listen"
    out=$(unit_run status) || true
    assert_contains "$out" "bus: down" "a $state unit is not running"
    assert_contains "$out" "listener: down" "a $state unit is not running"
  done
  unit_box unit-fallback
  out=$(unit_run start) || fail "start must pass when the fallback launches"
  assert_grep "new-session -d -s fm-box-bus" "$S/tmux.log" "the tmux fallback starts the bus"
  assert_grep "new-session -d -s fm-box-listener" "$S/tmux.log" "the tmux fallback starts the listener"
  assert_contains "$out" "bus: up" "the fallback service reports up"
  out=$(unit_run start)
  assert_equals 2 "$(grep -c new-session "$S/tmux.log")" "a second start launches nothing more"
  pass "a bus unit that is not running falls back to the tmux service"
}

test_a_running_tmux_service_stays_up_without_a_unit() {
  local out rc=0
  unit_box unit-tmux
  touch "$S/tmux-fm-box-bus" "$S/tmux-fm-box-listener"
  out=$(unit_run status) || rc=$?
  expect_code 0 "$rc" "running tmux services must pass status"
  assert_contains "$out" "bus: up" "the tmux bus is still recognised"
  unit_run start >/dev/null || true
  assert_no_grep "new-session" "$S/tmux.log" "an up tmux service is not launched again"
  pass "a running tmux service stays up without a unit"
}

test_a_unit_that_turns_active_after_the_check_is_not_doubled() {
  local out rc=0
  unit_box unit-race
  # First call (the check) sees the unit down, every later call sees it active:
  # the start command itself must repeat the unit test and launch nothing.
  printf 'inactive\nactive\n' > "$S/unit-serve.seq"
  printf 'inactive\nactive\n' > "$S/unit-listen.seq"
  out=$(unit_run start) || rc=$?
  expect_code 0 "$rc" "start must pass when the unit comes up meanwhile"
  assert_absent "$S/tmux-fm-box-bus" "no second bus beside the unit that just started"
  assert_absent "$S/tmux-fm-box-listener" "no second listener beside the unit that just started"
  assert_contains "$out" "bus: up" "the unit is reported as the running bus"
  pass "a unit that turns active after the check is not doubled"
}

test_an_operator_line_still_replaces_the_unit_default() {
  local out
  unit_box unit-override
  echo active > "$S/unit-serve"
  echo "bus.check=test -f $S/bus.up" >> "$CONF"
  out=$(unit_run status) || true
  assert_contains "$out" "bus: down" "an operator check line replaces the default, unit included"
  pass "an operator line still replaces the unit default"
}

fm_test_run \
  test_status_reports_each_process_and_exits_1_when_one_is_down \
  test_start_starts_only_what_is_down_and_a_second_run_starts_nothing \
  test_start_reports_a_process_that_stays_down \
  test_start_names_a_missing_start_line \
  test_a_command_that_exposes_a_port_is_refused_and_not_run \
  test_a_running_start_blocks_a_second_one_and_a_dead_lock_is_taken_over \
  test_config_is_parsed_not_executed \
  test_units_print_systemd_and_cron_text_for_start \
  test_an_active_bus_unit_counts_as_running_and_start_launches_nothing \
  test_an_activating_bus_unit_is_not_started_twice \
  test_a_bus_unit_that_is_not_running_falls_back_to_the_tmux_service \
  test_a_running_tmux_service_stays_up_without_a_unit \
  test_a_unit_that_turns_active_after_the_check_is_not_doubled \
  test_an_operator_line_still_replaces_the_unit_default
