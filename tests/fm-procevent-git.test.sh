#!/usr/bin/env bash
# Behavioral tests for bin/fm-procevent-git.sh.
# The sibling bin/bus-transports/git.sh is replaced by a stub that prints the shared
# contract formats from fixture files, so the adapter is tested alone.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-procevent-gitbus.XXXXXX")
cleanup() { rm -rf "$LAB"; }
trap cleanup EXIT

# shellcheck source=bin/fm-timeout-lib.sh
. "$FM_ROOT/bin/fm-timeout-lib.sh"

fail() { printf 'not ok - %s\n' "$1" >&2; exit 1; }
ok() { printf 'ok - %s\n' "$1"; }

# A copy of the adapter beside a stub, so the adapter finds the stub as its sibling.
BIN="$LAB/bin"
HOME_DIR="$LAB/home"
GB="$LAB/gb"
mkdir -p "$BIN" "$HOME_DIR/state" "$HOME_DIR/config" "$GB"
mkdir -p "$BIN/bus-transports"
cp "$FM_ROOT/bin/fm-procevent-git.sh" "$FM_ROOT/bin/fm-timeout-lib.sh" "$BIN/"
cp "$FM_ROOT/bin/bus-transports/git.sh" "$BIN/bus-transports/"
cat > "$BIN/stub-bus.sh" <<'SH'
#!/usr/bin/env bash
# Stub of the shared contract. Fixtures live in $GB.
printf '%s\n' "$1" >> "$GB/calls"
case "$1" in
  poll) [ ! -e "$GB/poll-fail" ] || exit 1; cat "$GB/messages" 2>/dev/null; exit 0 ;;
  open-tasks) cat "$GB/tasks" 2>/dev/null; exit 0 ;;
  get)
    if [ -f "$GB/get-$2" ]; then cat "$GB/get-$2"; exit 0; fi
    case "$2" in
      poll_interval_seconds) echo 0.2 ;;
      ack_limit_minutes) echo 15 ;;
      silence_limit_minutes) echo 120 ;;
    esac
    ;;
esac
SH
chmod +x "$BIN/stub-bus.sh"

ADAPTER="$BIN/fm-procevent-git.sh"
NOW=$(date +%s)
T=$'\t'

