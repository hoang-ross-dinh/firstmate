#!/usr/bin/env bash
# fm-seed-restore.sh: a seed built by fm-seed-build.sh from synthetic homes is
# restored into temporary target folders, so no real record is touched.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BUILD="$ROOT/bin/fm-seed-build.sh"
SCRIPT="$ROOT/bin/fm-seed-restore.sh"
TMP_ROOT=$(fm_test_tmproot fm-seed-restore)

# A fresh world per test: a seed with two homes and a memory folder, and empty
# target folders for each of them.
new_world() {  # <name>: sets W, SEED, TARGET_A, TARGET_B, TARGET_MEM
  local src home_a home_b mem
  W="$TMP_ROOT/$1"
  rm -rf "$W"
  src="$W/src"
  home_a="$src/example-home"
  home_b="$src/example-mate"
  mem="$src/memory"
  SEED="$W/seed"
  TARGET_A="$W/new/example-home"
  TARGET_B="$W/new/example-mate"
  TARGET_MEM="$W/new/memory"
  mkdir -p "$home_a/data/example-task" "$home_b/data" "$mem" "$TARGET_A" "$TARGET_B" "$TARGET_MEM"
  printf 'charter-a\n' > "$home_a/data/charter.md"
  printf 'captain-a\n' > "$home_a/data/captain.md"
  printf 'notes\n' > "$home_a/data/example-task/notes.md"
  printf 'charter-b\n' > "$home_b/data/charter.md"
  printf 'memory-index\n' > "$mem/MEMORY.md"
  printf 'outside\n' > "$W/outside-file"
  "$BUILD" --out "$SEED" --memory "$mem" --home "example-home=$home_a" --home "example-mate=$home_b" \
    --task example-task > /dev/null 2>&1 || fail "fixture: the seed did not build"
}

run() {  # <args...>: stdout and stderr kept apart in $OUT and $ERR; sets RC
  RC=0
  OUT=$("$@" 2>"$W/err") || RC=$?
  ERR=$(cat "$W/err")
}

restore() {  # <extra args...>: the standard call plus the extras
  run "$SCRIPT" --seed "$SEED" --home "example-home=$TARGET_A" --home "example-mate=$TARGET_B" \
    --memory "$TARGET_MEM" "$@"
}

test_a_restore_into_empty_targets_places_every_file() {
  new_world empty-targets
  restore
  expect_code 0 "$RC" "a clean restore must exit 0 (stderr: $ERR)"
  assert_equals "charter-a" "$(cat "$TARGET_A/data/charter.md")" "the first home gets its charter"
  assert_equals "captain-a" "$(cat "$TARGET_A/data/captain.md")" "the first home gets its preference record"
  assert_equals "notes" "$(cat "$TARGET_A/data/example-task/notes.md")" "the task folder is placed"
  assert_equals "charter-b" "$(cat "$TARGET_B/data/charter.md")" "the second home gets its own charter"
  assert_equals "memory-index" "$(cat "$TARGET_MEM/MEMORY.md")" "the memory folder is placed"
  assert_absent "$TARGET_A/MANIFEST.txt" "the manifest is not placed in a home"
  assert_contains "$OUT" "placed: 5" "the count of placed files"
  assert_contains "$OUT" "skipped (already present): 0" "the count of skipped files"
  assert_contains "$OUT" "failed: 0" "the count of failed files"
  pass "a restore into empty targets places every file"
}

test_an_existing_file_is_skipped_listed_and_counted() {
  new_world skip-existing
  mkdir -p "$TARGET_A/data"
  printf 'local-edit\n' > "$TARGET_A/data/captain.md"
  restore
  expect_code 0 "$RC" "a skip is as planned and must exit 0 (stderr: $ERR)"
  assert_equals "local-edit" "$(cat "$TARGET_A/data/captain.md")" "an existing file is never overwritten"
  assert_contains "$OUT" "skipped (already present): $TARGET_A/data/captain.md" "the skipped file is listed"
  assert_contains "$OUT" "placed: 4" "the other files are placed"
  assert_contains "$OUT" "skipped (already present): 1" "the skip count"
  assert_equals "charter-a" "$(cat "$TARGET_A/data/charter.md")" "a file beside the skipped one is placed"
  pass "an existing file is skipped, listed and counted"
}

