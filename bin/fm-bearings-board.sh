#!/usr/bin/env bash
# fm-bearings-board.sh - build and arm the /bearings lavish fleet board.
#
# The board is the captain-facing interactive surface of /bearings lavish: the
# shipped template (.agents/skills/bearings/assets/board-template.html) plus one
# injected fm-bearings-board.v1 JSON payload. This script owns the mechanics so
# the invoking agent's per-run work stays "compose the JSON, run build" - the
# agent never authors board UI at invocation time.
#
# Usage:
#   fm-bearings-board.sh build <data.json>
#   fm-bearings-board.sh path
#
# build      Validate the payload, drop the Captain's Call cards whose subject
#            already landed, give every surviving decision card the standard
#            reconcile choice, and inject the result into a fresh copy of the
#            shipped template at the stable board path. Establish the Lavish
#            session on that board and PROVE it is live BEFORE binding and
#            arming its answer source, so a registered poll can never race a
#            session that does not exist or attach to one that has ended.
#            Bind to the keyed-answer intake (bin/fm-captain-hold.sh) ALWAYS
#            precedes arm, so the board can never produce an answer that has
#            nowhere to go (captain-hold-lifecycle's ordering rule, enforced
#            here rather than left to agent memory). Output starts with
#            `board: <path>`, then includes lavish-axi's session output and
#            the remaining status:
#              session: live | reopened
#              served: <path>
#              bound: <source-id>
#              armed: <source-id>            (first registration)
#              already-armed: <source-id>    (registration already present)
#              listening: <owner>            (only when a replacement was needed)
#            Every dropped card is named on stderr as a `dropped-landed-card:`
#            line, so a rebuild states what it removed instead of quietly
#            shrinking Captain's Call.
# path       Print the stable board path for this home.
#
# A LIVE SESSION IS PROVED, NEVER ASSUMED. `lavish-axi <file>` exits 0 even
# when it refuses to reopen a session the captain ended from the browser,
# reporting `status: user-ended` with the same session id, so exit status alone
# cannot tell a live board from a dead one. build requires the server's fresh
# session listing to show the canonical board open and refuses rather than
# arming an ended session. After a reopen it retires the pre-reopen source
# generation through the guarded adapter path, arms a fresh registration, and
# accepts only the replacement listener as live. A registered board with no
# live owner also gets a replacement before build returns, because
# `already-armed` is not the same fact as `listening`.
#
# CAPTAIN'S CALL HYGIENE. A decision card is dropped when its work item, PR, or
# structured artifact/version subject appears among the payload's own landed
# rows, or when `bin/fm-captain-hold.sh open` reports the task is no longer an
# open captain call. A newer published version also supersedes a version card.
# A task whose state cannot be established is kept, because a call wrongly
# hidden is worse than a card wrongly shown. Cleanup is therefore a normal
# rebuild effect rather than a committed migration or direct state mutation.
#
# THE RECONCILE CHOICE. Every decision card carries the standard `reconcile`
# option, injected here so the guarantee does not depend on the composer's
# memory, and the payload validator reserves that value across every card type.
# The validator's reservation scope must equal the adapter's reconcile
# classification scope, which is all card types because the captured payload
# carries no card type. Its meaning, and the reason it can never reach the
# keyed-answer intake as a blind close, are owned by
# docs/captain-hold-lifecycle.md.
#
# Validation is fail-closed: the payload must be valid JSON with
# schema=fm-bearings-board.v1 and every renderer-consumed field must satisfy
# the fm-bearings-board.v1 types and item invariants below. Every fleet row and
# Captain's Call item explicitly carries `repo`; the composer fills it from the
# snapshot and task records wherever known, and uses null or an empty string
# only as the deliberate genuinely-no-repo marker. In that exceptional case
# the template may display the routing id. Anything else refuses before the
# existing board is touched.
#
# Every Underway row likewise carries a non-empty `name`: the durable task name
# when known, otherwise its durable identifier.
# A Charted Next row MAY carry `filed`, the durable filed date (YYYY-MM-DD, or
# that date with a UTC timestamp) the template orders the section by, newest
# first; a row with no comparable date keeps its payload order after every dated
# row. Anything else in that field refuses rather than sorting on garbage.
# A Charted Next row's `title` and `reason` are the full, untruncated text -
# the composer fills them from the snapshot's `--fields gate-text` columns -
# and the template wraps them rather than clipping either one.
#
# The board path is stable - $FM_HOME/.lavish/bearings-board.html - so a
# re-invocation rebuilds the same file in place, which keeps the same Lavish
# session URL and the same canonical process-event source id. Injection escapes
# every `<` in the compact JSON as the \u003c string escape, so a payload string
# containing "</script>" can never terminate the data block early.
#
# THE FLEET RECAP PAYLOAD. build also accepts one fm-recap-board.v1 payload,
# composed by bin/fm-recap-publish.sh, and injects it into the Fleet Recap
# template at the same stable board path. It takes the same serve-first sequence
# - session proof, reopen, bind, arm - so a publish reopens an ended session
# exactly as a v1 build does. The Captain's Call hygiene above is a v1 concern:
# a recap payload carries every task and its hold state, so nothing is dropped.
# The fm-bearings-board.v1 path is unchanged.
#
# THE RECAP PAGE IS STATIC. A recap publish writes the payload to a sibling file,
# bearings-board.data.js next to the board (atomic tmp + mv), and rewrites the
# board HTML only when the template content differs from the file on disk, so an
# ordinary iteration never touches the HTML and Lavish never reloads the page.
# The page polls that file and redraws in place (template header). The payload is
# a script file, not JSON, because Lavish serves the page in a sandboxed frame
# with no CORS headers, which blocks fetch and XHR but not a script tag.
#
# REPORT LINKS OPEN OVER THE SAME SERVER. Lavish serves only files under the
# board's own folder and offers no route hook, so a recap publish copies each
# report a link names into reports/ beside the board and adds a `file` field
# (reports/<hash>.txt) to that link in bearings-board.data.js only; the stored
# link in the recap and the log is unchanged. The link's path is its `text` when
# that is absolute, else its `code`, taken relative to the home when it is not
# absolute. The copy happens only when that path resolves, symlinks followed, to
# a regular file inside the data/ folder of this home or of a registered local
# second mate home. Any other path - traversal, symlink escape, directory,
# FIFO, missing - gets no copy and no `file`, so the page shows plain text and
# the server has nothing at a guessed name (404). Copies are plain text, never
# listed, and every publish removes a copy that no link in the payload names.
#
# FM_BEARINGS_BOARD_TEMPLATE and FM_RECAP_BOARD_TEMPLATE override the shipped
# template paths (tests only).
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-$FM_ROOT}"

