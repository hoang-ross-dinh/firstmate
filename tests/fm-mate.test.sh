#!/usr/bin/env bash
# tests/fm-mate.test.sh - behavior of the second-mate front door bin/fm-mate.sh,
# its adapters in bin/mate-transports/, and the optional `transport:` field of
# the registry parser. The ssh adapter is observed through a stub fm-on.sh that
# records its argv, so every verb's host command is pinned without a real host.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP=$(fm_test_tmproot fm-mate)
HOME_DIR="$TMP/home"
FIX="$TMP/fix"
mkdir -p "$HOME_DIR/data" "$FIX/bin"

# A fixture bin with the real front door and adapters but a recording fm-on.sh.
cp "$ROOT/bin/fm-mate.sh" "$ROOT/bin/fm-secondmate-registry-lib.sh" "$ROOT/bin/fm-timeout-lib.sh" "$FIX/bin/"
cp -R "$ROOT/bin/mate-transports" "$FIX/bin/"
cat > "$FIX/bin/fm-control.sh" <<'SH'
#!/usr/bin/env bash
{ printf 'control:'; printf ' [%s]' "$@"; printf '\n'; } > "$FAKE_ON_LOG"
SH
chmod +x "$FIX/bin/fm-control.sh"
cat > "$FIX/bin/fm-on.sh" <<'SH'
#!/usr/bin/env bash
# Record argv one per line, then the stdin text, and exit with FAKE_ON_RC.
{ printf 'argv:'; printf ' [%s]' "$@"; printf '\n'; } > "$FAKE_ON_LOG"
if [ "${1:-}" = --stdin ]; then printf 'stdin:%s\n' "$(cat)" >> "$FAKE_ON_LOG"; fi
exit "${FAKE_ON_RC:-0}"
SH
chmod +x "$FIX/bin/fm-on.sh"
export FAKE_ON_LOG="$TMP/on.log"

REG="$HOME_DIR/data/secondmates.md"
cat > "$REG" <<'EOF2'
- web - Web work (home: /h/web; scope: web; projects: a; added 2026-12-15)
- mac - Mac mini (host: mac1; root: /r/fm; home: /h/mac; scope: mac; projects: a; added 2026-12-15)
- mac2 - Explicit ssh (transport: ssh; host: mac2; root: /r/fm2; home: /h/mac2; scope: mac; projects: a; added 2026-12-15)
- bad - Bad transport (transport: carrier-pigeon; host: mac3; root: /r/fm3; home: /h/mac3; scope: mac; projects: a; added 2026-12-15)
- sse - Has no bus client config (transport: https-sse; host: box; root: /r/b; home: /h/box; scope: mac; projects: a; added 2026-12-15)
EOF2

mate() { FM_HOME="$HOME_DIR" "$FIX/bin/fm-mate.sh" "$@"; }

test_parser_transport_field() {
  local got
  # shellcheck source=bin/fm-secondmate-registry-lib.sh
  . "$ROOT/bin/fm-secondmate-registry-lib.sh"
  got=$(
    t() { if secondmate_registry_parse_line "$1"; then printf '%s|%s|%s\n' "$SECONDMATE_REGISTRY_TRANSPORT" "$SECONDMATE_REGISTRY_HOST" "$SECONDMATE_REGISTRY_HOME"; else echo BAD; fi; }
    t '- a - A (home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - A (transport: local; home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - A (transport: ssh; home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - A (host: m; root: /r; home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - A (transport: https-sse; host: m; root: /r; home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - A (transport: local; host: m; root: /r; home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - A (transport: ; home: /h/a; scope: s; projects: p; added 2026-12-15)'
    t '- a - summary (transport: ssh; host: x) text (home: /h/a; scope: s; projects: p; added 2026-12-15)'
  )
  [ "$got" = "$(printf '%s\n' 'local||/h/a' 'local||/h/a' BAD 'ssh|m|/h/a' 'https-sse|m|/h/a' BAD BAD 'local||/h/a')" ] \
    || fail "parser transport defaults and validation are wrong: $got"
  pass "parser: transport defaults to local for a home record and ssh for a host record, and bad values are malformed"
}

