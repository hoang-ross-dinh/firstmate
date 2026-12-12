#!/usr/bin/env bash
# fm-stow-snapshot.sh - box-side snapshot step of /stow-cluster.
#
# Usage:
#   fm-stow-snapshot.sh check    verify the staged snapshot holds no forbidden path; exit 1 names the path class
#   fm-stow-snapshot.sh push     stage, check, commit, push; print only the commit SHA on stdout
#   fm-stow-snapshot.sh -h | --help
#
# Run it only from /stow-cluster, after the box main finished its own /stow.
# docs/stow-cluster-snapshot.md owns the runbook and the config contract.
#
# Config, both parsed as data and never sourced, under ${FM_HOME:-<repo root>}/config:
#   stow-snapshot-homes    one absolute home path per line; `#` starts a comment
#   stow-snapshot-remote   the backup repository URL on one line
# `push` exits 2 before it touches anything when either file is missing or empty.
# The URL is read at run time and is never printed or written to the repo.
#
# What is staged, per home (an allowlist: harness context only, no work files):
#   data/<file>      every regular file directly in data/, of any type
#   data/fmbus/      the bus state, whole
#   data/<dir>/...   in every other folder of data/ (task folders), only *.md, *.json,
#                    *.py, *.sh, *.yaml, *.yml, *.java, *.bak and req.txt, never under a
#                    package-install directory (site-packages, dist-packages,
#                    node_modules, .venv, venv, __pycache__, *.dist-info, *.egg-info),
#                    nor under any folder that holds a *.dist-info or *.egg-info entry
#   config/          whole
#   state/           only branch-outcomes.jsonl and terminal-outcomes/ (finished-work history)
# A file over 1 MB is skipped and listed, except files directly in data/, in
# data/fmbus/ and the state/ history files. A file the allowlist leaves out is only counted, never listed.
# Forbidden path classes never enter the snapshot (bin/fm-stow-paths-lib.sh owns
# the predicate and the classes: key-file, token-file, beads-folder,
# beads-credential-key). Nested .git directories and symlinks are skipped too.
# A skipped path is listed on stderr. stdout of `push` carries the SHA and nothing else.
#
# Exit status: 0 ok; 1 a forbidden path is staged, or the remote refused;
# 2 invalid use or missing config.
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=bin/fm-stow-paths-lib.sh
. "$ROOT/bin/fm-stow-paths-lib.sh"
FM_HOME=${FM_HOME:-$ROOT}
HOMES_CONF=$FM_HOME/config/stow-snapshot-homes
REMOTE_CONF=$FM_HOME/config/stow-snapshot-remote
# Lives under state/ (gitignored): the remote URL lands in this repo's own
# .git/config, so it must never sit in a tracked tree.
STAGE=$FM_HOME/state/stow-snapshot
BRANCH=main

# A caller inside a git hook exports these, and they would aim every git call
# below at the caller's repository instead of the stage.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# An unattended run must fail on a credential prompt, not hang on it.
export GIT_TERMINAL_PROMPT=0

usage() {
  sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

die() {  # <code> <message...>
  local code=$1
  shift
  printf 'fm-stow-snapshot: %s\n' "$*" >&2
  exit "$code"
}

# git echoes the remote URL on a failed push, and a URL may carry a credential.
mask() {
  sed 's#://[^/@ ]*@#://***@#g'
}

# Beyond this size a file in a task folder or config/ is a work file, not context.
MAX_BYTES=1048576

# True when the allowlist keeps a path. <rel> is relative to its home.
# Task folders are the data/ subfolders other than fmbus/: they hold work files
# (logs, builds, installed packages), so only notes, reports and small scripts are kept.
in_allowlist() {  # <path relative to its home>
  local r
  case $1 in
    config/*|data/fmbus/*|state/branch-outcomes.jsonl|state/terminal-outcomes/*) return 0 ;;
    data/*/*)
      # Installed packages are mostly small .py files, so the extension rule alone
      # would bring them back. Their directory names are the reliable signal.
      for r in ${PKG_ROOTS[@]+"${PKG_ROOTS[@]}"}; do
        case $1 in "$r"/*) return 1 ;; esac
      done
      case "/$1/" in
        */site-packages/*|*/dist-packages/*|*/node_modules/*|*/.venv/*|*/venv/*|*/__pycache__/*) return 1 ;;
        */*.dist-info/*|*/*.egg-info/*) return 1 ;;
      esac
      case ${1##*/} in
        req.txt|*.[Mm][Dd]|*.[Jj][Ss][Oo][Nn]|*.[Pp][Yy]|*.[Ss][Hh]|*.[Yy][Aa][Mm][Ll]|*.[Yy][Mm][Ll]|*.[Jj][Aa][Vv][Aa]|*.[Bb][Aa][Kk]) return 0 ;;
      esac
      return 1 ;;
    data/*) return 0 ;;
  esac
  return 1
}

# Sets PKG_ROOTS to the directories of a home that hold a *.dist-info or *.egg-info
# entry. That entry marks a pip target folder, whatever its name (a --target
# folder is not always called site-packages), so the whole tree is a package install.
find_package_roots() {  # <home>
  local d
  PKG_ROOTS=()
  while IFS= read -r -d '' d; do
    d=${d%/*}
    d=${d#"$1"/}
    # A task folder itself is never a package install: its reports must survive
    # a stray egg-info at its top level. Only folders inside it count.
    case $d in data/*/*) PKG_ROOTS+=("$d") ;; esac
  done < <(find "$1/data" \( -name .git -o -name .beads \) -prune -o -type d \( -name '*.dist-info' -o -name '*.egg-info' \) -print0 2>/dev/null)
}

