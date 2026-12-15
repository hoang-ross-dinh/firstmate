#!/usr/bin/env bash
# fm-recap-publish.sh - publish the Fleet Recap board and record one iteration.
#
# The Fleet Recap board is the captain's review surface for fleet work. Each
# publication is one iteration in an append-only log, each backlog task is one
# ticket, and a task gets a new revision only when its stored fields changed.
# The backlogs stay the system of record: this command reads tasks through
# bin/fm-bearings-snapshot.sh --json and bin/fm-tasks-axi.sh (one listing per
# home, plus a full read of each task whose listed text was cut), never from a
# backlog file, and makes no Jira call.
#
# The board is a read-only report surface, so publish and refresh build it while
# away mode is active by passing --allow-away to the snapshot; plain /bearings
# keeps its refusal.
#
# Usage:
#   fm-recap-publish.sh publish [<recap.json>]
#   fm-recap-publish.sh refresh
#   fm-recap-publish.sh read
#   fm-recap-publish.sh path
#   fm-recap-publish.sh recap-path
#   fm-recap-publish.sh restore [<recap.json>] [--force]
#   fm-recap-publish.sh check [--enforce] [<recap.json>]
#   fm-recap-publish.sh strict-rule
#
# publish   Append exactly one iteration to the log, then build the board
#           through `fm-bearings-board.sh build`, which owns the Lavish session
#           (establish, reopen an ended session, bind, arm). Output is that
#           build's output followed by the facts for the one chat line:
#             iteration: <n>
#             changed: <theme codes, comma separated, or ->
#             waiting: <tasks waiting on the captain>
#             url: <board url>
# refresh   Rebuild the board from the existing log with no new iteration, so a
#           first-mate reply to a comment shows without costing an iteration.
# read      Print the readable log entries as one JSON array. An unreadable
#           line is skipped and reported on stderr, never rewritten.
# path      Print the iteration log path.
# recap-path
#           Print the default recap path, $DATA/recap.json.
# restore   Rebuild the recap file from the iteration log and print where it was
#           written. It never appends an iteration and never builds the board.
#           See THE RECAP FILE below.
# check     The dry run of THE STRICT BOARD RULE below. It composes the entry that
#           publish would append, appends nothing, builds no board, and lists every
#           open item that would fail, one line per failing field, whether or not
#           the rule is switched on. Exit 0 when none fails, 1 when any does.
#           --enforce is the form bin/fm-board-item.sh calls before it writes an
#           edit: it prints nothing and exits 0 while the rule is switched off.
#           It also reports an open task that has no entry in <recap.json> as a
#           warning on stderr and does not count it as a failure.
#
# strict-rule
#           Print nothing. Exit 0 while THE STRICT BOARD RULE below is switched on
#           in this home, 1 while it is off. bin/fm-tasks-axi.sh and
#           bin/fm-captain-hold.sh ask it, so the switch has one reader.
#
# THE RECAP FILE. <recap.json> is optional for publish. Without it, publish reads
# $DATA/recap.json, the gitignored data/ directory of the firstmate home, which
# survives a reboot where a file under /tmp does not. An explicit path wins, and
# bin/fm-board-item.sh uses the same default. restore writes the recap file from
# the log: for each task in the newest iteration it takes the last stored revision
# and keeps the first mate fields of that revision (summary, problem, context, options,
# questions,
# emoji, theme, reply_terms, close, on_hold, links). It refuses to replace a non-empty file
# unless --force is given, because that file may hold edits not yet published.
# The log cannot give back an answer, which a revision keeps only for its own
# publish, a recap entry for a key that never was a backlog task, or the line
# between an explicit link and a ticket chip that publish derived from a title.
# A derived chip comes back as an explicit link, which publish treats the same.
#
# <recap.json> is fm-recap.v1, composed by the first mate:
#   { "schema": "fm-recap.v1",
#     "tasks": { "<task-key>": { "summary": "...", "emoji": "...",
#                                "theme": "LW", "reply_terms": ["merge"],
#                                "problem": "...", "context": "...",
#                                "options": [{ "term": "merge", "means": "...",
#                                              "next": "..." }],
#                                "questions": [{ "id": "Q1", "text": "...",
#                                               "context": "...", "recommended": "A",
#                                               "options": [{ "term": "A", "means": "...",
#                                                             "next": "..." }] }],
#                                "close": "release",
#                                "on_hold": "waiting: first review feedback",
#                                "answer": { "to": "<note id>", "text": "..." },
#                                "links": [{ "kind": "ticket|mr|slack|doc|report", "code": "ABC-1",
#                                            "url": "https://...", "text": "..." }] } } }
# A task key is the task id for the main home and "<home>:<id>" for a
# secondmate home. Every field is optional. A task without an entry, or an entry
# without a field, keeps the value from its last revision, and a new task falls
# back to theme "misc" with an empty summary and emoji. close is "done" or
# "release" and only matters for a task the captain answers. An empty string
# clears it, because an omitted field keeps the last value. on_hold is a short
# string naming the outside event a task waits for after the captain put it on
# hold: a non-empty string marks the task and the board shows an "On Hold" badge
# with that text on the row and in the detail, and an empty string clears the
# mark. Only the first mate sets it, so the backlog does not carry it and an
# omitted field keeps the last value. A longer string than 200 characters or any
# non-string value is rejected whole, like any other bad field. links is the list of
# tickets, merge requests, Slack threads, documents, and reports the board shows
# under "References" in the detail panel, and as chips on the row for every kind
# except report: kind is "ticket", "mr", "slack", "doc", or "report", code and an
# http(s) url are required, text is an optional short title. A report is a local
# file path, so its url is optional: absent, the panel shows the path as plain
# text, or as a link to a served copy when the path (its text if absolute, else
# its code) is a file inside a permitted data/ folder (fm-bearings-board.sh
# header, "REPORT LINKS"), and a url that is
# present must be http(s) like any other. A publish with any other kind, an empty
# code, or a url that is not http(s) is rejected whole, like any other bad field,
# and the board makes no network call for a link. An empty list clears a task's
# links.
# A summary line of the form "Report: <path>" is lifted out of the summary into a
# report link with that path as its code, so the first mate can keep writing the
# line a worker report carries. The line must stand alone, the path must be 64
# characters or fewer and hold no whitespace, and a path that is already a link
# code is not added twice. A line that does not meet these rules stays in the
# summary. The lifted link follows the explicit links and precedes derived ticket
# chips, and a recap that still carries the line publishes no new revision.
# problem is what is wrong or what is asked, and why it matters, in 1 to 3
# sentences: a string of 600 characters or fewer, and an empty string clears it.
# context is what the captain needs to know to read the problem and choose, in the
# same form and with the same limit as problem. The board shows it under its own
# heading right after the problem.
# options is the list of answers the captain can give to a task that asks: 1 to 6
# items of { term, means, next }. term is the exact reply term (1 to 64
# characters), means says what the option does and what it costs (300 characters or
# fewer), and next says what happens after the answer and who does it (200
# characters or fewer). means and next may be left out, and the board flags an
# option with no means. An empty list clears the options. While options is
# non-empty, compose writes reply_terms from options[].term, so the two lists
# cannot drift and options wins over a reply_terms sent beside it. Clearing the
# options keeps a reply_terms sent beside the empty list, which bin/fm-board-item.sh
# sets to match. Both fields keep their last value when omitted, and a task with
# neither stores neither.
# questions is the list of questions an item asks the captain, 1 to 8 items of
# { id, text, context, options, recommended }. The board shows one radio group per
# question, with the question text, its context, and its own options, and it queues
# one answer that holds the pick per question, such as "Q1 A, Q2 B", plus any free
# text. id is 1 to 16 letters, digits, dots, dashes, or underscores and is unique in
# the item. text is the question (1 to 300 characters). context is what the captain
# needs to read the question (1 to 600 characters, not blank). options is 1 to 6 items
# of { term, means, next } with the limits of the item options, except that means is
# required and not blank, because an option the captain cannot read is not a choice.
# recommended is optional and, when set, names the term of one option of that
# question, which the board pre-selects. A question with no context, or an option
# with no means, rejects the publish whole and names the task key, the question id,
# and the field. An empty list clears the questions. They are stored only while set,
# keep their last value when omitted, and do not touch options or reply_terms. An
# item with questions counts as an item with options for the ask checks and the
# strict board rule. An item without questions renders and behaves as before.
# A rejected publish prints one line per problem, each naming the task key and the
# field (a link or option names its index and sub-field, such as links[1].kind).
#
# answer is the first mate's full answer to a board comment, published as a new
# iteration so it shows on the live board next to the comment it answers:
#   "answer": { "to": "<inbox note id>", "text": "<markdown>" }
# to is the id of the comment note being answered (1 to 64 characters of
# A-Z a-z 0-9 . _ -), the same id `fm-inbox.sh reply` takes. text is Markdown, not
# blank, at most 20000 characters. A missing key, a non-string, a blank text, or a
# longer text rejects the publish whole. The answer is stored on the revision of
# the publish that carries it and nowhere else: it becomes one "First mate answer"
# item in that iteration's History, linked to the comment when the comment is on
# the board, and a later publish that omits it neither repeats it nor keeps it on
# screen. Sending the identical answer again right after it is not stored twice,
# and an answer for a key with no backlog task is ignored. A task whose only
# change is an answer still gets a revision, so the iteration shows it as
# changed. The board renders Markdown as inert DOM text: headings, paragraphs,
# bullet and numbered lists (one level), tables, fenced and inline code, bold,
# italic, and [text](http(s) url) links; all other HTML, markup and URL schemes
# show as plain text. The one-line `fm-inbox.sh reply` keeps working beside it.
#
# THE LOG is $DATA/recap-iterations.jsonl in the main home's gitignored data/
# directory, one fm-recap-iteration.v1 JSON object per line, written only here.
# An entry holds its sequence number, the key of every task present, and the new
# revisions (key -> stored fields) for the tasks that changed. Appending takes a
# lock, writes one complete line, and starts that line on a new line when the
# file does not end in one, so an earlier line is never rewritten. A reader
# skips and reports a line it cannot read, which includes an unterminated last
# line left by a torn write.
#
# config/recap-jira-base (optional, local, gitignored) holds one https URL prefix
# such as https://jira.example.test/browse/ that the board puts before a Jira key
# to make a link. Without it a key shows as plain text.
#
# config/recap-ticket-url (optional, local, gitignored) derives ticket chips from
# a task title. Line 1 is an http(s) URL template holding {key}, an optional line
# 2 is the key regex (default [A-Z][A-Z0-9]+-[0-9]+). Compose appends one ticket
# chip per distinct key in the title whose code is not already in the task's
# links, after the explicit links. An invalid file disables derivation with one
# warning on stderr and the publish still succeeds.
#
# TASK TEXT WARNINGS. The board flags, and never writes, text on an open task: no
# summary, a summary under 25 words (not flagged once the task has both a problem
# and options), or a summary, problem, or option meaning that names a ticket key or
# an MR reference (!123) with no link of that code. An ask is a task with options
# or reply terms. The board also flags an ask with no problem, an option with no
# meaning, an ask whose task is not held for the captain, and a held task with no
# options or reply terms. The ticket key pattern is the one from
# config/recap-ticket-url, carried to the page as the payload field ticket_re, so
# without that setting only MR references are checked.
#
# TASK CONTEXT GATE. Every open task on the board must carry its context. The
# body of a task is its summary plus its problem, each trimmed of surrounding
# whitespace, as the revision will store them. A body is empty when both are blank
# and near-empty when the two together hold fewer than 40 characters. A done task
# is exempt. A publish that would put an open task on the board for the first time
# (no earlier revision in the log) with an empty or near-empty body is refused:
# nothing is appended and no board is built, each such task is named by its key and
# the missing field, and the exit status is 1. An open task that is already on the
# board and has a thin body is only reported, one warning line per task on stderr,
# so a task that predates the rule never makes the board unpublishable. Every home
# runs this one script, so the same rule covers main and secondmate tasks, and a
# task key of the form "<home>:<id>" is named as such. refresh reads the log only,
# so it neither refuses nor warns.
#
# THE STRICT BOARD RULE. It is built but switched off. It is on only while the
# file config/board-item-rule-strict exists, and the captain's firstmate creates it
# after a clean `check`. While it is on, every open item of the collected backlogs
# must hold, as the revision will store them, a problem and a context of 40 to 600
# characters each, and a task that waits on the captain must hold 1 to 6 options,
# each with a term, a means, and a next. The problem, context, and summary of an
# open item must also hold no local absolute path (one starting with /Users/ or
# ~/): a file an item refers to is a References entry instead, a link of kind
# report whose code is <folder>/<file> (64 characters or fewer) and whose text is
# the absolute path. A done task is skipped. A publish that breaks the rule appends
# nothing, builds no board, names each failing item key and field (and the path),
# and exits 1. bin/fm-board-item.sh refuses its edit on the same result.
#
# THE BOARD PAYLOAD is fm-recap-board.v1: the last 30 iterations are navigable,
# and every task carries all of its revisions in full, so the board renders each
# one as the same card. The log keeps everything.
#
# FM_RECAP_COLLECT_FILE (tests only) replaces the backlog collection with a
# JSON file of the shape { "tasks": [...], "warnings": [...] }.
# FM_RECAP_CONTEXT_GATE=off (tests only) skips the task context gate, so the many
# fixtures that publish tasks with a one-word summary need no padding.
# FM_RECAP_COLLECT_CACHE names a file that holds one collection for the length of a
# run: the first collect fills it and a later collect reads it. bin/fm-board-item.sh
# sets it so its strict check and its publish share one backlog read.
# FM_RECAP_LIST_LIMIT (tests only) replaces the first listing limit of 1000. A
# listing that still reports `count: N of M total` is read again at M.
#
# A second mate on the https-sse route has its backlog read through
# `fm-mate.sh fetch-file <id> data/backlog.md 1048576` into the read-only copy
# state/remote-backlog/<id>/data/backlog.md, and its tasks keep the <id>:<task> keys.
# When the fetch fails, the last copy is read with the warning "backlog from <time>".
# With no copy, and for an ssh mate, the warning is "its backlog is not readable
# from here". FM_RECAP_MATE (tests only) replaces bin/fm-mate.sh.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-$FM_ROOT}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
LOG="$DATA/recap-iterations.jsonl"
LOG_LOCK="$DATA/.recap-iterations.lock"
# The recap file sits beside the log so one backup or one wipe covers both.
RECAP_DEFAULT="$DATA/recap.json"