TEMPLATE="${FM_BEARINGS_BOARD_TEMPLATE:-$SCRIPT_DIR/../.agents/skills/bearings/assets/board-template.html}"
PLACEHOLDER='__FM_BEARINGS_BOARD_DATA__'
BOARD_SCHEMA=fm-bearings-board.v1
RECAP_SCHEMA=fm-recap-board.v1
RECAP_DATA_NAME=bearings-board.data.js
RECAP_TEMPLATE="${FM_RECAP_BOARD_TEMPLATE:-$SCRIPT_DIR/../.agents/skills/bearings/assets/recap-board-template.html}"

usage() {
  awk '
    NR == 1 { next }
    /^#/ { sub(/^# ?/, ""); print; next }
    { exit }
  ' "$0"
}

fail() {
  printf 'fm-bearings-board: %s\n' "$*" >&2
  exit 1
}

board_path() { printf '%s/.lavish/bearings-board.html\n' "$FM_HOME"; }

validate_payload() {  # <data.json>
  jq -e --arg schema "$BOARD_SCHEMA" '
    def nonempty_string: type == "string" and length > 0;
    def slug($max): type == "string" and test("^[A-Za-z0-9._-]{1," + ($max | tostring) + "}$");
    def repo_marker: has("repo") and (.repo == null or (.repo | type == "string"));
    def name_marker: has("name") and (.name | nonempty_string);
    def valid_filed:
      . as $filed
      | type == "string"
      and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)?$")
      and (if test("T")
        then try ((fromdateiso8601 | strftime("%Y-%m-%dT%H:%M:%SZ")) == $filed) catch false
        else try (((. + "T00:00:00Z") | fromdateiso8601 | strftime("%Y-%m-%d")) == $filed) catch false
        end);
    def optional_filed:
      (has("filed") | not) or (.filed == null) or (.filed | valid_filed);
    def optional_string($name): (has($name) | not) or (.[$name] | type == "string");
    def optional_https_url($name):
      (has($name) | not)
      or (.[$name]
        | type == "string"
          and test("^https://[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?(?::[0-9]{1,5})?(?:[/?#][^[:space:]]*)?$"));
    def version: type == "string" and test("^(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})$");
    def optional_subject:
      (has("subject") | not)
      or (.subject
        | type == "object"
          and (keys | sort) == ["artifact", "version"]
          and (.artifact | slug(128))
          and (.version | version));
    def call_item:
      type == "object"
      and (.key | slug(128))
      and (.type == "decision" or .type == "merge" or .type == "credential")
      and repo_marker
      and (.title | nonempty_string)
      and (.options | type == "array")
      and ((.options | length) > 0 or .allow_freeform == true)
      and ([.options[]
        | type == "object"
          and (.value | slug(128))
          and (.label | nonempty_string)
          and optional_string("hint")] | all)
      and (optional_string("about"))
      and (optional_string("decide"))
      and (optional_string("detail"))
      and (optional_https_url("pr_url"))
      and optional_subject
      and (if has("subject") then .type == "decision" else true end)
      and (optional_string("freeform_hint"))
      and ((has("close") | not) or (.close == "done" or .close == "release"))
      and ((has("allow_freeform") | not) or (.allow_freeform | type == "boolean"))
      and ((has("recommend_value") | not)
        or ((.recommend_value | slug(128))
          and (.recommend_value as $recommend
            | ([.options[].value] | index($recommend) != null))))
      and ([.options[].value] | index("reconcile") == null)
      and (if .type == "merge" then (.risk | nonempty_string) else true end);
    def underway_item:
      type == "object" and repo_marker and name_marker and (.id | nonempty_string)
      and (.state | nonempty_string) and (.doing | nonempty_string) and (.kind | nonempty_string);
    def landed_item:
      type == "object" and repo_marker and (.id | nonempty_string)
      and (.what | nonempty_string) and (.owner | nonempty_string)
      and optional_https_url("pr_url")
      and optional_subject;
    def charted_item:
      type == "object" and repo_marker and (.id | slug(128))
      and (.title | nonempty_string) and (.reason | type == "string")
      and (.dispatchable | type == "boolean")
      and ((has("kind") | not) or (.kind == "queued" or .kind == "warning"))
      and optional_filed
      and (if .kind == "warning" then .dispatchable == false else true end);
    type == "object"
    and (.schema == $schema)
    and (.home | nonempty_string)
    and (.generated | nonempty_string)
    and (.prs_live | type == "boolean")
    and (.captains_call | type == "array")
    and (.underway | type == "array")
    and (.landed | type == "array")
    and (.charted | type == "array")
    and ((has("charted_more") | not)
      or ((.charted_more | type == "number") and (.charted_more >= 0) and (.charted_more | floor == .)))
    and ((has("charted_warning_more") | not)
      or ((.charted_warning_more | type == "number") and (.charted_warning_more >= 0) and (.charted_warning_more | floor == .)))
    and ([.captains_call[] | call_item] | all)
    and ([.underway[] | underway_item] | all)
    and ([.landed[] | landed_item] | all)
    and ([.charted[] | charted_item] | all)
  ' "$1" >/dev/null
}

