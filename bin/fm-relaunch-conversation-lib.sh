#!/usr/bin/env bash
# fm-relaunch-conversation-lib.sh - the one owner of the question "does this
# relaunch have a conversation to resume?", sourced by bin/fm-control.sh (before
# it stops anything) and bin/fm-spawn.sh (the launch owner, as the backstop for
# a direct --relaunch).
#
# Why it exists: a relaunch that cannot resume used to start a fresh worker from
# the brief and only print a notice, so a restart silently cost a worker its
# whole conversation. The contract is now: resume the conversation, or start
# nothing and report a decision. A fresh start happens only when the caller
# passes --fresh (docs/configuration.md "Claude conversation continuity" owns
# the operator contract; openspec/specs/spawn-claude-session-resume owns the
# requirements).
#
# Scope: ships and scouts. A secondmate relaunches from its charter and is never
# asked. Only Claude has a conversation finder; every other harness resumes only
# from a session reference its runtime already recorded (Pi on Herdr) and is
# otherwise refused.

# The names below are read by the sourcing scripts, which ShellCheck cannot see.
# shellcheck disable=SC2034
FM_RELAUNCH_REFUSED_EXIT=3
FM_RELAUNCH_UUID_RE='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
# shellcheck disable=SC2034
FM_RELAUNCH_CONV_ID=
# shellcheck disable=SC2034
FM_RELAUNCH_CONV_WHY=
# 1 when the refusal is a missing Claude conversation, the only case where
# recording a located id can help (read by the decision text).
# shellcheck disable=SC2034
FM_RELAUNCH_CONV_LOCATE=0

# The Claude config root a launch uses: the pinned worker account's root, else
# CLAUDE_CONFIG_DIR, else ~/.claude. fm-control and fm-spawn must agree on it,
# or the preflight and the launch would look in different places.
fm_relaunch_claude_root() {  # <account-pinned 0|1> <account-root>
  if [ "${1-0}" = 1 ]; then
    printf '%s\n' "${2:-$HOME/.claude}"
  else
    printf '%s\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
  fi
}

# The id is a UUID, unique across project folders, so this lookup does not
# depend on how Claude encodes the worktree path.
fm_relaunch_claude_transcript_exists() {  # <root> <id>
  [ -n "$(find "$1/projects" -maxdepth 2 -name "$2.jsonl" -print -quit 2>/dev/null)" ]
}

fm_relaunch_mtime() {  # <file>
  if [ "$(uname)" = Darwin ]; then
    /usr/bin/stat -f %m "$1" 2>/dev/null
  else
    stat -c %Y "$1" 2>/dev/null
  fi
}

