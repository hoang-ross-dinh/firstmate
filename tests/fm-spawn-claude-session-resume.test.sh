#!/usr/bin/env bash
# tests/fm-spawn-claude-session-resume.test.sh - a relaunched worker resumes its
# own conversation or starts nothing: a claude worker resumes the recorded id,
# else the newest conversation file of its folder (and records it), and every
# other case is refused with a decision before the old agent stops. --fresh is
# the one explicit way to a new conversation.
#
# Everything runs against a fake tmux pane and a synthetic Claude config root, so
# no real claude session starts. The assertions read the launch line the pane
# received and the task record, which is what the replacement agent is built from.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

CONTROL="$ROOT/bin/fm-control.sh"
TMP_ROOT=$(fm_test_tmproot fm-spawn-claude-session)
UUID_RE='[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
# Synthetic ids: the test never needs a real session.
OLD_ID=11111111-2222-4333-8444-555555555555

# make_relaunch_stub <case-dir>: just enough pane lifecycle for fm-control's
# exit-then-launch transaction (the harness exit leaves a shell, the launch
# literal starts the agent again).
make_relaunch_stub() {
  local fb="$1/fakebin"
  mkdir -p "$fb"
  cat > "$fb/tmux" <<'SH'
#!/usr/bin/env bash
set -u
D=$FM_FAKE_DIR
case "${1:-}" in
  send-keys)
    shift
    literal=0
    while [ $# -gt 0 ]; do
      case "$1" in
        -t) shift 2 ;;
        -l) literal=1; shift ;;
        *) break ;;
      esac
    done
    payload=${1:-}
    if [ "$literal" = 1 ]; then
      case "$payload" in
        ". '"*"'")
          staged=${payload#". '"}
          staged=${staged%"'"}
          [ ! -f "$staged" ] || payload=$(cat "$staged")
          ;;
      esac
      printf '%s\n' "$payload" >> "$D/literal"
      case "$payload" in
        /exit|/quit) printf 'zsh' > "$D/command" ;;
        *'encode launch-brief'* | *' claude --'*) printf '%s' "${FM_FAKE_AGENT_CMD:-claude}" > "$D/command" ;;
      esac
    else
      printf '%s\n' "$payload" >> "$D/keys"
    fi
    exit 0 ;;
  display-message)
    for a in "$@"; do
      case "$a" in
        *cursor_y*) printf '1\n'; exit 0 ;;
        *pane_current_command*) cat "$D/command"; printf '\n'; exit 0 ;;
        *pane_current_path*) cat "$D/cwd"; printf '\n'; exit 0 ;;
      esac
    done
    printf 'fakepane\n'; exit 0 ;;
  capture-pane) printf '╭────╮\n│    │\n╰────╯\n'; exit 0 ;;
  list-windows) [ -f "$D/windows" ] && cat "$D/windows"; exit 0 ;;
esac
exit 0
SH
  chmod +x "$fb/tmux"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$fb/sleep"
  chmod +x "$fb/sleep"
}

