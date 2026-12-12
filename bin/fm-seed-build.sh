#!/usr/bin/env bash
# fm-seed-build.sh - collect a fleet's durable records into one seed folder.
#
# Usage:
#   fm-seed-build.sh --out <seed-dir> --memory <memory-dir> --home <name>=<home-path> [--home ...] [--task <id> ...]
#   fm-seed-build.sh -h | --help
#
# Every path is absolute. The caller names every home, every open task id and the
# memory folder. The script never guesses one and reads no config file.
#
# What is collected, for each --home:
#   data/charter.md                                  charter
#   data/backlog.md, data/done-archive.md            backlog records
#   data/captain.md, captain-shared.md, learnings.md, secondmates.md
#                                                    preference records, each only when present
# For each --task <id>: the folder data/<id>/ of every named home that has it.
# An id found in no home is refused. For --memory: every file under that folder.
# The seed keeps them as homes/<name>/data/..., and memory/...
#
# Never part of the seed: config/ (account pins), state/ (runtime files), symlinks,
# nested .git folders, and these forbidden classes:
#   key-file              a name ending in .key
#   token-file            a name containing "token"
#   env-file              .env, .env.* or *.env
#   beads-folder          any .beads directory
#   beads-credential-key  a name containing both "beads" and "credential"
# A symlink or a nested .git is skipped and listed on stderr. A forbidden path stops
# the build: the finished seed tree is scanned, the script exits 1 naming the file
# and the class, and it removes the partial seed so nothing can be pushed by mistake.
#
# A clean seed holds MANIFEST.txt: the file list and the count of each class.
#
# This script does not push. The captain pushes the seed to a private company
# repository by hand, after reading the manifest. docs/fleet-seed.md owns the runbook.
# It uses no network.
#
# Exit status: 0 seed written; 1 a forbidden path was found or a copy failed, and the
# seed was removed; 2 invalid use, or a path that does not exist.
set -u

TAB=$(printf '\t')
SEED=
SEED_OWNED=0
DONE_OK=0
ENTRIES=

usage() {
  sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

die() {  # <code> <message...>
  local code=$1
  shift
  printf 'fm-seed-build: %s\n' "$*" >&2
  exit "$code"
}

# An interrupted or failed run must never leave a partial seed: a half-built tree
# looks like a complete one to the person who pushes it.
cleanup() {
  [ -z "$ENTRIES" ] || rm -f "$ENTRIES"
  if [ "$DONE_OK" -eq 0 ] && [ "$SEED_OWNED" -eq 1 ] && [ -n "$SEED" ] && [ "$SEED" != / ]; then
    rm -rf "$SEED"
    printf 'fm-seed-build: the partial seed was removed\n' >&2
  fi
}

# Sets CLASS to the forbidden class of a path, or to "" when the path is allowed.
# Patterns are spelled case-insensitively by hand because the stock macOS bash 3.2
# has no ${var,,}.
classify() {  # <path>
  local base=${1##*/}
  CLASS=
  case "/$1/" in */.beads/*) CLASS=beads-folder; return ;; esac
  case $base in
    *[Bb][Ee][Aa][Dd][Ss]*[Cc][Rr][Ee][Dd][Ee][Nn][Tt][Ii][Aa][Ll]*) CLASS=beads-credential-key ;;
    *[Tt][Oo][Kk][Ee][Nn]*) CLASS=token-file ;;
    *.[Kk][Ee][Yy]) CLASS=key-file ;;
    .[Ee][Nn][Vv]|.[Ee][Nn][Vv].*|*.[Ee][Nn][Vv]) CLASS=env-file ;;
  esac
}

abs_dir() {  # <dir>: the physical path, or nothing when it is not a directory
  (cd -P "$1" 2>/dev/null && pwd -P)
}

safe_name() {  # <name>: a seed path segment must not climb or hide
  case $1 in ''|.*|*[!A-Za-z0-9._-]*) return 1 ;; esac
}

# Records one entry for the manifest: kind F (in the seed) or S (skipped).
note() {  # <F|S> <class> <seed-relative path>
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$ENTRIES"
}

skip() {  # <class> <seed-relative path>
  printf 'fm-seed-build: skipped [%s] %s\n' "$1" "$2" >&2
  note S "$1" "$2"
}

# Copies one file into the seed. A forbidden name gets an empty marker instead of
# its content: the content is never read, and the finished-tree scan, the single
# gate, still sees the name and refuses.
put() {  # <source file> <seed-relative path> <record class>
  local src=$1 rel=$2 class=$3
  if [ -L "$src" ]; then
    skip symlink "$rel"
    return
  fi
  mkdir -p "$SEED/${rel%/*}" || die 1 "cannot create a folder in the seed"
  classify "$rel"
  if [ -n "$CLASS" ]; then
    : > "$SEED/$rel" || die 1 "cannot write in the seed"
  else
    cp -p "$src" "$SEED/$rel" || die 1 "cannot copy $rel"
  fi
  note F "$class" "$rel"
}

# find prunes .git and .beads: a beads store can hold thousands of files and none
# may be read. A pruned .beads becomes an empty marker folder for the scan.
put_tree() {  # <source folder> <seed-relative folder> <record class>
  local src=$1 dest=$2 class=$3 f rel base
  while IFS= read -r -d '' f; do
    rel=${f#"$src"/}
    base=${f##*/}
    case $base in
      .git) skip nested-git "$dest/$rel"; continue ;;
      .beads) mkdir -p "$SEED/$dest/$rel" || die 1 "cannot create a folder in the seed"; continue ;;
    esac
    put "$f" "$dest/$rel" "$class"
  done < <(find "$src" \( -name .beads -o -name .git \) -prune -print0 -o \( -type f -o -type l \) -print0)
}

