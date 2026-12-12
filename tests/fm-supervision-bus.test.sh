#!/usr/bin/env bash
# An enabled remote message bus keeps supervision needed (bin/fm-supervision-lib.sh),
# so an idle home keeps its watcher armed and wakes on a bus reply.
#
# Two layers:
#   PREDICATE - fm_supervision_status / fm_supervision_needed / fm_supervision_unhealthy
#               over scratch homes, including every case that must stay unchanged.
#   HOOK      - the real Claude Stop auto-arm, the caller W-4 is about, run as a
#               child of a fake harness against a scratch home with a stub arm.
# Hermetic: no real home, tmux, launchd, systemd or bus is touched.
# shellcheck disable=SC2016 # single quotes are deliberate: $FM_HOME expands inside the fake harness child
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-supervision-lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-supervision-bus)
fm_git_identity fmtest fmtest@example.invalid

# A scratch home: <home>/state and <home>/config, the layout every caller derives
# its state dir from. $2, when given, is written verbatim as config/fmbus.
new_home() {  # <name> [fmbus-content]: prints the home
  local h="$TMP_ROOT/$1"
  mkdir -p "$h/state" "$h/config"
  [ $# -lt 2 ] || printf '%s\n' "$2" > "$h/config/fmbus"
  printf '%s\n' "$h"
}

needed() {  # <home>: exit 0 when the home needs supervision
  fm_supervision_needed "$1/state" 300
}

# --- PREDICATE ----------------------------------------------------------------

test_enabled_bus_needs_supervision_in_an_idle_home() {
  local h
  h=$(new_home on $'role=client\npair=alpha\nenabled=true')
  needed "$h" || fail "an enabled bus must keep supervision needed with no work at all"
  assert_equals true "$FM_SUP_BUS" "FM_SUP_BUS reports the bus"
  assert_equals 0 "$FM_SUP_IN_FLIGHT" "no task is in flight"
  assert_equals 0 "$FM_SUP_SOURCES" "no source is registered"
  assert_equals 0 "$FM_SUP_CHECKS" "no check is registered"
  pass "an enabled bus needs supervision in an idle home"
}

test_absent_or_disabled_bus_changes_nothing() {
  local h
  h=$(new_home absent)
  if needed "$h"; then fail "a home with no config/fmbus must stay idle"; fi
  assert_equals false "$FM_SUP_BUS" "no file, no bus"
  h=$(new_home off $'role=client\nenabled=false')
  if needed "$h"; then fail "enabled=false must not need supervision"; fi
  assert_equals false "$FM_SUP_BUS" "enabled=false, no bus"
  h=$(new_home zero $'role=client\nenabled=0')
  if needed "$h"; then fail "enabled=0 must not need supervision"; fi
  h="$TMP_ROOT/no-config-dir"
  mkdir -p "$h/state"
  if needed "$h"; then fail "a home with no config dir must stay idle"; fi
  pass "an absent or disabled bus changes nothing"
}

test_enabled_key_follows_the_bus_script_reading() {
  local h
  # bin/fm-bus.sh treats a file with no enabled key as enabled, so the two
  # readers must agree or a running listener would have no armed watcher.
  h=$(new_home nokey $'role=client\npair=alpha')
  needed "$h" || fail "a file with no enabled key is an enabled bus, as in fm-bus.sh"
  # Last assignment wins and blanks around the key and value are ignored.
  h=$(new_home last $'enabled=false\n  enabled = true  ')
  needed "$h" || fail "the last enabled line must win"
  h=$(new_home last2 $'enabled=true\nenabled=false')
  if needed "$h"; then fail "the last enabled line must win when it disables"; fi
  # An unusable value is not an enabled bus: fm-bus.sh refuses to run on it.
  h=$(new_home junk 'enabled=maybe')
  if needed "$h"; then fail "an unusable enabled value must not arm supervision"; fi
  h=$(new_home prefix $'role=client\nxenabled=true\nenabled=false')
  if needed "$h"; then fail "a key that only ends in enabled must not count"; fi
  pass "the enabled key follows the bus script reading"
}

test_bus_file_is_data_and_never_sourced() {
  local h
  h=$(new_home inject "enabled=true; touch $TMP_ROOT/ran-semicolon")
  if needed "$h"; then fail "a value with trailing code is not the word true"; fi
  [ ! -e "$TMP_ROOT/ran-semicolon" ] || fail "the bus file was executed"
  h=$(new_home inject2 $'enabled=false\n$(touch '"$TMP_ROOT"$'/ran-subst)\n`touch '"$TMP_ROOT"'/ran-tick`')
  if needed "$h" 2>/dev/null; then fail "a command substitution line must not enable the bus"; fi
  [ ! -e "$TMP_ROOT/ran-subst" ] && [ ! -e "$TMP_ROOT/ran-tick" ] || fail "the bus file was executed"
  pass "the bus file is read as data and never sourced"
}

test_config_dir_comes_from_the_state_dir_not_the_real_home() {
  local h scratch
  h=$(new_home real $'role=client\nenabled=true')
  scratch="$TMP_ROOT/scratch-elsewhere"
  mkdir -p "$scratch"
  # Existing tests pass a scratch state dir while FM_HOME may name a live home
  # with a bus file. The scratch dir has no sibling config, so it must stay idle.
  if FM_HOME="$h" fm_supervision_needed "$scratch/state" 300; then
    fail "FM_HOME must not decide the bus for another state dir"
  fi
  mkdir -p "$scratch/cfg"
  printf 'enabled=true\n' > "$scratch/cfg/fmbus"
  FM_CONFIG_OVERRIDE="$scratch/cfg" fm_supervision_needed "$scratch/state" 300 \
    || fail "FM_CONFIG_OVERRIDE must select the config dir, as in the callers"
  pass "the config dir comes from the state dir or FM_CONFIG_OVERRIDE, not FM_HOME"
}

test_unchanged_cases_keep_their_answers() {
  local h
  h=$(new_home work-off 'enabled=false')
  : > "$h/state/task.meta"
  needed "$h" || fail "an in-flight task still needs supervision"
  assert_equals 1 "$FM_SUP_IN_FLIGHT" "the task is still counted"
  assert_equals false "$FM_SUP_BUS" "a disabled bus does not appear"
  # With the bus on, the existing counters keep their own meaning: only
  # FM_SUP_NEEDED widens, so every banner that reads a count stays truthful.
  h=$(new_home work-on 'enabled=true')
  : > "$h/state/task.meta"
  needed "$h" || fail "work plus a bus needs supervision"
  assert_equals 1 "$FM_SUP_IN_FLIGHT" "in-flight count is not inflated by the bus"
  assert_equals 0 "$FM_SUP_SOURCES" "source count is not inflated by the bus"
  assert_equals 0 "$FM_SUP_CHECKS" "check count is not inflated by the bus"
  h=$(new_home xmode 'enabled=false')
  : > "$h/state/x-watch.check.sh"
  needed "$h" || fail "an X-mode relay poll still needs supervision"
  pass "unchanged cases keep their answers and counters"
}

test_unhealthy_follows_the_beacon_for_a_bus_only_home() {
  local h
  h=$(new_home beacon 'enabled=true')
  fm_supervision_unhealthy "$h/state" 300 || fail "a bus-only home with no beacon must be unhealthy"
  touch "$h/state/.last-watcher-beat"
  if fm_supervision_unhealthy "$h/state" 300; then fail "a fresh beacon must be healthy"; fi
  assert_equals true "$FM_SUP_WATCHER_FRESH" "the beacon is fresh"
  h=$(new_home beacon-off 'enabled=false')
  if fm_supervision_unhealthy "$h/state" 300; then fail "a disabled bus with no beacon stays healthy, nothing rides on the watcher"; fi
  pass "unhealthy follows the beacon for a bus-only home and stays false when the bus is off"
}

# --- HOOK: the Claude Stop auto-arm -------------------------------------------

FAKEBIN=$(fm_fakebin "$TMP_ROOT/fakebin")
ln -s /bin/bash "$FAKEBIN/claude"
FAKE_CLAUDE="$FAKEBIN/claude"

# A primary home with the real hook and its sourced dependencies, and a stub arm
# that only records its call, so no watcher or fleet state is touched.
hook_home() {  # <name> [fmbus-content]: prints the home
  local d="$TMP_ROOT/$1" f
  mkdir -p "$d/state" "$d/config" "$d/bin"
  git init -q "$d"
  git -C "$d" commit -q --allow-empty -m init
  : > "$d/AGENTS.md"
  : > "$d/config/supervision-host-off"
  [ $# -lt 2 ] || printf '%s\n' "$2" > "$d/config/fmbus"
  for f in fm-claude-stop-autoarm fm-primary-scope-lib fm-supervision-lib fm-wake-lib fm-path-lib \
    fm-session-lock-lib fm-omp-process-lib fm-agy-process-lib fm-cursor-lib fm-hook-host-lib fm-lock \
    fm-lease-lib fm-afk-contract fm-classify-lib fm-timeout-lib fm-supervision-engine-lib; do
    cp "$ROOT/bin/$f.sh" "$d/bin/$f.sh"
  done
  chmod +x "$d/bin/fm-claude-stop-autoarm.sh" "$d/bin/fm-lock.sh" "$d/bin/fm-afk-contract.sh"
  cat > "$d/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
echo "$$" >> "$FM_HOME/state/arm-ran"
printf 'pending:downtime:fixture-generation\n' > "$FM_HOME/state/.watcher-down"
touch "$FM_HOME/state/.last-watcher-beat"
printf 'watcher: started pid=%s (beacon fresh)\n' "$$"
printf 'stale: fixture-win actionable\n'
exit 0
SH
  chmod +x "$d/bin/fm-watch-arm.sh"
  printf '%s\n' "$d"
}

run_hook() {  # <home>: the Stop hook as a child of the fake harness holding the lock
  local rc=0
  printf '%s\n' '{"session_id":"sess-bus","stop_hook_active":false}' \
    | FM_HOME="$1" "$FAKE_CLAUDE" -c '
        printf "%s\n" "$$" > "$FM_HOME/state/.lock"
        "$FM_HOME/bin/fm-claude-stop-autoarm.sh"
      ' >/dev/null 2>&1 || rc=$?
  return "$rc"
}

test_stop_hook_arms_an_idle_home_with_an_enabled_bus() {
  local h status=0
  h=$(hook_home hook-on $'role=client\npair=alpha\nenabled=true')
  run_hook "$h" || status=$?
  expect_code 2 "$status" "the hook must rewake for an idle home with an enabled bus"
  [ -e "$h/state/arm-ran" ] || fail "the Stop hook did not arm the watcher for the enabled bus"
  pass "the Stop hook arms the watcher in an idle home with an enabled bus"
}

test_stop_hook_stays_inert_in_an_idle_home_without_a_bus() {
  local h status=0
  h=$(hook_home hook-none)
  run_hook "$h" || status=$?
  expect_code 0 "$status" "no bus and no work must keep the hook inert"
  [ ! -e "$h/state/arm-ran" ] || fail "the hook armed an idle home with no bus"
  h=$(hook_home hook-off $'role=client\nenabled=false')
  status=0
  run_hook "$h" || status=$?
  expect_code 0 "$status" "a disabled bus must keep the hook inert"
  [ ! -e "$h/state/arm-ran" ] || fail "the hook armed an idle home with a disabled bus"
  pass "the Stop hook stays inert in an idle home with no bus or a disabled bus"
}

fm_test_run \
  test_enabled_bus_needs_supervision_in_an_idle_home \
  test_absent_or_disabled_bus_changes_nothing \
  test_enabled_key_follows_the_bus_script_reading \
  test_bus_file_is_data_and_never_sourced \
  test_config_dir_comes_from_the_state_dir_not_the_real_home \
  test_unchanged_cases_keep_their_answers \
  test_unhealthy_follows_the_beacon_for_a_bus_only_home \
  test_stop_hook_arms_an_idle_home_with_an_enabled_bus \
  test_stop_hook_stays_inert_in_an_idle_home_without_a_bus