# relaunch_case <name> <prior-harness> <recorded-session-or-empty> <transcript-id-or-empty> [--args "<fm-control args>"]
# Runs fm-control relaunch and leaves RL_OUT, RL_STATUS, RL_LAUNCH (empty when no
# replacement launched), RL_META, RL_META_BEFORE and RL_DIR. Knobs, all optional:
#   RL_ARGS       fm-control arguments (default: --harness claude)
#   RL_PANE       the pane's command before the relaunch (default zsh)
#   RL_SPAWN_GEN  spawn_gen= value for the record
#   RL_FILES      "id:touch-stamp" pairs written as folder transcripts for the worktree
relaunch_case() {
  local name=$1 prior=$2 recorded=$3 transcript=$4 dir home proj wt id pair tid stamp pdir
  id="session-$name-a1"
  dir="$TMP_ROOT/$name"
  home="$dir/home"
  proj="$dir/proj"
  wt="$dir/wt"
  mkdir -p "$home/state" "$home/data" "$home/config" "$home/projects" "$dir/fake" "$dir/user-home"
  touch "$home/state/.last-watcher-beat"
  make_relaunch_stub "$dir"
  fm_git_worktree "$proj" "$wt" "wt-$name"
  fm_test_spawn_brief "$home" "$id"
  : > "$dir/fake/literal"
  : > "$dir/fake/keys"
  printf '%s' "${RL_PANE:-zsh}" > "$dir/fake/command"
  printf '%s\n' "fm-$id" > "$dir/fake/windows"
  printf '%s' "$wt" > "$dir/fake/cwd"
  if [ -n "$transcript" ]; then
    mkdir -p "$dir/user-home/.claude/projects/-synthetic-project"
    : > "$dir/user-home/.claude/projects/-synthetic-project/$transcript.jsonl"
  fi
  # Claude names a folder after the physical working directory.
  pdir="$dir/user-home/.claude/projects/$(cd "$wt" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
  for pair in ${RL_FILES:-}; do
    tid=${pair%%:*}
    stamp=${pair#*:}
    mkdir -p "$pdir"
    : > "$pdir/$tid.jsonl"
    touch -t "$stamp" "$pdir/$tid.jsonl"
  done
  {
    echo "window=fmses:fm-$id"
    echo "endpoint_task_id=$id"
    echo "worktree=$wt"
    echo "project=$proj"
    echo "harness=$prior"
    echo "kind=ship"
    echo "mode=no-mistakes"
    echo "yolo=off"
    echo "tasktmp=$dir/tasktmp"
    echo "model=default"
    echo "effort=default"
    echo "autocompact_window=700000"
    [ -z "$recorded" ] || echo "claude_session=$recorded"
    [ -z "${RL_SPAWN_GEN:-}" ] || echo "spawn_gen=$RL_SPAWN_GEN"
  } > "$home/state/$id.meta"
  RL_META="$home/state/$id.meta"
  RL_META_BEFORE="$dir/meta.before"
  RL_DIR=$dir
  RL_ID=$id
  RL_WT=$wt
  RL_HOME=$home
  cp -p "$RL_META" "$RL_META_BEFORE"
  # shellcheck disable=SC2086  # RL_ARGS is a word list on purpose.
  RL_OUT=$(env PATH="$dir/fakebin:$PATH" FM_HOME="$home" FM_FAKE_DIR="$dir/fake" FM_FAKE_AGENT_CMD=claude \
    HOME="$dir/user-home" CLAUDE_CONFIG_DIR='' FM_SPAWN_NO_GUARD=1 \
    FM_CONTROL_POLL=0.01 FM_CONTROL_EXIT_WAIT=0.05 FM_CONTROL_LAUNCH_WAIT=0.05 \
    "$CONTROL" "$id" relaunch ${RL_ARGS:---harness claude} --note 'replacement continues the same task' 2>&1)
  RL_STATUS=$?
  RL_LAUNCH=$(grep ' claude --' "$dir/fake/literal" | tail -1)
}

meta_session() { sed -n 's/^claude_session=//p' "$1"; }

# assert_refused_untouched <label>: the refusal contract of requirement 3.
assert_refused_untouched() {
  expect_code 3 "$RL_STATUS" "$1 must be refused with exit 3: $RL_OUT"
  [ -z "$RL_LAUNCH" ] || fail "$1 must start no worker, but a launch was sent: $RL_LAUNCH"
  case "$(cat "$RL_DIR/fake/literal")" in *'/exit'*|*'/quit'*) fail "$1 must not stop the old agent" ;; esac
  cmp -s "$RL_META_BEFORE" "$RL_META" || fail "$1 must leave the task record unchanged"
  case "$RL_OUT" in *"decision needed"*"$RL_ID"*"$RL_WT"*"committed branch"*"wt-"*"--fresh"*) ;; *) fail "$1 must report a decision naming the worker, folder, branch and the fresh-start command: $RL_OUT" ;; esac
}

test_fresh_spawn_records_the_session() {
  local dir home proj wt fakebin launchlog out status id launch recorded
  id=session-fresh-a1
  dir="$TMP_ROOT/fresh"
  home="$dir/home"
  proj="$dir/project"
  wt="$dir/wt"
  launchlog="$dir/launch.log"
  fakebin=$(fm_test_make_spawn_fakebin "$dir/fake")
  fm_test_spawn_home "$home" claude
  fm_git_worktree "$proj" "$wt" wt-fresh
  fm_test_spawn_brief "$home" "$id"
  : > "$launchlog"
  out=$(FM_FAKE_LAUNCH_LOG="$launchlog" FM_FAKE_PANE_LOG="$dir/pane.log" \
    fm_test_run_spawn "$home" "$wt" "$fakebin" "$id" "$proj" --mode no-mistakes --yolo off)
  status=$?
  expect_code 0 "$status" "fresh claude spawn should succeed: $out"
  launch=$(cat "$launchlog")
  recorded=$(meta_session "$home/state/$id.meta")
  [[ "$recorded" =~ ^$UUID_RE$ ]] || fail "fresh spawn must record a UUID claude_session, got '$recorded'"
  case "$launch" in
    *" --session-id $recorded "*) ;;
    *) fail "fresh spawn must launch claude with --session-id $recorded: $launch" ;;
  esac
  case "$launch" in *--resume*) fail "a fresh spawn must never pass --resume" ;; esac
  pass "a fresh claude spawn launches with --session-id and records the same id"
}

