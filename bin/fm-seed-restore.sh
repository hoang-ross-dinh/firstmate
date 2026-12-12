#!/usr/bin/env bash
# fm-seed-restore.sh - place a fleet seed into its homes on the new box.
#
# Usage:
#   fm-seed-restore.sh --seed <seed-dir> --home <name>=<home-path> [--home ...] [--memory <memory-dir>] [--force]
#   fm-seed-restore.sh -h | --help
#
# The seed comes from fm-seed-build.sh. Every path is absolute. The caller names the
# target home of every home in the seed, and the memory folder when the seed holds
# memory files. The script never guesses a target and reads no config file.
#
# Each seed file homes/<name>/<path> goes to <home-path>/<path>, and memory/<path>
# goes to <memory-dir>/<path>. Every target folder must exist already: a missing one
# is refused, and nothing is placed. A file that already exists in a target is left
# alone and listed as skipped, unless --force is given. --force replaces it.
#
# Before it places anything the script checks the seed against its MANIFEST.txt.
# A missing or extra file, a symlink, or a path outside homes/ and memory/ refuses
# the whole seed, because a half-cloned seed must not look complete.
#
# Output on stdout: one "skipped" line for each file left alone, then the counts
# placed, replaced, skipped and failed. docs/fleet-seed.md owns the runbook.
# It uses no network.
#
# Exit status: 0 every file was placed, replaced or skipped as planned; 1 a copy
# failed, so some files are not in place; 2 invalid use, or a target folder that
# does not exist; 3 the seed is not valid.
set -u

MANIFEST=MANIFEST.txt