# fm_relaunch_claude_find <root> <worktree> <spawn-gen>: print the id of the
# newest conversation file for the worktree's folder, non-zero when none.
# Claude names that folder after the working directory with every
# non-alphanumeric character turned into "-". Only top-level <uuid>.jsonl files
# count, because session folders hold sub-agent transcripts as well.
#
# A pool slot is reused across tasks, so the newest file in the folder can
# belong to a previous task. spawn_gen carries the epoch of this task's latest
# launch, and a conversation of this task cannot be older than that, so older
# files are ignored. Resuming another task's conversation is worse than
# refusing. An absent or malformed spawn_gen sets no floor.
fm_relaunch_claude_find() {
  local root=$1 wt=$2 gen=${3-} floor=0 dir file id mtime best='' best_mtime=0 physical path
  case "$gen" in
    s[0-9]*.*) floor=${gen#s}; floor=${floor%%.*} ;;
  esac
  physical=$(cd "$wt" 2>/dev/null && pwd -P) || physical=
  for path in "$wt" "$physical"; do
    [ -n "$path" ] || continue
    dir=$root/projects/$(printf '%s' "$path" | sed 's/[^A-Za-z0-9]/-/g')
    [ -d "$dir" ] || continue
    for file in "$dir"/*.jsonl; do
      [ -f "$file" ] || continue
      id=$(basename "$file" .jsonl)
      [[ "$id" =~ $FM_RELAUNCH_UUID_RE ]] || continue
      mtime=$(fm_relaunch_mtime "$file") || continue
      [ "$mtime" -ge "$floor" ] 2>/dev/null || continue
      if [ "$mtime" -gt "$best_mtime" ]; then
        best=$id
        best_mtime=$mtime
      fi
    done
  done
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

# fm_relaunch_runtime_session_ref <harness> <backend> <target>: the one session
# reference an endpoint's own runtime recorded, printed as "<flag><TAB><ref>".
# Only Pi on Herdr has one (bin/fm-control-lib.sh's
# fm_control_relaunch_resume_flag owns which flag, bin/backends/herdr.sh owns the
# read). The reference is read from the runtime, never guessed from what looks
# recent, and prints nothing when there is none.
fm_relaunch_runtime_session_ref() {
  local harness=${1-} backend=${2-} target=${3-} identity agent ref flag
  [ "$backend" = herdr ] && [ -n "$target" ] || return 0
  fm_backend_herdr_parse_target "$target" || return 0
  identity=$(fm_backend_herdr_pane_agent_session_ref "$FM_BACKEND_HERDR_SESSION" "$FM_BACKEND_HERDR_PANE") || return 0
  agent=${identity%%$'\t'*}
  ref=${identity#*$'\t'}
  flag=$(fm_control_relaunch_resume_flag "$harness" "$agent") || return 0
  [ -n "$flag" ] && [ -n "$ref" ] || return 0
  printf '%s\t%s\n' "$flag" "$ref"
}

# fm_relaunch_recorded_session <meta-file>: the Claude conversation id a task
# record holds. claude_session= is written by every Claude launch;
# claude_session_id= is written only by a Rex launch that opted in to resume
# (config/rex-claude-resume). Either names one specific conversation, so the gate
# accepts both rather than refusing a Rex worker whose id sits under the Rex name.
fm_relaunch_recorded_session() {
  local id
  id=$(fm_meta_get "$1" claude_session)
  [ -n "$id" ] || id=$(fm_meta_get "$1" claude_session_id)
  printf '%s' "$id"
}

# fm_relaunch_conversation_check <prior-harness> <target-harness> <recorded-id>
#   <spawn-gen> <worktree> <claude-root> <runtime-ref>
# Returns 0 when a conversation can be resumed. For Claude it sets
# FM_RELAUNCH_CONV_ID to the id to pass to --resume: the recorded id, or the
# newest conversation of the worktree's folder when the record holds none. A
# recorded id whose file is gone is NOT replaced by a lookup, because the record
# named one specific conversation and a different one would be a guess.
# Returns 1 with FM_RELAUNCH_CONV_WHY set otherwise.
fm_relaunch_conversation_check() {
  local prior=$1 target=$2 recorded=$3 gen=$4 wt=$5 root=$6 runtime_ref=$7
  # shellcheck disable=SC2034
  FM_RELAUNCH_CONV_ID=
  # shellcheck disable=SC2034
  FM_RELAUNCH_CONV_WHY=
  # shellcheck disable=SC2034
  FM_RELAUNCH_CONV_LOCATE=0
  if [ "$prior" != "$target" ]; then
    FM_RELAUNCH_CONV_WHY="the replacement runs on $target, which cannot continue a $prior conversation"
    return 1
  fi
  if [ "$target" != claude ]; then
    [ -z "$runtime_ref" ] && {
      FM_RELAUNCH_CONV_WHY="$target records no conversation id for this worker"
      return 1
    }
    return 0
  fi
  if [ -n "$recorded" ]; then
    if [[ "$recorded" =~ $FM_RELAUNCH_UUID_RE ]] && fm_relaunch_claude_transcript_exists "$root" "$recorded"; then
      FM_RELAUNCH_CONV_ID=$recorded
      return 0
    fi
    FM_RELAUNCH_CONV_WHY="the recorded conversation $recorded has no file under $root/projects"
    # shellcheck disable=SC2034
    FM_RELAUNCH_CONV_LOCATE=1
    return 1
  fi
  if FM_RELAUNCH_CONV_ID=$(fm_relaunch_claude_find "$root" "$wt" "$gen"); then
    return 0
  fi
  # shellcheck disable=SC2034
  FM_RELAUNCH_CONV_ID=
  # shellcheck disable=SC2034
  FM_RELAUNCH_CONV_WHY="no conversation id is recorded and no conversation file for the folder was found under $root/projects"
  # shellcheck disable=SC2034
  FM_RELAUNCH_CONV_LOCATE=1
  return 1
}

# fm_relaunch_conversation_decision <task-id> <worktree> <why> <fresh-command>
# Prints the refusal as a decision for the owning mate: the worker, its folder,
# and its committed branch, then the ways forward. The committed branch is the
# work that survives either way.
fm_relaunch_conversation_decision() {
  local id=$1 wt=$2 why=$3 fresh=$4 branch head n=1 options=
  branch=$(git -C "$wt" symbolic-ref --short -q HEAD 2>/dev/null) || branch=
  head=$(git -C "$wt" rev-parse --short HEAD 2>/dev/null) || head=unknown
  [ -n "$branch" ] || branch="(detached HEAD)"
  # Recording an id only helps when a Claude conversation is what is missing;
  # offering it for a harness switch or a non-Claude worker would be a dead end.
  if [ "$FM_RELAUNCH_CONV_LOCATE" = 1 ]; then
    options+="  $n. Locate the conversation, record it as claude_session=<id> in the task record, and relaunch again."$'\n'
    n=$((n + 1))
  fi
  options+="  $n. Start a NEW worker from the instructions on disk, without the old conversation: $fresh"$'\n'
  n=$((n + 1))
  options+="  $n. Do nothing; the worker's committed work stays on the branch above."
  cat <<EOF
decision needed: relaunch of $id refused because its conversation cannot be resumed: $why.
No worker was started and the task record is unchanged.
  worker: $id
  folder: $wt
  committed branch: $branch at $head
Choose one:
$options
EOF
}
