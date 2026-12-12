#!/usr/bin/env bash
# fm-seed-build.sh: synthetic homes in temporary folders stand in for a real
# fleet, so no real record, key or network is touched.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SCRIPT="$ROOT/bin/fm-seed-build.sh"
TMP_ROOT=$(fm_test_tmproot fm-seed-build)

# A fresh world per test: one home with the records, an open task, a closed task
# and the files that must never travel, plus a memory folder and an outside file.
new_world() {  # <name>: sets W, HOME_A, MEMORY, SEED
  W="$TMP_ROOT/$1"
  rm -rf "$W"
  HOME_A="$W/example-home"
  MEMORY="$W/memory-src"
  SEED="$W/seed"
  mkdir -p "$HOME_A/data/example-task/sub" "$HOME_A/data/closed-task" "$HOME_A/config" "$HOME_A/state" "$MEMORY"
  printf 'charter\n' > "$HOME_A/data/charter.md"
  printf 'backlog\n' > "$HOME_A/data/backlog.md"
  printf 'done\n' > "$HOME_A/data/done-archive.md"
  printf 'captain\n' > "$HOME_A/data/captain.md"
  printf 'shared\n' > "$HOME_A/data/captain-shared.md"
  printf 'learned\n' > "$HOME_A/data/learnings.md"
  printf 'mates\n' > "$HOME_A/data/secondmates.md"
  printf 'unrelated\n' > "$HOME_A/data/unrelated.md"
  printf 'notes\n' > "$HOME_A/data/example-task/notes.md"
  printf 'deep\n' > "$HOME_A/data/example-task/sub/deep.md"
  printf 'closed\n' > "$HOME_A/data/closed-task/report.md"
  printf 'pin\n' > "$HOME_A/config/example-account"
  printf 'running\n' > "$HOME_A/state/example-task.status"
  printf 'index\n' > "$MEMORY/MEMORY.md"
  printf 'note\n' > "$MEMORY/example-note.md"
  printf 'outside\n' > "$W/outside-file"
}

run() {  # <args...>: stdout and stderr kept apart in $OUT and $ERR; sets RC
  RC=0
  OUT=$("$@" 2>"$W/err") || RC=$?
  ERR=$(cat "$W/err")
}

build() {  # <extra args...>: the standard call plus the extras
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "example-home=$HOME_A" "$@"
}

seed_files() {  # the file list of the seed, relative
  (cd -P "$SEED" && find . -type f | sed 's#^\./##' | LC_ALL=C sort)
}

test_a_clean_seed_holds_the_named_records_and_a_manifest() {
  local files manifest
  new_world clean
  build --task example-task
  expect_code 0 "$RC" "a clean fleet must build (stderr: $ERR)"
  files=$(seed_files)
  assert_contains "$files" "homes/example-home/data/charter.md" "the charter is collected"
  assert_contains "$files" "homes/example-home/data/backlog.md" "the backlog is collected"
  assert_contains "$files" "homes/example-home/data/done-archive.md" "the backlog archive is collected"
  assert_contains "$files" "homes/example-home/data/captain.md" "captain.md is collected"
  assert_contains "$files" "homes/example-home/data/captain-shared.md" "captain-shared.md is collected"
  assert_contains "$files" "homes/example-home/data/learnings.md" "learnings.md is collected"
  assert_contains "$files" "homes/example-home/data/secondmates.md" "secondmates.md is collected"
  assert_contains "$files" "homes/example-home/data/example-task/notes.md" "the named task folder is collected"
  assert_contains "$files" "homes/example-home/data/example-task/sub/deep.md" "a nested task file is collected"
  assert_contains "$files" "memory/MEMORY.md" "the memory folder is collected"
  assert_contains "$files" "memory/example-note.md" "every memory file is collected"
  assert_not_contains "$files" "unrelated.md" "a data file that is not named is left behind"
  assert_not_contains "$files" "closed-task" "a task that is not named is left behind"
  assert_not_contains "$files" "example-account" "config/ never enters the seed"
  assert_not_contains "$files" "example-task.status" "state/ never enters the seed"
  assert_equals "captain" "$(cat "$SEED/homes/example-home/data/captain.md")" "a copied file keeps its content"
  manifest=$(cat "$SEED/MANIFEST.txt")
  assert_contains "$manifest" "files: 11" "the manifest counts the files"
  assert_contains "$manifest" "  charter: 1" "the manifest counts the charter class"
  assert_contains "$manifest" "  backlog: 2" "the manifest counts the backlog class"
  assert_contains "$manifest" "  preference: 4" "the manifest counts the preference class"
  assert_contains "$manifest" "  task: 2" "the manifest counts the task class"
  assert_contains "$manifest" "  memory: 2" "the manifest counts the memory class"
  assert_contains "$manifest" "memory	memory/MEMORY.md" "the manifest lists each file with its class"
  pass "a clean seed holds the named records and a manifest"
}

