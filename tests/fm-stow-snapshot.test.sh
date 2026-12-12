#!/usr/bin/env bash
# fm-stow-snapshot.sh: synthetic homes and a local bare repository stand in for
# the box homes and the private backup remote, so no network is touched.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SCRIPT="$ROOT/bin/fm-stow-snapshot.sh"
TMP_ROOT=$(fm_test_tmproot fm-stow-snapshot)

# A fresh fleet per test: FM_HOME with config, two homes with data/ and config/,
# and a bare repository as the backup remote.
new_fleet() {  # <name>: sets BOX, REMOTE and the two home paths
  BOX="$TMP_ROOT/$1"
  REMOTE="$BOX/remote.git"
  HOME_A="$BOX/homes/alpha"
  HOME_B="$BOX/homes/beta"
  mkdir -p "$BOX/fmhome/config" "$HOME_A/data/notes" "$HOME_A/config" "$HOME_B/data"
  git init -q --bare "$REMOTE"
  printf '# the example homes\n%s\n\n%s\n' "$HOME_A" "$HOME_B" > "$BOX/fmhome/config/stow-snapshot-homes"
  printf '%s\n' "$REMOTE" > "$BOX/fmhome/config/stow-snapshot-remote"
  printf '# backlog\n- item one\n' > "$HOME_A/data/backlog.md"
  printf 'x\n' > "$HOME_A/data/notes/plan.md"
  printf 'mode=on\n' > "$HOME_A/config/example-setting"
  printf 'beta notes\n' > "$HOME_B/data/learnings.md"
}

run() {  # <args...>: stdout and stderr kept apart in $OUT and $ERR; sets RC
  RC=0
  OUT=$("$@" 2>"$BOX/err") || RC=$?
  ERR=$(cat "$BOX/err")
}

snap() {  # <args...>
  run env FM_HOME="$BOX/fmhome" "$SCRIPT" "$@"
}

remote_files() {  # the file list of the remote branch
  git -C "$REMOTE" ls-tree -r --name-only main
}

# A stage repository whose index holds one planted path, as a bug in the copy
# filter could leave it.
plant() {  # <path>
  local stage="$BOX/fmhome/state/stow-snapshot"
  mkdir -p "$stage"
  git -C "$stage" init -q
  mkdir -p "$stage/$(dirname "$1")"
  printf 'secret\n' > "$stage/$1"
  git -C "$stage" add -f "$1"
}

