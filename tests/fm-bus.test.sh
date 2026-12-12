#!/usr/bin/env bash
# fm-bus.sh: the front door, proven with a stub of the tailscale transport.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GB="$ROOT/bin/fm-bus.sh"
TMP_ROOT=$(fm_test_tmproot fm-bus)
fm_git_identity

# A tailscale client enable now installs a launchd agent on macOS. A fake
# launchctl on PATH and a temporary HOME keep every test here off the real
# launchd and the real ~/Library; the agent itself is proven in
# tests/fm-bus-run-launchd.test.sh.
FAKE_BIN="$TMP_ROOT/fakebin"
mkdir -p "$FAKE_BIN" "$TMP_ROOT/home-dir"
printf '#!/usr/bin/env bash\n[ "${1:-}" != list ] || exit 113\nexit 0\n' > "$FAKE_BIN/launchctl"
chmod +x "$FAKE_BIN/launchctl"
export HOME="$TMP_ROOT/home-dir"
export PATH="$FAKE_BIN:$PATH"

# --- transport=tailscale, against a stub of the Python command ---------------

# The stub logs each call and answers from fixture files, so no service runs.
new_ts() {  # <name>: sets TH (home) and STUB; a tailscale client of pair alpha
  local d="$TMP_ROOT/$1"
  TH="$d/home"
  STUB="$d/stub"
  mkdir -p "$TH" "$d/fx"
  cat > "$STUB" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$d/calls"
printf '%s\n' "\${FMBUS_PEER_UP_AFTER:-}" > "$d/peer-up-env"
case "\$1" in
  open-tasks) cat "$d/fx/tasks" 2>/dev/null; exit 0 ;;
  check) [ ! -e "$d/fx/ping-fail" ] || exit 4; exit 0 ;;
  send) echo "delivered stub alpha"; exit 0 ;;
esac
SH
  chmod +x "$STUB"
  TD="$d"
  FM_BUS_TAILSCALE="$STUB" FM_HOME="$TH" "$GB" enable --role client --pair alpha --url https://box.example.invalid \
    --server-cert /x/s.crt --client-cert /x/c.crt --client-key /x/c.key >/dev/null
}
t() { FM_BUS_TAILSCALE="$STUB" FM_HOME="$TH" "$GB" "$@"; }

test_default_transport_is_tailscale_and_the_file_is_written() {
  new_ts ts1
  local f="$TH/config/fmbus"
  assert_contains "$(cat "$f")" "transport=tailscale" "transport written"
  assert_contains "$(cat "$f")" "url=https://box.example.invalid" "url written"
  assert_contains "$(cat "$f")" "enabled=true" "enabled written"
  printf 'role=client\npair=alpha\nurl=https://box.example.invalid\n' > "$f"
  assert_contains "$(t status)" "transport: tailscale" "a missing transport key means tailscale"
  pass "a missing transport means tailscale and enable writes the tailscale fields"
}

test_tailscale_passes_send_open_tasks_and_get_to_the_python_command() {
  new_ts ts2
  local out
  out=$(t send --kind status --re t1 --body hello)
  assert_equals "delivered stub alpha" "$out" "send output is the stub's"
  assert_contains "$(cat "$TD/calls")" "send --kind status --re t1 --body hello" "send args"
  printf 't1\t100\t-\t-\n' > "$TD/fx/tasks"
  assert_equals "t1"$'\t'"100"$'\t'"-"$'\t'"-" "$(t open-tasks)" "open-tasks passes through"
  assert_equals "15" "$(t get ack_limit)" "get answers from the front door"
  assert_equals "" "$(t poll 2>/dev/null)" "poll prints nothing"
  t poll 2>&1 | grep -q "does not apply" || fail "poll says it does not apply"
  t ack x1 2>&1 | grep -q "does not apply" || fail "ack says it does not apply"
  pass "tailscale send and open-tasks run the transport script; poll and ack do not apply"
}

