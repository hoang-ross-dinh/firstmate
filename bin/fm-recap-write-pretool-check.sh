#!/usr/bin/env bash
# PreToolUse Bash guard: refuse a command that writes the recap board file
# (recap*.json) outside the board scripts. Reads stay allowed.
#
# Why: an inline python edit bypasses the validation and the publish step of
# bin/fm-board-item.sh, and a missing operation belongs in that script, not in a
# one-off snippet. The deny message says so.
#
# Usage:
#   <PreToolUse JSON on stdin> | bin/fm-recap-write-pretool-check.sh [--claude]
#   bin/fm-recap-write-pretool-check.sh --command '<cmd>'
#
# Stdin mode reads .tool_input.command (Claude, Codex) or .toolInput.command (Grok).
#
# DENY: an inline json.dump or write_text, an open() for write or append, a
#   shell redirect or tee onto the file, sed -i on it, and cp or mv whose last
#   argument is the file.
# ALLOW: reads, cp of the file to another name, calls of bin/fm-board-item.sh or
#   bin/fm-recap-publish.sh, and text handed to a message command (fm-send.sh,
#   fm-inbox.sh, git commit, gh-axi, glab) that merely names the file.
#
# Exit/output contract: ALLOW is exit 0 and no output. DENY is exit 2 and the
# reason on stderr, which is what Claude and Codex read. Malformed input and a
# missing jq fail open, so a broken environment never blocks a command.
# Deliberate obfuscation is out of scope: this catches an agent's mistake.
set -u

CMD=""
CMD_SET=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --command) [ "$#" -gt 1 ] || { echo "error: --command requires a value" >&2; exit 2; }; CMD=$2; CMD_SET=1; shift 2 ;;
    --claude) shift ;;
    -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;;
    *) echo "error: unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "$CMD_SET" -eq 0 ]; then
  command -v jq >/dev/null 2>&1 || exit 0
  CMD=$(jq -r '(.toolInput.command // .tool_input.command // empty)' 2>/dev/null) || exit 0
fi

case "$CMD" in *recap*.json*) ;; *) exit 0 ;; esac

# WHY the first-word test: text after a message command is prose, so a message
# that names the file and a dump call must not be read as a write.
FIRST=$(printf '%s' "$CMD" | sed -E 's/^[[:space:]]+//; s/^([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*//')
case "$FIRST" in
  *fm-send.sh*|*fm-inbox.sh*|*fm-fleet-ledger.sh*|git\ commit*|git\ -C*commit*|gh-axi*|glab*) exit 0 ;;
esac

# The board scripts own the file, unless the same command also dumps by hand.
SCRIPT_RE='(^|[ /;&|(])(fm-board-item|fm-recap-publish)\.sh'
DUMP_RE='json\.dump|write_text|sed -i'
if printf '%s' "$CMD" | grep -Eq "$SCRIPT_RE" && ! printf '%s' "$CMD" | grep -Eq "$DUMP_RE"; then
  exit 0
fi

FILE='[^[:space:];&|]*recap[^[:space:];&|]*\.json'
END="[\"']?[[:space:]]*(\$|[;&|])"
WRITE_RE="json\.dump|write_text|open\([^)]*['\"][wa]['\"+]|>>?[[:space:]]*[\"']?$FILE|sed -i[^;|&]*$FILE|tee[[:space:]]+(-a[[:space:]]+)?[\"']?$FILE|(cp|mv)[[:space:]]+[^;|&]*[[:space:]][\"']?$FILE$END"
if printf '%s' "$CMD" | grep -Eq "$WRITE_RE"; then
  echo "[recap-write-guard] Edit board items only with bin/fm-board-item.sh. If it lacks the operation you need, extend the script (harness task) instead of writing inline code." >&2
  exit 2
fi
exit 0