test_front_door_refusals() {
  local rc
  mate nosuchverb web >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 254 ] || fail "an unknown verb exits $rc, not 254"
  mate state 'bad id' >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 254 ] || fail "an unsafe mate id exits $rc, not 254"
  mate state ghost >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 254 ] || fail "an unregistered mate exits $rc, not 254"
  mate state bad >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 254 ] || fail "a malformed route line exits $rc, not 254"
  mate state sse 2>"$TMP/sse.err" >/dev/null; rc=$?
  [ "$rc" -eq 254 ] || fail "an https-sse route without a bus client config exits $rc, not 254"
  grep -q 'is not a tailscale client config' "$TMP/sse.err" \
    || fail "the https-sse refusal does not name the missing bus client config"
  # A fixture without the https-sse adapter proves the missing-adapter refusal.
  mkdir -p "$TMP/bare/bin/mate-transports"
  cp "$FIX/bin/fm-mate.sh" "$FIX/bin/fm-secondmate-registry-lib.sh" "$FIX/bin/fm-timeout-lib.sh" "$TMP/bare/bin/"
  cp "$FIX/bin/mate-transports/local.sh" "$FIX/bin/mate-transports/ssh.sh" "$TMP/bare/bin/mate-transports/"
  FM_HOME="$HOME_DIR" "$TMP/bare/bin/fm-mate.sh" state sse 2>"$TMP/sse.err" >/dev/null; rc=$?
  [ "$rc" -eq 254 ] || fail "a transport without an adapter exits $rc, not 254"
  grep -q 'no adapter is installed for transport .https-sse' "$TMP/sse.err" \
    || fail "the missing-adapter refusal does not name the transport"
  mate --bogus state web >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 254 ] || fail "an unknown option exits $rc, not 254"
  mate state >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 254 ] || fail "a missing mate id exits $rc, not 254"
  pass "front door: every refusal exits 254 and runs nothing"
}

test_local_adapter_unsupported_is_253() {
  local rc
  mate read-replies web a b c d >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 253 ] || fail "a verb the local transport lacks exits $rc, not 253"
  mate fetch-file web state/x 10 >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 253 ] || fail "fetch-file on a local mate exits $rc, not 253"
  pass "local adapter: a verb with no local meaning exits 253"
}

expect_on() {  # <expected argv line> <fm-mate args...>
  local want=$1 got rc
  shift
  : > "$FAKE_ON_LOG"
  mate "$@" </dev/null >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 0 ] || fail "fm-mate $* exited $rc"
  got=$(sed -n '1p' "$FAKE_ON_LOG")
  [ "$got" = "$want" ] || fail "fm-mate $*: fm-on got '$got', wanted '$want'"
}

test_local_adapter_stop_runs_the_control_plane() {
  : > "$FAKE_ON_LOG"
  mate stop web >/dev/null 2>&1 || fail "local stop failed"
  [ "$(cat "$FAKE_ON_LOG")" = "control: [web] [exit]" ] \
    || fail "local stop did not run fm-control.sh <id> exit: $(cat "$FAKE_ON_LOG")"
  pass "local adapter: stop runs fm-control.sh <id> exit"
}