test_peer_up_after_defaults_to_three_minutes_and_reaches_the_transport() {
  new_ts ts-peerup
  assert_equals "3" "$(t get peer_up_after)" "default is 3 minutes"
  t status >/dev/null
  assert_equals "3" "$(cat "$TD/peer-up-env")" "the transport gets the default in minutes"
  printf 'peer_up_after=5m\n' >> "$TH/config/fmbus"
  assert_equals "5" "$(t get peer_up_after)" "a configured value prints as minutes"
  t status >/dev/null
  assert_equals "5" "$(cat "$TD/peer-up-env")" "the transport gets the configured minutes"
  printf 'peer_up_after=soon\n' >> "$TH/config/fmbus"
  local rc=0
  t get peer_up_after >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "a bad value is refused"
  pass "peer_up_after defaults to 3 minutes, accepts 5m and reaches the transport"
}

test_tailscale_send_refusals_never_reach_the_python_command() {
  new_ts ts3
  local rc=0 fake
  : > "$TD/calls"
  t send --kind chat >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "unknown kind"
  fake="glpat-$(printf 'a%.0s' $(seq 1 20))"
  rc=0; t send --kind steer --body "use $fake" >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "token-shaped body"
  rc=0; printf 'password=%s' "$(printf 'x%.0s' $(seq 1 12))" | t send --kind steer --body-file - >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "credential read from stdin"
  printf 't1\t100\t-\t-\n' > "$TD/fx/tasks"
  t disable >/dev/null
  : > "$TD/calls"
  rc=0; t send --kind task >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "no new task while disabled"
  assert_equals "" "$(cat "$TD/calls")" "the Python command saw none of the refused sends"
  pass "a refused tailscale send never reaches the Python command"
}

test_tailscale_enable_refuses_unsafe_values() {
  local home="$TMP_ROOT/unsafe" rc
  mkdir -p "$home"
  rc=0; FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c --listen 0.0.0.0:8443 >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "listen on every interface"
  rc=0; FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c --listen :8443 >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "listen with no host"
  rc=0; FM_HOME="$home" "$GB" enable --role server --pairs alpha,beta --server-cert a --server-key b --client-certs alpha:c >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "a pair with no client certificate"
  rc=0; FM_HOME="$home" "$GB" enable --role client --pair alpha --url http://box.example.invalid --server-cert a --client-cert b --client-key c >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "a plain http url"
  rc=0; FM_HOME="$home" "$GB" enable --role client --pair alpha --url https://box.example.invalid --server-cert a --client-cert b --client-key '-----BEGIN PRIVATE KEY-----' >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "key content instead of a path"
  assert_absent "$home/config/fmbus" "no file was written by a refused enable"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c >/dev/null || fail "a valid server enable"
  assert_contains "$(cat "$home/config/fmbus")" "listen=127.0.0.1:8443" "default listen is loopback"
  pass "enable refuses a non-loopback listen, a plain url and key content"
}

test_old_gitbus_config_is_refused_with_the_rename() {
  local home="$TMP_ROOT/old" rc=0 err
  mkdir -p "$home/config"
  printf 'role=client\nremote=r\npair=alpha\n' > "$home/config/gitbus"
  for c in status poll open-tasks "get role" "send --kind task" disable; do
    rc=0
    # shellcheck disable=SC2086
    err=$(FM_HOME="$home" "$GB" $c 2>&1) || rc=$?
    expect_code 2 "$rc" "old config with $c"
    assert_contains "$err" "rename it to" "names the rename for $c"
  done
  pass "a home with config/gitbus is refused and told to rename it"
}

test_transport_change_with_open_tasks_is_refused() {
  new_ts change
  local rc=0
  printf 't1\t100\t-\t-\n' > "$TD/fx/tasks"
  t enable --transport git --role client --remote "$TD/bus.git" --pair alpha >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "transport change with an open task"
  assert_contains "$(cat "$TH/config/fmbus")" "transport=tailscale" "the file still names the old transport"
  : > "$TD/fx/tasks"
  t enable --transport git --role client --remote "$TD/bus.git" --pair alpha >/dev/null || fail "transport change with no open task"
  assert_equals "git" "$(t get transport)" "the transport changed"
  pass "the transport cannot change while tasks are open"
}

