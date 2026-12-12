#!/usr/bin/env bash
# fm-stow-pull.sh: every case uses a local bare repo as the backup remote and
# synthetic files, so no network and no real backup repo is touched.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SCRIPT="$ROOT/bin/fm-stow-pull.sh"
TMP_ROOT=$(fm_test_tmproot fm-stow-pull)

# A fresh laptop home plus a bare remote with one snapshot commit per test.
# $SNAP is the commit the box would report on the bus.
new_world() {  # <name>: sets HOME_DIR, REMOTE, WORK and SNAP
  local base="$TMP_ROOT/$1"
  HOME_DIR="$base/home"
  REMOTE="$base/remote.git"
  WORK="$base/work"
  mkdir -p "$HOME_DIR/config"
  git init -q --bare -b main "$REMOTE"
  git init -q -b main "$WORK"
  mkdir -p "$WORK/home-a/data"
  echo "note" > "$WORK/home-a/data/notes.md"
  git -C "$WORK" add -A
  git -C "$WORK" -c user.name=t -c user.email=t@example.invalid commit -qm snapshot
  git -C "$WORK" push -q "$REMOTE" main
  SNAP=$(git -C "$WORK" rev-parse HEAD)
  printf 'remote=%s\n' "$REMOTE" > "$HOME_DIR/config/stow-cluster-backup"
}

run() {  # <args...>: stdout then stderr, with the exit code on the last line
  local out rc=0
  out=$(env FM_HOME="$HOME_DIR" "$SCRIPT" "$@" 2>&1) || rc=$?
  printf '%s\n%s' "$out" "$rc"
}
code() { printf '%s' "${1##*$'\n'}"; }

push_more() {  # <file> [<content>]: add a commit to the remote and set SNAP2
  mkdir -p "$(dirname "$WORK/$1")"
  echo "${2:-x}" > "$WORK/$1"
  git -C "$WORK" add -A
  git -C "$WORK" -c user.name=t -c user.email=t@example.invalid commit -qm more
  git -C "$WORK" push -q "$REMOTE" main
  SNAP2=$(git -C "$WORK" rev-parse HEAD)
}

test_a_present_sha_is_pulled_and_printed() {
  local r
  new_world ok
  r=$(run "$SNAP")
  expect_code 0 "$(code "$r")" "a reported sha on the branch must pass"
  assert_contains "$r" "ok $SNAP" "the full sha is printed"
  assert_present "$HOME_DIR/data/stow-cluster/backup/home-a/data/notes.md" "the files are checked out"
  pass "a present sha is pulled and printed"
}

test_an_abbreviated_sha_resolves_to_the_full_sha() {
  local r
  new_world abbrev
  r=$(run "${SNAP:0:9}")
  expect_code 0 "$(code "$r")" "an abbreviated sha must pass"
  assert_contains "$r" "ok $SNAP" "the full sha is printed"
  pass "an abbreviated sha resolves to the full sha"
}

test_a_second_pull_gets_the_newer_commit() {
  local r
  new_world second
  run "$SNAP" >/dev/null
  push_more home-a/data/later.md
  r=$(run "$SNAP2")
  expect_code 0 "$(code "$r")" "the newer snapshot must pass"
  assert_present "$HOME_DIR/data/stow-cluster/backup/home-a/data/later.md" "the new file arrives"
  pass "a second pull gets the newer commit"
}

test_an_unknown_sha_fails_with_exit_5() {
  local r
  new_world unknown
  r=$(run 0123456789abcdef0123456789abcdef01234567)
  expect_code 5 "$(code "$r")" "a sha the repo lacks must fail"
  assert_contains "$r" "is not in the backup repo" "the reason is named"
  pass "an unknown sha fails with exit 5"
}

test_a_sha_off_the_branch_fails_with_exit_5() {
  local r
  new_world rewritten
  run "$SNAP" >/dev/null
  # A rewritten remote leaves the old commit as an object in the local copy,
  # so only the on-branch check can tell it is no longer the box's snapshot.
  git -C "$WORK" checkout -q --orphan fresh
  echo n > "$WORK/new.md"
  git -C "$WORK" add -A
  git -C "$WORK" -c user.name=t -c user.email=t@example.invalid commit -qm fresh
  git -C "$WORK" push -q -f "$REMOTE" fresh:main
  r=$(run "$SNAP")
  expect_code 5 "$(code "$r")" "a commit off the backup branch must fail"
  assert_contains "$r" "is not on branch main" "the reason is named"
  pass "a sha off the branch fails with exit 5"
}