ITERATION_SCHEMA=fm-recap-iteration.v1
RECAP_SCHEMA=fm-recap.v1
BOARD_SCHEMA=fm-recap-board.v1
WINDOW=30

# shellcheck source=bin/fm-wake-lib.sh
. "$SCRIPT_DIR/fm-wake-lib.sh"
# shellcheck source=bin/fm-secondmate-registry-lib.sh
. "$SCRIPT_DIR/fm-secondmate-registry-lib.sh"

usage() {
  awk '
    NR == 1 { next }
    /^#/ { sub(/^# ?/, ""); print; next }
    { exit }
  ' "$0"
}

fail() {
  printf 'fm-recap-publish: %s\n' "$*" >&2
  exit 1
}

# --- iteration log ------------------------------------------------------------

# The readable entries as one JSON array. An unterminated last line is dropped
# before parsing because a torn write leaves exactly that shape.
read_log() {
  local unterminated=0 total=0 valid entries
  if [ ! -f "$LOG" ]; then
    printf '[]\n'
    return 0
  fi
  [ -z "$(tail -c1 "$LOG")" ] || unterminated=1
  total=$(awk 'END { print NR }' "$LOG")
  if [ "$unterminated" -eq 1 ]; then
    entries=$(sed '$d' "$LOG" | jq -R -c --arg s "$ITERATION_SCHEMA" \
      'fromjson? | select(type == "object" and .schema == $s and (.seq | type == "number"))')
  else
    entries=$(jq -R -c --arg s "$ITERATION_SCHEMA" \
      'fromjson? | select(type == "object" and .schema == $s and (.seq | type == "number"))' "$LOG")
  fi
  valid=$(printf '%s' "$entries" | awk 'NF { n++ } END { print n + 0 }')
  if [ "$valid" -ne "$total" ]; then
    printf 'fm-recap-publish: skipped %s unreadable line(s) in %s (incomplete last line: %s)\n' \
      "$((total - valid))" "$LOG" "$([ "$unterminated" -eq 1 ] && echo yes || echo no)" >&2
  fi
  printf '%s' "$entries" | jq -s -c 'sort_by(.seq)'
}