test_an_absent_optional_record_is_not_an_error() {
  local files
  new_world absent-record
  rm "$HOME_A/data/secondmates.md" "$HOME_A/data/captain-shared.md"
  build
  expect_code 0 "$RC" "a record that is not present must not fail the build (stderr: $ERR)"
  files=$(seed_files)
  assert_not_contains "$files" "secondmates.md" "an absent record is not invented"
  assert_not_contains "$files" "example-task" "no task folder is collected without --task"
  pass "an absent optional record is not an error"
}

test_each_forbidden_class_is_refused_and_the_partial_seed_is_removed() {
  local row path class
  for row in \
    "example-home/data/example-task/box.key|key-file|homes/example-home/data/example-task/box.key" \
    "example-home/data/example-task/service-token.json|token-file|homes/example-home/data/example-task/service-token.json" \
    "example-home/data/example-task/.env|env-file|homes/example-home/data/example-task/.env" \
    "example-home/data/example-task/.beads/dolt/table|beads-folder|homes/example-home/data/example-task/.beads" \
    "example-home/data/example-task/.beads-credential-key|beads-credential-key|homes/example-home/data/example-task/.beads-credential-key" \
    "memory-src/example-TOKEN|token-file|memory/example-TOKEN"; do
    path=${row%%|*}
    class=${row#*|}
    class=${class%%|*}
    new_world forbidden
    mkdir -p "$W/${path%/*}"
    printf 'secret-content\n' > "$W/$path"
    build --task example-task
    expect_code 1 "$RC" "a $class must refuse the build"
    assert_contains "$ERR" "refused: $class at ${row##*|}" "the refusal names the class and the file"
    assert_absent "$SEED" "the partial seed must be removed after a $class"
    assert_equals "" "$OUT" "a refused build prints no success line"
    assert_not_contains "$ERR" "secret-content" "the content of a forbidden file is never printed"
  done
  pass "each forbidden class is refused and the partial seed is removed"
}

test_a_symlink_and_a_nested_git_folder_are_skipped_and_listed() {
  local files manifest
  new_world skipped
  mkdir -p "$HOME_A/data/example-task/work/.git"
  printf 'g\n' > "$HOME_A/data/example-task/work/.git/HEAD"
  printf 'w\n' > "$HOME_A/data/example-task/work/file.md"
  ln -s "$W/outside-file" "$HOME_A/data/example-task/link-to-outside"
  rm "$HOME_A/data/learnings.md"
  ln -s "$W/outside-file" "$HOME_A/data/learnings.md"
  build --task example-task
  expect_code 0 "$RC" "a skipped path is not a refusal (stderr: $ERR)"
  files=$(seed_files)
  assert_contains "$files" "example-task/work/file.md" "a file beside a nested git folder is collected"
  assert_not_contains "$files" "work/.git" "a nested git folder is never collected"
  assert_not_contains "$files" "link-to-outside" "a symlink is never collected"
  assert_not_contains "$files" "learnings.md" "a symlinked record is never collected"
  assert_contains "$ERR" "skipped [nested-git] homes/example-home/data/example-task/work/.git" "the nested git folder is listed"
  assert_contains "$ERR" "skipped [symlink] homes/example-home/data/example-task/link-to-outside" "the symlink is listed"
  assert_contains "$ERR" "skipped [symlink] homes/example-home/data/learnings.md" "the symlinked record is listed"
  manifest=$(cat "$SEED/MANIFEST.txt")
  assert_contains "$manifest" "skipped: 3" "the manifest counts the skipped paths"
  assert_contains "$manifest" "  symlink: 2" "the manifest counts the skipped symlinks"
  assert_contains "$manifest" "  nested-git: 1" "the manifest counts the skipped nested git folders"
  pass "a symlink and a nested git folder are skipped and listed"
}

# The copy step is replaced by one that copies everything, as a future bug could
# leave it. The scan of the finished tree must still refuse and remove the seed.
test_the_scan_of_the_finished_tree_gates_the_result_when_the_copy_step_fails() {
  new_world scan-gate
  printf 'secret-content\n' > "$HOME_A/data/example-task/box.key"
  RC=0
  local out=$SEED memory=$MEMORY home=$HOME_A
  ERR=$(
    # shellcheck source=bin/fm-seed-build.sh
    . "$SCRIPT"
    put() {
      mkdir -p "$SEED/${2%/*}"
      cp -p "$1" "$SEED/$2"
      note F "$3" "$2"
    }
    main --out "$out" --memory "$memory" --home "example-home=$home" --task example-task 2>&1 >/dev/null
  ) || RC=$?
  expect_code 1 "$RC" "the scan must refuse what the copy step let through ($ERR)"
  assert_contains "$ERR" "refused: key-file at homes/example-home/data/example-task/box.key" "the scan names the file"
  assert_absent "$SEED" "the seed must be removed"
  pass "the scan of the finished tree gates the result when the copy step fails"
}

test_the_scan_refuses_a_config_or_state_folder_in_the_seed() {
  new_world scan-config
  RC=0
  local out=$SEED memory=$MEMORY home=$HOME_A
  ERR=$(
    # shellcheck source=bin/fm-seed-build.sh
    . "$SCRIPT"
    put_tree() {
      mkdir -p "$SEED/homes/example-home/config"
      printf 'pin\n' > "$SEED/homes/example-home/config/example-account"
    }
    main --out "$out" --memory "$memory" --home "example-home=$home" 2>&1 >/dev/null
  ) || RC=$?
  expect_code 1 "$RC" "a config folder in the seed must be refused ($ERR)"
  assert_contains "$ERR" "refused: config-or-state-folder at homes/example-home/config" "the scan names the folder"
  assert_absent "$SEED" "the seed must be removed"
  pass "the scan refuses a config or state folder in the seed"
}

test_a_task_id_in_no_home_is_refused_before_any_seed_exists() {
  new_world missing-task
  build --task example-task --task no-such-task
  expect_code 2 "$RC" "an unknown task id must be refused"
  assert_contains "$ERR" "no-such-task" "the message names the id"
  assert_absent "$SEED" "no seed is created for a refused call"
  pass "a task id in no home is refused before any seed exists"
}

test_bad_arguments_are_refused_with_exit_2() {
  new_world bad-args
  run "$SCRIPT" --memory "$MEMORY" --home "example-home=$HOME_A"
  expect_code 2 "$RC" "a missing --out must be refused"
  run "$SCRIPT" --out "$SEED" --home "example-home=$HOME_A"
  expect_code 2 "$RC" "a missing --memory must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY"
  expect_code 2 "$RC" "a missing --home must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "example-home=relative/path"
  expect_code 2 "$RC" "a relative home path must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "example-home=$W/no-such-home"
  expect_code 2 "$RC" "a home folder that does not exist must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$W/no-such-memory" --home "example-home=$HOME_A"
  expect_code 2 "$RC" "a memory folder that does not exist must be refused"
  assert_contains "$ERR" "memory folder does not exist" "the message names the memory folder"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "../escape=$HOME_A"
  expect_code 2 "$RC" "a home name that climbs must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "example-home=$HOME_A" --task "../escape"
  expect_code 2 "$RC" "a task id that climbs must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "example-home=$HOME_A" --home "example-home=$HOME_A"
  expect_code 2 "$RC" "two homes with one name must be refused"
  run "$SCRIPT" --out "$SEED" --memory "$MEMORY" --home "example-home=$HOME_A" --bogus
  expect_code 2 "$RC" "an unknown option must be refused"
  assert_absent "$SEED" "no refused call leaves a seed behind"
  pass "bad arguments are refused with exit 2"
}

test_the_seed_folder_must_be_new_or_empty_and_outside_the_sources() {
  new_world out-place
  mkdir -p "$SEED"
  printf 'keep\n' > "$SEED/other-file"
  build
  expect_code 2 "$RC" "a seed folder with files in it must be refused"
  assert_present "$SEED/other-file" "a refused call must not delete the folder's files"
  rm -rf "$SEED"
  run "$SCRIPT" --out "$HOME_A/data/seed" --memory "$MEMORY" --home "example-home=$HOME_A"
  expect_code 2 "$RC" "a seed inside a home must be refused"
  assert_absent "$HOME_A/data/seed" "no seed is created inside a home"
  run "$SCRIPT" --out "$W" --memory "$MEMORY" --home "example-home=$HOME_A"
  expect_code 2 "$RC" "a seed folder that contains a home must be refused"
  assert_present "$HOME_A/data/charter.md" "a refused call must not delete a source"
  mkdir -p "$SEED"
  build
  expect_code 0 "$RC" "an empty seed folder is accepted (stderr: $ERR)"
  pass "the seed folder must be new or empty and outside the sources"
}

test_a_failed_build_never_removes_a_source_or_the_outside_file() {
  new_world sources-safe
  printf 'secret-content\n' > "$HOME_A/data/example-task/box.key"
  build --task example-task
  expect_code 1 "$RC" "the build must refuse"
  assert_equals "captain" "$(cat "$HOME_A/data/captain.md")" "a source record is untouched"
  assert_present "$HOME_A/data/example-task/box.key" "the source key is untouched"
  assert_present "$W/outside-file" "a file outside the sources is untouched"
  pass "a failed build never removes a source or the outside file"
}

test_two_named_homes_keep_their_own_records() {
  local home_b files
  new_world two-homes
  home_b="$W/example-mate"
  mkdir -p "$home_b/data"
  printf 'mate-charter\n' > "$home_b/data/charter.md"
  build --home "example-mate=$home_b"
  expect_code 0 "$RC" "two homes must build (stderr: $ERR)"
  files=$(seed_files)
  assert_contains "$files" "homes/example-home/data/charter.md" "the first home keeps its charter"
  assert_contains "$files" "homes/example-mate/data/charter.md" "the second home keeps its charter"
  assert_equals "mate-charter" "$(cat "$SEED/homes/example-mate/data/charter.md")" "the records do not mix"
  pass "two named homes keep their own records"
}

test_the_script_does_not_push_use_the_network_or_open_a_port() {
  local hit
  hit=$(grep -n -i -E 'git push|git remote|curl|wget|ssh |scp |rsync|nc -l|0\.0\.0\.0|funnel|tailscale|crontab|launchctl|systemctl' "$SCRIPT" | grep -v '^[0-9]*:#' || true)
  assert_equals "" "$hit" "no push, no network call, no port, no scheduler"
  hit=$(grep -n -E '^[[:space:]]*(\.|source)[[:space:]]' "$SCRIPT" || true)
  assert_equals "" "$hit" "the script never sources a file"
  pass "the script does not push, use the network or open a port"
}

test_help_documents_the_no_push_rule_and_the_exit_codes() {
  new_world help
  run "$SCRIPT" --help
  expect_code 0 "$RC" "--help must exit 0"
  assert_contains "$OUT" "does not push" "help says the script does not push"
  assert_contains "$OUT" "Exit status" "help lists the exit codes"
  assert_contains "$OUT" "private company" "help says where the captain pushes"
  run "$SCRIPT"
  expect_code 2 "$RC" "no arguments must exit 2"
  pass "help documents the no-push rule and the exit codes"
}

fm_test_run \
  test_a_clean_seed_holds_the_named_records_and_a_manifest \
  test_an_absent_optional_record_is_not_an_error \
  test_each_forbidden_class_is_refused_and_the_partial_seed_is_removed \
  test_a_symlink_and_a_nested_git_folder_are_skipped_and_listed \
  test_the_scan_of_the_finished_tree_gates_the_result_when_the_copy_step_fails \
  test_the_scan_refuses_a_config_or_state_folder_in_the_seed \
  test_a_task_id_in_no_home_is_refused_before_any_seed_exists \
  test_bad_arguments_are_refused_with_exit_2 \
  test_the_seed_folder_must_be_new_or_empty_and_outside_the_sources \
  test_a_failed_build_never_removes_a_source_or_the_outside_file \
  test_two_named_homes_keep_their_own_records \
  test_the_script_does_not_push_use_the_network_or_open_a_port \
  test_help_documents_the_no_push_rule_and_the_exit_codes
