#!/usr/bin/env bash
# fm-stow-paths-lib.sh - the one forbidden-path predicate of /stow-cluster.
#
# Sourced by fm-stow-snapshot.sh (box side) and fm-stow-pull.sh (laptop side).
# Both sides call the same function, so the pull can never refuse a tree that the
# snapshot would produce, and the snapshot can never stage what the pull refuses.
#
# fm_stow_classify <path> sets CLASS to the forbidden class of the path, or to ""
# when the path is allowed. Classes:
#   beads-folder          the path sits under a .beads directory
#   beads-credential-key  the file name contains both "beads" and "credential"
#   token-file            the file name contains "token"
#   key-file              the file name ends in .key
# Only the file name is read, apart from the .beads folder test. A bare
# "credential" is not a class: installed library files such as credentials.py
# carry that word, and they are not secrets.
#
# Patterns are spelled case-insensitively by hand because the stock macOS bash 3.2
# has no ${var,,}, and a fork per file would be slow on a large tree.

# CLASS is the result variable that the sourcing scripts read.
# shellcheck disable=SC2034
fm_stow_classify() {  # <path>
  local base=${1##*/}
  CLASS=
  case "/$1/" in */.beads/*) CLASS=beads-folder; return 0 ;; esac
  case $base in
    *[Bb][Ee][Aa][Dd][Ss]*[Cc][Rr][Ee][Dd][Ee][Nn][Tt][Ii][Aa][Ll]*) CLASS=beads-credential-key ;;
    *[Tt][Oo][Kk][Ee][Nn]*) CLASS=token-file ;;
    *.[Kk][Ee][Yy]) CLASS=key-file ;;
  esac
  return 0
}