test_a_second_restore_skips_everything_and_still_succeeds() {
  new_world twice
  restore
  expect_code 0 "$RC" "the first restore must succeed"
  restore
  expect_code 0 "$RC" "the second restore must succeed (stderr: $ERR)"
  assert_contains "$OUT" "placed: 0" "nothing new is placed"
  assert_contains "$OUT" "skipped (already present): 5" "every file is skipped"
  pass "a second restore skips everything and still succeeds"
}

test_force_replaces_an_existing_file() {
  new_world force
  mkdir -p "$TARGET_A/data"
  printf 'local-edit\n' > "$TARGET_A/data/captain.md"
  restore --force
  expect_code 0 "$RC" "a forced restore must exit 0 (stderr: $ERR)"
  assert_equals "captain-a" "$(cat "$TARGET_A/data/captain.md")" "--force replaces the file with the seed copy"
  assert_contains "$OUT" "replaced: 1" "the replace count"
  assert_contains "$OUT" "skipped (already present): 0" "nothing is skipped with --force"
  pass "--force replaces an existing file"
}

test_force_replaces_a_symlink_without_writing_through_it() {
  new_world force-link
  mkdir -p "$TARGET_A/data"
  ln -s "$W/outside-file" "$TARGET_A/data/captain.md"
  restore --force
  expect_code 0 "$RC" "a forced restore over a symlink must exit 0 (stderr: $ERR)"
  assert_equals "outside" "$(cat "$W/outside-file")" "the file behind the symlink is untouched"
  [ ! -L "$TARGET_A/data/captain.md" ] || fail "the symlink must be replaced by a real file"
  assert_equals "captain-a" "$(cat "$TARGET_A/data/captain.md")" "the seed copy is in place"
  pass "--force replaces a symlink without writing through it"
}

test_a_missing_target_folder_is_refused_and_nothing_is_placed() {
  new_world missing-target
  rm -rf "$TARGET_B"
  restore
  expect_code 2 "$RC" "a missing target folder must be refused"
  assert_contains "$ERR" "the target folder does not exist: $TARGET_B" "the message names the folder"
  assert_absent "$TARGET_A/data" "nothing is placed in the other targets"
  assert_absent "$TARGET_MEM/MEMORY.md" "no memory file is placed either"
  rm -rf "$TARGET_MEM"
  mkdir -p "$TARGET_B"
  restore
  expect_code 2 "$RC" "a missing memory target must be refused"
  assert_contains "$ERR" "memory target folder does not exist" "the message names the memory folder"
  pass "a missing target folder is refused and nothing is placed"
}

test_home_names_must_match_between_the_seed_and_the_call() {
  new_world names
  run "$SCRIPT" --seed "$SEED" --home "example-home=$TARGET_A" --memory "$TARGET_MEM"
  expect_code 2 "$RC" "a home in the seed with no --home must be refused"
  assert_contains "$ERR" "example-mate" "the message names the home"
  run "$SCRIPT" --seed "$SEED" --home "example-home=$TARGET_A" --home "example-mate=$TARGET_B" \
    --home "example-typo=$TARGET_B" --memory "$TARGET_MEM"
  expect_code 2 "$RC" "a --home that is not in the seed must be refused"
  assert_contains "$ERR" "example-typo" "the message names the typo"
  run "$SCRIPT" --seed "$SEED" --home "example-home=$TARGET_A" --home "example-mate=$TARGET_B"
  expect_code 2 "$RC" "memory files with no --memory must be refused"
  assert_contains "$ERR" "--memory" "the message asks for --memory"
  assert_absent "$TARGET_A/data" "a refused call places nothing"
  pass "home names must match between the seed and the call"
}