test_tailscale_disable_keeps_the_file_while_tasks_are_open() {
  new_ts dis
  printf 't1\t100\t-\t-\n' > "$TD/fx/tasks"
  assert_contains "$(t disable)" "1 open task" "disable names the open task"
  assert_contains "$(cat "$TH/config/fmbus")" "enabled=false" "switched off"
  assert_contains "$(t status)" "enabled: false" "status shows it"
  : > "$TD/fx/tasks"
  assert_contains "$(t disable)" "config removed" "a drained disable removes the file"
  assert_absent "$TH/config/fmbus" "config removed"
  pass "tailscale disable keeps the file until the open tasks end"
}

test_status_reports_mismatch_listener_and_ping() {
  new_ts st
  local out
  out=$(t status)
  assert_contains "$out" "transport: tailscale" "transport"
  assert_contains "$out" "problem: the listener daemon is not running" "C-7 listener not running"
  assert_contains "$out" "check: ok" "ping ok"
  : > "$TD/fx/ping-fail"
  assert_contains "$(t status)" "check: failed" "ping failed"
  t enable --role client --pair alpha --url https://box.example.invalid --server-cert a --client-cert b --client-key c --server-transport git >/dev/null
  assert_contains "$(t status)" "problem: transport mismatch: this client uses tailscale and its server uses git" "M-11 mismatch"
  # A running listener is found by its command line, scoped to this home.
  # Only the listen verb stays up; status also runs open-tasks and check against this stub.
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\n[ "$1" = listen ] && sleep 20\nexit 0\n' > "$TD/tailscale_stub.py"; chmod +x "$TD/tailscale_stub.py"
  "$TD/tailscale_stub.py" listen --home "$TH" & local lp=$!
  sleep 1
  out=$(FM_BUS_TAILSCALE="$TD/tailscale_stub.py" FM_HOME="$TH" "$GB" status)
  kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
  assert_contains "$out" "listener: running" "C-7 listener found"
  pass "status reports the mismatch, a missing listener and the ping result"
}

test_certs_keeps_the_private_key_private() {
  new_ts certs
  local out mode
  out=$(FM_HOME="$TH" "$GB" certs --role server --host box.example.invalid) || fail "certs failed"
  assert_equals "$TH/data/fmbus/certs/server.crt" "$out" "only the certificate path is printed"
  mode=$(stat -f %Lp "$TH/data/fmbus/certs/server.key" 2>/dev/null || stat -c %a "$TH/data/fmbus/certs/server.key")
  assert_equals "600" "$mode" "private key mode"
  case "$out" in *PRIVATE*) fail "the key was printed" ;; esac
  assert_contains "$(openssl x509 -in "$out" -noout -ext subjectAltName 2>/dev/null)" "box.example.invalid" "SAN holds the host"
  openssl verify -CAfile "$out" "$out" >/dev/null 2>&1 || fail "the self-signed certificate does not verify against itself"
  local fp rc=0
  fp=$(openssl x509 -in "$out" -noout -fingerprint)
  FM_HOME="$TH" "$GB" certs --role server --host box.example.invalid >/dev/null 2>&1
  assert_equals "$fp" "$(openssl x509 -in "$out" -noout -fingerprint)" "a second run keeps the certificate"
  rm -rf "$TH/data/fmbus"
  FM_HOME="$TH" "$GB" certs --role server >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "a server certificate needs a host"
  FM_HOME="$TH" "$GB" certs --role server --host box.example.invalid >/dev/null
  out=$(FM_HOME="$TH" "$GB" certs --role client) || fail "client certs failed"
  assert_equals "$TH/data/fmbus/certs/client.crt" "$out" "client cert path"
  pass "certs makes a self-signed pair, keeps the key at mode 600 and prints only the certificate path"
}

test_task_options_route_requester_and_op() {
  new_ts opt
  local rc=0 calls
  : > "$TD/calls"
  t send --kind task --route mate-x --requester mate-y --op demo-op --body "rest of body" >/dev/null || fail "task options"
  calls=$(cat "$TD/calls")
  assert_contains "$calls" "--route mate-x" "route passes through"
  assert_contains "$calls" "--requester mate-y" "requester passes through"
  assert_contains "$calls" "--body op: demo-op" "op becomes the first body line"
  assert_equals "op: demo-op" "$(sed -n 's/.*--body \(op: demo-op\)$/\1/p' "$TD/calls" | head -1)" "the op line stands alone on its line"
  : > "$TD/calls"
  for bad in "--kind task --op Bad_Name" "--kind task --op 'rm -rf'" "--kind status --op demo" \
             "--kind task --route Bad_Mate" "--kind task --requester 'x y'" "--kind ack --requester mate-y" "--kind status --route mate-x"; do
    rc=0
    eval "t send $bad" >/dev/null 2>&1 || rc=$?
    expect_code 3 "$rc" "refused: $bad"
  done
  assert_equals "" "$(cat "$TD/calls")" "no refused option reached the transport"
  pass "route, requester and op are validated and passed on; a bad one never reaches the transport"
}