test_missing_or_incomplete_config_fails_with_exit_3() {
  local r
  new_world noconf
  rm "$HOME_DIR/config/stow-cluster-backup"
  r=$(run "$SNAP")
  expect_code 3 "$(code "$r")" "no config file must fail"
  assert_contains "$r" "missing config file" "the reason is named"
  : > "$HOME_DIR/config/stow-cluster-backup"
  r=$(run "$SNAP")
  expect_code 3 "$(code "$r")" "no remote line must fail"
  assert_contains "$r" "no remote= line" "the reason is named"
  pass "missing or incomplete config fails with exit 3"
}

test_an_unreachable_remote_fails_with_exit_4_and_hides_the_url() {
  local r
  new_world unreach
  printf 'remote=%s\n' "$TMP_ROOT/unreach/no-such.git" > "$HOME_DIR/config/stow-cluster-backup"
  r=$(run "$SNAP")
  expect_code 4 "$(code "$r")" "a failed fetch must fail"
  assert_not_contains "$r" "no-such.git" "the remote is never printed"
  pass "an unreachable remote fails with exit 4 and hides the url"
}

test_a_forbidden_path_is_refused_before_checkout() {
  local r f
  for f in secrets/box.key .beads/issues.db home-a/data/beads-credential; do
    new_world "forbid-$(printf '%s' "$f" | tr -c 'a-z' '-')"
    push_more "$f" secret
    r=$(run "$SNAP2")
    expect_code 6 "$(code "$r")" "a forbidden path ($f) must fail"
    assert_not_contains "$r" "$f" "the path itself is not echoed"
    assert_absent "$HOME_DIR/data/stow-cluster/backup/$f" "the forbidden file is never checked out"
  done
  pass "a forbidden path is refused before checkout"
}

test_library_files_named_credentials_are_not_refused() {
  local r
  new_world library
  push_more home-a/data/task/venv/lib/credentials.py x
  r=$(run "$SNAP2")
  expect_code 0 "$(code "$r")" "a bare credential in a name is not a forbidden class"
  pass "library files named credentials are not refused"
}

test_a_bad_sha_is_a_usage_error() {
  local r
  new_world usage
  r=$(run 'abc; touch pwned')
  expect_code 2 "$(code "$r")" "a non-hex value must fail"
  r=$(run abc)
  expect_code 2 "$(code "$r")" "a short value must fail"
  r=$(run)
  expect_code 2 "$(code "$r")" "no argument must fail"
  assert_absent "$HOME_DIR/pwned" "the value is never run"
  pass "a bad sha is a usage error"
}

test_config_is_parsed_not_executed() {
  local r
  new_world parse
  printf 'remote=%s\n# note\ntouch %s\n' "$REMOTE" "$HOME_DIR/ran" > "$HOME_DIR/config/stow-cluster-backup"
  r=$(run "$SNAP")
  expect_code 0 "$(code "$r")" "a stray line must not break the pull"
  assert_absent "$HOME_DIR/ran" "a config line must not run as code"
  pass "config is parsed, not executed"
}

fm_test_run \
  test_a_present_sha_is_pulled_and_printed \
  test_an_abbreviated_sha_resolves_to_the_full_sha \
  test_a_second_pull_gets_the_newer_commit \
  test_an_unknown_sha_fails_with_exit_5 \
  test_a_sha_off_the_branch_fails_with_exit_5 \
  test_missing_or_incomplete_config_fails_with_exit_3 \
  test_an_unreachable_remote_fails_with_exit_4_and_hides_the_url \
  test_a_forbidden_path_is_refused_before_checkout \
  test_library_files_named_credentials_are_not_refused \
  test_a_bad_sha_is_a_usage_error \
  test_config_is_parsed_not_executed