# True when the 1 MB cap does not apply: memory, backlog, bus state and the
# finished-work history may be large.
size_exempt() {  # <path relative to its home>
  case $1 in
    data/fmbus/*|state/branch-outcomes.jsonl|state/terminal-outcomes/*) return 0 ;;
    data/*/*) return 1 ;;
    data/*) return 0 ;;
  esac
  return 1
}

# True when a path must not be copied into the stage. A nested .git would make git
# stage a bare gitlink instead of the files, so it is skipped for correctness.
skip_copy() {  # <path relative to its home>
  fm_stow_classify "$1"
  [ -n "$CLASS" ] && return 0
  case "/$1/" in */.git/*) CLASS=nested-git; return 0 ;; esac
  return 1
}

conf_lines() {  # <file>: the non-comment, non-blank lines, trimmed
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$1" 2>/dev/null | grep -v -e '^#' -e '^$'
}

# Sets HOMES (array) and REMOTE, or exits 2. Runs before any side effect so a
# refused run leaves no stage behind.
load_config() {
  local h names="" n
  [ -n "$(conf_lines "$HOMES_CONF")" ] ||
    die 2 "config/stow-snapshot-homes is missing or empty: list one absolute home path per line"
  REMOTE=$(conf_lines "$REMOTE_CONF" | head -1)
  [ -n "$REMOTE" ] ||
    die 2 "config/stow-snapshot-remote is missing or empty: put the backup repository URL on one line"
  HOMES=()
  while IFS= read -r h; do
    case $h in /*) ;; *) die 2 "config/stow-snapshot-homes: '$h' is not an absolute path" ;; esac
    [ -d "$h" ] || die 2 "config/stow-snapshot-homes: '$h' is not a directory"
    n=${h##*/}
    # The stage keeps each home under its base name, so two homes with one base
    # name would overwrite each other.
    case " $names " in *" $n "*) die 2 "config/stow-snapshot-homes: two homes share the name '$n'" ;; esac
    names="$names $n"
    HOMES+=("$h")
  done < <(conf_lines "$HOMES_CONF")
}

init_stage() {
  local rc=0 out
  mkdir -p "$STAGE"
  if [ ! -d "$STAGE/.git" ]; then
    git -C "$STAGE" init -q || die 1 "cannot create the snapshot repository"
    # `init -b` needs git 2.28; this works on older git as well.
    git -C "$STAGE" symbolic-ref HEAD "refs/heads/$BRANCH"
  fi
  git -C "$STAGE" remote remove origin >/dev/null 2>&1
  git -C "$STAGE" remote add origin "$REMOTE" || die 1 "cannot set the backup remote"
  # Every run, not only a new box's first: another writer may have committed to
  # the backup main since the last push, and a stage that kept its old HEAD would
  # push a non-fast-forward and exit 1. A new box has no HEAD at all, so the same
  # sync also keeps its first push from diverging from an earlier box's history.
  out=$(git -C "$STAGE" ls-remote --exit-code --heads origin "$BRANCH" 2>&1) || rc=$?
  case $rc in
    0) if ! { git -C "$STAGE" fetch -q origin "$BRANCH" &&
              git -C "$STAGE" reset -q --hard FETCH_HEAD; }; then
         die 1 "cannot fetch the backup remote"
       fi ;;
    2) ;;  # an empty remote: the first snapshot becomes its first commit
    *) die 1 "cannot reach the backup remote: $(printf '%s' "$out" | mask)" ;;
  esac
  # reset keeps untracked files, and sync_stage's `git add -A` would re-add a
  # leftover outside homes/ that origin no longer has. -x: the stage has no
  # .gitignore to honour, and an ignored leftover would otherwise survive.
  git -C "$STAGE" clean -fdxq || die 1 "cannot clean the snapshot stage"
}