validate_recap_payload() {  # <data.json>
  jq -e --arg schema "$RECAP_SCHEMA" '
    def str: type == "string";
    def revision: type == "object" and (.iter | type == "number") and (.state | str) and (.title | str);
    def task:
      type == "object" and (.key | str and length > 0) and (.id | str) and (.home | str)
      and (.revisions | type == "array") and ([.revisions[] | revision] | all)
      and (.comments | type == "array");
    type == "object" and .schema == $schema
    and (.home | str and length > 0) and (.generated | str and length > 0)
    and (.iteration | type == "number") and (.window | type == "number")
    and (.iterations | type == "array")
    and ([.iterations[] | type == "object" and (.seq | type == "number") and (.tasks | type == "array")] | all)
    and (.warnings | type == "array")
    and ([.warnings[] | type == "object" and (.id | str) and (.title | str) and (.reason | str)] | all)
    and (.tasks | type == "array") and ([.tasks[] | task] | all)
  ' "$1" >/dev/null
}

# --- Lavish session liveness -------------------------------------------------
# Verified against lavish-axi 0.1.61. `lavish-axi <file>` EXITS 0 even when it
# refuses to reopen a session the captain ended from the browser, reporting
# `status: user-ended` and the same session id, so an exit-code check alone
# cannot tell a live board from a dead one. The establish status is an initial
# signal only; the server's fresh session listing must also show the canonical
# board open before the build may bind or arm its source.