test_op_reads_the_first_body_line() {
  new_ts opp
  local rc=0
  assert_equals "stow-cluster" "$(printf 'op: stow-cluster\nmore\n' | t op)" "op name"
  for body in 'hello' 'op:stow-cluster' 'op: Bad Name' 'op: rm -rf /' 'op: a;b' $'\nop: late' 'op: ' 'OP: demo'; do
    rc=0
    out=$(printf '%s\n' "$body" | t op) || rc=$?
    expect_code 1 "$rc" "no op in: $body"
    assert_equals "" "$out" "nothing printed for: $body"
  done
  pass "op prints a valid first-line op name and nothing for any other body"
}

test_git_transport_refuses_the_tailscale_only_options() {
  local home="$TMP_ROOT/gitopt" rc
  mkdir -p "$home"
  FM_HOME="$home" "$GB" enable --transport git --role client --remote "$home/none.git" --pair alpha >/dev/null || fail "git enable"
  for o in "--route mate-x" "--requester mate-y"; do
    rc=0
    # shellcheck disable=SC2086
    FM_HOME="$home" "$GB" send --kind task $o >/dev/null 2>&1 || rc=$?
    expect_code 3 "$rc" "git transport and $o"
  done
  pass "the git transport refuses --route and --requester with a clear exit"
}

test_server_enable_keeps_the_box_client_certificate() {
  # The box listener must present a clientAuth certificate; a re-run of enable that
  # dropped these two lines made it present the serverAuth one and the TLS handshake failed.
  local home="$TMP_ROOT/keepcc" conf
  mkdir -p "$home"
  conf="$home/config/fmbus"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c \
    --client-cert /srv/example/c.crt --client-key /srv/example/c.key >/dev/null || fail "first server enable"
  assert_contains "$(cat "$conf")" "client_cert=/srv/example/c.crt" "client cert written when passed"
  assert_contains "$(cat "$conf")" "client_key=/srv/example/c.key" "client key written when passed"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c >/dev/null || fail "second server enable"
  assert_contains "$(cat "$conf")" "client_cert=/srv/example/c.crt" "client cert survives a re-run"
  assert_contains "$(cat "$conf")" "client_key=/srv/example/c.key" "client key survives a re-run"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c \
    --client-cert /srv/example/new.crt --client-key /srv/example/new.key >/dev/null || fail "third server enable"
  assert_contains "$(cat "$conf")" "client_cert=/srv/example/new.crt" "a new client cert replaces the old"
  assert_equals "1" "$(grep -c '^client_cert=' "$conf")" "one client_cert line"
  pass "a server enable keeps client_cert and client_key unless new ones are passed"
}

test_send_re_dash_means_no_task() {
  new_ts redash
  local calls
  : > "$TD/calls"
  t send --kind status --re - --body hello >/dev/null || fail "send with --re -"
  calls=$(cat "$TD/calls")
  assert_contains "$calls" "send --kind status --body hello" "the transport gets no re"
  case "$calls" in *"--re"*) fail "--re - reached the transport: $calls" ;; esac
  pass "send --re - reaches the tailscale transport as no task"
}

test_status_flags_more_than_one_pair() {
  local home="$TMP_ROOT/pairs"
  mkdir -p "$home"
  FM_HOME="$home" "$GB" enable --role server --pairs firstmate-local --server-cert a --server-key b --client-certs firstmate-local:c >/dev/null
  case "$(FM_HOME="$home" "$GB" status 2>/dev/null)" in *"more than one pair"*) fail "one pair is the rule" ;; esac
  FM_HOME="$home" "$GB" enable --role server --pairs firstmate-local,other --server-cert a --server-key b --client-certs firstmate-local:c,other:d >/dev/null
  assert_contains "$(FM_HOME="$home" "$GB" status 2>/dev/null)" "problem: more than one pair" "a second pair is flagged"
  pass "status flags a server with more than one pair"
}