test_relaunch_resumes_when_the_transcript_exists() {
  relaunch_case resume claude "$OLD_ID" "$OLD_ID"
  expect_code 0 "$RL_STATUS" "relaunch (resume) should succeed: $RL_OUT"
  case "$RL_LAUNCH" in
    *" --resume $OLD_ID "*) ;;
    *) fail "relaunch with a surviving transcript must pass --resume $OLD_ID: $RL_LAUNCH" ;;
  esac
  case "$RL_LAUNCH" in *--session-id*) fail "a resumed launch must not also pass --session-id" ;; esac
  assert_equals "$OLD_ID" "$(meta_session "$RL_META")" "a resumed relaunch must keep the recorded id"
  case "$RL_OUT" in *"decision needed"*|*"could not resume"*) fail "a successful resume must print no refusal: $RL_OUT" ;; esac
  pass "relaunch passes --resume with the recorded id when its transcript exists"
}

# Requirement 3, Claude: the recorded id's file is missing.
test_relaunch_refuses_when_the_recorded_transcript_is_gone() {
  RL_PANE=claude relaunch_case gone claude "$OLD_ID" ""
  assert_refused_untouched "a recorded id with no file"
  case "$RL_OUT" in *"$OLD_ID"*) ;; *) fail "the decision must name the missing id: $RL_OUT" ;; esac
  case "$RL_OUT" in *"Locate the conversation"*) ;; *) fail "a missing Claude conversation must offer to locate it: $RL_OUT" ;; esac
  pass "relaunch with a missing recorded transcript starts nothing, changes nothing, and reports a decision"
}

# Requirement 3, Claude: no id recorded and no file for the folder. The live pane
# (RL_PANE=claude) proves the refusal comes before the old agent is stopped.
test_relaunch_refuses_when_no_id_and_no_file() {
  RL_PANE=claude relaunch_case noid claude "" ""
  assert_refused_untouched "no recorded id and no conversation file"
  pass "relaunch with no id and no folder conversation starts nothing and leaves the live agent running"
}

# Requirements 1 and 2.
test_relaunch_resumes_the_newest_folder_conversation_and_records_it() {
  local older=aaaaaaaa-1111-4222-8333-444444444444 newer=bbbbbbbb-1111-4222-8333-444444444444 other=cccccccc-1111-4222-8333-444444444444
  RL_FILES="$older:202001010000 $newer:202101010000 $other:201901010000" relaunch_case find claude "" ""
  expect_code 0 "$RL_STATUS" "relaunch (find) should succeed: $RL_OUT"
  case "$RL_LAUNCH" in
    *" --resume $newer "*) ;;
    *) fail "the newest folder conversation $newer must be resumed: $RL_LAUNCH" ;;
  esac
  case "$RL_LAUNCH" in *--session-id*) fail "a found conversation must not start a new session id" ;; esac
  assert_equals "$newer" "$(meta_session "$RL_META")" "the found id must be recorded as claude_session"
  assert_equals "fmses:fm-$RL_ID" "$(sed -n 's/^window=//p' "$RL_META")" "the window name must stay from the record"
  assert_equals 700000 "$(sed -n 's/^autocompact_window=//p' "$RL_META")" "a griller must keep its autocompact_window"
  case "$RL_LAUNCH" in *700000*) ;; *) fail "the resumed launch must carry the auto-compact window: $RL_LAUNCH" ;; esac
  pass "relaunch with no id resumes the newest folder conversation and records its id"
}

test_finder_ignores_transcripts_older_than_the_launch_and_sub_agent_files() {
  local stale=dddddddd-1111-4222-8333-444444444444 now
  now=$(date +%s)
  # The only file predates this task's launch: it belongs to an earlier task of a reused slot.
  RL_SPAWN_GEN="s$((now - 100)).1.1" RL_FILES="$stale:202001010000" RL_PANE=claude relaunch_case stale claude "" ""
  assert_refused_untouched "a folder file older than the task's launch"
  # Sub-agent transcripts sit in a session folder, not at the top level.
  RL_PANE=claude relaunch_case nested claude "" ""
  mkdir -p "$RL_DIR/user-home/.claude/projects/$(cd "$RL_WT" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')/$stale/subagents"
  : > "$RL_DIR/user-home/.claude/projects/$(cd "$RL_WT" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')/$stale/subagents/$stale.jsonl"
  # shellcheck disable=SC2034
  RL_OUT=$(env PATH="$RL_DIR/fakebin:$PATH" FM_HOME="$RL_HOME" FM_FAKE_DIR="$RL_DIR/fake" HOME="$RL_DIR/user-home" CLAUDE_CONFIG_DIR='' \
    FM_SPAWN_NO_GUARD=1 FM_CONTROL_POLL=0.01 FM_CONTROL_EXIT_WAIT=0.05 FM_CONTROL_LAUNCH_WAIT=0.05 \
    "$CONTROL" "$RL_ID" relaunch --harness claude --note n 2>&1)
  expect_code 3 "$?" "a nested sub-agent transcript must not be taken for the worker's conversation"
  pass "the finder skips files older than the task's launch and nested sub-agent files"
}