test_an_invalid_seed_is_refused_before_anything_is_placed() {
  new_world invalid
  rm "$SEED/homes/example-mate/data/charter.md"
  restore
  expect_code 3 "$RC" "a seed that lost a file must be refused"
  assert_contains "$ERR" "do not match" "the message says the manifest does not match"
  assert_absent "$TARGET_A/data" "nothing is placed from a broken seed"
  new_world extra-file
  printf 'extra\n' > "$SEED/homes/example-home/data/extra.md"
  restore
  expect_code 3 "$RC" "a seed with an extra file must be refused"
  new_world seed-link
  ln -s "$W/outside-file" "$SEED/homes/example-home/data/link.md"
  restore
  expect_code 3 "$RC" "a seed with a symlink must be refused"
  assert_contains "$ERR" "symlink" "the message names the symlink"
  new_world no-manifest
  rm "$SEED/MANIFEST.txt"
  restore
  expect_code 3 "$RC" "a seed with no manifest must be refused"
  assert_absent "$TARGET_A/data" "nothing is placed from a seed with no manifest"
  pass "an invalid seed is refused before anything is placed"
}

test_a_folder_where_a_file_belongs_is_a_failure_not_a_silent_skip() {
  new_world dir-clash
  mkdir -p "$TARGET_A/data/captain.md"
  restore --force
  expect_code 1 "$RC" "an unplaceable file must exit 1"
  assert_contains "$OUT" "failed: 1" "the failure count"
  assert_contains "$ERR" "is a folder" "the message says why"
  assert_equals "charter-a" "$(cat "$TARGET_A/data/charter.md")" "the other files are still placed"
  pass "a folder where a file belongs is a failure, not a silent skip"
}

test_bad_arguments_exit_2_and_help_documents_the_exit_codes() {
  new_world usage
  run "$SCRIPT" --home "example-home=$TARGET_A"
  expect_code 2 "$RC" "a missing --seed must be refused"
  run "$SCRIPT" --seed "$SEED"
  expect_code 2 "$RC" "a missing --home must be refused"
  run "$SCRIPT" --seed "relative/seed" --home "example-home=$TARGET_A"
  expect_code 2 "$RC" "a relative seed path must be refused"
  run "$SCRIPT" --seed "$W/no-such-seed" --home "example-home=$TARGET_A"
  expect_code 2 "$RC" "a seed folder that does not exist must be refused"
  run "$SCRIPT" --seed "$SEED" --home "example-home=relative"
  expect_code 2 "$RC" "a relative home path must be refused"
  run "$SCRIPT" --bogus
  expect_code 2 "$RC" "an unknown option must be refused"
  run "$SCRIPT" --help
  expect_code 0 "$RC" "--help must exit 0"
  assert_contains "$OUT" "Exit status" "help lists the exit codes"
  assert_contains "$OUT" "--force" "help documents --force"
  pass "bad arguments exit 2 and help documents the exit codes"
}

test_the_script_uses_no_network_and_sources_no_file() {
  local hit
  hit=$(grep -n -i -E 'git push|git remote|curl|wget|ssh |scp |rsync|nc -l|0\.0\.0\.0|funnel|tailscale|crontab|launchctl|systemctl' "$SCRIPT" | grep -v '^[0-9]*:#' || true)
  assert_equals "" "$hit" "no push, no network call, no port, no scheduler"
  hit=$(grep -n -E '^[[:space:]]*(\.|source)[[:space:]]' "$SCRIPT" || true)
  assert_equals "" "$hit" "the script never sources a file"
  pass "the script uses no network and sources no file"
}

fm_test_run \
  test_a_restore_into_empty_targets_places_every_file \
  test_an_existing_file_is_skipped_listed_and_counted \
  test_a_second_restore_skips_everything_and_still_succeeds \
  test_force_replaces_an_existing_file \
  test_force_replaces_a_symlink_without_writing_through_it \
  test_a_missing_target_folder_is_refused_and_nothing_is_placed \
  test_home_names_must_match_between_the_seed_and_the_call \
  test_an_invalid_seed_is_refused_before_anything_is_placed \
  test_a_folder_where_a_file_belongs_is_a_failure_not_a_silent_skip \
  test_bad_arguments_exit_2_and_help_documents_the_exit_codes \
  test_the_script_uses_no_network_and_sources_no_file