board_realpath() {  # <board>
  perl -MCwd=realpath -e '$p = realpath($ARGV[0]); defined($p) or exit 1; print "$p\n"' "$1" 2>/dev/null
}

lavish_status_field() {  # <lavish-axi output>
  printf '%s\n' "$1" | sed -n 's/^[[:space:]]*status:[[:space:]]*//p' | head -1 | tr -d '"'
}

# The server's own listing, keyed on the canonical artifact path. Rows are
# `<file>,<status>,"<url>",<pending>`. A live session is listed `open`, or `feedback`
# while it holds unread prompts (lavish-axi 0.1.96); an ended one is neither.
lavish_session_listed_open() {  # <canonical-board-path>
  local listing
  listing=$(lavish-axi 2>/dev/null) || return 1
  printf '%s\n' "$listing" | awk -v path="$1" '
    { line = $0; sub(/^[[:space:]]+/, "", line) }
    index(line, path ",") == 1 {
      rest = substr(line, length(path) + 2)
      split(rest, field, ",")
      if (field[1] == "open" || field[1] == "feedback") { found = 1 }
    }
    END { exit found ? 0 : 1 }
  '
}

lavish_board_live() {  # <establish output> <canonical-board-path>
  lavish_session_listed_open "$2"
}

# Neither call opens a browser tab (`--no-open`): a build runs on every publish,
# and a tab per publish is spam. An open page reloads itself when the board file
# changes, and the captain opens the board from its URL.
#
# Establish the board session and PROVE it is live before anything arms a poll
# on it. A session the captain ended is reopened once - the captain asked for
# this board, which is exactly the attention `--reopen` exists for - and a
# session that is still not live after that refuses the build rather than
# arming a poll that can never attach.
establish_board_session() {  # <board>
  local board=$1 real out status version
  BOARD_SESSION_REOPENED=0
  real=$(board_realpath "$board") || fail "cannot resolve the board path: $board"
  out=$(lavish-axi "$board" --no-open) || fail "cannot establish the board Lavish session"
  printf '%s\n' "$out"
  if lavish_board_live "$out" "$real"; then
    printf 'session: live\n'
    return 0
  fi
  out=$(lavish-axi "$board" --no-open --reopen) || fail "cannot reopen the ended board Lavish session"
  printf '%s\n' "$out"
  if lavish_board_live "$out" "$real"; then
    BOARD_SESSION_REOPENED=1
    printf 'session: reopened\n'
    return 0
  fi
  status=$(lavish_status_field "$out")
  version=$(lavish-axi --version 2>/dev/null | tr -d '[:space:]')
  fail "the board Lavish session is not live after reopening it (lavish-axi ${version:-version-unknown} reported status ${status:-none}); refusing to arm a poll on an ended session"
}

