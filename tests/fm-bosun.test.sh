#!/usr/bin/env bash
# fm-bosun.py: the Bosun, proven against a real service on 127.0.0.1 at a free
# port, with self-signed certificates made by openssl at test time, a stub
# entrypoint, and synthetic names only. The cases live in tests/fm-bosun-cases.py.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CASES="$ROOT/tests/fm-bosun-cases.py"
TMP_ROOT=$(fm_test_tmproot fm-bosun)
CERTS="$TMP_ROOT/certs"

make_certs() {
  local name
  mkdir -p "$CERTS"
  for name in box alpha beta; do
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
      -subj "/CN=$name.example.invalid" -keyout "$CERTS/$name.key" -out "$CERTS/$name.crt" \
      >/dev/null 2>&1 || fail "openssl could not make the $name certificate"
  done
}

run_cases() {  # <unittest selector>...
  local out rc=0
  [ -e "$CERTS/box.crt" ] || make_certs
  out=$(FM_BUS_TEST_CERTS="$CERTS" python3 -I "$CASES" "$@" 2>&1) || rc=$?
  expect_code 0 "$rc" "python cases $*"$'\n'"$out"
}

test_ports_and_defaults() {
  run_cases OpCase.test_listen_port_wins_over_config_and_only_loopback_is_bound \
    OpCase.test_a_bad_port_variable_stops_the_start_and_names_the_variable
  pass "the Bosun binds only 127.0.0.1 at its listen port, refuses a bad port and leaves retire off"
}

test_refusals() {
  run_cases OpCase.test_refusals_run_nothing_and_log_one_line_each \
    OpCase.test_a_home_that_fails_a_check_is_unregistered \
    OpCase.test_size_caps_and_certificate_checks
  pass "unknown, disabled, unregistered, bad-argument, oversized and wrong-certificate requests run nothing"
}

test_ops_and_replay() {
  run_cases OpCase.test_an_op_runs_the_entrypoint_with_the_registered_home \
    OpCase.test_a_write_op_replays_by_id_and_a_read_op_runs_again \
    OpCase.test_stored_results_older_than_seven_days_are_removed \
    OpCase.test_ready_and_repair_run_in_the_bosun_home
  pass "an op runs the entrypoint with the registered home, and a write op replays by request id"
}

test_provision() {
  run_cases OpCase.test_provision_checks_the_allowlist_and_the_home_then_registers_and_replays
  pass "provision checks the allowlist and the home, registers the mate and replays a resend"
}

test_disconnect_and_restart() {
  run_cases OpCase.test_a_client_that_goes_away_ends_the_entrypoint_and_stores_nothing \
    OpCase.test_an_update_that_changes_the_bosun_code_restarts_it
  pass "a lost client ends the entrypoint, and an update of the Bosun code restarts it"
}

test_reply_stream() {
  run_cases RepliesCase
  pass "the reply stream sends whole lines, caught-up and break events, and refuses other mates"
}

test_laptop_client() {
  run_cases ClientCase
  pass "the bus client relays an op and its exit code, maps refusals to 254 and loss to 255, and mirrors reply files"
}

fm_test_run \
  test_ports_and_defaults \
  test_refusals \
  test_ops_and_replay \
  test_provision \
  test_disconnect_and_restart \
  test_reply_stream \
  test_laptop_client
