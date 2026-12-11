#!/usr/bin/env bash
# fm-bus.sh with transport=git (bus-transports/git.sh): the git message bus, proven against a local bare repository as
# the bus remote and synthetic data only.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GB="$ROOT/bin/fm-bus.sh"
TMP_ROOT=$(fm_test_tmproot bus-transports-git)
fm_git_identity

# A fresh bus: a bare remote plus a client home (pair alpha) and a server home
# (pairs alpha, beta). Sets REMOTE, CH (client home) and SH (server home).
new_bus() {  # <name>
  local d="$TMP_ROOT/$1"
  REMOTE="$d/bus.git"
  CH="$d/client"
  SH="$d/server"
  git init -q --bare "$REMOTE"
  mkdir -p "$CH" "$SH"
  FM_HOME="$CH" "$GB" enable --transport git --role client --remote "$REMOTE" --pair alpha >/dev/null
  FM_HOME="$SH" "$GB" enable --transport git --role server --remote "$REMOTE" --pairs alpha,beta >/dev/null
}

c() { FM_HOME="$CH" "$GB" "$@"; }
s() { FM_HOME="$SH" "$GB" "$@"; }
remote_branches() { git -C "$REMOTE" for-each-ref --format='%(refname:short)' refs/heads | sort | tr '\n' ' '; }
remote_files() {  # <branch>
  git -C "$REMOTE" ls-tree -r --name-only "$1" -- msg/
}

test_absent_config_is_off_and_role_is_never_inferred() {
  local home="$TMP_ROOT/off" out rc=0
  mkdir -p "$home"
  out=$(GITBUS_ROLE=server HOSTNAME=server-hostFM_GITBUS_ROLE=server FM_HOME="$home" "$GB" poll) || rc=$?
  expect_code 0 "$rc" "poll without config/fmbus"
  assert_equals "" "$out" "poll without config prints nothing"
  rc=0
  FM_HOME="$home" "$GB" get role >/dev/null || rc=$?
  expect_code 1 "$rc" "role is unset without a config file, whatever the environment says"
  assert_equals "false" "$(FM_HOME="$home" "$GB" get enabled)" "enabled is false without a file"
  assert_equals "" "$(FM_HOME="$home" "$GB" open-tasks)" "open-tasks prints nothing without a file"
  rc=0
  FM_HOME="$home" "$GB" send --kind task >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "send refuses when the home is not configured"
  assert_absent "$home/data/gitbus" "no bus clone is created for a home that is off"
  pass "absent config is off and the role is never inferred"
}

test_get_defaults_and_config_fields() {
  new_bus get
  assert_equals "client" "$(c get role)" "role"
  assert_equals "$REMOTE" "$(c get remote)" "remote"
  assert_equals "alpha" "$(c get pair)" "pair"
  assert_equals "alpha,beta" "$(s get pairs)" "pairs"
  assert_equals "15" "$(c get ack_limit_minutes)" "ack limit default"
  assert_equals "120" "$(c get silence_limit_minutes)" "silence limit default"
  assert_equals "60" "$(c get poll_interval_seconds)" "poll interval default"
  assert_equals "true" "$(c get enabled)" "enabled"
  local home="$TMP_ROOT/limits"
  mkdir -p "$home"
  FM_HOME="$home" "$GB" enable --transport git --role client --remote "$REMOTE" --pair alpha \
    --ack-limit-minutes 5 --silence-limit-minutes 30 --poll-interval-seconds 20 >/dev/null
  assert_equals "5" "$(FM_HOME="$home" "$GB" get ack_limit_minutes)" "configured ack limit"
  assert_equals "30" "$(FM_HOME="$home" "$GB" get silence_limit_minutes)" "configured silence limit"
  assert_equals "20" "$(FM_HOME="$home" "$GB" get poll_interval_seconds)" "configured poll interval"
  pass "get prints configured values and the documented defaults"
}

test_enable_refuses_bad_input() {
  local home="$TMP_ROOT/bad" rc
  mkdir -p "$home"
  rc=0; FM_HOME="$home" "$GB" enable --transport git --role client --remote r >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "client without pair"
  rc=0; FM_HOME="$home" "$GB" enable --transport git --role server --remote r --pair a >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "server with --pair"
  rc=0; FM_HOME="$home" "$GB" enable --transport git --role boss --remote r --pair a >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "unknown role"
  rc=0; FM_HOME="$home" "$GB" enable --transport git --role client --remote r --pair 'a/in' >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "pair with a slash"
  rc=0; FM_HOME="$home" "$GB" enable --transport git --role client --remote 'https://u:pw@host/r.git' --pair a >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "remote that embeds a password"
  rc=0; FM_HOME="$home" "$GB" enable --transport git --role client --remote r --pair a --ack-limit-minutes 0 >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "zero limit"
  pass "enable refuses a bad role, pair, remote or limit"
}