test_check_names_each_forbidden_path_class() {
  local row path class
  for row in \
    "homes/a/data/fmbus/certs/box.key|key-file" \
    "homes/a/data/api-token.json|token-file" \
    "homes/a/config/TOKEN|token-file" \
    "homes/a/data/.beads/dolt/x|beads-folder" \
    "homes/a/data/.beads-credential-key|beads-credential-key"; do
    path=${row%|*}
    class=${row#*|}
    new_fleet check-class
    rm -rf "$BOX/fmhome/state"
    plant "$path"
    snap check
    expect_code 1 "$RC" "a staged $class must fail the check"
    assert_contains "$ERR" "$class" "the check names the class of $path"
    assert_contains "$ERR" "$path" "the check names the offending path"
  done
  pass "check names each forbidden path class"
}

test_check_passes_a_clean_stage_and_an_absent_stage() {
  new_fleet check-clean
  snap check
  expect_code 0 "$RC" "no stage is a pass"
  plant "homes/a/data/notes.md"
  snap check
  expect_code 0 "$RC" "an allowed path is a pass"
  pass "check passes a clean stage and an absent stage"
}

test_push_refuses_missing_config_before_any_side_effect() {
  new_fleet missing-conf
  rm "$BOX/fmhome/config/stow-snapshot-remote"
  snap push
  expect_code 2 "$RC" "a missing remote config must refuse"
  assert_contains "$ERR" "config/stow-snapshot-remote" "the message names the missing file"
  assert_absent "$BOX/fmhome/state" "a refused run must not create the stage"
  printf '%s\n' "$REMOTE" > "$BOX/fmhome/config/stow-snapshot-remote"
  rm "$BOX/fmhome/config/stow-snapshot-homes"
  snap push
  expect_code 2 "$RC" "a missing homes config must refuse"
  assert_contains "$ERR" "config/stow-snapshot-homes" "the message names the missing file"
  : > "$BOX/fmhome/config/stow-snapshot-homes"
  snap push
  expect_code 2 "$RC" "an empty homes config must refuse"
  assert_equals "" "$OUT" "a refusal prints no SHA"
  pass "push refuses missing config before any side effect"
}

test_push_refuses_a_bad_home_entry() {
  new_fleet bad-home
  printf 'relative/path\n' > "$BOX/fmhome/config/stow-snapshot-homes"
  snap push
  expect_code 2 "$RC" "a relative home must refuse"
  printf '%s\n%s\n' "$HOME_A" "$BOX/other/alpha" > "$BOX/fmhome/config/stow-snapshot-homes"
  mkdir -p "$BOX/other/alpha"
  snap push
  expect_code 2 "$RC" "two homes with one name must refuse"
  assert_contains "$ERR" "alpha" "the message names the clashing name"
  pass "push refuses a bad home entry"
}

test_push_stages_data_and_config_prints_only_the_sha_and_skips_forbidden_paths() {
  local files head
  new_fleet push-ok
  mkdir -p "$HOME_A/data/fmbus/certs" "$HOME_A/data/.beads/dolt" "$HOME_B/config" "$HOME_A/data/work/.git"
  printf 'k\n' > "$HOME_A/data/fmbus/certs/box.key"
  printf 'k\n' > "$HOME_A/data/.beads-credential-key"
  printf 'd\n' > "$HOME_A/data/.beads/dolt/table"
  printf 't\n' > "$HOME_B/config/service-token"
  printf 'g\n' > "$HOME_A/data/work/.git/HEAD"
  printf 'outside\n' > "$BOX/outside-file"
  ln -s "$BOX/outside-file" "$HOME_A/data/link-to-outside"
  snap push
  expect_code 0 "$RC" "a clean fleet must push (stderr: $ERR)"
  head=$(git -C "$REMOTE" rev-parse main)
  assert_equals "$head" "$OUT" "stdout is the pushed SHA and nothing else"
  files=$(remote_files)
  assert_contains "$files" "homes/alpha/data/backlog.md" "the backlog is staged"
  assert_contains "$files" "homes/alpha/data/notes/plan.md" "nested data is staged"
  assert_contains "$files" "homes/alpha/config/example-setting" "config is staged"
  assert_contains "$files" "homes/beta/data/learnings.md" "the second home is staged"
  assert_not_contains "$files" "box.key" "a .key file is never pushed"
  assert_not_contains "$files" "beads" "no beads data is pushed"
  assert_not_contains "$files" "service-token" "a token file is never pushed"
  assert_not_contains "$files" "work/.git" "a nested git directory is never pushed"
  assert_not_contains "$files" "link-to-outside" "a symlink is never pushed"
  assert_contains "$ERR" "skipped [key-file] alpha/data/fmbus/certs/box.key" "a skipped path is reported"
  assert_contains "$ERR" "skipped [beads-folder] alpha/data/.beads" "a pruned beads folder is reported"
  pass "push stages data and config, prints only the SHA and skips forbidden paths"
}

test_the_allowlist_keeps_harness_context_and_leaves_out_task_work_files() {
  local files t f
  new_fleet allowlist
  t="$HOME_A/data/task-one"
  mkdir -p "$t/venv/lib" "$HOME_A/data/fmbus/queue"
  printf 'r\n' > "$t/report.md"
  printf '{}\n' > "$t/meta.json"
  printf 'l\n' > "$t/run.log"
  printf 't\n' > "$t/dump.txt"
  printf 'j\n' > "$t/build.jar"
  printf 'p\n' > "$t/script.py"
  printf 'y\n' > "$t/job.yaml"
  printf 'y\n' > "$t/job.yml"
  printf 's\n' > "$t/run.sh"
  printf 'j\n' > "$t/Main.java"
  printf 'r\n' > "$t/req.txt"
  printf 'b\n' > "$t/old.bak"
  printf 'c\n' > "$t/Main.class"
  printf 'c\n' > "$t/server.crt"
  mkdir -p "$t/env/lib/site-packages/pkg" "$t/env/lib/site-packages/pkg-1.0.dist-info" \
    "$t/node_modules/m" "$t/.venv/lib" "$t/x.egg-info" "$t/a/__pycache__"
  printf 'p\n' > "$t/env/lib/site-packages/pkg/helper.py"
  printf 'p\n' > "$t/env/lib/site-packages/pkg/credentials.py"
  printf '{}\n' > "$t/env/lib/site-packages/pkg-1.0.dist-info/meta.json"
  printf 'p\n' > "$t/node_modules/m/index.json"
  printf 'p\n' > "$t/.venv/lib/a.py"
  printf 'p\n' > "$t/x.egg-info/a.md"
  printf 'p\n' > "$t/a/__pycache__/a.py"
  mkdir -p "$HOME_A/state/terminal-outcomes" "$HOME_A/state/logs"
  printf '{}\n' > "$HOME_A/state/branch-outcomes.jsonl"
  printf '{}\n' > "$HOME_A/state/terminal-outcomes/one.json"
  printf 'x\n' > "$HOME_A/state/other.status"
  printf 'x\n' > "$HOME_A/state/logs/a.json"
  printf '{}\n' > "$HOME_A/data/recap.json"
  printf 'e\n' > "$HOME_A/data/archive.bak"
  printf 'q\n' > "$HOME_A/data/fmbus/queue/note.msg"
  snap push
  expect_code 0 "$RC" "the push must succeed (stderr: $ERR)"
  files=$(remote_files)
  assert_contains "$files" "homes/alpha/data/task-one/report.md" "a task-folder .md is staged"
  assert_contains "$files" "homes/alpha/data/task-one/meta.json" "a task-folder .json is staged"
  assert_contains "$files" "homes/alpha/data/recap.json" "a data/ file is staged"
  assert_contains "$files" "homes/alpha/data/archive.bak" "a data/ file of any type is staged"
  assert_contains "$files" "homes/alpha/data/fmbus/queue/note.msg" "bus state is staged whole"
  for f in script.py job.yaml job.yml run.sh Main.java req.txt old.bak; do
    assert_contains "$files" "homes/alpha/data/task-one/$f" "a task-folder $f is staged"
  done
  assert_contains "$files" "homes/alpha/state/branch-outcomes.jsonl" "the branch history is staged"
  assert_contains "$files" "homes/alpha/state/terminal-outcomes/one.json" "the terminal history is staged"
  assert_not_contains "$files" "state/other.status" "another state/ file is left out"
  assert_not_contains "$files" "state/logs" "another state/ folder is left out"
  assert_not_contains "$files" "run.log" "a task-folder .log is left out"
  assert_not_contains "$files" "dump.txt" "a task-folder .txt is left out"
  assert_not_contains "$files" "build.jar" "a task-folder .jar is left out"
  assert_not_contains "$files" "Main.class" "a task-folder .class is left out"
  assert_not_contains "$files" "helper.py" "a .py under site-packages is left out"
  assert_not_contains "$files" "credentials.py" "a library credentials.py never reaches the stage"
  assert_not_contains "$files" "dist-info" "a .dist-info folder is left out"
  assert_not_contains "$files" "node_modules" "a node_modules folder is left out"
  assert_not_contains "$files" ".venv" "a .venv folder is left out"
  assert_not_contains "$files" "egg-info" "an .egg-info folder is left out"
  assert_not_contains "$files" "__pycache__" "a __pycache__ folder is left out"
  assert_not_contains "$files" "server.crt" "a task-folder .crt is left out"
  assert_contains "$ERR" "work file(s) left out" "the left-out files are counted"
  assert_not_contains "$ERR" "run.log" "a left-out file is not listed one by one"
  pass "the allowlist keeps harness context and leaves out task work files"
}

test_a_pip_target_folder_with_any_name_is_left_out_and_its_neighbours_are_kept() {
  local files t
  new_fleet pip-target
  t="$HOME_A/data/docker-tests"
  mkdir -p "$t/devdeps/site/pkg" "$t/devdeps/site/pkg-1.0.dist-info"
  printf 'p\n' > "$t/devdeps/site/pkg/mod.py"
  printf '{}\n' > "$t/devdeps/site/pkg/data.json"
  printf 'p\n' > "$t/devdeps/site/pkg/README.md"
  printf 'p\n' > "$t/devdeps/site/top.py"
  printf 'm\n' > "$t/devdeps/site/pkg-1.0.dist-info/METADATA.md"
  printf 'r\n' > "$t/devdeps/req.txt"
  printf 'o\n' > "$t/override.yml"
  printf 'r\n' > "$t/report.md"
  snap push
  expect_code 0 "$RC" "the push must succeed (stderr: $ERR)"
  files=$(remote_files)
  assert_not_contains "$files" "devdeps/site/" "a pip target folder is left out whole, whatever its name"
  assert_contains "$files" "homes/alpha/data/docker-tests/devdeps/req.txt" "a file beside the target folder is staged"
  assert_contains "$files" "homes/alpha/data/docker-tests/override.yml" "a file above the target folder is staged"
  assert_contains "$files" "homes/alpha/data/docker-tests/report.md" "a report is staged"
  pass "a pip target folder with any name is left out and its neighbours are kept"
}

test_the_one_megabyte_cap_skips_task_and_config_files_but_not_data_or_bus_files() {
  local files big=1048577
  new_fleet size-cap
  mkdir -p "$HOME_A/data/fmbus"
  head -c "$big" /dev/zero > "$HOME_A/data/recap-iterations.jsonl"
  head -c "$big" /dev/zero > "$HOME_A/data/fmbus/seen.log"
  mkdir -p "$HOME_A/state"
  head -c "$big" /dev/zero > "$HOME_A/state/branch-outcomes.jsonl"
  head -c "$big" /dev/zero > "$HOME_A/data/notes/huge.md"
  head -c "$big" /dev/zero > "$HOME_A/data/notes/huge.json"
  head -c "$big" /dev/zero > "$HOME_A/config/huge-setting"
  head -c 1048576 /dev/zero > "$HOME_A/data/notes/edge.md"
  snap push
  expect_code 0 "$RC" "the push must succeed (stderr: $ERR)"
  files=$(remote_files)
  assert_contains "$files" "homes/alpha/data/recap-iterations.jsonl" "a large data/ file is staged"
  assert_contains "$files" "homes/alpha/data/fmbus/seen.log" "a large bus file is staged"
  assert_contains "$files" "homes/alpha/state/branch-outcomes.jsonl" "a large history file is staged"
  assert_contains "$files" "homes/alpha/data/notes/edge.md" "a file of exactly 1 MB is staged"
  assert_not_contains "$files" "notes/huge.md" "a task-folder file over 1 MB is skipped"
  assert_not_contains "$files" "notes/huge.json" "a task-folder .json over 1 MB is skipped"
  assert_not_contains "$files" "config/huge-setting" "a config file over 1 MB is skipped"
  assert_contains "$ERR" "skipped [too-large] alpha/data/notes/huge.md" "a skipped large file is listed"
  assert_contains "$ERR" "skipped [too-large] alpha/config/huge-setting" "a skipped large config file is listed"
  pass "the 1 MB cap skips task and config files but not data or bus files"
}

test_the_pull_accepts_what_the_snapshot_produces() {
  local laptop sha rc=0 out
  new_fleet pull-accepts
  laptop="$BOX/laptop"
  mkdir -p "$HOME_A/data/task-one/venv" "$HOME_A/data/fmbus/certs" "$laptop/config"
  printf 'p\n' > "$HOME_A/data/task-one/venv/credentials.py"
  printf 'r\n' > "$HOME_A/data/task-one/report.md"
  printf 'k\n' > "$HOME_A/data/fmbus/certs/box.key"
  snap push
  expect_code 0 "$RC" "the push must succeed (stderr: $ERR)"
  sha=$OUT
  printf 'remote=%s\n' "$REMOTE" > "$laptop/config/stow-cluster-backup"
  out=$(env FM_HOME="$laptop" "$ROOT/bin/fm-stow-pull.sh" "$sha" 2>&1) || rc=$?
  expect_code 0 "$rc" "the pull must accept the snapshot tree (output: $out)"
  assert_contains "$out" "ok $sha" "the pull verifies the pushed SHA"
  assert_present "$laptop/data/stow-cluster/backup/homes/alpha/data/task-one/report.md" "the report is checked out"
  pass "the pull accepts what the snapshot produces"
}

test_a_second_push_adds_a_commit_and_drops_deleted_files() {
  local first second
  new_fleet push-twice
  snap push
  first=$OUT
  rm "$HOME_A/data/notes/plan.md"
  snap push
  expect_code 0 "$RC" "the second push must succeed (stderr: $ERR)"
  second=$OUT
  assert_not_equals "$first" "$second" "each run owns its own SHA, even with no change"
  assert_not_contains "$(remote_files)" "plan.md" "a deleted file leaves the snapshot"
  snap push
  assert_not_equals "$second" "$OUT" "an unchanged fleet still gets a new SHA"
  pass "a second push adds a commit and drops deleted files"
}

test_a_new_box_builds_on_the_existing_remote_history() {
  local first second
  new_fleet fresh-box
  snap push
  first=$OUT
  rm -rf "$BOX/fmhome/state"
  snap push
  expect_code 0 "$RC" "a lost stage must not diverge from the remote (stderr: $ERR)"
  second=$OUT
  assert_equals "$first" "$(git -C "$REMOTE" rev-parse "$second^")" "the new snapshot sits on the old one"
  pass "a new box builds on the existing remote history"
}

test_the_check_gates_the_commit_when_the_copy_filter_fails() {
  local rc=0 before
  new_fleet gate
  printf 'k\n' > "$HOME_A/data/leak.key"
  # Weakening the copy filter stands in for a future bug in it.
  FM_HOME="$BOX/fmhome" bash -c '. "$1"; skip_copy() { return 1; }; cmd_push' _ "$SCRIPT" \
    >"$BOX/out" 2>"$BOX/err" || rc=$?
  ERR=$(cat "$BOX/err")
  expect_code 1 "$rc" "a staged key must stop the push"
  assert_contains "$ERR" "key-file" "the refusal names the class"
  assert_equals "" "$(cat "$BOX/out")" "a refused push prints no SHA"
  before=$(git -C "$REMOTE" rev-parse --verify -q main || true)
  assert_equals "" "$before" "nothing reached the remote"
  pass "the check gates the commit when the copy filter fails"
}

test_an_unreachable_remote_fails_without_printing_the_url() {
  new_fleet bad-remote
  printf 'https://user:secret-pass@127.0.0.1:1/none.git\n' > "$BOX/fmhome/config/stow-snapshot-remote"
  snap push
  expect_code 1 "$RC" "an unreachable remote must fail"
  assert_equals "" "$OUT" "a failure prints no SHA"
  assert_not_contains "$ERR" "secret-pass" "the credential in the URL is never printed"
  pass "an unreachable remote fails without printing the URL credential"
}

test_mask_hides_a_credential_in_a_url() {
  local masked
  # git versions differ in what they echo on a failure, so the masking is proved
  # on the function itself rather than through a real failing remote.
  masked=$(FM_HOME="$TMP_ROOT/mask" bash -c '. "$1"; printf "fatal: unable to access %s\n" "https://user:secret-pass@host.example/r.git/" | mask' _ "$SCRIPT")
  assert_not_contains "$masked" "secret-pass" "the credential is masked"
  assert_contains "$masked" "host.example/r.git" "the rest of the message survives"
  pass "mask hides a credential in a URL"
}

test_a_commit_from_elsewhere_is_built_upon_not_refused() {
  local other other_sha
  new_fleet remote-ahead
  snap push
  # Another writer adds a commit that the stage has not seen. Without a fetch
  # before the push, the stage would push a non-fast-forward and exit 1.
  other="$BOX/other"
  git clone -q -b main "$REMOTE" "$other" 2>/dev/null
  printf 'note\n' > "$other/README.md"
  git -C "$other" add README.md
  git -C "$other" -c user.name=t -c user.email=t@example.invalid commit -q -m other
  git -C "$other" push -q origin HEAD:main
  other_sha=$(git -C "$REMOTE" rev-parse main)
  snap push
  expect_code 0 "$RC" "a remote that moved must not refuse the push (stderr: $ERR)"
  assert_equals "$(git -C "$REMOTE" rev-parse main)" "$OUT" "stdout is the pushed SHA"
  assert_equals "$other_sha" "$(git -C "$REMOTE" rev-parse "$OUT^")" "the snapshot sits on the other commit"
  assert_contains "$(remote_files)" "README.md" "the other writer's file is kept"
  pass "a commit from elsewhere is built upon and not refused"
}

test_a_stale_path_outside_homes_is_dropped() {
  local stage="$BOX/fmhome/state/stow-snapshot" files
  new_fleet stale-path
  snap push
  # A leftover from a failed run: untracked here and absent on origin, so
  # `git add -A` would commit it into the next snapshot.
  printf 'stale\n' > "$stage/stray.txt"
  mkdir -p "$stage/old-dir"
  printf 'stale\n' > "$stage/old-dir/file"
  snap push
  expect_code 0 "$RC" "the push must succeed (stderr: $ERR)"
  files=$(remote_files)
  assert_not_contains "$files" "stray.txt" "a stale file outside homes/ is dropped"
  assert_not_contains "$files" "old-dir" "a stale directory outside homes/ is dropped"
  assert_contains "$files" "homes/alpha/data/backlog.md" "homes/ is still staged"
  pass "a stale path outside homes/ is dropped"
}

test_the_script_installs_no_scheduler_and_opens_no_port() {
  local hit
  hit=$(grep -n -i -E 'crontab|launchctl|launchd|systemctl|systemd|0\.0\.0\.0|funnel|tailscale' "$SCRIPT" || true)
  assert_equals "" "$hit" "no scheduler, no all-interfaces bind, no tunnel"
  pass "the script installs no scheduler and opens no port"
}

test_usage_errors_exit_2() {
  new_fleet usage
  snap bogus
  expect_code 2 "$RC" "an unknown mode must exit 2"
  snap
  expect_code 2 "$RC" "no mode must exit 2"
  snap --help
  expect_code 0 "$RC" "--help must exit 0"
  assert_contains "$OUT" "fm-stow-snapshot.sh push" "help lists the push mode"
  pass "usage errors exit 2"
}

fm_test_run \
  test_check_names_each_forbidden_path_class \
  test_check_passes_a_clean_stage_and_an_absent_stage \
  test_push_refuses_missing_config_before_any_side_effect \
  test_push_refuses_a_bad_home_entry \
  test_push_stages_data_and_config_prints_only_the_sha_and_skips_forbidden_paths \
  test_the_allowlist_keeps_harness_context_and_leaves_out_task_work_files \
  test_a_pip_target_folder_with_any_name_is_left_out_and_its_neighbours_are_kept \
  test_the_one_megabyte_cap_skips_task_and_config_files_but_not_data_or_bus_files \
  test_the_pull_accepts_what_the_snapshot_produces \
  test_a_second_push_adds_a_commit_and_drops_deleted_files \
  test_a_new_box_builds_on_the_existing_remote_history \
  test_the_check_gates_the_commit_when_the_copy_filter_fails \
  test_an_unreachable_remote_fails_without_printing_the_url \
  test_mask_hides_a_credential_in_a_url \
  test_a_commit_from_elsewhere_is_built_upon_not_refused \
  test_a_stale_path_outside_homes_is_dropped \
  test_the_script_installs_no_scheduler_and_opens_no_port \
  test_usage_errors_exit_2
