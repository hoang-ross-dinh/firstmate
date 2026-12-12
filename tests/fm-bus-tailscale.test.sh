#!/usr/bin/env bash
# tailscale.py: the tailscale transport of the message bus, proven against a real
# service on 127.0.0.1 with an ephemeral port, self-signed certificates made by
# openssl at test time, and synthetic names only. The cases live in
# tests/fm-bus-tailscale-cases.py and run the real command line.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CASES="$ROOT/tests/fm-bus-tailscale-cases.py"
TMP_ROOT=$(fm_test_tmproot fm-bus-tailscale)
CERTS="$TMP_ROOT/certs"

# One self-signed certificate per role. The service trusts alpha and beta for
# one pair each, and stranger is trusted by nobody.
make_certs() {
  local name
  mkdir -p "$CERTS"
  for name in box alpha beta stranger; do
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
      -subj "/CN=$name.example.invalid" -keyout "$CERTS/$name.key" -out "$CERTS/$name.crt" \
      >/dev/null 2>&1 || fail "openssl could not make the $name certificate"
  done
}

run_cases() {  # <unittest selector>...
  local out rc=0
  out=$(FM_BUS_TEST_CERTS="$CERTS" python3 -I "$CASES" "$@" 2>&1) || rc=$?
  expect_code 0 "$rc" "python cases $*"$'\n'"$out"
}

test_certificates_are_made_by_openssl() {
  make_certs
  assert_present "$CERTS/box.crt" "the service certificate exists"
  assert_present "$CERTS/stranger.key" "the untrusted client key exists"
  pass "self-signed certificates are made in a temporary directory"
}

test_delivery_queue_and_replay() {
  run_cases BusCase.test_send_then_200 \
    BusCase.test_duplicate_id_is_acknowledged_and_stored_once \
    BusCase.test_service_down_keeps_the_message_and_flush_resends_the_same_id \
    BusCase.test_replay_after_a_break_and_push_while_open \
    BusCase.test_last_event_id_replays_later_events_in_order \
    BusCase.test_torn_last_line_is_dropped_at_start
  pass "send, duplicate, resend after an outage, push, replay and torn-line recovery"
}

test_authentication() {
  run_cases BusCase.test_wrong_pair_is_403_and_stores_nothing \
    BusCase.test_untrusted_client_fails_the_handshake
  pass "a wrong pair gets 403 and an untrusted client fails the handshake"
}

test_listener_and_cursor() {
  run_cases BusCase.test_listener_saves_the_cursor_only_after_the_inbox_note \
    BusCase.test_server_home_listener_hears_client_messages \
    BusCase.test_the_default_inbox_tool_is_the_one_in_bin \
    BusCase.test_a_status_with_no_task_sent_with_re_dash_is_delivered \
    BusCase.test_open_tasks_and_disabled_client \
    BusCase.test_check
  pass "the listener writes the cursor after the inbox note, and open-tasks and check work"
}

test_two_way_tasks() {
  run_cases BusCase.test_a_task_sent_by_the_server_is_tracked_and_its_receipts_return \
    BusCase.test_the_route_hint_travels_with_the_task_and_reaches_the_note \
    BusCase.test_a_message_without_a_route_keeps_the_old_wire_shape \
    BusCase.test_route_and_requester_are_checked \
    BusCase.test_a_server_with_one_pair_needs_no_pair_flag_and_a_disabled_server_sends_no_task \
    BusCase.test_two_pairs_still_need_the_pair_flag \
    BusCase.test_only_the_box_writes_the_out_queue
  pass "either main sends a task and tracks it, the route hint and requester work, and only the box writes out"
}

test_stream_rules() {
  run_cases BusCase.test_keepalive_comment_while_a_stream_is_open \
    StreamRulesCase.test_a_silent_stream_is_dropped_after_the_silence_limit_and_reconnects \
    StreamRulesCase.test_a_healthy_stream_sends_no_request_on_a_timer \
    StreamRulesCase.test_backoff_doubles_up_to_the_cap \
    StreamRulesCase.test_backoff_resets_after_a_good_connect
  pass "keepalive, 90 second silence rule, no timer request and backoff"
}

test_input_bounds_and_standard_library() {
  run_cases BusCase.test_malformed_input \
    BusCase.test_only_loopback_is_ever_bound \
    BusCase.test_runs_with_the_standard_library_only
  pass "malformed input is refused, only loopback is bound and no package is needed"
}

test_doorbell() {
  run_cases DoorbellCase.test_client_home_rings_one_fixed_line_and_enter \
    DoorbellCase.test_server_home_rings_the_same_way \
    DoorbellCase.test_a_hostile_body_never_reaches_the_pane \
    DoorbellCase.test_a_replayed_request_id_rings_nothing \
    DoorbellCase.test_a_ring_problem_never_blocks_the_note_or_the_cursor \
    DoorbellCase.test_a_burst_gives_one_ring \
    DoorbellCase.test_guards_skip_a_half_typed_composer_and_a_wrong_pane \
    DoorbellCase.test_no_key_means_no_tmux_call
  pass "the doorbell rings a fixed line for both roles, skips unsafe panes and never blocks the note or cursor"
}

test_peer_up_and_resend() {
  run_cases PeerUpCase.test_a_reconnect_resends_the_outbox_with_the_original_ids \
    PeerUpCase.test_a_server_listener_resends_only_the_outbox_of_its_own_pair \
    PeerUpCase.test_the_first_connect_sends_no_peer_up
  pass "a reconnect resends the outbox with original ids, per pair, and a first connect is silent"
}

test_peer_up_notification() {
  run_cases PeerUpCase.test_an_outage_at_the_threshold_sends_one_peer_up_with_length_and_count \
    PeerUpCase.test_an_outage_below_the_threshold_sends_no_peer_up_but_still_resends \
    PeerUpCase.test_a_server_home_notifies_for_each_pair_it_listens_on \
    PeerUpClockCase
  pass "a peer-up note follows an outage of 3 minutes or more, never a break or a shorter outage, and the setting moves the line"
}

fm_test_run \
  test_certificates_are_made_by_openssl \
  test_delivery_queue_and_replay \
  test_authentication \
  test_listener_and_cursor \
  test_two_way_tasks \
  test_stream_rules \
  test_input_bounds_and_standard_library \
  test_doorbell \
  test_peer_up_and_resend \
  test_peer_up_notification
