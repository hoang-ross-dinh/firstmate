#!/usr/bin/env bash
# Behavior tests for bin/fm-recap-write-pretool-check.sh: it denies a hand-written
# write to the recap board file and allows reads, the board scripts, and message
# text that only names the file. Synthetic commands only, nothing is executed.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GUARD="$ROOT/bin/fm-recap-write-pretool-check.sh"

# expect <allow|deny> <command> <label>
expect() {
  local want=$1 cmd=$2 label=$3 rc err
  err=$("$GUARD" --command "$cmd" 2>&1 >/dev/null)
  rc=$?
  if [ "$want" = deny ]; then
    [ "$rc" -eq 2 ] || fail "$label: expected deny (exit 2), got $rc"
    assert_contains "$err" "bin/fm-board-item.sh" "$label: the deny reason names the script"
  else
    [ "$rc" -eq 0 ] || fail "$label: expected allow (exit 0), got $rc: $err"
    [ -z "$err" ] || fail "$label: allow printed output: $err"
  fi
}

test_denies_writes() {
  expect deny "python3 -c \"import json; json.dump({}, open('data/recap.json','w'))\"" "inline json.dump"
  expect deny "python3 -c \"from pathlib import Path; Path('data/recap.json').write_text('{}')\"" "write_text"
  expect deny "cp /tmp/new.json data/recap.json" "cp onto the file"
  expect deny "cp -f /tmp/new.json data/recap.json" "cp -f onto the file"
  expect deny "mv /tmp/new.json data/recap.json" "mv onto the file"
  expect deny "echo '{}' > data/recap.json" "redirect onto the file"
  expect deny "echo '{}' >> data/recap.json" "append onto the file"
  expect deny "jq . /tmp/a.json | tee data/recap.json" "tee onto the file"
  expect deny "sed -i '' 's/a/b/' data/recap.json" "sed -i on the file"
  pass "writes to the board file are denied"
}

test_allows_reads_and_scripts() {
  expect allow "python3 -c \"import json; print(json.load(open('data/recap.json')))\"" "load-only read"
  expect allow "cat data/recap.json" "cat"
  expect allow "jq . data/recap.json" "jq read"
  expect allow "grep -n theme data/recap.json" "grep"
  expect allow "cp data/recap.json /tmp/backup.json" "cp to another name"
  expect allow "cp -p data/recap.json /tmp/backup.json" "cp -p to another name"
  expect allow "bin/fm-board-item.sh data/recap.json --key t1 --summary hi" "board item script"
  expect allow "bin/fm-recap-publish.sh publish data/recap.json" "publish script"
  expect allow "ls -l" "an unrelated command"
  pass "reads and board scripts are allowed"
}

test_script_does_not_cover_a_hand_dump() {
  expect deny "bin/fm-board-item.sh --help; python3 -c \"json.dump({}, open('data/recap.json','w'))\"" "script call beside a dump"
  pass "a script call does not cover a hand dump"
}

test_message_text_passes() {
  expect allow "bin/fm-send.sh t1 'do not json.dump into data/recap.json, use the script: cp x data/recap.json'" "fm-send text"
  expect allow "FM_HOME=/x bin/fm-send.sh t1 \"never write > data/recap.json\"" "fm-send text with an env prefix"
  expect allow "git commit -m 'guard blocks json.dump to recap.json'" "git commit message"
  pass "message text that names the file is allowed"
}

test_stdin_payload_and_fail_open() {
  local out rc
  out=$(printf '%s' '{"tool_input":{"command":"echo 1 > data/recap.json"}}' | "$GUARD" --claude 2>&1 >/dev/null); rc=$?
  [ "$rc" -eq 2 ] || fail "stdin Claude payload: expected exit 2, got $rc"
  out=$(printf '%s' '{"toolInput":{"command":"echo 1 > data/recap.json"}}' | "$GUARD" 2>&1 >/dev/null); rc=$?
  [ "$rc" -eq 2 ] || fail "stdin Grok payload: expected exit 2, got $rc"
  out=$(printf '%s' 'not json' | "$GUARD" 2>&1); rc=$?
  [ "$rc" -eq 0 ] && [ -z "$out" ] || fail "malformed stdin must fail open"
  out=$(printf '' | "$GUARD" 2>&1); rc=$?
  [ "$rc" -eq 0 ] && [ -z "$out" ] || fail "empty stdin must fail open"
  pass "stdin payloads and fail-open"
}

test_shellcheck_clean() {
  command -v shellcheck >/dev/null 2>&1 || { pass "shellcheck absent, skipped"; return 0; }
  shellcheck "$GUARD" || fail "shellcheck found problems"
  pass "shellcheck clean"
}

fm_test_run test_denies_writes test_allows_reads_and_scripts test_script_does_not_cover_a_hand_dump \
  test_message_text_passes test_stdin_payload_and_fail_open test_shellcheck_clean