test_doorbell_keys_are_written_kept_and_checked() {
  # A re-run that drops the keys would silently turn the doorbell off on a box
  # whose operator only meant to change a certificate.
  local home="$TMP_ROOT/doorbell" conf out rc
  mkdir -p "$home"
  conf="$home/config/fmbus"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c \
    --doorbell-pane example-session:0.0 --doorbell-match firstmate >/dev/null || fail "enable with a doorbell"
  assert_contains "$(cat "$conf")" "doorbell_pane=example-session:0.0" "pane written"
  assert_contains "$(cat "$conf")" "doorbell_match=firstmate" "match written"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c >/dev/null || fail "second enable"
  assert_equals "1" "$(grep -c '^doorbell_pane=example-session:0.0$' "$conf")" "pane survives a re-run once"
  assert_equals "1" "$(grep -c '^doorbell_match=firstmate$' "$conf")" "match survives a re-run once"
  assert_equals "example-session:0.0" "$(FM_HOME="$home" "$GB" get doorbell_pane)" "get reads the pane"
  FM_HOME="$home" "$GB" enable --role server --pairs alpha --server-cert a --server-key b --client-certs alpha:c \
    --doorbell-pane other-session:1.2 >/dev/null || fail "third enable"
  assert_contains "$(cat "$conf")" "doorbell_pane=other-session:1.2" "a new pane replaces the old"
  assert_equals "1" "$(grep -c '^doorbell_pane=' "$conf")" "one pane line"
  assert_contains "$(FM_HOME="$home" "$GB" status 2>/dev/null)" "doorbell: other-session:1.2" "status names the pane"
  # A client rings the same way.
  FM_HOME="$home/c" "$GB" enable --role client --pair alpha --url https://box.example.invalid --server-cert /x/s.crt \
    --client-cert /x/c.crt --client-key /x/c.key --doorbell-pane example-session:0.0 >/dev/null || fail "client enable"
  assert_contains "$(cat "$home/c/config/fmbus")" "doorbell_pane=example-session:0.0" "a client keeps the key too"
  for bad in '-t' 'a b' 'x;y' '$(id)'; do
    rc=0
    out=$(FM_HOME="$home/x" "$GB" enable --role client --pair alpha --url https://box.example.invalid --server-cert /x/s.crt \
      --client-cert /x/c.crt --client-key /x/c.key --doorbell-pane "$bad" 2>&1) || rc=$?
    expect_code 2 "$rc" "pane '$bad' is refused: $out"
  done
  rc=0
  FM_HOME="$home/y" "$GB" enable --role client --pair alpha --url https://box.example.invalid --server-cert /x/s.crt \
    --client-cert /x/c.crt --client-key /x/c.key --doorbell-match firstmate >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "a match without a pane is refused"
  pass "enable writes the doorbell keys, keeps them on a re-run, refuses unsafe targets and status names the pane"
}

fm_test_run \
  test_default_transport_is_tailscale_and_the_file_is_written \
  test_tailscale_passes_send_open_tasks_and_get_to_the_python_command \
  test_peer_up_after_defaults_to_three_minutes_and_reaches_the_transport \
  test_tailscale_send_refusals_never_reach_the_python_command \
  test_tailscale_enable_refuses_unsafe_values \
  test_old_gitbus_config_is_refused_with_the_rename \
  test_transport_change_with_open_tasks_is_refused \
  test_tailscale_disable_keeps_the_file_while_tasks_are_open \
  test_status_reports_mismatch_listener_and_ping \
  test_certs_keeps_the_private_key_private \
  test_task_options_route_requester_and_op \
  test_op_reads_the_first_body_line \
  test_git_transport_refuses_the_tailscale_only_options \
  test_server_enable_keeps_the_box_client_certificate \
  test_send_re_dash_means_no_task \
  test_status_flags_more_than_one_pair \
  test_doorbell_keys_are_written_kept_and_checked