test_client_send_commits_one_file_to_the_in_branch_only() {
  new_bus send
  local out f
  out=$(c send --kind task --id 7f3a --body 'build the alpha change')
  assert_equals "delivered 7f3a alpha/in" "$out" "send reports delivery"
  assert_equals "alpha/in " "$(remote_branches)" "only alpha/in exists on the bus"
  assert_equals "1" "$(git -C "$REMOTE" rev-list --count alpha/in)" "one commit"
  f=$(remote_files alpha/in)
  case "$f" in msg/[0-9]*T[0-9]*Z-7f3a.md) ;; *) fail "unexpected file name: $f" ;; esac
  assert_equals "1" "$(printf '%s\n' "$f" | wc -l | tr -d ' ')" "exactly one file"
  out=$(git -C "$REMOTE" show "alpha/in:$f")
  assert_contains "$out" $'---\nid: 7f3a\nkind: task\nre: -\n---' "front matter"
  assert_contains "$out" "build the alpha change" "body"
  pass "a client send commits one message file to its in branch only"
}

test_wrong_writer_is_refused_before_any_push() {
  new_bus writer
  local rc=0
  # The remote logs every push that reaches it; a refusal must leave no trace.
  printf '#!/bin/sh\necho push >> "%s/pushes"\n' "$REMOTE" > "$REMOTE/hooks/pre-receive"
  chmod +x "$REMOTE/hooks/pre-receive"
  s send --kind ack --pair alpha --dir in >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "server writing an in branch"
  rc=0; c send --kind task --dir out >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "client writing an out branch"
  rc=0; c send --kind task --pair beta >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "client writing another pair"
  rc=0; s send --kind ack --pair gamma >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "server writing a pair it does not serve"
  rc=0; s send --kind ack >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "server without --pair"
  assert_absent "$REMOTE/pushes" "no push reached the remote"
  assert_equals "" "$(remote_branches)" "no branch was created"
  assert_absent "$SH/data/gitbus" "the refusing home never created a clone"
  pass "a home without the writer role is refused before any push"
}

test_kinds_and_credentials() {
  new_bus kinds
  local k rc fake
  for k in task steer answer status question ack "done" failed blocked; do
    [ "$k" != task ] || { c send --kind task --id "k-$k" >/dev/null || fail "kind $k refused"; continue; }
    c send --kind "$k" --re k-task >/dev/null || fail "kind $k refused"
  done
  assert_equals "9" "$(remote_files alpha/in | wc -l | tr -d ' ')" "nine kinds, nine files"
  rc=0; c send --kind chat >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "unknown kind"
  # Synthetic token shapes are built at run time so no scanner sees a literal.
  fake="glpat-$(printf 'a%.0s' $(seq 1 20))"
  rc=0; c send --kind steer --body "use $fake please" >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "token-shaped body"
  rc=0; c send --kind steer --body "password=$(printf 'x%.0s' $(seq 1 12))" >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "password assignment"
  rc=0; c send --kind steer --body "-----BEGIN RSA PRIVATE KEY-----" >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "private key header"
  assert_equals "9" "$(remote_files alpha/in | wc -l | tr -d ' ')" "refused messages were never committed"
  pass "kinds are validated and credential-shaped bodies are refused"
}

test_failed_push_stays_queued_and_retries_with_the_same_id() {
  new_bus queue
  local out rc=0 n
  mv "$REMOTE" "$REMOTE.away"
  out=$(c send --kind task --id 9c1d --body one 2>"$TMP_ROOT/queue.err") || rc=$?
  expect_code 4 "$rc" "send exit code when the push fails"
  assert_equals "" "$out" "no delivery is reported"
  assert_contains "$(cat "$TMP_ROOT/queue.err")" "not delivered: message 9c1d is queued" "stderr names the id"
  assert_contains "$(c open-tasks)" "9c1d" "a queued task is already an open task"
  mv "$REMOTE.away" "$REMOTE"
  out=$(c send --kind task --id 9c1d)
  assert_equals "delivered 9c1d alpha/in" "$out" "retry with the same id delivers"
  n=$(remote_files alpha/in | wc -l | tr -d ' ')
  assert_equals "1" "$n" "the retry did not add a second message"
  # A queued message is also flushed by poll.
  mv "$REMOTE" "$REMOTE.away"
  c send --kind steer --id 4e2f --re 9c1d >/dev/null 2>&1 || true
  mv "$REMOTE.away" "$REMOTE"
  c poll >/dev/null
  assert_equals "2" "$(remote_files alpha/in | wc -l | tr -d ' ')" "poll pushed the queued message"
  pass "a failed push keeps the message queued and a retry reuses the id"
}