test_ssh_adapter_maps_every_verb() {
  local C=fm-remote-secondmate-control.sh
  expect_on "argv: [mac] [$C] [send-stdin] [mac]" steer mac
  expect_on "argv: [mac] [$C] [send-stdin] [mac] [fire-and-forget]" steer mac fire-and-forget
  expect_on "argv: [mac] [$C] [key] [mac] [Escape]" key mac Escape
  expect_on "argv: [mac] [$C] [state] [mac]" state mac
  expect_on "argv: [mac] [$C] [route] [mac]" route mac
  expect_on "argv: [mac] [$C] [observe] [mac]" observe mac
  expect_on "argv: [mac] [$C] [capture] [mac] [40]" capture mac 40
  expect_on "argv: [mac] [$C] [launch] [mac] [pi] [m] [high] [herdr]" launch mac pi m high herdr
  expect_on "argv: [mac] [$C] [relaunch] [mac] [pi] [m] [high]" relaunch mac pi m high
  expect_on "argv: [mac] [$C] [retire] [mac] [--force]" retire mac --force
  expect_on "argv: [mac] [$C] [retire] [mac]" retire mac
  expect_on "argv: [mac] [$C] [sync] [mac] [abc123]" sync-code mac abc123
  expect_on "argv: [mac] [$C] [update] [mac]" update-code mac
  expect_on "argv: [mac] [fm-remote-doctor.sh] [--fix] [--backend] [herdr]" ready mac --fix --backend herdr
  expect_on "argv: [mac] [fm-remote-delta-read.sh] [state/p.status] [0] [h] [5]" read-replies mac state/p.status 0 h 5
  expect_on "argv: [mac] [fm-remote-file.sh] [get] [data/r.md] [262144]" fetch-file mac data/r.md 262144
  expect_on "argv: [mac] [fm-remote-inherit.sh] [generation]" inherit mac generation
  expect_on "argv: [mac] [fm-remote-file.sh] [put] [state/o.md] [1048576] [h] [g]" handoff mac put state/o.md 1048576 h g
  expect_on "argv: [mac] [fm-backlog-receive.sh] [x] [y]" handoff mac receive x y
  expect_on "argv: [mac] [fm-remote-home-provision.sh]" provision mac
  expect_on "argv: [mac] [fm-public-followup-collect.sh] [drain] [id1]" followup mac drain id1
  expect_on "argv: [mac] [fm-public-followup-collect.sh] [drop] [id1] [ev]" followup mac drop id1 ev
  expect_on "argv: [mac] [fm-x-followup.sh] [--clear] [w1]" followup mac clear w1
  expect_on "argv: [mac] [fm-startup-memory-budget.sh] [report]" stow-report mac
  expect_on "argv: [mac] [fm-extension.sh] [receive-transfer-bind] [--opt]" extension-bind mac --opt
  expect_on "argv: [mac2] [$C] [state] [mac2]" state mac2
  expect_on "argv: [mac] [$C] [stop] [mac]" stop mac
  pass "ssh adapter: every verb runs the same fm-on.sh command the callers ran, and an explicit ssh route behaves like the default"
}

test_ssh_adapter_stdin_and_status() {
  local rc got
  printf 'hello' | mate --stdin steer mac >/dev/null 2>&1 || fail "stdin steer failed"
  got=$(cat "$FAKE_ON_LOG")
  grep -q '^argv: \[--stdin\] \[mac\] \[fm-remote-secondmate-control.sh\] \[send-stdin\] \[mac\]$' "$FAKE_ON_LOG" \
    || fail "--stdin did not reach fm-on.sh as --stdin: $got"
  grep -qx 'stdin:hello' "$FAKE_ON_LOG" || fail "the caller's stdin did not reach fm-on.sh"
  printf 'leak' | mate steer mac >/dev/null 2>&1 || fail "steer without --stdin failed"
  grep -q '^argv: \[mac\]' "$FAKE_ON_LOG" || fail "stdin was forwarded without --stdin"
  FAKE_ON_RC=255 mate state mac >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 255 ] || fail "ssh's 255 was changed to $rc"
  FAKE_ON_RC=75 mate state mac >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 75 ] || fail "a host script status of 75 was changed to $rc"
  pass "ssh adapter: stdin is forwarded only with --stdin and exit statuses pass through unchanged"
}

test_budget_reports_124() {
  local rc
  cat > "$FIX/bin/fm-on.sh" <<'SH'
#!/usr/bin/env bash
sleep 5
SH
  mate --budget 1 state mac >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 124 ] || fail "an attempt past --budget exits $rc, not 124"
  pass "front door: --budget bounds one attempt and reports 124"
}

fm_test_run test_parser_transport_field test_front_door_refusals \
  test_local_adapter_unsupported_is_253 test_local_adapter_stop_runs_the_control_plane test_ssh_adapter_maps_every_verb \
  test_ssh_adapter_stdin_and_status test_budget_reports_124