# The one gate. It reads the finished seed tree, so it also catches a path that a
# future change to the copy step lets through.
scan_seed() {
  local bad=0 p rel a b c
  while IFS= read -r -d '' p; do
    rel=${p#"$SEED"/}
    CLASS=
    if [ -L "$p" ]; then
      CLASS=symlink
    elif [ "${rel##*/}" = .git ]; then
      CLASS=nested-git
    else
      classify "$rel"
    fi
    if [ -z "$CLASS" ]; then
      IFS=/ read -r a b c _ <<< "$rel"
      if [ "$a" = homes ] && { [ "$c" = config ] || [ "$c" = state ]; }; then
        CLASS=config-or-state-folder
      fi
    fi
    [ -n "$CLASS" ] || continue
    printf 'fm-seed-build: refused: %s at %s\n' "$CLASS" "$rel" >&2
    bad=1
  done < <(find "$SEED" -mindepth 1 -print0)
  [ "$bad" -eq 0 ]
}

write_manifest() {
  {
    printf 'fm-seed-manifest 1\n'
    awk -F'\t' '$1=="F"{n++} END{print "files: " n+0}' "$ENTRIES"
    awk -F'\t' '$1=="F"{c[$2]++} END{for(k in c) print "  " k ": " c[k]}' "$ENTRIES" | sort
    awk -F'\t' '$1=="S"{n++} END{print "skipped: " n+0}' "$ENTRIES"
    awk -F'\t' '$1=="S"{c[$2]++} END{for(k in c) print "  " k ": " c[k]}' "$ENTRIES" | sort
    printf '[files]\n'
    awk -F'\t' '$1=="F"{print $2 "\t" $3}' "$ENTRIES" | sort -t "$TAB" -k2
    printf '[skipped]\n'
    awk -F'\t' '$1=="S"{print $2 "\t" $3}' "$ENTRIES" | sort -t "$TAB" -k2
  } > "$SEED/MANIFEST.txt" || die 1 "cannot write the manifest"
}

main() {
  local out="" memory="" arg name path real id f found d n
  local names=() paths=() tasks=()
  # Set here, not at file level, so sourcing the file for a test installs no trap.
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  while [ "$#" -gt 0 ]; do
    arg=$1
    case $arg in
      -h|--help) usage; exit 0 ;;
      --out|--memory|--home|--task)
        [ "$#" -ge 2 ] || die 2 "$arg needs a value"
        ;;
      *) usage >&2; exit 2 ;;
    esac
    case $arg in
      --out) out=$2 ;;
      --memory) memory=$2 ;;
      --task) tasks+=("$2") ;;
      --home)
        case $2 in *=*) ;; *) die 2 "--home needs <name>=<path>, got '$2'" ;; esac
        name=${2%%=*}
        path=${2#*=}
        safe_name "$name" || die 2 "home name '$name' may hold only letters, digits, dot, dash and underscore, and may not start with a dot"
        for n in ${names[@]+"${names[@]}"}; do
          [ "$n" != "$name" ] || die 2 "two --home values share the name '$name'"
        done
        names+=("$name")
        paths+=("$path")
        ;;
    esac
    shift 2
  done

  [ -n "$out" ] || die 2 "--out <seed-dir> is required"
  [ -n "$memory" ] || die 2 "--memory <memory-dir> is required"
  [ "${#names[@]}" -gt 0 ] || die 2 "at least one --home <name>=<path> is required"
  case $out in /*) ;; *) die 2 "--out must be an absolute path" ;; esac
  case $memory in /*) ;; *) die 2 "--memory must be an absolute path" ;; esac

  memory=$(abs_dir "$memory") || true
  [ -n "$memory" ] || die 2 "the memory folder does not exist"
  n=0
  for path in "${paths[@]}"; do
    case $path in /*) ;; *) die 2 "home '${names[$n]}': the path must be absolute" ;; esac
    real=$(abs_dir "$path") || true
    [ -n "$real" ] || die 2 "home '${names[$n]}': the folder does not exist"
    paths[$n]=$real
    n=$((n + 1))
  done
  for id in ${tasks[@]+"${tasks[@]}"}; do
    safe_name "$id" || die 2 "task id '$id' may hold only letters, digits, dot, dash and underscore, and may not start with a dot"
    found=0
    for path in "${paths[@]}"; do
      if [ -d "$path/data/$id" ] || [ -L "$path/data/$id" ]; then found=1; fi
    done
    [ "$found" -eq 1 ] || die 2 "task '$id' has no data/$id folder in any named home"
  done

  # Resolve the seed path through its parent, so a link or a .. cannot hide that
  # the seed sits inside a source: the cleanup would then delete a source.
  d=$(abs_dir "${out%/*}/") || true
  [ -n "$d" ] || die 2 "the parent folder of --out does not exist"
  SEED=${d%/}/${out##*/}
  case ${out##*/} in ''|.|..) die 2 "--out must name a new folder" ;; esac
  for path in "$memory" "${paths[@]}"; do
    case "$SEED/" in "$path"/*) die 2 "--out is inside '$path'" ;; esac
    case "$path/" in "$SEED"/*) die 2 "--out contains '$path'" ;; esac
  done
  if [ -e "$SEED" ] || [ -L "$SEED" ]; then
    [ -d "$SEED" ] && [ ! -L "$SEED" ] || die 2 "--out exists and is not a folder"
    [ -z "$(ls -A "$SEED")" ] || die 2 "--out is not empty: refusing to mix a seed with other files"
  fi

  ENTRIES=$(mktemp "${TMPDIR:-/tmp}/fm-seed-build.XXXXXX") || die 2 "cannot create a work file"
  mkdir -p "$SEED" || die 2 "cannot create the seed folder"
  SEED_OWNED=1

  n=0
  for path in "${paths[@]}"; do
    name=${names[$n]}
    n=$((n + 1))
    for f in charter.md:charter backlog.md:backlog done-archive.md:backlog \
      captain.md:preference captain-shared.md:preference learnings.md:preference secondmates.md:preference; do
      if [ -e "$path/data/${f%%:*}" ] || [ -L "$path/data/${f%%:*}" ]; then
        put "$path/data/${f%%:*}" "homes/$name/data/${f%%:*}" "${f##*:}"
      fi
    done
    for id in ${tasks[@]+"${tasks[@]}"}; do
      if [ -L "$path/data/$id" ]; then
        skip symlink "homes/$name/data/$id"
      elif [ -d "$path/data/$id" ]; then
        put_tree "$path/data/$id" "homes/$name/data/$id" task
      fi
    done
  done
  put_tree "$memory" memory memory

  scan_seed || die 1 "refused: a forbidden path is in the seed, see above"
  write_manifest
  DONE_OK=1
  printf 'seed: %s\n' "$SEED"
  printf 'files: %s\n' "$(awk -F'\t' '$1=="F"{n++} END{print n+0}' "$ENTRIES")"
  printf 'manifest: %s/MANIFEST.txt\n' "$SEED"
}

# Sourcing the file defines the functions only: tests replace the copy step to
# prove that the scan, not the copy step, gates the result.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