# run_poll <seconds>: run poll for at most that long; rc 124 means it kept waiting.
run_poll() {
  FM_HOME="$HOME_DIR" GB="$GB" FM_GITBUS_BIN="$BIN/stub-bus.sh" fm_run_timed "$1" "$ADAPTER" poll 2>&1
}
reset() { rm -f "$GB"/* "$HOME_DIR/state/.gitbus-announced"; : > "$HOME_DIR/config/gitbus"; }
# classify_of <result text>: the adapter classifies a file, so write one.
classify_of() { printf '%s\n' "$1" > "$LAB/result"; "$ADAPTER" classify "$LAB/result"; }
# The format is the caller's on purpose: fixtures carry \t and \n escapes.
# shellcheck disable=SC2059
messages() { printf "$@" > "$GB/messages"; }

if help=$("$ADAPTER" --help 2>&1); then fail "help unexpectedly exited zero"; fi
printf '%s\n' "$help" | grep -Fq 'procevent retire' || fail "help omitted the retire usage"
printf '%s\n' "$help" | grep -Fq 'set -u' && fail "help leaked executable source"
ok "help renders only the complete header"

# M-1: no config/gitbus means no calls and no output.
reset; rm -f "$HOME_DIR/config/gitbus"
messages 'alpha/out\tm1\tack\tt1\t%s\n' "$NOW"
out=$(run_poll 2); rc=$?
[ "$rc" -eq 124 ] || fail "poll without config/gitbus exited early (rc=$rc): $out"
[ -z "$out" ] || fail "poll without config/gitbus printed: $out"
[ ! -e "$GB/calls" ] || fail "poll without config/gitbus called the bus: $(cat "$GB/calls")"
ok "an absent config/gitbus keeps the source silent and idle"

arm_out=$(FM_HOME="$HOME_DIR" "$ADAPTER" arm) || fail "arm without config/gitbus failed"
[ "$arm_out" = "off: no config/gitbus" ] || fail "arm without config/gitbus said: $arm_out"
ok "arm without config/gitbus registers nothing"

# B-9: a new message wakes once.
reset
messages 'alpha/out\tm1\tack\tt1\t%s\n' "$NOW"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "poll did not exit on a new message (rc=$rc): $out"
printf '%s\n' "$out" | grep -qx 'git: git' || fail "result lacks the header: $out"
printf '%s\n' "$out" | grep -Fqx "message${T}alpha/out${T}m1${T}ack${T}t1${T}$NOW" || fail "result lacks the message line: $out"
[ "$(classify_of "$out")" = message ] || fail "message result misclassified"
ok "a new message ends the poll with one result line"

out=$(run_poll 2); rc=$?
[ "$rc" -eq 124 ] || fail "an unacked, already announced message woke again (rc=$rc): $out"
ok "a message the home has not acked wakes only once"

messages 'alpha/out\tm1\tack\tt1\t%s\nbeta/out\tm2\tdone\tt9\t%s\n' "$NOW" "$NOW"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "a second message did not wake (rc=$rc)"
printf '%s\n' "$out" | grep -Fq "${T}m2${T}" || fail "second message missing: $out"
printf '%s\n' "$out" | grep -Fq "${T}m1${T}" && fail "old message repeated: $out"
ok "only the new message is announced"

# Output from the sibling is data: bad lines are dropped, odd characters replaced.
reset
# shellcheck disable=SC2016  # the $(x) is literal hostile input
messages 'alpha/out\tm1\tack\t\t%s\nonly three\tfields\there\nalpha/out\tm$(x)\tack\tt\tnotanumber\nal pha\tm3 ;rm\tack\tt\t%s\n' "$NOW" "$NOW"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "sanitize case did not wake"
printf '%s\n' "$out" | grep -Fqx "message${T}alpha/out${T}m1${T}ack${T}-${T}$NOW" || fail "empty re not shown as '-': $out"
printf '%s\n' "$out" | grep -Fqx "message${T}al_pha${T}m3__rm${T}ack${T}t${T}$NOW" || fail "fields not sanitized: $out"
[ "$(printf '%s\n' "$out" | grep -c "^message")" -eq 2 ] || fail "malformed lines were not dropped: $out"
ok "malformed lines are dropped and unsafe characters are replaced"

# C-2: no ack within the limit.
reset
printf 'task-a\t%s\t-\t-\n' "$((NOW - 16 * 60))" > "$GB/tasks"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "late ack did not wake (rc=$rc): $out"
printf '%s\n' "$out" | grep -Fqx "no-ack${T}task-a${T}$((NOW - 16 * 60))${T}15" || fail "no-ack line missing: $out"
[ "$(classify_of "$out")" = blocker ] || fail "no-ack result is not a blocker"
out=$(run_poll 2); rc=$?
[ "$rc" -eq 124 ] || fail "the same no-ack woke twice: $out"
ok "a task with no ack past the limit raises a blocker once"

reset
printf 'task-a\t%s\t-\t-\n' "$((NOW - 5 * 60))" > "$GB/tasks"
out=$(run_poll 2); rc=$?
[ "$rc" -eq 124 ] || fail "a task inside the ack limit woke: $out"
printf 'task-a\t%s\t-\t-\n' "$((NOW - 5 * 60))" > "$GB/tasks"
printf '5\n' > "$GB/get-ack_limit_minutes"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "a lowered ack limit from config did not apply: $out"
ok "the ack limit comes from get and the default only applies below it"

# C-3: silence.
reset
printf 'task-b\t%s\t%s\t-\n' "$((NOW - 3 * 3600))" "$((NOW - 3 * 3600))" > "$GB/tasks"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "a silent running task did not wake (rc=$rc): $out"
printf '%s\n' "$out" | grep -Fqx "silent${T}task-b${T}$((NOW - 3 * 3600))${T}120" || fail "silent line missing: $out"
ok "an acked task with no status past the limit raises a blocker"

reset
printf 'task-b\t%s\t%s\t%s\n' "$((NOW - 3 * 3600))" "$((NOW - 3 * 3600))" "$((NOW - 10 * 60))" > "$GB/tasks"
out=$(run_poll 2); rc=$?
[ "$rc" -eq 124 ] || fail "a recent status did not reset the silence clock: $out"
ok "a recent status keeps a running task quiet"

# A status resets the clock, so a later silence is a new event.
reset
printf 'task-b\t%s\t%s\t-\n' "$((NOW - 3 * 3600))" "$((NOW - 3 * 3600))" > "$GB/tasks"
run_poll 5 >/dev/null
printf 'task-b\t%s\t%s\t%s\n' "$((NOW - 3 * 3600))" "$((NOW - 3 * 3600))" "$((NOW - 150 * 60))" > "$GB/tasks"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "silence after a later status did not wake again (rc=$rc): $out"
printf '%s\n' "$out" | grep -Fqx "silent${T}task-b${T}$((NOW - 150 * 60))${T}120" || fail "second silence has the wrong baseline: $out"
ok "silence after a new status is announced again"

# A finished task leaves open-tasks, and its key is dropped.
: > "$GB/tasks"
run_poll 1 >/dev/null
[ ! -s "$HOME_DIR/state/.gitbus-announced" ] || fail "a resolved event key stayed in the record: $(cat "$HOME_DIR/state/.gitbus-announced")"
ok "keys that stop being true leave the record"

# Read failures.
reset
: > "$GB/poll-fail"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "three failed reads did not wake (rc=$rc): $out"
printf '%s\n' "$out" | grep -Fqx "read-failed${T}3" || fail "read-failed line missing: $out"
[ "$(classify_of "$out")" = error ] || fail "read failure misclassified"
out=$(run_poll 3); rc=$?
[ "$rc" -eq 124 ] || fail "the same read failure woke twice: $out"
ok "an unreadable bus wakes once after three failed rounds"

rm -f "$GB/poll-fail"
run_poll 1 >/dev/null
[ ! -s "$HOME_DIR/state/.gitbus-announced" ] || fail "a recovered read left the failure key: $(cat "$HOME_DIR/state/.gitbus-announced")"
: > "$GB/poll-fail"
out=$(run_poll 5); rc=$?
[ "$rc" -eq 0 ] || fail "a new failure episode after recovery did not wake (rc=$rc)"
ok "a recovered bus can report its next failure"

# A failed read must not forget what was announced.
reset
messages 'alpha/out\tm1\tack\tt1\t%s\n' "$NOW"
run_poll 5 >/dev/null
: > "$GB/poll-fail"
run_poll 1 >/dev/null
rm -f "$GB/poll-fail"
out=$(run_poll 2); rc=$?
[ "$rc" -eq 124 ] || fail "a failed read made an announced message wake again: $out"
ok "a failed read keeps the announced record"

# classify and terminal.
printf 'git: git\n' > "$LAB/empty.result"
[ "$("$ADAPTER" classify "$LAB/empty.result")" = unknown ] || fail "empty result is not unknown"
if "$ADAPTER" terminal "$LAB/empty.result"; then fail "a capture ended the source"; fi
[ "$("$ADAPTER" source-id)" = git ] || fail "source id is not git"
ok "classify, terminal and source-id answer as documented"

# The real bus command over a local bare remote: a task the client sends wakes
# the server's source, and the open task is visible to the client's timers.
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
REMOTE="$LAB/bus.git"
CH="$LAB/client"
SH="$LAB/server"
git init -q --bare "$REMOTE"
mkdir -p "$CH" "$SH"
FM_HOME="$CH" "$FM_ROOT/bin/bus-transports/git.sh" enable --role client --remote "$REMOTE" --pair alpha --poll-interval-seconds 1 >/dev/null || fail "client enable failed"
FM_HOME="$SH" "$FM_ROOT/bin/bus-transports/git.sh" enable --role server --remote "$REMOTE" --pairs alpha --poll-interval-seconds 1 >/dev/null || fail "server enable failed"
FM_HOME="$CH" "$FM_ROOT/bin/bus-transports/git.sh" send --kind task --id t1 --body "synthetic task" >/dev/null || fail "client send failed"
out=$(FM_HOME="$SH" fm_run_timed 20 "$FM_ROOT/bin/fm-procevent-git.sh" poll 2>&1); rc=$?
[ "$rc" -eq 0 ] || fail "server source did not wake on a real task message (rc=$rc): $out"
printf '%s\n' "$out" | grep -Eq "^message${T}alpha/in${T}t1${T}task${T}" || fail "server result lacks the task message: $out"
[ "$(FM_HOME="$CH" "$FM_ROOT/bin/bus-transports/git.sh" open-tasks | cut -f1,3)" = "t1${T}-" ] || fail "client open-tasks does not show the unacked task"
ok "a task sent through the real bus command wakes the server source"

# arm registers through the real runner, then retire removes it.
REAL_HOME="$LAB/real-home"
mkdir -p "$REAL_HOME/state" "$REAL_HOME/config"
: > "$REAL_HOME/config/gitbus"
chmod 700 "$REAL_HOME/state"
out=$(FM_HOME="$REAL_HOME" "$FM_ROOT/bin/fm-procevent-git.sh" arm 2>&1) || fail "arm failed: $out"
printf '%s\n' "$out" | grep -qx 'armed: git' || fail "arm did not report armed: $out"
FM_HOME="$REAL_HOME" "$FM_ROOT/bin/fm-procevent.sh" list 2>&1 | grep -q git || fail "runner does not list the git source"
FM_HOME="$REAL_HOME" "$FM_ROOT/bin/fm-procevent-git.sh" retire >/dev/null 2>&1 || fail "retire failed"
FM_HOME="$REAL_HOME" "$FM_ROOT/bin/fm-procevent.sh" list 2>&1 | grep -q "git " && fail "runner still lists the source after retire"
ok "arm registers the source with the runner and retire removes it"

printf '# all fm-procevent-git tests passed\n'