# Requirement 3, every harness.
test_other_harness_without_a_recorded_session_is_refused() {
  RL_ARGS="--harness codex" RL_PANE=codex relaunch_case codex codex "" ""
  assert_refused_untouched "a codex relaunch with no recorded session"
  case "$RL_OUT" in *"Locate the conversation"*) fail "locating a claude id is a dead end for a codex worker: $RL_OUT" ;; esac
  pass "a non-claude relaunch with no recorded session id is refused with a decision"
}

test_harness_switch_needs_the_fresh_flag() {
  relaunch_case switch codex "" ""
  assert_refused_untouched "a harness switch without --fresh"
  case "$RL_OUT" in *"cannot continue a codex conversation"*) ;; *) fail "the decision must say a codex conversation cannot continue on claude: $RL_OUT" ;; esac
  case "$RL_OUT" in *"Locate the conversation"*) fail "locating an id cannot help a harness switch: $RL_OUT" ;; esac
  pass "a harness switch is refused unless --fresh asks for a new conversation"
}

# The explicit fresh-start path.
test_fresh_flag_starts_a_new_conversation() {
  local new
  RL_ARGS="--fresh --harness claude" relaunch_case newconv claude "$OLD_ID" ""
  expect_code 0 "$RL_STATUS" "relaunch --fresh should succeed: $RL_OUT"
  new=$(meta_session "$RL_META")
  [[ "$new" =~ ^$UUID_RE$ ]] && [ "$new" != "$OLD_ID" ] || fail "--fresh must record a new UUID, got '$new'"
  case "$RL_LAUNCH" in
    *" --session-id $new "*) ;;
    *) fail "--fresh must launch with --session-id $new: $RL_LAUNCH" ;;
  esac
  case "$RL_LAUNCH" in *--resume*) fail "--fresh must not resume" ;; esac
  pass "relaunch --fresh starts a new conversation and records the new id"

  RL_ARGS="--fresh --harness claude" relaunch_case switchfresh codex "" ""
  expect_code 0 "$RL_STATUS" "a harness switch with --fresh should succeed: $RL_OUT"
  [[ "$(meta_session "$RL_META")" =~ ^$UUID_RE$ ]] || fail "the new claude worker must still record its session id"
  pass "a harness switch with --fresh starts a new claude conversation"
}

# The launch owner repeats the check for a direct --relaunch (backstop).
test_direct_spawn_relaunch_refuses_without_a_conversation() {
  local dir out status
  RL_PANE=zsh relaunch_case direct claude "$OLD_ID" ""
  dir=$RL_DIR
  # relaunch_case already ran fm-control, which refused; the record is the pre-state.
  out=$(env PATH="$dir/fakebin:$PATH" FM_HOME="$RL_HOME" FM_FAKE_DIR="$dir/fake" HOME="$dir/user-home" CLAUDE_CONFIG_DIR='' \
    FM_SPAWN_NO_GUARD=1 "$ROOT/bin/fm-spawn.sh" "$RL_ID" --relaunch --harness claude 2>&1)
  status=$?
  expect_code 3 "$status" "fm-spawn --relaunch must refuse on its own: $out"
  cmp -s "$RL_META_BEFORE" "$RL_META" || fail "the spawn backstop must leave the record unchanged"
  case "$out" in *"decision needed"*) ;; *) fail "the spawn backstop must print the decision: $out" ;; esac
  pass "fm-spawn --relaunch refuses a conversation-less relaunch by itself"
}

test_fresh_spawn_records_the_session
test_relaunch_resumes_when_the_transcript_exists
test_relaunch_refuses_when_the_recorded_transcript_is_gone
test_relaunch_refuses_when_no_id_and_no_file
test_relaunch_resumes_the_newest_folder_conversation_and_records_it
test_finder_ignores_transcripts_older_than_the_launch_and_sub_agent_files
test_other_harness_without_a_recorded_session_is_refused
test_harness_switch_needs_the_fresh_flag
test_fresh_flag_starts_a_new_conversation
test_direct_spawn_relaunch_refuses_without_a_conversation