usage() {
  sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

die() {  # <code> <message...>
  local code=$1
  shift
  printf 'fm-seed-restore: %s\n' "$*" >&2
  exit "$code"
}

abs_dir() {  # <dir>: the physical path, or nothing when it is not a directory
  (cd -P "$1" 2>/dev/null && pwd -P)
}

# Sets DEST for a seed-relative path, or returns 1 when no target is named for it.
# Pure string work: the seed is never trusted to say where a file lands.
dest_of() {  # <seed-relative path>
  local rel=$1 name rest i
  DEST=
  case $rel in
    memory/*) [ -n "$MEMORY" ] || return 1; DEST=$MEMORY/${rel#memory/}; return 0 ;;
    homes/*/*)
      rest=${rel#homes/}
      name=${rest%%/*}
      i=0
      while [ "$i" -lt "${#NAMES[@]}" ]; do
        if [ "${NAMES[$i]}" = "$name" ]; then
          DEST=${TARGETS[$i]}/${rest#*/}
          return 0
        fi
        i=$((i + 1))
      done
      ;;
  esac
  return 1
}

main() {
  local seed="" memory_arg="" force=0 arg name path real n i rel src
  local placed=0 replaced=0 skipped=0 failed=0
  local list_tree list_manifest existed
  NAMES=()
  TARGETS=()
  MEMORY=
  while [ "$#" -gt 0 ]; do
    arg=$1
    case $arg in
      -h|--help) usage; exit 0 ;;
      --force) force=1; shift; continue ;;
      --seed|--memory|--home) [ "$#" -ge 2 ] || die 2 "$arg needs a value" ;;
      *) usage >&2; exit 2 ;;
    esac
    case $arg in
      --seed) seed=$2 ;;
      --memory) memory_arg=$2 ;;
      --home)
        case $2 in *=*) ;; *) die 2 "--home needs <name>=<path>, got '$2'" ;; esac
        name=${2%%=*}
        path=${2#*=}
        for n in ${NAMES[@]+"${NAMES[@]}"}; do
          [ "$n" != "$name" ] || die 2 "two --home values share the name '$name'"
        done
        NAMES+=("$name")
        TARGETS+=("$path")
        ;;
    esac
    shift 2
  done

  [ -n "$seed" ] || die 2 "--seed <seed-dir> is required"
  [ "${#NAMES[@]}" -gt 0 ] || die 2 "at least one --home <name>=<path> is required"
  case $seed in /*) ;; *) die 2 "--seed must be an absolute path" ;; esac
  real=$(abs_dir "$seed") || true
  [ -n "$real" ] || die 2 "the seed folder does not exist"
  seed=$real

  # Every target is checked before the first file moves, so a typo in the last
  # --home cannot leave the new box half restored.
  i=0
  for path in "${TARGETS[@]}"; do
    case $path in /*) ;; *) die 2 "home '${NAMES[$i]}': the path must be absolute" ;; esac
    real=$(abs_dir "$path") || true
    [ -n "$real" ] || die 2 "home '${NAMES[$i]}': the target folder does not exist: $path"
    TARGETS[$i]=$real
    i=$((i + 1))
  done
  if [ -n "$memory_arg" ]; then
    case $memory_arg in /*) ;; *) die 2 "--memory must be an absolute path" ;; esac
    MEMORY=$(abs_dir "$memory_arg") || true
    [ -n "$MEMORY" ] || die 2 "the memory target folder does not exist: $memory_arg"
  fi

  [ -f "$seed/$MANIFEST" ] || die 3 "the seed has no $MANIFEST"
  if [ -n "$(find "$seed" -type l -print -quit)" ]; then
    die 3 "the seed holds a symlink"
  fi
  list_tree=$(cd -P "$seed" && find . -type f ! -path "./$MANIFEST" | sed 's#^\./##' | LC_ALL=C sort)
  list_manifest=$(awk '/^\[files\]$/{on=1; next} /^\[skipped\]$/{on=0} on{sub(/^[^\t]*\t/, ""); print}' "$seed/$MANIFEST" | LC_ALL=C sort)
  [ "$list_tree" = "$list_manifest" ] || die 3 "the seed files do not match $MANIFEST"

  # A seed name needs a target, and a target needs a seed name: a typo on either
  # side would otherwise skip a whole home without a word.
  for name in $(printf '%s\n' "$list_tree" | awk -F/ '$1=="homes"{print $2}' | sort -u); do
    dest_of "homes/$name/x" || die 2 "the seed holds home '$name' but no --home names it"
  done
  for name in "${NAMES[@]}"; do
    printf '%s\n' "$list_tree" | awk -F/ -v n="$name" '$1=="homes" && $2==n {f=1} END{exit !f}' ||
      die 2 "--home '$name' is not in the seed"
  done
  if [ -z "$MEMORY" ] && printf '%s\n' "$list_tree" | grep -q '^memory/'; then
    die 2 "the seed holds memory files: --memory <memory-dir> is required"
  fi
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    dest_of "$rel" || die 3 "no target for '$rel': only homes/ and memory/ paths are allowed"
  done <<< "$list_tree"

  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    dest_of "$rel"
    src=$seed/$rel
    existed=0
    if [ -e "$DEST" ] || [ -L "$DEST" ]; then
      if [ "$force" -eq 0 ]; then
        printf 'skipped (already present): %s\n' "$DEST"
        skipped=$((skipped + 1))
        continue
      fi
      if [ -d "$DEST" ] && [ ! -L "$DEST" ]; then
        printf 'fm-seed-restore: failed: %s is a folder\n' "$DEST" >&2
        failed=$((failed + 1))
        continue
      fi
      # cp would write through a symlink, so remove the link and place the file.
      rm -f "$DEST"
      existed=1
    fi
    if mkdir -p "${DEST%/*}" && cp -p "$src" "$DEST"; then
      if [ "$existed" -eq 1 ]; then replaced=$((replaced + 1)); else placed=$((placed + 1)); fi
    else
      printf 'fm-seed-restore: failed: cannot place %s\n' "$DEST" >&2
      failed=$((failed + 1))
    fi
  done <<< "$list_tree"

  printf 'placed: %s\nreplaced: %s\nskipped (already present): %s\nfailed: %s\n' \
    "$placed" "$replaced" "$skipped" "$failed"
  [ "$failed" -eq 0 ]
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