# --- Captain's Call hygiene ---------------------------------------------------
# A held decision whose subject already shipped is not a live call, so it is
# dropped here instead of being carded again. All checks use exact structured
# identities; unknown subject state keeps the card.

decision_card_is_stale() {  # <task-id> <landed-0-or-1>
  local task=$1 landed=$2 rc=0
  if [ "$landed" = 1 ]; then
    printf 'structured subject already landed\n'
    return 0
  fi
  "$SCRIPT_DIR/fm-captain-hold.sh" open "$task" --distinguish-absent >/dev/null 2>&1 || rc=$?
  # 1 is a definite "no longer an open captain call". 2 is "cannot tell", 3 is
  # absent from this backlog, and a call wrongly hidden is worse than a card
  # wrongly shown, so both uncertain and absent cards stay.
  if [ "$rc" -eq 1 ]; then
    printf 'no longer an open captain call\n'
    return 0
  fi
  return 1
}

# Drop every stale decision card, then give every surviving decision card the
# standard reconcile choice. Injecting it here is what makes "every decision
# card offers reconcile" a property of the board rather than of the composer's
# memory; the validator prevents duplicate decision options.
effective_payload() {  # <data.json> <dest.json>
  local data=$1 dest=$2 landed_keys key reason drop='' tmp landed=0
  landed_keys=$(jq -c '
    def version_parts: split(".") | map(tonumber);
    . as $payload
    | [$payload.captains_call[]
      | select(.type == "decision")
      | . as $card
      | select(
          ($payload.landed | any(.id == $card.key))
          or (($card.pr_url? != null) and ($payload.landed | any(.pr_url? == $card.pr_url)))
          or (($card.subject? != null) and ($payload.landed | any(
            (.subject? != null)
            and (.subject.artifact == $card.subject.artifact)
            and ((.subject.version | version_parts) >= ($card.subject.version | version_parts)))))
        )
      | .key]
  ' "$data") || return 1
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    landed=0
    if jq -e --arg key "$key" 'index($key) != null' <<< "$landed_keys" >/dev/null; then
      landed=1
    fi
    reason=$(decision_card_is_stale "$key" "$landed") || continue
    printf 'dropped-landed-card: %s (%s)\n' "$key" "$reason" >&2
    drop=$drop$key$'\n'
  done < <(jq -r '.captains_call[]? | select(.type == "decision") | .key' "$data")
  tmp=$(printf '%s' "$drop" | jq -R -s 'split("\n") | map(select(length > 0))') || return 1
  jq --argjson dropped "$tmp" '
    .captains_call = [
      .captains_call[]
      | . as $card
      | select($card.type != "decision" or (($dropped | index($card.key)) == null))
      | if .type == "decision"
        then .options += [{
          value: "reconcile",
          label: "Reconcile",
          hint: "Re-check the latest state, then close this with evidence or keep it open with a note"
        }]
        else . end
    ]' "$data" > "$dest" || return 1
}

# The OWNER column bin/fm-procevent.sh already publishes: live, none,
# orphaned, or uncertain. Empty means the source is not registered at all.
source_owner() {  # <source-id>
  "$SCRIPT_DIR/fm-procevent.sh" list 2>/dev/null \
    | awk -v id="$1" 'NR > 1 && $1 == id { print $3 }'
}

# A replacement listener is started detached, so it claims the source shortly
# after reconcile returns. Wait for that claim rather than reporting the race.
await_source_owner() {  # <source-id>
  local owner i=0
  while [ "$i" -lt 50 ]; do
    owner=$(source_owner "$1")
    [ "$owner" != live ] || { printf '%s\n' "$owner"; return 0; }
    sleep 0.1
    i=$((i + 1))
  done
  printf '%s\n' "${owner:-none}"
}

# The recap page is static: the payload lives in a sibling data file the page polls, so a
# publish never rewrites the page and Lavish never reloads it. Data goes first, atomically,
# so a page that loads at any moment reads a whole payload. The page is rewritten only when
# the template content differs from the board on disk.
# The data/ folders a report may be served from: this home's and each registered
# local second mate home's, as physical paths, one per line.
report_roots() {
  local reg=$FM_HOME/data/secondmates.md line h
  [ -d "$FM_HOME/data" ] && (cd "$FM_HOME/data" && pwd -P)
  [ -f "$reg" ] || return 0
  # shellcheck source=bin/fm-secondmate-registry-lib.sh
  . "$SCRIPT_DIR/fm-secondmate-registry-lib.sh"
  while IFS= read -r line || [ -n "$line" ]; do
    secondmate_registry_parse_line "$line" || continue
    [ "$SECONDMATE_REGISTRY_REMOTE" = 0 ] || continue
    h=$SECONDMATE_REGISTRY_HOME
    case "$h" in /*) ;; *) continue ;; esac
    [ -d "$h/data" ] && (cd "$h/data" && pwd -P)
  done < "$reg"
  return 0
}

# One jq definition of a report link's path, shared by the copy loop and the
# rewrite so the two cannot disagree about which path a link means.
# shellcheck disable=SC2016 # jq source with its own $vars, not shell expansion
REPORT_PATH_JQ='def rpath: (if (.text? | type) == "string" and (.text | startswith("/")) then .text else .code end)
  | if startswith("/") then . else $home + "/" + . end;
  def isreport: type == "object" and .kind? == "report" and (.code? | type) == "string";'

# Copy each report the payload links into <dir>/reports when it passes the gate
# in the header, then print the payload with a `file` on each copied link.
materialize_reports() {  # <compact-json> <dir>
  local json=$1 dir=$2 roots cand real name pf mf rc map='' keep=''
  roots=$(report_roots)
  while IFS= read -r cand; do
    # perl, not realpath(1): its symlink handling differs between platforms.
    real=$(perl -MCwd=realpath -e 'my $r = realpath($ARGV[0]); print $r if defined $r' -- "$cand" 2>/dev/null) || real=
    [ -n "$real" ] && [ -f "$real" ] && [ -r "$real" ] || continue
    printf '%s\n' "$roots" | awk -v f="$real" 'NF && index(f, $0 "/") == 1 { ok = 1 } END { exit !ok }' || continue
    name=reports/$(printf '%s' "$real" | shasum -a 256 | cut -c1-16).txt
    mkdir -p -- "$dir/reports"
    if cp -- "$real" "$dir/$name.tmp" && chmod 0600 "$dir/$name.tmp" && mv -f -- "$dir/$name.tmp" "$dir/$name"; then
      map=$map$cand$'\t'$name$'\n'
      keep=$keep$name$'\n'
    else
      rm -f -- "$dir/$name.tmp"
    fi
  done < <(printf '%s' "$json" | jq -r --arg home "$FM_HOME" "$REPORT_PATH_JQ"'[.. | select(isreport) | rpath] | unique[]')
  if [ -d "$dir/reports" ]; then
    for name in "$dir"/reports/* "$dir"/reports/.[!.]*; do
      [ -e "$name" ] || [ -L "$name" ] || continue
      printf '%s' "$keep" | grep -qxF "reports/${name##*/}" || rm -f -- "$name"
    done
  fi
  # The recap can exceed ARG_MAX, so it and the map reach jq as files, never as arguments.
  pf=$(umask 077; mktemp "$dir/.reports-in.XXXXXX") || return 1
  mf=$(umask 077; mktemp "$dir/.reports-map.XXXXXX") || { rm -f -- "$pf"; return 1; }
  printf '%s' "$json" > "$pf"
  printf '%s' "$map" > "$mf"
  rc=0
  jq -c --arg home "$FM_HOME" --rawfile map "$mf" "$REPORT_PATH_JQ"'
    ($map | split("\n") | map(split("\t") | select(length == 2) | {key: .[0], value: .[1]}) | from_entries) as $m
    | walk(if isreport then (rpath as $c | . + (if $m[$c] then {file: $m[$c]} else {} end)) else . end)' "$pf" || rc=$?
  rm -f -- "$pf" "$mf"
  return "$rc"
}