test_poll_prints_unhandled_messages_and_never_marks_them() {
  new_bus poll
  local out rc=0 again
  assert_equals "" "$(s poll)" "an empty bus prints nothing"
  c send --kind task --id 7f3a --body 'first' >/dev/null
  c send --kind steer --id 8a8a --re 7f3a --body 'second' >/dev/null
  out=$(s poll)
  assert_equals "2" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "two lines"
  assert_contains "$out" "alpha/in"$'\t'"7f3a"$'\t'"task"$'\t'"-"$'\t' "task line"
  assert_contains "$out" "alpha/in"$'\t'"8a8a"$'\t'"steer"$'\t'"7f3a"$'\t' "steer line"
  printf '%s\n' "$out" | head -n1 | grep -Eq $'^alpha/in\t7f3a\ttask\t-\t[0-9]+$' || fail "line format: $out"
  again=$(s poll)
  assert_equals "$out" "$again" "poll never marks a message handled"
  # The client reads only out: its own in messages are never listed to it.
  assert_equals "" "$(c poll)" "a client does not read its own in branch"
  mv "$REMOTE" "$REMOTE.away"
  s poll >/dev/null 2>&1 || rc=$?
  expect_code 4 "$rc" "poll exits non-zero when the fetch fails"
  mv "$REMOTE.away" "$REMOTE"
  pass "poll prints the documented lines, is repeatable and fails only on fetch"
}

test_ack_makes_a_message_handled_and_duplicates_are_ignored() {
  new_bus ack
  local d out other rc=0
  c send --kind task --id 7f3a >/dev/null
  # A second file with the same id, as a buggy or replaying writer would push.
  other="$TMP_ROOT/ack/other"
  git clone -q "$REMOTE" "$other" 2>/dev/null
  git -C "$other" checkout -q alpha/in
  d=$(git -C "$other" ls-tree -r --name-only HEAD -- msg/ | head -n1)
  mkdir -p "$other/msg"
  git -C "$other" show "HEAD:$d" > "$other/msg/20300101T000000Z-7f3a.md"
  git -C "$other" add msg
  git -C "$other" commit -qm dup
  git -C "$other" push -q origin alpha/in
  out=$(s poll)
  assert_equals "1" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "the duplicate id is listed once"
  s ack 7f3a
  assert_equals "" "$(s poll)" "an acked id is not listed again, duplicate included"
  s ack 7f3a || fail "acking twice must be a no-op"
  s ack nope-id >/dev/null 2>&1 || rc=$?
  expect_code 2 "$rc" "acking an unknown id"
  pass "ack marks an id handled once and duplicates are ignored"
}

test_state_and_clone_live_in_private_areas_with_a_per_branch_marker() {
  new_bus private
  c send --kind task --id 7f3a >/dev/null
  s poll >/dev/null
  s ack 7f3a
  assert_present "$SH/data/gitbus/repo/HEAD" "bus clone under data/"
  assert_absent "$SH/projects" "nothing is registered under projects/"
  assert_equals "$(git -C "$REMOTE" rev-parse alpha/in)" "$(cat "$SH/state/gitbus/marker/alpha__in")" "the marker is the last handled commit"
  # A new message after the marker is the only one listed.
  c send --kind steer --id 5b5b --re 7f3a >/dev/null
  assert_equals "alpha/in"$'\t'"5b5b" "$(s poll | cut -f1,2)" "only the message after the marker"
  pass "the clone and the state live in the private data and state areas"
}

test_a_client_fetches_only_its_own_pair() {
  new_bus scope
  s send --kind ack --pair beta --id 1111 >/dev/null
  s send --kind ack --pair alpha --id 2222 --re 7f3a >/dev/null
  c poll >/dev/null
  assert_equals "alpha/out" "$(git -C "$CH/data/gitbus/repo" for-each-ref --format='%(refname:strip=3)' refs/remotes/origin | sort | tr '\n' ' ' | sed 's/ $//')" "the client holds no other pair"
  pass "a client never fetches another pair's branches"
}

