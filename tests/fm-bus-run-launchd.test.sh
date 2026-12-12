#!/usr/bin/env bash
# fm-bus.sh run, the launchd keep-alive agent and the session-start reload.
# Nothing here touches the real launchd, systemd or tmux: launchctl is a fake on
# PATH that keeps its loaded set in a temporary folder, HOME is temporary, and
# the transport is a stub that records how it was started.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GB="$ROOT/bin/fm-bus.sh"
TMP_ROOT=$(fm_test_tmproot fm-bus-run-launchd)
FAKE_BIN="$TMP_ROOT/fakebin"
LC="$TMP_ROOT/launchd"
mkdir -p "$FAKE_BIN" "$LC/loaded" "$TMP_ROOT/home-dir"
export HOME="$TMP_ROOT/home-dir"
export PATH="$FAKE_BIN:$PATH"
export FM_FAKE_LC="$LC"
UID_NOW=$(id -u)

# A loaded label is a file. bootstrap fails for a loaded label, as the real one does.
cat > "$FAKE_BIN/launchctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FM_FAKE_LC/calls"
case "$1" in
  list) [ -e "$FM_FAKE_LC/loaded/$2" ] || exit 113 ;;
  bootstrap)
    label=$(sed -n 's|.*<key>Label</key><string>\(.*\)</string>.*|\1|p' "$3")
    [ ! -e "$FM_FAKE_LC/loaded/$label" ] || exit 5
    [ ! -e "$FM_FAKE_LC/fail-bootstrap" ] || exit 5
    : > "$FM_FAKE_LC/loaded/$label" ;;
  bootout)
    label=${2##*/}
    [ -e "$FM_FAKE_LC/loaded/$label" ] || exit 3
    rm -f "$FM_FAKE_LC/loaded/$label" ;;
esac
exit 0
SH
chmod +x "$FAKE_BIN/launchctl"

# The stub records its argv and the settings the daemon would read, then exits.
STUB="$TMP_ROOT/stub.py"
cat > "$STUB" <<'SH'
#!/usr/bin/env bash
if [ "$1" = open-tasks ]; then cat "$FM_FAKE_LC/tasks" 2>/dev/null; exit 0; fi
printf 'argv=%s\nrole=%s\npair=%s\ninbox=%s\nhome=%s\n' "$*" "${FMBUS_ROLE:-}" "${FMBUS_PAIR:-}" "${FM_BUS_INBOX:-}" "${FM_HOME:-}" > "$FM_FAKE_LC/run.out"
exit 0
SH
chmod +x "$STUB"
export FM_BUS_TAILSCALE="$STUB"

reset_lc() { rm -f "$LC/loaded/"* "$LC/calls" "$LC/tasks" "$LC/run.out" "$LC/fail-bootstrap"; rm -rf "$HOME/Library"; }
calls() { cat "$LC/calls" 2>/dev/null || true; }

enable_client() {  # <home>
  FM_HOME=$1 "$GB" enable --role client --pair alpha --url https://box.example.invalid \
    --server-cert /x/s.crt --client-cert /x/c.crt --client-key /x/c.key
}
enable_server() {  # <home>
  FM_HOME=$1 "$GB" enable --role server --pairs alpha --server-cert /x/s.crt --server-key /x/s.key \
    --client-certs alpha:/x/a.crt
}
plist_of() { printf '%s/Library/LaunchAgents/com.example.firstmate-bus.%s.plist\n' "$HOME" "$1"; }

# --- D-1: run ----------------------------------------------------------------

test_run_listen_execs_the_transport_for_this_home() {
  reset_lc
  local h="$TMP_ROOT/run1/home" out
  FM_BUS_OS=Linux enable_client "$h" >/dev/null
  FM_BUS_OS=Linux FM_HOME="$h" "$GB" run listen || fail "run listen failed"
  out=$(cat "$LC/run.out")
  assert_contains "$out" "argv=listen --home $h" "the verb and --home reach the transport"
  assert_contains "$out" "role=client" "config keys are exported as FMBUS_*"
  assert_contains "$out" "pair=alpha" "the pair is exported"
  assert_contains "$out" "inbox=$ROOT/bin/fm-inbox.sh" "the inbox tool path is set next to fm-bus.sh"
  FM_BUS_INBOX=/example/inbox.sh FM_BUS_OS=Linux FM_HOME="$h" "$GB" run listen
  assert_contains "$(cat "$LC/run.out")" "inbox=/example/inbox.sh" "an inbox path from the environment wins"
  pass "run listen reads config/fmbus, sets the inbox path and execs the transport"
}

test_run_serve_needs_a_server_home_and_run_refuses_the_rest() {
  reset_lc
  local h="$TMP_ROOT/run2/s" c="$TMP_ROOT/run2/c" g="$TMP_ROOT/run2/g" rc
  FM_BUS_OS=Linux enable_server "$h" >/dev/null
  FM_HOME="$h" "$GB" run serve || fail "run serve failed"
  assert_contains "$(cat "$LC/run.out")" "argv=serve --home $h" "run serve starts the service"
  FM_BUS_OS=Linux enable_client "$c" >/dev/null
  rc=0; FM_HOME="$c" "$GB" run serve >/dev/null 2>&1 || rc=$?
  assert_equals 3 "$rc" "a client cannot run serve"
  rc=0; FM_HOME="$TMP_ROOT/run2/none" "$GB" run listen >/dev/null 2>&1 || rc=$?
  assert_equals 2 "$rc" "no config means no daemon"
  rc=0; FM_HOME="$c" "$GB" run >/dev/null 2>&1 || rc=$?
  assert_equals 2 "$rc" "run needs a verb"
  rc=0; FM_HOME="$c" "$GB" run flush >/dev/null 2>&1 || rc=$?
  assert_equals 2 "$rc" "run takes only serve or listen"
  FM_HOME="$g" "$GB" enable --transport git --role client --remote git@git.example.invalid:x/bus.git --pair alpha >/dev/null
  rc=0; FM_HOME="$g" "$GB" run listen >/dev/null 2>&1 || rc=$?
  assert_equals 3 "$rc" "the git transport has no daemon"
  pass "run serve needs role=server and run refuses a missing config, a bad verb and the git transport"
}

# --- D-2, D-3, D-4, D-8: the launchd agent ------------------------------------

test_enable_installs_a_keep_alive_only_agent_on_macos() {
  reset_lc
  local h="$TMP_ROOT/agent1/lab-home" p out k
  p=$(plist_of lab-home)
  FM_BUS_OS=Darwin enable_client "$h" >/dev/null || fail "enable failed"
  assert_present "$p" "the plist is written"
  out=$(cat "$p")
  assert_contains "$out" "<key>Label</key><string>com.example.firstmate-bus.lab-home</string>" "label from the home folder name"
  assert_contains "$out" "<string>$ROOT/bin/fm-bus.sh</string>" "absolute path of this checkout"
  assert_contains "$out" "<string>run</string>" "runs fm-bus.sh run"
  assert_contains "$out" "<string>listen</string>" "runs listen"
  assert_contains "$out" "<key>FM_HOME</key><string>$h</string>" "absolute path of the home"
  assert_contains "$out" "<key>RunAtLoad</key><true/>" "RunAtLoad"
  assert_contains "$out" "<key>KeepAlive</key><true/>" "KeepAlive"
  assert_contains "$out" "<string>$h/state/fmbus-listen.log</string>" "logs live under the home state folder"
  # D-8: the agent keeps a process alive and never starts a job on a schedule.
  for k in StartInterval StartCalendarInterval WatchPaths QueueDirectories StartOnMount; do
    assert_not_contains "$out" "<key>$k</key>" "no $k key"
  done
  assert_contains "$(calls)" "bootstrap gui/$UID_NOW $p" "the agent is loaded"
  assert_contains "$(FM_BUS_OS=Darwin FM_HOME=$h "$GB" status)" "agent: loaded com.example.firstmate-bus.lab-home" "D-4 status says loaded"
  pass "enable installs and loads a keep-alive-only agent for a macOS client, and status reports it"
}

test_enable_installs_nothing_on_linux_or_for_a_server_or_git() {
  reset_lc
  local out
  FM_BUS_OS=Linux enable_client "$TMP_ROOT/agent2/linux" >/dev/null
  FM_BUS_OS=Darwin enable_server "$TMP_ROOT/agent2/server" >/dev/null
  FM_BUS_OS=Darwin FM_HOME="$TMP_ROOT/agent2/gitc" "$GB" enable --transport git --role client --remote git@git.example.invalid:x/bus.git --pair alpha >/dev/null
  assert_absent "$HOME/Library" "no LaunchAgents folder was made"
  assert_equals "" "$(calls)" "launchctl was never called"
  out=$(FM_BUS_OS=Linux FM_HOME="$TMP_ROOT/agent2/linux" "$GB" status)
  assert_not_contains "$out" "agent:" "status prints no agent line off macOS"
  pass "Linux, a server role and the git transport install nothing"
}

test_enable_again_rewrites_the_plist_for_a_moved_home_and_refuses_a_name_clash() {
  reset_lc
  local a="$TMP_ROOT/agent3/a/home" b="$TMP_ROOT/agent3/b/home" p rc
  p=$(plist_of home)
  FM_BUS_OS=Darwin enable_client "$a" >/dev/null
  # The home moves: its folder name, so its label, stays. enable must repair the one plist.
  mkdir -p "$TMP_ROOT/agent3/b" && mv "$a" "$b"
  FM_BUS_OS=Darwin enable_client "$b" >/dev/null || fail "enable after a move failed"
  assert_contains "$(cat "$p")" "<key>FM_HOME</key><string>$b</string>" "the plist names the new home"
  assert_not_contains "$(cat "$p")" "$a" "the old path is gone"
  assert_equals 1 "$(find "$HOME/Library/LaunchAgents" -name '*.plist' | wc -l | tr -d ' ')" "still one plist"
  # A second live home with the same folder name must not take over the label.
  rc=0; FM_BUS_OS=Darwin enable_client "$a" >/dev/null 2>&1 || rc=$?
  assert_equals 3 "$rc" "a name clash with a live home is refused"
  assert_contains "$(cat "$p")" "<key>FM_HOME</key><string>$b</string>" "the first home keeps its agent"
  pass "enable again rewrites the plist after a move and refuses a clash with a live home"
}

test_disable_removes_the_agent_only_with_the_config() {
  reset_lc
  local h="$TMP_ROOT/agent4/h4" p
  p=$(plist_of h4)
  FM_BUS_OS=Darwin enable_client "$h" >/dev/null
  printf 't1\t100\t-\t-\n' > "$LC/tasks"
  FM_BUS_OS=Darwin FM_HOME="$h" "$GB" disable >/dev/null
  assert_present "$p" "an open task keeps the agent, so the listener keeps reading (M-5)"
  assert_present "$LC/loaded/com.example.firstmate-bus.h4" "the agent is still loaded"
  assert_contains "$(cat "$h/config/fmbus")" "enabled=false" "the config only switches off"
  rm -f "$LC/tasks"
  FM_BUS_OS=Darwin FM_HOME="$h" "$GB" disable >/dev/null
  assert_absent "$p" "D-3 the plist is removed with the config"
  assert_absent "$LC/loaded/com.example.firstmate-bus.h4" "D-3 the agent is unloaded"
  assert_contains "$(calls)" "bootout gui/$UID_NOW/com.example.firstmate-bus.h4" "unloaded by label"
  pass "disable unloads and removes the agent when it removes the config, and keeps it while tasks are open"
}

test_failed_load_is_reported_and_status_names_a_missing_agent() {
  reset_lc
  local h="$TMP_ROOT/agent5/h5" rc out
  : > "$LC/fail-bootstrap"
  rc=0; FM_BUS_OS=Darwin enable_client "$h" >/dev/null 2>&1 || rc=$?
  assert_equals 4 "$rc" "a failed load exits 4"
  out=$(FM_BUS_OS=Darwin FM_HOME="$h" "$GB" status)
  assert_contains "$out" "agent: not loaded com.example.firstmate-bus.h5" "status says not loaded"
  assert_contains "$out" "problem: the launchd agent is not loaded" "status names the fault"
  pass "a failed load exits 4 and status reports the agent as not loaded"
}

# --- D-5: session start ------------------------------------------------------

test_ensure_agent_reloads_a_missing_agent_and_never_restarts_a_loaded_one() {
  reset_lc
  local h="$TMP_ROOT/agent6/h6" n
  FM_BUS_OS=Darwin enable_client "$h" >/dev/null
  : > "$LC/calls"
  FM_BUS_OS=Darwin FM_HOME="$h" "$GB" ensure-agent
  assert_not_contains "$(calls)" "bootstrap" "a loaded agent is left alone"
  assert_not_contains "$(calls)" "bootout" "a healthy listener is never restarted"
  rm -f "$LC/loaded/com.example.firstmate-bus.h6"
  FM_BUS_OS=Darwin FM_HOME="$h" "$GB" ensure-agent
  assert_present "$LC/loaded/com.example.firstmate-bus.h6" "a missing agent is loaded again"
  n=$(calls | grep -c '^bootstrap')
  assert_equals 1 "$n" "one bootstrap"
  rm -f "$LC/loaded/com.example.firstmate-bus.h6"; : > "$LC/calls"
  sed -i.bak 's/^enabled=true/enabled=false/' "$h/config/fmbus"
  FM_BUS_OS=Darwin FM_HOME="$h" "$GB" ensure-agent
  assert_equals "" "$(calls | grep bootstrap || true)" "a disabled bus loads nothing"
  FM_BUS_OS=Darwin FM_HOME="$TMP_ROOT/agent6/no-config" "$GB" ensure-agent
  FM_BUS_OS=Linux FM_HOME="$h" "$GB" ensure-agent
  assert_equals "" "$(calls | grep bootstrap || true)" "no config and Linux load nothing"
  pass "ensure-agent loads a missing agent for an enabled client and does nothing otherwise"
}

test_session_start_calls_ensure_agent_on_the_locked_path_only() {
  local f="$ROOT/bin/fm-session-start.sh" line
  line=$(grep -n 'fm-bus.sh" ensure-agent' "$f" | head -1 | cut -d: -f1)
  [ -n "$line" ] || fail "session start does not call fm-bus.sh ensure-agent"
  # The call sits inside the locked, non-read-only block and its failure never stops the digest.
  sed -n "$((line - 12)),${line}p" "$f" | grep -q 'REEMIT" -eq 0' || fail "ensure-agent is not limited to a full start"
  sed -n "${line}p" "$f" | grep -q '|| true' || fail "ensure-agent can stop the digest"
  pass "session start calls ensure-agent once, on a full locked start, best effort"
}

# --- D-6, W-5: the guide -------------------------------------------------------

test_setup_guide_has_the_box_units_and_the_laptop_doorbell_rule() {
  local g="$ROOT/docs/remote-message-bus-setup.md" units k
  units=$(sed -n '/^```ini/,/^```/p' "$g")
  assert_contains "$units" "ExecStart=/srv/example/firstmate/bin/fm-bus.sh run serve" "serve unit"
  assert_contains "$units" "ExecStart=/srv/example/firstmate/bin/fm-bus.sh run listen" "listen unit"
  assert_contains "$units" "Restart=always" "units restart"
  assert_contains "$units" "PrivateTmp=false" "the doorbell needs the user tmux socket"
  for k in OnCalendar OnUnitActiveSec OnBootSec "[Timer]"; do
    assert_not_contains "$units" "$k" "D-8 no $k in a unit"
  done
  assert_contains "$(cat "$g")" "typed keys collide with the chat box" "W-5 the laptop has no doorbell pane, with the reason"
  pass "the guide gives restart-always units with PrivateTmp off and no timer, and explains the laptop without a doorbell"
}

test_default_environment_is_not_the_real_launchd() {
  # Honesty guard: if this ever fails, the other tests in this file may be writing to the real user account.
  case "$(command -v launchctl)" in "$FAKE_BIN"/*) ;; *) fail "launchctl is not the fake" ;; esac
  case "$HOME" in "$TMP_ROOT"/*) ;; *) fail "HOME is not temporary" ;; esac
  pass "the tests run against a fake launchctl and a temporary HOME"
}

test_default_environment_is_not_the_real_launchd
test_run_listen_execs_the_transport_for_this_home
test_run_serve_needs_a_server_home_and_run_refuses_the_rest
test_enable_installs_a_keep_alive_only_agent_on_macos
test_enable_installs_nothing_on_linux_or_for_a_server_or_git
test_enable_again_rewrites_the_plist_for_a_moved_home_and_refuses_a_name_clash
test_disable_removes_the_agent_only_with_the_config
test_failed_load_is_reported_and_status_names_a_missing_agent
test_ensure_agent_reloads_a_missing_agent_and_never_restarts_a_loaded_one
test_session_start_calls_ensure_agent_on_the_locked_path_only
test_setup_guide_has_the_box_units_and_the_laptop_doorbell_rule

echo "# fm-bus-run-launchd.test.sh: all assertions passed"