publish_recap_files() {  # <compact-json> <board>
  local json=$1 board=$2 dir data tmp
  dir=${board%/*}
  json=$(materialize_reports "$json" "$dir") || fail "cannot stage the report copies"
  # jq prints `<` raw again, so restore the escape the build applied.
  json=${json//</\\u003c}
  data="$dir/$RECAP_DATA_NAME"
  tmp=$(umask 077; mktemp "$dir/.board.XXXXXX") || fail "cannot stage the board data"
  if ! printf 'window.__fmBoard = %s;\n' "$json" > "$tmp"; then
    rm -f -- "$tmp"
    fail "cannot stage the board data"
  fi
  # Round-trip the staged payload, so data the page cannot parse fails here.
  if ! sed '1s/^window\.__fmBoard = //;$s/;$//' "$tmp" \
    | jq -e --arg schema "$BOARD_SCHEMA" '.schema == $schema' >/dev/null 2>&1; then
    rm -f -- "$tmp"
    fail "the board data does not carry a readable $BOARD_SCHEMA payload"
  fi
  if ! { chmod 0600 "$tmp" && mv -f -- "$tmp" "$data"; }; then
    rm -f -- "$tmp"
    fail "cannot publish the board data"
  fi
  if [ -f "$board" ] && cmp -s -- "$TEMPLATE" "$board"; then
    return 0
  fi
  tmp=$(umask 077; mktemp "$dir/.board.XXXXXX") || fail "cannot stage the board"
  if ! { cp -- "$TEMPLATE" "$tmp" && chmod 0600 "$tmp" && mv -f -- "$tmp" "$board"; }; then
    rm -f -- "$tmp"
    fail "cannot publish the board"
  fi
}

command_build() {
  local data=${1-} board json tmp sid extracted effective owner version pre_reopen_owner recap=0
  [ "$#" -eq 1 ] || { usage >&2; exit 2; }
  command -v jq >/dev/null 2>&1 || fail "jq is required"
  [ -f "$data" ] || fail "board data does not exist: $data"
  jq empty "$data" 2>/dev/null || fail "board data is not valid JSON: $data"
  if [ "$(jq -r '.schema // ""' "$data")" = "$RECAP_SCHEMA" ]; then
    recap=1
    BOARD_SCHEMA=$RECAP_SCHEMA
    TEMPLATE=$RECAP_TEMPLATE
    validate_recap_payload "$data" || fail "board data does not satisfy $BOARD_SCHEMA: $data"
  else
    validate_payload "$data" || fail "board data does not satisfy $BOARD_SCHEMA: $data"
  fi
  [ -f "$TEMPLATE" ] && [ ! -L "$TEMPLATE" ] || fail "board template is missing: $TEMPLATE"
  [ "$recap" -eq 1 ] || [ "$(grep -cxF "$PLACEHOLDER" "$TEMPLATE")" -eq 1 ] \
    || fail "board template does not carry exactly one data slot: $TEMPLATE"

  effective=$(umask 077; mktemp "${TMPDIR:-/tmp}/fm-bearings-payload.XXXXXX") \
    || fail "cannot stage the board payload"
  if [ "$recap" -eq 1 ]; then
    cp -- "$data" "$effective" || { rm -f -- "$effective"; fail "cannot stage the board payload"; }
  elif ! effective_payload "$data" "$effective"; then
    rm -f -- "$effective"
    fail "cannot reconcile the board payload against landed work"
  fi
  json=$(jq -c . "$effective") || { rm -f -- "$effective"; fail "cannot compact the board data"; }
  rm -f -- "$effective"
  # `<` never appears in JSON syntax outside strings, so escaping every
  # occurrence keeps the payload valid JSON while making </script> inert.
  json=${json//</\\u003c}

  board=$(board_path)
  (umask 077; mkdir -p "${board%/*}") || fail "cannot create ${board%/*}"
  if [ "$recap" -eq 1 ]; then
    publish_recap_files "$json" "$board"
  else
    tmp=$(umask 077; mktemp "${board%/*}/.board.XXXXXX") || fail "cannot stage the board"
    if ! BOARD_JSON="$json" perl -pe "s/^\\Q$PLACEHOLDER\\E\$/\$ENV{BOARD_JSON}/" "$TEMPLATE" > "$tmp"; then
      rm -f -- "$tmp"
      fail "cannot inject the board data"
    fi
    if grep -qxF "$PLACEHOLDER" "$tmp"; then
      rm -f -- "$tmp"
      fail "the board data slot survived injection"
    fi
    # Round-trip the injected payload back out of the built page, so a board that
    # would fail to parse in the browser fails here instead.
    extracted=$(sed -n '/<script id="bearings-data" type="application\/json">/,/<\/script>/p' "$tmp" \
      | sed '1d;$d')
    if ! printf '%s\n' "$extracted" | jq -e --arg schema "$BOARD_SCHEMA" '.schema == $schema' >/dev/null 2>&1; then
      rm -f -- "$tmp"
      fail "the built board does not carry a readable $BOARD_SCHEMA payload"
    fi
    if ! { chmod 0600 "$tmp" && mv -f -- "$tmp" "$board"; }; then
      rm -f -- "$tmp"
      fail "cannot publish the board"
    fi
  fi
  printf 'board: %s\n' "$board"

  command -v lavish-axi >/dev/null 2>&1 || fail "lavish-axi is not installed"
  sid=$("$SCRIPT_DIR/fm-procevent-lavish.sh" source-id "$board") \
    || fail "cannot derive the board source id"
  pre_reopen_owner=$(source_owner "$sid")
  establish_board_session "$board"
  if [ "$BOARD_SESSION_REOPENED" = 1 ]; then
    "$SCRIPT_DIR/fm-procevent-lavish.sh" retire "$board" >/dev/null \
      || fail "cannot retire the pre-reopen source generation (observed owner: ${pre_reopen_owner:-none})"
  fi
  if ! lavish_session_listed_open "$(board_realpath "$board")"; then
    version=$(lavish-axi --version 2>/dev/null | tr -d '[:space:]')
    fail "the board Lavish session is not listed open immediately before arming (lavish-axi ${version:-version-unknown}); refusing to arm a poll on observed state not-open"
  fi
  printf 'served: %s\n' "$board"

  "$SCRIPT_DIR/fm-captain-hold.sh" bind "$sid" >/dev/null \
    || fail "cannot bind the board source to the keyed-answer intake"
  printf 'bound: %s\n' "$sid"

  owner=$(source_owner "$sid")
  if [ "$BOARD_SESSION_REOPENED" = 1 ]; then
    "$SCRIPT_DIR/fm-procevent-lavish.sh" arm "$board" >/dev/null \
      || fail "cannot arm a fresh board source after reopening"
    printf 'armed: %s\n' "$sid"
    owner=$(source_owner "$sid")
  elif [ -n "$owner" ]; then
    printf 'already-armed: %s\n' "$sid"
  else
    "$SCRIPT_DIR/fm-procevent-lavish.sh" arm "$board" >/dev/null \
      || fail "cannot arm the board as a process-event source"
    printf 'armed: %s\n' "$sid"
    owner=$(source_owner "$sid")
  fi
  # Registered is not listening. A board whose source has no live owner gets a
  # replacement started now rather than at the next supervision cycle, which is
  # what keeps a rebuilt board from sitting silent behind `already-armed`.
  if [ "$owner" != live ]; then
    "$SCRIPT_DIR/fm-procevent.sh" reconcile >/dev/null 2>&1 || true
    owner=$(await_source_owner "$sid")
    if [ "$owner" != live ]; then
      fail "source $sid is not listening after reconcile (observed owner: ${owner:-none})"
    fi
    printf 'listening: live\n'
  fi
}

case "${1-}" in
  build) shift; command_build "$@" ;;
  path) board_path ;;
  -h|--help|help) usage ;;
  *) usage >&2; exit 2 ;;
esac