test_open_tasks_tracks_ack_status_and_done() {
  new_bus tasks
  local line
  c send --kind task --id 7f3a >/dev/null
  line=$(c open-tasks)
  printf '%s\n' "$line" | grep -Eq $'^7f3a\t[0-9]+\t-\t-$' || fail "fresh task: $line"
  s send --kind ack --pair alpha --re 7f3a >/dev/null
  c poll >/dev/null
  line=$(c open-tasks)
  printf '%s\n' "$line" | grep -Eq $'^7f3a\t[0-9]+\t[0-9]+\t-$' || fail "acked task: $line"
  s send --kind status --pair alpha --re 7f3a --body working >/dev/null
  c poll >/dev/null
  line=$(c open-tasks)
  printf '%s\n' "$line" | grep -Eq $'^7f3a\t[0-9]+\t[0-9]+\t[0-9]+$' || fail "status task: $line"
  s send --kind "done" --pair alpha --id d0d0 --re 7f3a --body 'MR url' >/dev/null
  c poll >/dev/null
  assert_contains "$(c open-tasks)" "7f3a" "an unhandled done leaves the task open"
  c ack d0d0
  assert_equals "" "$(c open-tasks)" "the acked done finishes the task"
  pass "open-tasks reports sent, ack and last status epochs until done is acked"
}

test_disable_keeps_reading_until_open_tasks_end() {
  new_bus disable
  local rc=0 out
  c send --kind task --id 7f3a >/dev/null
  out=$(c disable)
  assert_contains "$out" "1 open task" "disable names the open task"
  assert_equals "false" "$(c get enabled)" "disabled"
  assert_present "$CH/config/fmbus" "config is kept while a task is open"
  c send --kind task >/dev/null 2>&1 || rc=$?
  expect_code 3 "$rc" "no new task after disable"
  c send --kind steer --re 7f3a >/dev/null || fail "a steer for an open task is still allowed"
  s send --kind "done" --pair alpha --id d0d0 --re 7f3a >/dev/null
  assert_contains "$(c poll)" "d0d0" "done is still delivered after disable"
  c ack d0d0
  mv "$REMOTE" "$REMOTE.away"
  c poll >/dev/null || fail "a drained disabled home must not touch the network"
  mv "$REMOTE.away" "$REMOTE"
  # Disabling with no open task removes the config; --abandon forgets open tasks.
  assert_contains "$(c disable)" "config removed" "drained disable removes the file"
  assert_absent "$CH/config/fmbus" "config removed"
  c enable --transport git --role client --remote "$REMOTE" --pair alpha >/dev/null
  c send --kind task --id 6e6e >/dev/null
  assert_contains "$(c disable --abandon)" "config removed" "abandon drops the open task"
  assert_equals "" "$(c open-tasks)" "no task after abandon"
  pass "disable keeps reading while tasks are open and sends no new task"
}

test_reenable_keeps_settings() {
  new_bus reenable
  c enable --transport git --role client --remote "$REMOTE" --pair alpha --ack-limit-minutes 7 >/dev/null
  c send --kind task --id 7f3a >/dev/null
  c disable >/dev/null
  c enable >/dev/null
  assert_equals "true" "$(c get enabled)" "re-enabled"
  assert_equals "7" "$(c get ack_limit_minutes)" "limits survive disable and enable"
  pass "enable with no arguments re-enables and keeps the settings"
}

test_fmbus_is_not_on_the_inheritance_allowlist() {
  local list
  list=$(bash -c ". '$ROOT/bin/fm-config-inherit-lib.sh' && printf '%s' \"\$FM_INHERITABLE_CONFIG\"")
  [ -n "$list" ] || fail "could not read the inheritance allowlist"
  case " $list " in *" fmbus "*) fail "fmbus must not be inheritable" ;; esac
  pass "config/fmbus is not on the config inheritance allowlist"
}

fm_test_run \
  test_absent_config_is_off_and_role_is_never_inferred \
  test_get_defaults_and_config_fields \
  test_enable_refuses_bad_input \
  test_client_send_commits_one_file_to_the_in_branch_only \
  test_wrong_writer_is_refused_before_any_push \
  test_kinds_and_credentials \
  test_failed_push_stays_queued_and_retries_with_the_same_id \
  test_poll_prints_unhandled_messages_and_never_marks_them \
  test_ack_makes_a_message_handled_and_duplicates_are_ignored \
  test_state_and_clone_live_in_private_areas_with_a_per_branch_marker \
  test_a_client_fetches_only_its_own_pair \
  test_open_tasks_tracks_ack_status_and_done \
  test_disable_keeps_reading_until_open_tasks_end \
  test_reenable_keeps_settings \
  test_fmbus_is_not_on_the_inheritance_allowlist