# Rebuilds homes/ from scratch so a file deleted in a home disappears from the
# next snapshot instead of lingering in the backup.
sync_stage() {
  local home name src f rel dest skipped=0 left_out=0
  rm -rf "$STAGE/homes"
  mkdir -p "$STAGE/homes"
  for home in "${HOMES[@]}"; do
    name=${home##*/}
    find_package_roots "$home"
    # state/ is listed path by path: only the finished-work history is context.
    for src in data config state/branch-outcomes.jsonl state/terminal-outcomes; do
      [ -e "$home/$src" ] || continue
      dest=$STAGE/homes/$name
      # find prunes .beads and .git: a beads store can hold thousands of files
      # and none of them may be read, let alone copied.
      while IFS= read -r -d '' f; do
        rel=${f#"$home"/}
        # A directory reaches here only when find pruned it, so it is .beads or .git.
        if [ -d "$f" ]; then
          CLASS=beads-folder
          [ "${f##*/}" != .git ] || CLASS=nested-git
        elif ! in_allowlist "$rel"; then
          # Counted, not listed: a task folder can hold thousands of work files.
          left_out=$((left_out + 1))
          continue
        else
          skip_copy "$rel" || CLASS=copy
          if [ "$CLASS" = copy ] && ! size_exempt "$rel" && [ "$(wc -c < "$f")" -gt "$MAX_BYTES" ]; then
            CLASS=too-large
          fi
        fi
        if [ "$CLASS" != copy ]; then
          printf 'fm-stow-snapshot: skipped [%s] %s/%s\n' "$CLASS" "$name" "$rel" >&2
          skipped=$((skipped + 1))
          continue
        fi
        mkdir -p "$dest/${rel%/*}"
        cp -p "$f" "$dest/$rel"
      done < <(find "$home/$src" \( -name .beads -o -name .git \) -prune -print0 -o -type f -print0)
    done
  done
  git -C "$STAGE" add -A
  [ "$skipped" -eq 0 ] || printf 'fm-stow-snapshot: %s path(s) skipped\n' "$skipped" >&2
  [ "$left_out" -eq 0 ] || printf 'fm-stow-snapshot: %s work file(s) left out by the allowlist\n' "$left_out" >&2
}

cmd_check() {
  local bad=0 p
  if [ ! -d "$STAGE/.git" ]; then
    printf 'fm-stow-snapshot: nothing staged\n' >&2
    return 0
  fi
  while IFS= read -r -d '' p; do
    fm_stow_classify "$p"
    [ -n "$CLASS" ] || continue
    printf 'fm-stow-snapshot: refused: %s staged at %s\n' "$CLASS" "$p" >&2
    bad=1
  done < <(git -C "$STAGE" ls-files -z --cached)
  [ "$bad" -eq 0 ]
}

cmd_push() {
  local out sha
  load_config
  init_stage
  sync_stage
  # The copy filter already dropped these paths. This second look reads the index
  # itself, so a future filter bug still cannot reach the commit.
  cmd_check || die 1 "push refused: a forbidden path is staged, nothing was committed or pushed"
  # One commit per run, even with no change: each /stow-cluster then owns a SHA
  # that the laptop can look for after its pull.
  git -C "$STAGE" -c user.name=firstmate-snapshot -c user.email=snapshot@example.invalid \
    -c commit.gpgsign=false commit -q --allow-empty \
    -m "stow-cluster snapshot $(date -u +%Y-%m-%dT%H:%M:%SZ)" >/dev/null ||
    die 1 "cannot commit the snapshot"
  sha=$(git -C "$STAGE" rev-parse HEAD)
  out=$(git -C "$STAGE" push -q origin "HEAD:refs/heads/$BRANCH" 2>&1) ||
    die 1 "push failed: $(printf '%s' "$out" | mask)"
  printf '%s\n' "$sha"
}

main() {
  case "${1:-}" in
    check) [ "$#" -eq 1 ] || { usage >&2; exit 2; }; cmd_check; exit $? ;;
    push) [ "$#" -eq 1 ] || { usage >&2; exit 2; }; cmd_push; exit $? ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
}

# Sourcing the file defines the functions only: tests replace skip_copy to prove
# that the check, not the copy filter, gates the commit.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