append_entry() {  # <entry-json>
  fm_lock_acquire_wait "$LOG_LOCK" || fail "cannot lock the iteration log"
  # shellcheck disable=SC2064
  trap "fm_lock_release '$LOG_LOCK'" EXIT
  [ ! -s "$LOG" ] || [ -z "$(tail -c1 "$LOG")" ] || printf '\n' >> "$LOG"
  printf '%s\n' "$1" >> "$LOG" || fail "cannot append to $LOG"
}

# --- backlog collection -------------------------------------------------------

# The listing fields collect_home needs beyond id, state, kind, repo, and title.
# One `list --fields` call returns them for every task, where one `show --full`
# per task re-reads the whole backlog each time.
LIST_FIELDS=blocked_by,body,held,hold_kind,hold_reason,hold_until,links

# tasks-axi cuts a long cell in a listing and appends this marker. Only `show
# --full` returns the whole text, so a cut row is read again that way.
CUT_MARKER='\n\.\.\. \(truncated, [0-9]+ chars total - use show '

# The `tasks-axi list --fields` table on stdin as one JSON array of row objects.
# The table has one line per task, so a multi-line body arrives as a quoted "\n"
# escape. A quoted cell is a JSON string, which covers a comma, a quote, or a
# newline inside a title or body, and a bare cell is plain text. Cells split on
# commas outside quotes.
parse_listing() {
  jq -R -s -c '
    def cell: ((try (fromjson | select(type == "string")) catch null) // .);
    split("\n") as $lines
    | ($lines | map(test("^tasks\\[[0-9]+\\]\\{.*\\}:$")) | index(true)) as $at
    | if $at == null then [] else
        ($lines[$at] | capture("\\{(?<f>.*)\\}").f | split(",")) as $names
        # Rows are the indented lines after the header. The help block that follows
        # starts at a line with no indent, which ends them.
        | [($lines[($at + 1):] | (map(test("^  ")) | index(false)) as $n | .[:($n // length)])[]
          | ltrimstr("  ")
          | [scan("(\"(?:[^\"\\\\]|\\\\.)*\"|[^,]*)(?:,|$)") | .[0] | cell] as $cells
          | [$names, $cells[:($names | length)]] | transpose | map({key: .[0], value: .[1]}) | from_entries]
      end'
}

# The `key: value` blocks of one or more `tasks-axi show --full` outputs on stdin
# as one JSON array of objects. Quoted values are JSON strings, bare values are
# plain text.
shows_to_objects() {
  jq -R -s -c '
    split("task:\n") | map(select(length > 0)
      | split("\n")
      | map(select(test("^  [a-z_]+: ")) | capture("^  (?<k>[a-z_]+): (?<v>.*)$"))
      | map({key: .k, value: (.v as $s | ((try ($s | fromjson | select(type == "string")) catch null) // $s))})
      | from_entries)'
}

# One home's tasks as a JSON array, or nothing and a failure when its backlog
# cannot be read through tasks-axi. Every listed task becomes a row: a cut task
# whose show call fails or cannot be parsed keeps the cells the listing gave, so
# one unreadable task never hides the rest of its home.
collect_home() {  # <home-name> <home-dir> <snapshot-prs-json>
  local name=$1 dir=$2 prs=$3 listing total rows tmp shown
  local run=(env)
  if [ "$name" != main ]; then
    run+=(-u FM_DATA_OVERRIDE -u FM_STATE_OVERRIDE "FM_HOME=$dir")
  fi
  listing=$("${run[@]}" "$SCRIPT_DIR/fm-tasks-axi.sh" list --limit "${FM_RECAP_LIST_LIMIT:-1000}" --fields "$LIST_FIELDS" 2>/dev/null) || return 1
  # A capped listing says `count: N of M total`; read it again at M so no task is cut off.
  total=$(printf '%s\n' "$listing" | sed -n 's/^count: [0-9]* of \([0-9][0-9]*\) total.*/\1/p' | head -1)
  if [ -n "$total" ]; then
    listing=$("${run[@]}" "$SCRIPT_DIR/fm-tasks-axi.sh" list --limit "$total" --fields "$LIST_FIELDS" 2>/dev/null) || return 1
  fi
  rows=$(printf '%s\n' "$listing" | parse_listing) || return 1
  # The show calls only read, so they run side by side; each one is a process start.
  tmp=$(mktemp -d) || return 1
  # The sh -c body is single-quoted on purpose: $0, $1 and FM_RECAP_SHOW_DIR expand in the child.
  # shellcheck disable=SC2016
  jq -r --arg re "$CUT_MARKER" '.[] | select(any(.[]; type == "string" and test($re))) | .id
    | select(test("^[A-Za-z0-9._-]+$"))' <<< "$rows" \
    | tr '\n' '\0' \
    | FM_RECAP_SHOW_DIR=$tmp xargs -0 -n1 -P8 "${run[@]}" sh -c \
        'exec "$0" show "$1" --full > "$FM_RECAP_SHOW_DIR/t-$1" 2>/dev/null </dev/null' "$SCRIPT_DIR/fm-tasks-axi.sh" || true
  shown=$(cat "$tmp"/t-* 2>/dev/null | shows_to_objects) || shown='[]'
  rm -rf -- "$tmp"
  [ -n "$shown" ] || shown='[]'
  jq -c --arg home "$name" --argjson prs "$prs" --argjson shown "$shown" '
    def clean($v; $none): if ($v == null) or ($v == "-") or ($v == $none) then "" else $v end;
    ($shown | map(select((.id // "") != "") | {key: .id, value: .}) | from_entries) as $full
    | map(. + ($full[.id] // {}) | select((.id // "") != "") | . as $t
      | def url($re): ((($t.links // "") | [scan("https?://[^\\s,]+")] | map(select(test($re))) | first) // "");
      {
        id: $t.id,
        key: (if $home == "main" then $t.id else ($home + ":" + $t.id) end),
        home: $home,
        kind: clean($t.kind; ""),
        repo: clean($t.repo; ""),
        state: ($t.state // ""),
        title: ($t.title // ""),
        held: (($t.held // "no") == "yes"),
        hold_kind: clean($t.hold_kind; ""),
        hold_until: clean($t.hold_until; ""),
        hold_reason: clean($t.hold_reason; ""),
        blockers: clean($t.blocked_by; "none"),
        pr_url: (url("/(pull|merge_requests)/") as $u
          | if $u != "" then $u else (($prs[$t.id]) // "") end),
        issue_url: url("/(issues|browse)/"),
        note: ($t.body // "")
      })' <<< "$rows" || return 1
}

# { tasks: [...], warnings: [...] } from every readable backlog. While
# FM_RECAP_COLLECT_CACHE names a file, the first collection fills it and a later
# one in the same run reads it back, so bin/fm-board-item.sh pays for one backlog
# read when its check is followed by a publish.
collect() {
  local out
  if [ -z "${FM_RECAP_COLLECT_CACHE:-}" ]; then collect_fresh; return; fi
  if [ -s "$FM_RECAP_COLLECT_CACHE" ]; then cat -- "$FM_RECAP_COLLECT_CACHE"; return; fi
  out=$(collect_fresh) || return 1
  printf '%s\n' "$out" > "$FM_RECAP_COLLECT_CACHE" || return 1
  printf '%s\n' "$out"
}

# Copy an https-sse mate's backlog into state/remote-backlog/<id>, the home that
# collect_home then reads. The copy is read-only: nothing is written back to the box.
# Print nothing after a fresh fetch, and the board warning "backlog from <time>" when
# the fetch failed and the last copy is used. Fail when no copy exists.
mirror_remote_backlog() {  # <id>
  local dir="${FM_STATE_OVERRIDE:-$FM_HOME/state}/remote-backlog/$1" tmp
  mkdir -p "$dir/data" || return 1
  tmp=$(mktemp "$dir/data/.backlog.md.XXXXXX") || return 1
  if FM_HOME="$FM_HOME" "${FM_RECAP_MATE:-$SCRIPT_DIR/fm-mate.sh}" --budget 60 \
      fetch-file "$1" data/backlog.md 1048576 < /dev/null > "$tmp" 2>/dev/null \
    && mv -f "$tmp" "$dir/data/backlog.md"; then
    date -u +%Y-%m-%dT%H:%MZ > "$dir/fetched-at"
    return 0
  fi
  rm -f -- "$tmp"
  [ -f "$dir/data/backlog.md" ] || return 1
  printf 'backlog from %s\n' "$(cat "$dir/fetched-at" 2>/dev/null || echo 'an unknown time')"
}

collect_fresh() {
  local snapshot prs warnings tasks='[]' rows line today home stale
  if [ -n "${FM_RECAP_COLLECT_FILE:-}" ]; then
    jq -c . "$FM_RECAP_COLLECT_FILE" || fail "cannot read the collect file"
    return 0
  fi
  snapshot=$("$SCRIPT_DIR/fm-bearings-snapshot.sh" --json --all-recorded-prs --allow-away) \
    || fail "cannot read the bearings snapshot"
  prs=$(jq -c '[.recorded_prs[]? | {key: .id, value: .url}] | from_entries' <<< "$snapshot")
  warnings=$(jq -c '
    [(.gates[]? | select(.id | test("^\\(")) | {id, title: (.title // .id), reason: (.reason // "")}),
     (.secondmates[]? | select(.state == "unknown" or .contradiction == true)
       | {id, title: ("secondmate " + .id), reason: (.reason // .doing // "")})]' <<< "$snapshot")
  if rows=$(collect_home main "$FM_HOME" "$prs"); then
    tasks=$rows
  else
    warnings=$(jq -c '. + [{id: "(main-backlog)", title: "main backlog", reason: "tasks-axi could not read it"}]' <<< "$warnings")
  fi
  if [ -f "$DATA/secondmates.md" ]; then
    while IFS= read -r line; do
      case "$line" in '- '*) ;; *) continue ;; esac
      secondmate_registry_parse_line "$line" || continue
      home=$SECONDMATE_REGISTRY_HOME
      stale=
      if [ "$SECONDMATE_REGISTRY_REMOTE" = 1 ] && [ "$SECONDMATE_REGISTRY_TRANSPORT" = https-sse ] \
        && stale=$(mirror_remote_backlog "$SECONDMATE_REGISTRY_ID"); then
        home="${FM_STATE_OVERRIDE:-$FM_HOME/state}/remote-backlog/$SECONDMATE_REGISTRY_ID"
        [ -z "$stale" ] || warnings=$(jq -c --arg id "$SECONDMATE_REGISTRY_ID" --arg reason "$stale" \
          '. + [{id: ("(" + $id + ")"), title: ("secondmate " + $id), reason: $reason}]' <<< "$warnings")
      elif [ "$SECONDMATE_REGISTRY_REMOTE" = 1 ] || [ ! -d "$home" ]; then
        warnings=$(jq -c --arg id "$SECONDMATE_REGISTRY_ID" \
          '. + [{id: ("(" + $id + ")"), title: ("secondmate " + $id), reason: "its backlog is not readable from here"}]' <<< "$warnings")
        continue
      fi
      if rows=$(collect_home "$SECONDMATE_REGISTRY_ID" "$home" "$prs"); then
        tasks=$(jq -c '. + $rows' --argjson rows "$rows" <<< "$tasks")
      else
        warnings=$(jq -c --arg id "$SECONDMATE_REGISTRY_ID" \
          '. + [{id: ("(" + $id + ")"), title: ("secondmate " + $id), reason: "tasks-axi could not read its backlog"}]' <<< "$warnings")
      fi
    done < "$DATA/secondmates.md"
  fi
  today=$(date -u +%F)
  jq -c --argjson warnings "$warnings" --arg today "$today" '
    {tasks: (map(. + {waiting: (.held and .hold_kind == "captain"
      and (.hold_until == "" or .hold_until <= $today))})),
     warnings: $warnings}' <<< "$tasks"
}

# --- revisions ----------------------------------------------------------------

# Print one line per problem on stderr, each naming the failing task key and
# field (a link names its index and sub-field), and fail when there is any.
validate_recap() {  # <recap.json>
  local problems
  problems=$(jq -r --arg schema "$RECAP_SCHEMA" '
    def isstr: type == "string";
    if type != "object" then "recap data must be a JSON object"
    elif .schema != $schema then "schema must be \($schema)"
    elif (.tasks | type) != "object" then "tasks must be an object"
    else
      (.tasks | to_entries[]) as $e | $e.key as $k | $e.value as $v
      | def field($name; ok; $msg):
          if ($v | has($name)) and ($v[$name] | ok | not) then "task \($k): \($name) \($msg)" else empty end;
        if ($v | type) != "object" then "task \($k): the entry must be an object"
        else
          field("summary"; isstr; "must be a string"),
          field("emoji"; isstr; "must be a string"),
          field("theme"; isstr and test("^[A-Za-z0-9._-]{1,16}$"); "must be 1 to 16 letters, digits, dots, dashes, or underscores"),
          field("close"; . == "" or . == "done" or . == "release"; "must be \"done\", \"release\", or an empty string"),
          field("on_hold"; isstr and length <= 200; "must be a string of 200 characters or fewer"),
          field("answer"; type == "object"
            and (.to | isstr and test("^[A-Za-z0-9._-]{1,64}$"))
            and (.text | isstr and test("\\S") and length <= 20000);
            "must be {to: <note id>, text: <non-blank text of 20000 characters or fewer>}"),
          field("reply_terms"; type == "array" and ([.[] | isstr and length > 0 and length <= 64] | all);
            "must be an array of strings of 1 to 64 characters"),
          field("problem"; isstr and length <= 600; "must be a string of 600 characters or fewer"),
          field("context"; isstr and length <= 600; "must be a string of 600 characters or fewer"),
          (if ($v | has("options")) then
             if ($v.options | type) != "array" then "task \($k): options must be an array"
             elif ($v.options | length) > 6 then "task \($k): options must hold 6 items or fewer"
             else
               ($v.options | to_entries[]) as $oe | $oe.key as $i | $oe.value as $o
               | "task \($k): options[\($i)]" as $at
               | if ($o | type) != "object" then "\($at) must be an object"
                 else
                   (if ($o.term | isstr and length > 0 and length <= 64) then empty
                    else "\($at).term must be a string of 1 to 64 characters" end),
                   (if ($o | has("means") | not) or ($o.means | isstr and length <= 300) then empty
                    else "\($at).means must be a string of 300 characters or fewer" end),
                   (if ($o | has("next") | not) or ($o.next | isstr and length <= 200) then empty
                    else "\($at).next must be a string of 200 characters or fewer" end)
                 end
             end
           else empty end),
          (if ($v | has("questions")) then
             if ($v.questions | type) != "array" then "task \($k): questions must be an array"
             elif ($v.questions | length) > 8 then "task \($k): questions must hold 8 items or fewer"
             else
               ($v.questions | to_entries[]) as $qe | $qe.key as $i | $qe.value as $q
               | (if ($q | type) == "object" and ($q.id | isstr and length > 0) then "question \($q.id)" else "questions[\($i)]" end) as $qn
               | "task \($k): \($qn)" as $at
               | if ($q | type) != "object" then "\($at) must be an object"
                 else
                   (if ($q.id | isstr and test("^[A-Za-z0-9._-]{1,16}$")) then empty
                    else "\($at).id must be 1 to 16 letters, digits, dots, dashes, or underscores" end),
                   (if ([$v.questions[] | select(type == "object") | .id] | map(select(. == $q.id)) | length) > 1
                    then "\($at).id is used by more than one question" else empty end),
                   (if ($q.text | isstr and length > 0 and length <= 300 and test("\\S")) then empty
                    else "\($at).text is missing, it must be 1 to 300 characters" end),
                   (if ($q.context | isstr and length <= 600 and test("\\S")) then empty
                    else "\($at).context is missing, it must be 1 to 600 characters" end),
                   (if ($q.options | type) != "array" or ($q.options | length) < 1 or ($q.options | length) > 6
                    then "\($at).options must hold 1 to 6 items"
                    else
                      ($q.options | to_entries[]) as $oe | $oe.key as $j | $oe.value as $o
                      | "\($at).options[\($j)]" as $oat
                      | if ($o | type) != "object" then "\($oat) must be an object"
                        else
                          (if ($o.term | isstr and length > 0 and length <= 64) then empty
                           else "\($oat).term must be a string of 1 to 64 characters" end),
                          (if ($o.means | isstr and length <= 300 and test("\\S")) then empty
                           else "\($oat).means is missing, it must be 1 to 300 characters" end),
                          (if ($o | has("next") | not) or ($o.next | isstr and length <= 200) then empty
                           else "\($oat).next must be a string of 200 characters or fewer" end)
                        end
                    end),
                   (if ($q | has("recommended")) and ($q.recommended != "")
                       and (($q.options | type) != "array" or ([$q.options[]? | select(type == "object") | .term] | index($q.recommended)) == null)
                    then "\($at).recommended must be the term of one of its options" else empty end)
                 end
             end
           else empty end),
          (if ($v | has("links")) then
             if ($v.links | type) != "array" then "task \($k): links must be an array"
             else
               ($v.links | to_entries[]) as $le | $le.key as $i | $le.value as $l
               | "task \($k): links[\($i)]" as $at
               | if ($l | type) != "object" then "\($at) must be an object"
                 else
                   (if (["ticket", "mr", "slack", "doc", "report"] | index($l.kind)) then empty
                    else "\($at).kind must be one of ticket, mr, slack, doc, report (got \($l.kind | tojson))" end),
                   (if ($l.code | isstr and length > 0 and length <= 64) then empty
                    else "\($at).code must be a string of 1 to 64 characters" end),
                   (if $l.kind == "report" and ($l | has("url") | not) then empty
                    elif ($l.url | isstr and test("^https?://[^\\s]+$")) then empty
                    else "\($at).url must be an http or https URL without spaces" end),
                   (if ($l | has("text") | not) or ($l.text | isstr) then empty
                    else "\($at).text must be a string" end)
                 end
             end
           else empty end)
        end
    end' "$1" 2>&1) || problems="recap data could not be checked: $problems"
  [ -n "$problems" ] || return 0
  printf '%s\n' "$problems" | head -20 | sed 's/^/fm-recap-publish: /' >&2
  return 1
}

# The ticket-chip derivation setting from config/recap-ticket-url, as the globals
# TICKET_TPL and TICKET_RE. Both stay empty when the file is absent, unreadable,
# or a symlink. An invalid template or regex warns once and leaves both empty.
TICKET_TPL=''
TICKET_RE=''
load_ticket_derivation() {
  local f="$CONFIG/recap-ticket-url" tpl='' re=''
  [ -f "$f" ] && [ ! -L "$f" ] || return 0
  { IFS= read -r tpl || true; IFS= read -r re || true; } < "$f" 2>/dev/null || return 0
  tpl=${tpl%$'\r'}; re=${re%$'\r'}
  [ -n "$re" ] || re='[A-Z][A-Z0-9]+-[0-9]+'
  case "$tpl" in
    http://*'{key}'*|https://*'{key}'*) ;;
    *) printf 'fm-recap-publish: %s: line 1 must be an http(s) URL holding {key}; ticket chips are not derived\n' "$f" >&2; return 0 ;;
  esac
  case "$tpl" in
    *[[:space:]]*) printf 'fm-recap-publish: %s: the URL template holds whitespace; ticket chips are not derived\n' "$f" >&2; return 0 ;;
  esac
  if ! jq -n --arg re "$re" '"" | test($re)' >/dev/null 2>&1; then
    printf 'fm-recap-publish: %s: line 2 is not a valid regex; ticket chips are not derived\n' "$f" >&2
    return 0
  fi
  TICKET_TPL=$tpl
  TICKET_RE=$re
}

# The new iteration entry from the prior entries, the collection, and the recap.
compose_entry() {  # <entries.json> <collected.json> <recap.json>
  jq -c -n --arg schema "$ITERATION_SCHEMA" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg tpl "$TICKET_TPL" --arg re "$TICKET_RE" \
    --slurpfile entries "$1" --slurpfile collected "$2" --slurpfile recap "$3" '
    # Ticket chips for the distinct keys in a title, after the explicit links.
    # A derived url that is not http(s) without whitespace is dropped.
    def derived($title; $have):
      if $tpl == "" then []
      else (reduce ($title | match($re; "g") | .string) as $k ([]; if index($k) then . else . + [$k] end)) as $keys
        | [$keys[] | . as $k | select($have | index($k) | not)
            | {kind: "ticket", code: $k, url: ($tpl | split("{key}") | join($k))}
            | select(($k | length) > 0 and ($k | length) <= 64 and (.url | test("^https?://[^\\s]+$")))]
      end;
    # A "Report: <path>" summary line becomes a report link. A line whose path
    # cannot be a link code stays in the summary, so nothing is dropped silently.
    # A summary with no such line is returned untouched, so its trailing
    # whitespace never makes a revision.
    def lift($s):
      ($s | split("\n") | map({line: ., p: ((capture("^Report:\\s*(?<p>\\S+)\\s*$") // {p: null}).p)})) as $m
      | ($m | map(select(.p != null and (.p | length) <= 64))) as $hit
      | if ($hit | length) == 0 then {summary: $s, paths: []}
        else {summary: ($m | map(select((.p != null and (.p | length) <= 64) | not) | .line) | join("\n") | sub("\\s+$"; "")),
              paths: (reduce $hit[].p as $p ([]; if index($p) then . else . + [$p] end))}
        end;
    ($entries[0]) as $entries
    | ($collected[0]) as $c
    | ($recap[0].tasks) as $fm
    | (reduce ($entries[] | .revisions | to_entries[]) as $r ({}; .[$r.key] = $r.value)) as $last
    | ($entries | map(.seq) | max // 0) as $prev
    | [$c.tasks[]
        | . as $t
        | ($last[$t.key] // {}) as $old
        | ($fm[$t.key] // {}) as $mine
        | lift($mine.summary // $old.summary // "") as $lf
        # Options are stored in one shape, so a restored recap composes to the very
        # revision it came from and publishes no change.
        | (($mine.options // $old.options // []) | map({term, means: (.means // ""), next: (.next // "")})) as $opts
        | ($t | del(.key, .id)) + {id: $t.id}
        + {
            summary: $lf.summary,
            emoji: ($mine.emoji // $old.emoji // ""),
            theme: ($mine.theme // $old.theme // "misc"),
            # reply_terms follow options while there are any, so the two lists
            # cannot drift. Cleared options clear the terms they produced.
            reply_terms: (if ($opts | length) > 0 then ($opts | map(.term))
              else ($mine.reply_terms // (if ($mine | has("options")) then [] else $old.reply_terms end) // []) end),
            close: ($mine.close // $old.close // "")
          }
        # problem, context and options are stored only while set, like on_hold, so a
        # task that never had them keeps its earlier revision unchanged.
        + (($mine.problem // $old.problem // "") as $p | if $p != "" then {problem: $p} else {} end)
        + (($mine.context // $old.context // "") as $x | if $x != "" then {context: $x} else {} end)
        + (if ($opts | length) > 0 then {options: $opts} else {} end)
        # questions are stored in one shape like options, and only while set.
        + ((($mine.questions // $old.questions // [])
            | map({id, text, context,
                   options: (.options | map({term, means, next: (.next // "")}))}
                  + (if (.recommended // "") != "" then {recommended} else {} end))) as $qs
           | if ($qs | length) > 0 then {questions: $qs} else {} end)
        # links are stored only when present, so a task without any keeps its
        # earlier revision unchanged.
        # on_hold is stored only while set, so an unmarked task keeps its
        # earlier revision unchanged and a cleared mark drops the field.
        + (($mine.on_hold // $old.on_hold // "") as $h | if $h != "" then {on_hold: $h} else {} end)
        # answer is never carried over: only the revision of the publish that
        # sends it holds it, and an identical repeat of the last one is dropped.
        + (($mine.answer // null) as $a
            | if $a != null and {to: $a.to, text: $a.text} != $old.answer
              then {answer: {to: $a.to, text: $a.text}} else {} end)
        + (($mine.links // $old.links // []) as $l
            | ($l + [$lf.paths[] | select(. as $p | $l | map(.code) | index($p) | not) | {kind: "report", code: .}]) as $l
            | ($l + derived($t.title // ""; [$l[].code])) as $l
            | if ($l | length) > 0 then {links: $l} else {} end)
        | {key: $t.key, value: .}
        | select((.value | has("answer")) or (.value | del(.answer)) != ($old | del(.answer)))] as $changed
    | {
        schema: $schema,
        seq: ($prev + 1),
        at: $at,
        tasks: [$c.tasks[].key],
        revisions: ($changed | from_entries),
        changed_themes: ([$changed[].value.theme] | unique),
        waiting: ([$c.tasks[] | select(.waiting)] | length),
        warnings: $c.warnings
      }'
}

# The task context gate. Prints one line per open task whose summary plus problem
# is empty or under CONTEXT_FLOOR characters: "refuse <key> <why>" when the task has
# no earlier revision in the log, "warn <key> <why>" when it does. The body is read
# from the stored revision after this publish, so it is what the board will show.
CONTEXT_FLOOR=40
check_context() {  # <entries.json> <collected.json> <entry-json>
  jq -r --argjson floor "$CONTEXT_FLOOR" --argjson entry "$3" --slurpfile collected "$2" '
    def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
    (reduce (.[] | .revisions | to_entries[]) as $r ({}; .[$r.key] = $r.value)) as $last
    | ($last + $entry.revisions) as $now
    | $collected[0].tasks[]
    | select(.state != "done")
    | .key as $k
    | ($now[$k] // {}) as $rev
    | (($rev.summary // "") | trim) as $s
    | (($rev.problem // "") | trim) as $p
    | (($s | length) + ($p | length)) as $n
    | (if $n == 0 then "summary and problem are both empty"
       elif $n < $floor then "summary and problem hold \($n) characters, the floor is \($floor)"
       else empty end) as $why
    | "\(if $last[$k] == null then "refuse" else "warn" end) \($k) \($why)"' "$1"
}

# THE STRICT BOARD RULE, see the header. The switch is a file in the home's config,
# so the captain's firstmate turns it on, and a worker cannot by editing code.
strict_rule_on() { [ -e "$CONFIG/board-item-rule-strict" ]; }

# Prints one line per failing field of an open task: "task <key>: <field> <why>".
# It reads the stored revision after this publish, like the context gate, so a
# field the recap file omits is judged by the value it keeps. The path pattern
# skips a match inside a URL (the character before it is a slash) or a longer word.
# With a fourth argument, <recap.json>, a line for a task that has no entry in that
# file starts with "warn: ": the enforcing check lets such a task through.
check_strict() {  # <entries.json> <collected.json> <entry-json> [<recap.json>]
  jq -r --argjson floor "$CONTEXT_FLOOR" --argjson entry "$3" --slurpfile collected "$2" \
    --argjson soft "$([ -n "${4:-}" ] && echo true || echo false)" --slurpfile recap "${4:-/dev/null}" '
    def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
    def text($rev; $f): (($rev[$f] // "") | if type == "string" then trim else "" end);
    (reduce (.[] | .revisions | to_entries[]) as $r ({}; .[$r.key] = $r.value)) as $last
    | ($last + $entry.revisions) as $now
    | $collected[0].tasks[]
    | select(.state != "done")
    | . as $t | .key as $k
    | ($now[$k] // {}) as $rev
    | (if $soft and (($recap[0].tasks // {})[$k] == null) then "warn: " else "" end) as $pre
    | (
        (["problem", "context"][] | . as $f | text($rev; $f) | length as $n
          | if $n == 0 then "task \($k): \($f) is missing"
            elif $n < $floor then "task \($k): \($f) holds \($n) characters, the floor is \($floor)"
            elif $n > 600 then "task \($k): \($f) holds \($n) characters, the limit is 600"
            else empty end),
        (if $t.waiting and (($rev.questions // []) | length) == 0 then
           (($rev.options // []) as $o
            | if ($o | length) == 0 then "task \($k): options are missing, an item that waits on the captain needs 1 to 6"
              else ($o | to_entries[]) as $e
                | (["term", "means", "next"][] | . as $f
                   | if (($e.value[$f] // "") | trim | length) == 0
                     then "task \($k): options[\($e.key)].\($f) is missing" else empty end)
              end)
         else empty end),
        (["summary", "problem", "context"][] | . as $f | text($rev; $f)
          | [scan("(?:^|[^A-Za-z0-9_.~/-])((?:/Users/|~/)[^\\s)\\]\"`\u0027,;]*)")][] | .[0] as $path
          | "task \($k): \($f) holds the local path \($path), so add a References entry (link kind=report, code <folder>/<file>, text the absolute path) and drop the path from the text")
      ) as $line | "\($pre)\($line)"' "$1"
}

# --- board payload ------------------------------------------------------------

# Comment notes and their replies from the inbox, matched by their task tag.
collect_comments() {
  local receipts
  receipts=$("$SCRIPT_DIR/fm-inbox.sh" receipts --all-pending --all-handled --all-replies 2>/dev/null) \
    || { printf '[]\n'; return 0; }
  jq -c '
    ([.pending[]?, .handled[]?]) as $notes
    | [$notes[]
      | select(.body | test("^\\[recap task=[^ ]+ iteration=[0-9]+( answer)?\\] "))
      | (.body | capture("^\\[recap task=(?<task>[^ ]+) iteration=(?<iteration>[0-9]+)(?<answer> answer)?\\] (?<text>.*)$"; "s")) as $c
      | {key: $c.task, iteration: ($c.iteration | tonumber), kind: (if $c.answer then "answer" else "comment" end), text: $c.text, at: .at, id: .id,
         reply: (if .reply == null then null else {text: (.reply.body // .reply.text // ""), at: (.reply.at // "")} end)}]' \
    <<< "$receipts" 2>/dev/null || printf '[]\n'
}

# The Jira base URL is a private setting: the first line of config/recap-jira-base,
# an https URL the board prefixes to a Jira key. Absent, unreadable, symlinked, or
# malformed means no base, and the board shows a key as plain text.
jira_base() {
  local f="$CONFIG/recap-jira-base" line
  [ -f "$f" ] && [ ! -L "$f" ] || return 0
  IFS= read -r line < "$f" || true
  case "$line" in
    https://*[[:space:]]*|https://) return 0 ;;
    https://*) printf '%s\n' "$line" ;;
  esac
}

compose_board() {  # <entries.json> <home-name>
  jq -c -n --arg schema "$BOARD_SCHEMA" --arg home "$2" --arg jira "$(jira_base)" --arg ticket_re "$TICKET_RE" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson window "$WINDOW" --slurpfile entries "$1" '
    ($entries[0] | sort_by(.seq)) as $entries
    | ($entries | last) as $latest
    | ($latest.seq - $window) as $floor
    | {
      schema: $schema,
      home: $home,
      jira_base: $jira,
      ticket_re: $ticket_re,
      generated: $at,
      iteration: $latest.seq,
      window: $window,
      iterations: [$entries[] | select(.seq > $floor) | {seq, at, tasks, waiting, changed_themes}],
      warnings: ($latest.warnings // []),
      tasks: (
        [$entries[] | .seq as $seq | .revisions | to_entries[] | {key: .key, seq: $seq, rev: .value}]
        | group_by(.key)
        | map(
            (.[-1].rev) as $cur
            # Every revision stays in full: a one-line older tail rendered in a
            # second style and left the oldest card without a diff.
            # ponytail: payload grows with the log, cap by count if it gets large
            | {
              key: .[0].key,
              id: $cur.id,
              home: $cur.home,
              revisions: ([.[] | .rev + {iter: .seq}] | reverse)
            })
      )
    }'
}

attach_comments() {  # <board.json> <comments.json>
  jq -c --slurpfile comments "$2" '
    .tasks |= map(. as $t | .comments = [$comments[0][] | select(.key == $t.key)])' "$1"
}

build_board() {  # <entries.json> <comments.json> <board-out.json>
  local tmp
  tmp=$(mktemp "${TMPDIR:-/tmp}/fm-recap-board.XXXXXX") || return 1
  if compose_board "$1" "$(home_name)" > "$tmp" && attach_comments "$tmp" "$2" > "$3"; then
    rm -f -- "$tmp"
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

home_name() {
  local home=${FM_HOME%/}
  printf '%s/%s\n' "$(basename "$(dirname "$home")")" "$(basename "$home")"
}

run_build() {  # <board.json>
  local out url
  out=$("$SCRIPT_DIR/fm-bearings-board.sh" build "$1") || { printf '%s\n' "$out"; return 1; }
  printf '%s\n' "$out"
  url=$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*url:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' | head -1)
  printf '%s\n' "${url:-}"
}

command_publish() {
  local recap=${1:-$RECAP_DEFAULT} work entries collected entry board out iteration themes waiting url context strict
  [ "$#" -le 1 ] || { usage >&2; exit 2; }
  command -v jq >/dev/null 2>&1 || fail "jq is required"
  [ -f "$recap" ] || fail "recap data does not exist: $recap (rebuild it from the log with: fm-recap-publish.sh restore)"
  jq empty "$recap" 2>/dev/null || fail "recap data is not valid JSON: $recap"
  validate_recap "$recap" || fail "recap data does not satisfy $RECAP_SCHEMA: $recap"
  mkdir -p "$DATA"
  work=$(mktemp -d "${TMPDIR:-/tmp}/fm-recap-publish.XXXXXX") || fail "cannot stage the publish"
  entries="$work/entries.json"; collected="$work/collected.json"
  load_ticket_derivation
  read_log > "$entries" || { rm -rf -- "$work"; fail "cannot read the iteration log"; }
  collect > "$collected" || { rm -rf -- "$work"; fail "cannot collect the backlogs"; }
  entry=$(compose_entry "$entries" "$collected" "$recap") \
    || { rm -rf -- "$work"; fail "cannot compose the iteration entry"; }
  # A new open task with no context never reaches the board. A thin task that is
  # already on it is reported and still published.
  context=''
  if [ "${FM_RECAP_CONTEXT_GATE:-on}" != off ]; then
    context=$(check_context "$entries" "$collected" "$entry") \
      || { rm -rf -- "$work"; fail "cannot check the task context"; }
  fi
  if [ -n "$context" ]; then
    printf '%s\n' "$context" | sed -n 's/^warn \([^ ]*\) \(.*\)$/fm-recap-publish: warning: task \1 has little context: \2/p' >&2
    if printf '%s\n' "$context" | grep -q '^refuse '; then
      printf '%s\n' "$context" | sed -n 's/^refuse \([^ ]*\) \(.*\)$/fm-recap-publish: task \1: \2/p' >&2
      rm -rf -- "$work"
      fail "a new task needs a summary or problem of at least $CONTEXT_FLOOR characters, so nothing was published"
    fi
  fi
  # The strict rule is the whole board's, so a publish that leaves any open item
  # failing is refused whole, naming each item, before the log or the board change.
  if strict_rule_on; then
    strict=$(check_strict "$entries" "$collected" "$entry") \
      || { rm -rf -- "$work"; fail "cannot check the strict board rule"; }
    if [ -n "$strict" ]; then
      printf '%s\n' "$strict" | sed 's/^/fm-recap-publish: /' >&2
      rm -rf -- "$work"
      fail "the strict board rule is on and an open item breaks it, so nothing was published"
    fi
  fi
  # The new entry joins the readable entries so the board shows this iteration.
  jq -c --argjson e "$entry" '. + [$e]' "$entries" > "$work/with-entry.json"
  collect_comments > "$work/comments.json"
  board="$work/board.json"
  build_board "$work/with-entry.json" "$work/comments.json" "$board" \
    || { rm -rf -- "$work"; exit 1; }
  # Record the iteration only once the board payload exists, then build it.
  append_entry "$entry"
  iteration=$(jq -r .seq <<< "$entry")
  themes=$(jq -r '.changed_themes | if length == 0 then "-" else join(",") end' <<< "$entry")
  waiting=$(jq -r .waiting <<< "$entry")
  out=$(run_build "$board") || { rm -rf -- "$work"; printf '%s\n' "$out"; fail "iteration $iteration recorded but the board build failed"; }
  rm -rf -- "$work"
  url=$(printf '%s\n' "$out" | tail -1)
  printf '%s\n' "$out" | sed '$d'
  printf 'iteration: %s\nchanged: %s\nwaiting: %s\nurl: %s\n' "$iteration" "$themes" "$waiting" "$url"
}

command_refresh() {
  local work entries out
  load_ticket_derivation
  work=$(mktemp -d "${TMPDIR:-/tmp}/fm-recap-publish.XXXXXX") || fail "cannot stage the refresh"
  read_log > "$work/entries.json"
  [ "$(jq length "$work/entries.json")" -gt 0 ] || { rm -rf -- "$work"; fail "no iteration has been published yet"; }
  collect_comments > "$work/comments.json"
  build_board "$work/entries.json" "$work/comments.json" "$work/board.json" \
    || { rm -rf -- "$work"; exit 1; }
  entries=$(jq -r 'last | .seq' "$work/entries.json")
  out=$(run_build "$work/board.json") || { rm -rf -- "$work"; printf '%s\n' "$out"; fail "the board build failed"; }
  rm -rf -- "$work"
  printf '%s\n' "$out" | sed '$d'
  printf 'iteration: %s\nurl: %s\n' "$entries" "$(printf '%s\n' "$out" | tail -1)"
}

# The dry run of the strict board rule, and its enforcing form for fm-board-item.sh.
command_check() {  # [--enforce] [<recap.json>]
  local enforce=0 recap=$RECAP_DEFAULT arg work entry found state
  for arg in "$@"; do
    case "$arg" in
      --enforce) enforce=1 ;;
      -*) usage >&2; exit 2 ;;
      *) [ "$recap" = "$RECAP_DEFAULT" ] || { usage >&2; exit 2; }; recap=$arg ;;
    esac
  done
  # Off means no output and no backlog read, so an edit never pays for a rule the
  # captain has not switched on.
  if [ "$enforce" -eq 1 ] && ! strict_rule_on; then return 0; fi
  command -v jq >/dev/null 2>&1 || fail "jq is required"
  [ -f "$recap" ] || fail "recap data does not exist: $recap (rebuild it from the log with: fm-recap-publish.sh restore)"
  jq empty "$recap" 2>/dev/null || fail "recap data is not valid JSON: $recap"
  validate_recap "$recap" || fail "recap data does not satisfy $RECAP_SCHEMA: $recap"
  work=$(mktemp -d "${TMPDIR:-/tmp}/fm-recap-publish.XXXXXX") || fail "cannot stage the check"
  load_ticket_derivation
  read_log > "$work/entries.json" || { rm -rf -- "$work"; fail "cannot read the iteration log"; }
  collect > "$work/collected.json" || { rm -rf -- "$work"; fail "cannot collect the backlogs"; }
  entry=$(compose_entry "$work/entries.json" "$work/collected.json" "$recap") \
    || { rm -rf -- "$work"; fail "cannot compose the iteration entry"; }
  # The enforcing form judges an edit to one item, so a task with no entry in the
  # file is a warning: it cannot reach the board until it has its own entry, and
  # refusing for it would deadlock two new tasks, each refused for the other.
  found=$(check_strict "$work/entries.json" "$work/collected.json" "$entry" \
      "$([ "$enforce" -eq 1 ] && printf '%s' "$recap")") \
    || { rm -rf -- "$work"; fail "cannot check the strict board rule"; }
  rm -rf -- "$work"
  if [ "$enforce" -eq 1 ]; then
    printf '%s\n' "$found" | sed -n 's/^warn: task /fm-recap-publish: warning: task /p' >&2
    found=$(printf '%s\n' "$found" | grep -v '^warn: ' || true)
  fi
  state=off
  ! strict_rule_on || state=on
  [ "$enforce" -eq 1 ] || printf 'strict board rule: %s\n' "$state"
  if [ -z "$found" ]; then
    [ "$enforce" -eq 1 ] || printf 'no open item breaks the strict board rule\n'
    return 0
  fi
  printf '%s\n' "$found"
  return 1
}

# Rebuild the recap file from the log. The newest iteration names the tasks still
# on the board, and the last revision of each holds the first mate fields, so a
# replay is one pass that keeps the latest revision per key.
command_restore() {
  local recap=$RECAP_DEFAULT force=0 arg work tmp count seq
  for arg in "$@"; do
    case "$arg" in
      --force) force=1 ;;
      -*) usage >&2; exit 2 ;;
      *) [ "$recap" = "$RECAP_DEFAULT" ] || { usage >&2; exit 2; }; recap=$arg ;;
    esac
  done
  command -v jq >/dev/null 2>&1 || fail "jq is required"
  if [ -s "$recap" ] && [ "$force" -eq 0 ]; then
    fail "$recap is not empty, so restore left it alone. Pass --force to replace it"
  fi
  work=$(mktemp -d "${TMPDIR:-/tmp}/fm-recap-publish.XXXXXX") || fail "cannot stage the restore"
  read_log > "$work/entries.json" || { rm -rf -- "$work"; fail "cannot read the iteration log"; }
  [ "$(jq length "$work/entries.json")" -gt 0 ] \
    || { rm -rf -- "$work"; fail "the iteration log holds no iteration to restore from: $LOG"; }
  jq --indent 2 --arg schema "$RECAP_SCHEMA" '
    (last | .tasks) as $present
    | (reduce (.[] | .revisions | to_entries[]) as $r ({}; .[$r.key] = $r.value)) as $last
    | {schema: $schema,
       tasks: ([$present[] | . as $k | $last[$k] | select(. != null)
         | {key: $k, value: ({summary: (.summary // ""), emoji: (.emoji // ""), theme: (.theme // "misc"),
                              reply_terms: (.reply_terms // [])}
             + (if (.problem // "") != "" then {problem} else {} end)
             + (if (.context // "") != "" then {context} else {} end)
             + (if (.options // []) | length > 0 then {options} else {} end)
             + (if (.questions // []) | length > 0 then {questions} else {} end)
             + (if (.close // "") != "" then {close} else {} end)
             + (if (.on_hold // "") != "" then {on_hold} else {} end)
             + (if (.links // []) | length > 0 then {links} else {} end))}]
         | from_entries)}' "$work/entries.json" > "$work/recap.json" \
    || { rm -rf -- "$work"; fail "cannot rebuild the recap from the log"; }
  # The file is checked as publish will check it, so a restored file never fails the next publish.
  validate_recap "$work/recap.json" || { rm -rf -- "$work"; fail "the restored recap does not satisfy $RECAP_SCHEMA"; }
  mkdir -p "$(dirname "$recap")"
  # Same directory as the target so the rename is atomic and a crash leaves no half file.
  tmp=$(mktemp "$(dirname "$recap")/.$(basename "$recap").XXXXXX") || { rm -rf -- "$work"; fail "cannot stage $recap"; }
  if ! { cp -- "$work/recap.json" "$tmp" && mv -f -- "$tmp" "$recap"; }; then
    rm -f -- "$tmp"; rm -rf -- "$work"; fail "cannot write $recap"
  fi
  count=$(jq '.tasks | length' "$recap")
  seq=$(jq 'last | .seq' "$work/entries.json")
  rm -rf -- "$work"
  printf 'restored %s task(s) from iteration %s into %s\n' "$count" "$seq" "$recap"
}

case "${1-}" in
  publish) shift; command_publish "$@" ;;
  refresh) shift; command_refresh ;;
  read) read_log ;;
  path) printf '%s\n' "$LOG" ;;
  recap-path) printf '%s\n' "$RECAP_DEFAULT" ;;
  restore) shift; command_restore "$@" ;;
  check) shift; command_check "$@" ;;
  strict-rule) strict_rule_on ;;
  -h|--help|help) usage ;;
  *) usage >&2; exit 2 ;;
esac
