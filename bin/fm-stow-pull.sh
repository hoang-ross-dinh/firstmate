#!/usr/bin/env bash
# fm-stow-pull.sh - the laptop half of /stow-cluster: pull the backup repo that
# the box main pushed and prove the commit it reported is in it.
#
# Usage:
#   fm-stow-pull.sh <sha>     fetch the backup branch, refuse forbidden paths, check
#                             that <sha> is on the branch, update the local copy, print
#                             "ok <full-sha>" on stdout
#   fm-stow-pull.sh -h | --help
#
# Only /stow-cluster calls this. No scheduler starts it, and there is no pull
# outside /stow-cluster (docs/stow-cluster.md owns the flow).
#
# Config: ${FM_HOME:-<repo root>}/config/stow-cluster-backup, or the file named by
# FM_STOW_BACKUP_CONF. key=value lines, `#` starts a comment, parsed and never
# sourced:
#   remote=<git url>     required; the private backup repo. Read at run time and
#                        never printed, because a URL can carry a credential.
#   branch=<name>        optional; default main.
# The local copy lives in ${FM_HOME}/data/stow-cluster/backup.
#
# Exit codes: 0 verified, 2 usage, 3 config missing or unusable, 4 fetch failed,
# 5 the sha is not on the backup branch, 6 the branch holds a forbidden path.
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=bin/fm-stow-paths-lib.sh
. "$ROOT/bin/fm-stow-paths-lib.sh"
FM_HOME=${FM_HOME:-$ROOT}
CONF=${FM_STOW_BACKUP_CONF:-$FM_HOME/config/stow-cluster-backup}
COPY=$FM_HOME/data/stow-cluster/backup

die() {  # <code> <message>
  printf 'fm-stow-pull: %s\n' "$2" >&2
  exit "$1"
}

case "${1:-}" in
  -h|--help) sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") die 2 "usage: fm-stow-pull.sh <sha>" ;;
esac
[ "$#" -eq 1 ] || die 2 "usage: fm-stow-pull.sh <sha>"
SHA=$1
# A hex-only value cannot be read by git as an option or a revision expression,
# so a reported sha from the bus is never interpreted as anything else.
case "$SHA" in
  *[!0-9a-fA-F]*) die 2 "the sha must be 7 to 40 hex characters" ;;
esac
[ "${#SHA}" -ge 7 ] && [ "${#SHA}" -le 40 ] || die 2 "the sha must be 7 to 40 hex characters"

[ -f "$CONF" ] || die 3 "missing config file $CONF: add a remote= line"
REMOTE=""
BRANCH=main
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    ''|'#'*) continue ;;
    remote=*) REMOTE=${line#remote=} ;;
    branch=*) BRANCH=${line#branch=} ;;
  esac
done < "$CONF"
[ -n "$REMOTE" ] || die 3 "the config file has no remote= line"
case "$REMOTE" in -*) die 3 "the remote must not start with a dash" ;; esac
case "$BRANCH" in
  ''|-*|*[!A-Za-z0-9._/-]*) die 3 "the branch name is not usable" ;;
esac

# No prompt: this runs inside a skill with no terminal, and a hang would stall
# /stow-cluster instead of reporting the fetch failure.
export GIT_TERMINAL_PROMPT=0
mkdir -p "$COPY" || die 3 "cannot create the local copy directory"
[ -d "$COPY/.git" ] || git init -q "$COPY" || die 3 "cannot initialize the local copy"
# The remote lives in the copy's own config only, so no URL is passed on a
# command line that a process list could show.
git -C "$COPY" config remote.origin.url "$REMOTE"
git -C "$COPY" config remote.origin.fetch "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH"

git -C "$COPY" fetch -q --no-tags origin >/dev/null 2>&1 \
  || die 4 "the fetch of branch $BRANCH failed"
TIP="refs/remotes/origin/$BRANCH"
git -C "$COPY" rev-parse -q --verify "$TIP^{commit}" >/dev/null 2>&1 \
  || die 4 "the backup repo has no branch $BRANCH"

FULL=$(git -C "$COPY" rev-parse -q --verify "$SHA^{commit}" 2>/dev/null) \
  || die 5 "commit $SHA is not in the backup repo"
# Present is not enough: an unrelated commit left in the copy by an earlier
# fetch must not count as the box's finished snapshot.
git -C "$COPY" merge-base --is-ancestor "$FULL" "$TIP" \
  || die 5 "commit $SHA is not on branch $BRANCH"

# The check runs on the fetched tree before any checkout, so a forbidden file
# never reaches the laptop's working tree.
# One predicate with the snapshot side (bin/fm-stow-paths-lib.sh), so this check
# cannot refuse a tree that the snapshot produced.
BAD=
while IFS= read -r -d '' p; do
  fm_stow_classify "$p"
  [ -z "$CLASS" ] || { BAD=$CLASS; break; }
done < <(git -C "$COPY" ls-tree -r -z --name-only "$TIP")
[ -z "$BAD" ] || die 6 "the backup branch holds a forbidden path of the class $BAD"

git -C "$COPY" checkout -q -f -B "$BRANCH" "$TIP" >/dev/null 2>&1 \
  || die 4 "cannot update the local copy"
printf 'ok %s\n' "$FULL"
