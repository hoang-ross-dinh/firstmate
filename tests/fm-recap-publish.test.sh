#!/usr/bin/env bash
# Behavior tests for the Fleet Recap board: bin/fm-recap-publish.sh (iteration
# log, change-only revisions, torn-line handling, display window) and the
# shipped template (.agents/skills/bearings/assets/recap-board-template.html),
# built through the real `fm-bearings-board.sh build` and executed under the
# DOM shim in tests/assets/recap-render-harness.mjs. Assertions are on the log
# a publish writes and on what the page renders and queues, never on source
# text.
set -u

# shellcheck source=tests/lib.sh
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PUBLISH="$ROOT/bin/fm-recap-publish.sh"
HARNESS="$ROOT/tests/assets/recap-render-harness.mjs"
TMP_ROOT=$(fm_test_tmproot fm-recap-publish)

# Every publish and refresh builds the board, which waits for its detached
# listener to claim the source. That wait returns on the claim, so a long
# deadline costs nothing when the claim is prompt, while the 3s default is
# shorter than a runner's start on a loaded host and failed sound builds.
export FM_PROCEVENT_LAUNCH_CONFIRM_SECONDS=30

command -v jq >/dev/null 2>&1 || { echo "skip: jq not found"; exit 0; }
command -v node >/dev/null 2>&1 || { echo "skip: node not found"; exit 0; }

make_home() {  # <name>
  local home="$TMP_ROOT/$1" fakebin
  fm_test_track_procevent_home "$home" "$home/procevent-claims"
  mkdir -p "$home/state" "$home/data" "$home/lavish-state"
  fakebin=$(fm_fakebin "$home")
  cat > "$fakebin/lavish-axi" <<'SH'
#!/usr/bin/env bash
case "${1-}" in
  --version) printf '0.1.80\n' ;;
  '')
    printf 'sessions[1]{file,status,url,pending_prompts}:\n'
    [ ! -s "$FM_HOME/lavish-open" ] \
      || printf '  %s,%s,"http://127.0.0.1:4387/session/0123456789abcdef",0\n' "$(cat "$FM_HOME/lavish-open")" "$(cat "$FM_HOME/lavish-listed-status" 2>/dev/null || echo open)"
    ;;
  poll)
    printf 'entered\n' > "$FM_HOME/stub-poll"
    while [ "$SECONDS" -lt "${FM_TEST_STUB_MAX_BLOCK_SECONDS:-120}" ]; do sleep 1; done
    exit 75
    ;;
  *)
    printf '%s\n' "$*" >> "$FM_HOME/lavish-calls"
    real=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
    printf '%s\n' "$real" > "$FM_HOME/lavish-open"
    jq -n --arg file "$real" \
      '{sessions:{"0123456789abcdef":{file:$file,url:"http://127.0.0.1:4387/session/0123456789abcdef"}}}' \
      > "$LAVISH_AXI_STATE_DIR/state.json"
    printf 'session:\n  file: %s\n  url: "http://127.0.0.1:4387/session/0123456789abcdef"\n  status: opened\n' "$real"
    ;;
esac
exit 0
SH
  chmod +x "$fakebin/lavish-axi"
  printf '%s\n' "$home"
}

require_listener_reached_poll() {  # <home>
  local home=$1 i=0 owner=''
  while [ "$i" -lt 40 ]; do
    i=$((i + 1))
    owner=$(home_run "$home" "$ROOT/bin/fm-procevent.sh" list 2>/dev/null | awk 'NR > 1 { print $3; exit }')
    if [ -s "$home/stub-poll" ] && [ "$owner" = live ]; then
      return 0
    fi
    sleep 0.05
  done
  fail "the board listener did not reach the Lavish poll (owner: ${owner:-none})"
}

# Run a command inside the fixture home with every home-scoped override pointed
# at it, so nothing here can reach the operator's real state or data.
home_run() {  # <home> <command...>
  local home=$1
  shift
  PATH="$home/fakebin:$PATH" FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROCEVENT_CLAIM_ROOT="$home/procevent-claims" \
    LAVISH_AXI_STATE_DIR="$home/lavish-state" \
    FM_RECAP_COLLECT_FILE="$home/collect.json" \
    FM_RECAP_CONTEXT_GATE="${FM_RECAP_CONTEXT_GATE:-off}" \
    "$@"
}

# A revision fixture with every stored field defaulted.
rev() {  # <key> <state> <title> [extra-json]
  jq -c -n --arg key "$1" --arg state "$2" --arg title "$3" --argjson extra "${4:-{\}}" '
    {id: ($key | sub("^[^:]*:"; "")), home: (if ($key | contains(":")) then ($key | sub(":.*"; "")) else "main" end),
     kind: "task", repo: "r", state: $state, title: $title, held: false, hold_kind: "", hold_until: "",
     hold_reason: "", blockers: "", pr_url: "", issue_url: "", note: "", waiting: false,
     summary: "s", emoji: "", theme: "T1", reply_terms: [], close: ""} + $extra'
}

# A collected-task fixture (the backlog half of a revision, plus its key).
collected() {  # <key> <state> <title> [extra-json]
  rev "$@" | jq -c --arg key "$1" '. + {key: $key} | del(.summary, .emoji, .theme, .reply_terms, .close)'
}

write_collect() {  # <home> <tasks-json> [warnings-json]
  jq -c -n --argjson tasks "$2" --argjson warnings "${3:-[]}" '{tasks: $tasks, warnings: $warnings}' \
    > "$1/collect.json"
}

write_recap() {  # <home> <tasks-object-json>
  jq -c -n --argjson tasks "$2" '{schema: "fm-recap.v1", tasks: $tasks}' > "$1/recap.json"
}

publish() {  # <home>
  home_run "$1" "$PUBLISH" publish "$1/recap.json"
}

log_of() { printf '%s/data/recap-iterations.jsonl\n' "$1"; }

# A log entry fixture.
entry() {  # <seq> <task-keys-json> <revisions-json> [warnings-json]
  jq -c -n --argjson seq "$1" --argjson tasks "$2" --argjson revisions "$3" --argjson warnings "${4:-[]}" '
    {schema: "fm-recap-iteration.v1", seq: $seq, at: ("2026-10-" + ($seq | tostring | if length < 2 then "0" + . else . end) + "T09:00:00Z"),
     tasks: $tasks, revisions: $revisions, changed_themes: [], waiting: 0, warnings: $warnings}'
}

# Build the board from the log already in the home, then return its path.
refresh_board() {  # <home>
  home_run "$1" "$PUBLISH" refresh >/dev/null || fail "refresh did not build the board"
  require_listener_reached_poll "$1"
  printf '%s/.lavish/bearings-board.html\n' "$1"
}

# The payload a built board's page loads: the sibling data file, unwrapped to JSON.
board_payload() {  # <board>
  sed '1s/^window\.__fmBoard = //;$s/;$//' "${1%/*}/bearings-board.data.js"
}

# Render a built board, optionally driving it with an actions array and a
# sessionStorage file that persists between renders (a reload of the page).
render() {  # <board> [actions-json] [storage-file]
  local board=$1 actions=${2:-} storage=${3:-} file=-
  if [ -n "$actions" ]; then
    file=$(mktemp "$TMP_ROOT/actions.XXXXXX")
    printf '%s' "$actions" > "$file"
  fi
  if [ -n "$storage" ]; then
    node "$HARNESS" "$board" "$file" "$storage" || fail "the board could not be rendered"
  elif [ "$file" != - ]; then
    node "$HARNESS" "$board" "$file" || fail "the board could not be rendered"
  else
    node "$HARNESS" "$board" || fail "the board could not be rendered"
  fi
}

# Everything the page rendered as one string, for substring checks.
all_text() { jq -r '[.nodes[] | select((.cls | test("rb-row__title|rb-rev__head|rb-change|rb-diff|rb-row__mark|rb-older|rb-comment|rb-reply|rb-warn|rb-row__sub|rb-iter__label|rb-empty|fm-badge|rb-group__code|rb-row__badges")))] | map(.text) | join("\n")'; }

# --- iteration log ----------------------------------------------------------

test_each_publish_appends_one_iteration_with_the_next_sequence_number() {
  local home out
  home=$(make_home sequence)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{}'
  out=$(publish "$home") || fail "the first publish failed: $out"
  printf '%s\n' "$out" | grep -qx 'iteration: 1' || fail "the first publish did not report iteration 1: $out"
  out=$(publish "$home") || fail "the second publish failed: $out"
  printf '%s\n' "$out" | grep -qx 'iteration: 2' || fail "the second publish did not report iteration 2: $out"
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 2 ] || fail "two publishes did not leave exactly two entries"
  jq -s -e '[.[].seq] == [1, 2]' "$(log_of "$home")" >/dev/null || fail "the sequence numbers were not 1 then 2"
  pass "each publish appends exactly one iteration with the next sequence number"
}

test_the_real_collection_keys_a_task_by_its_bare_id_and_reads_its_quoted_title() {
  local home out
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_home real-collect)
  mkdir -p "$home/config" "$home/projects"
  fm_test_tasks_toml "$home/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$home/data/backlog.md"
  (cd "$home" && tasks-axi add sample-task "Sample task title" --repo sample >/dev/null) \
    || fail "could not create the backlog task"
  write_recap "$home" '{"sample-task":{"theme":"LW","summary":"matched"}}'
  out=$(home_run "$home" env -u FM_RECAP_COLLECT_FILE FM_CONFIG_OVERRIDE="$home/config" \
    "$PUBLISH" publish "$home/recap.json" 2>&1) || fail "the real-collection publish failed: $out"
  tail -1 "$(log_of "$home")" | jq -e '.tasks == ["sample-task"]
    and .revisions["sample-task"].title == "Sample task title"
    and .revisions["sample-task"].theme == "LW"' >/dev/null \
    || fail "the task key was not its bare id or the recap entry did not match: $(tail -1 "$(log_of "$home")")"
  pass "the real collection keys a task by its bare id and reads its quoted title"
}

# A synthetic backlog home with a tasks-axi backlog and nothing else.
make_backlog_home() {  # <name>
  local home
  home=$(make_home "$1")
  mkdir -p "$home/config" "$home/projects"
  fm_test_tasks_toml "$home/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$home/data/backlog.md"
  printf '%s\n' "$home"
}

# Register <sm-home> as the local second mate <id> in the main home's registry.
register_secondmate() {  # <main-home> <id> <sm-home>
  printf -- '- %s - synthetic mate (home: %s; scope: synthetic; projects: r; added 2026-01-01)\n' "$2" "$3" \
    >> "$1/data/secondmates.md"
}

# Publish through the real collection (no collect file) and print the output.
publish_real() {  # <home> [env...]
  local home=$1
  shift
  home_run "$home" env -u FM_RECAP_COLLECT_FILE FM_CONFIG_OVERRIDE="$home/config" "$@" \
    "$PUBLISH" publish "$home/recap.json" 2>&1
}

test_a_backlog_task_without_a_recap_line_shows_in_open_without_a_recap_badge() {
  local home out board
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home plain-task)
  (cd "$home" && tasks-axi add described "Described task" --repo r >/dev/null \
    && tasks-axi add plain-task "Plain task title" --repo r >/dev/null) || fail "could not create the tasks"
  write_recap "$home" '{"described":{"theme":"LW","summary":"has a line"}}'
  publish_real "$home" >/dev/null || fail "publish failed"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"plain-task"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-filter"] == "open") | .text] == ["Open (2)"]' >/dev/null \
    || fail "Open did not count both tasks: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.attrs["data-filter"] != null) | .text]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-row__title")) | .text] | index("Plain task title") != null' >/dev/null \
    || fail "the task without a recap line is not a row in Open"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-row__sub")) | .text] | index("") == null' >/dev/null \
    || fail "a row rendered an empty summary line"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text | select(test("^Recap"))] == []' >/dev/null \
    || fail "the panel of a task without a recap line shows a Recap badge"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"described"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text | select(test("^Recap"))] == ["Recap LW"]' >/dev/null \
    || fail "the panel of a task with a recap line lost its Recap badge"
  pass "a backlog task without a recap line shows in Open, with no empty summary and no Recap badge"
}

test_second_mate_queued_in_flight_and_held_tasks_show_in_open() {
  local home sm out board
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home sm-main)
  sm=$(make_backlog_home sm-mate)
  (cd "$sm" && tasks-axi add sm-queued "Mate queued task" --repo r >/dev/null \
    && tasks-axi add sm-flying "Mate in flight task" --repo r >/dev/null && tasks-axi start sm-flying >/dev/null \
    && tasks-axi add sm-held "Mate held task" --repo r >/dev/null \
    && tasks-axi hold sm-held --reason "synthetic wait" --kind captain >/dev/null \
    && tasks-axi add sm-blocked "Mate blocked task" --repo r >/dev/null \
    && tasks-axi block sm-blocked --by sm-queued >/dev/null) || fail "could not create the mate tasks"
  (cd "$home" && tasks-axi add main-queued "Main queued task" --repo r >/dev/null) || fail "could not create the main task"
  register_secondmate "$home" mate1 "$sm"
  write_recap "$home" '{}'
  publish_real "$home" >/dev/null || fail "publish failed"
  tail -1 "$(log_of "$home")" | jq -e '(.tasks | sort) == ["main-queued","mate1:sm-blocked","mate1:sm-flying","mate1:sm-held","mate1:sm-queued"]
    and .revisions["mate1:sm-flying"].state == "in_flight" and .revisions["mate1:sm-held"].held == true
    and .revisions["mate1:sm-blocked"].blockers == "sm-queued"' >/dev/null \
    || fail "the log does not hold every task of main and the mate: $(tail -1 "$(log_of "$home")")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-filter"] == "open") | .text] == ["Open (5)"]
    and ([.nodes[] | select(.cls | test("rb-row__title")) | .text | select(. != "secondmate mate1")] | sort)
      == ["Main queued task","Mate blocked task","Mate held task","Mate in flight task","Mate queued task"]' >/dev/null \
    || fail "Open does not show every open task of main and the mate: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls | test("rb-row__title")) | .text]')"
  pass "queued, in-flight, held, and blocked tasks of a second mate show in Open beside main's"
}

# A fake bin/fm-mate.sh for the https-sse backlog copy: it records each call, prints
# the file named by FAKE_MATE_BACKLOG, and exits 255 while that file is absent.
fake_mate() {  # <home>
  cat > "$1/fake-mate" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FM_HOME/mate-calls"
[ -f "$FAKE_MATE_BACKLOG" ] || exit 255
cat "$FAKE_MATE_BACKLOG"
SH
  chmod +x "$1/fake-mate"
}

register_remote() {  # <main-home> <id> <transport>
  printf -- '- %s - synthetic box mate (transport: %s; host: box.example.invalid; root: /box/root; home: /box/%s; scope: synthetic; projects: r; added 2026-01-01)\n' \
    "$2" "$3" "$2" >> "$1/data/secondmates.md"
}

# The box mate's backlog, made by tasks-axi in a scratch home and handed to the fake.
box_backlog() {  # <home> <task-id> <title>
  local box
  box=$(make_backlog_home "$(basename "$1")-box")
  (cd "$box" && tasks-axi add "$2" "$3" --repo r >/dev/null) || fail "could not create the box task"
  printf '%s\n' "$box/data/backlog.md"
}

test_an_https_sse_mate_backlog_is_copied_and_its_tasks_keep_their_keys() {
  local home backlog
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home sse-fresh)
  fake_mate "$home"
  register_remote "$home" boxmate https-sse
  backlog=$(box_backlog "$home" box-task "Box mate task")
  write_recap "$home" '{}'
  publish_real "$home" FM_RECAP_MATE="$home/fake-mate" FAKE_MATE_BACKLOG="$backlog" >/dev/null || fail "publish failed"
  [ "$(cat "$home/mate-calls")" = "--budget 60 fetch-file boxmate data/backlog.md 1048576" ] \
    || fail "the copy did not ask for the box backlog: $(cat "$home/mate-calls")"
  cmp -s "$backlog" "$home/state/remote-backlog/boxmate/data/backlog.md" || fail "the copy is not the box backlog"
  tail -1 "$(log_of "$home")" | jq -e '(.tasks | index("boxmate:box-task")) != null
    and .revisions["boxmate:box-task"].title == "Box mate task"
    and ([.warnings[] | select(.id == "(boxmate)") | .reason | select(test("backlog"))] == [])' >/dev/null \
    || fail "the box mate task is not on the board by its home key: $(tail -1 "$(log_of "$home")")"
  pass "an https-sse mate's backlog is copied through fm-mate fetch-file and its tasks keep their home keys"
}

test_a_failed_fetch_reads_the_last_copy_with_its_time() {
  local home backlog
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home sse-stale)
  fake_mate "$home"
  register_remote "$home" boxmate https-sse
  backlog=$(box_backlog "$home" box-task "Box mate task")
  write_recap "$home" '{}'
  publish_real "$home" FM_RECAP_MATE="$home/fake-mate" FAKE_MATE_BACKLOG="$backlog" >/dev/null || fail "the first publish failed"
  printf '2026-01-02T03:04Z\n' > "$home/state/remote-backlog/boxmate/fetched-at"
  publish_real "$home" FM_RECAP_MATE="$home/fake-mate" FAKE_MATE_BACKLOG="$home/absent" >/dev/null || fail "the second publish failed"
  cmp -s "$backlog" "$home/state/remote-backlog/boxmate/data/backlog.md" || fail "a failed fetch changed the copy"
  tail -1 "$(log_of "$home")" | jq -e '(.tasks | index("boxmate:box-task")) != null
    and ([.warnings[] | select(.id == "(boxmate)") | .reason] | index("backlog from 2026-01-02T03:04Z")) != null' >/dev/null \
    || fail "a failed fetch did not read the last copy with its time: $(tail -1 "$(log_of "$home")")"
  pass "a failed fetch keeps the last copy, reads it, and warns with the copy time"
}

test_a_failed_fetch_with_no_copy_and_an_ssh_mate_keep_the_unreadable_warning() {
  local home
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home sse-none)
  fake_mate "$home"
  register_remote "$home" boxmate https-sse
  register_remote "$home" sshmate ssh
  write_recap "$home" '{}'
  publish_real "$home" FM_RECAP_MATE="$home/fake-mate" FAKE_MATE_BACKLOG="$home/absent" >/dev/null || fail "publish failed"
  [ "$(cat "$home/mate-calls")" = "--budget 60 fetch-file boxmate data/backlog.md 1048576" ] \
    || fail "the ssh mate was fetched, or the https-sse mate was not: $(cat "$home/mate-calls")"
  [ ! -e "$home/state/remote-backlog/boxmate/data/backlog.md" ] || fail "a failed fetch left a copy"
  tail -1 "$(log_of "$home")" | jq -e '[.warnings[] | select(.reason == "its backlog is not readable from here") | .id] | sort
    == ["(boxmate)","(sshmate)"]' >/dev/null \
    || fail "the unreadable warnings are wrong: $(tail -1 "$(log_of "$home")")"
  pass "a failed fetch with no copy and an ssh mate keep the not-readable warning"
}

test_a_listing_that_hits_the_limit_is_read_again_in_full() {
  local home i
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home list-limit)
  for i in 1 2 3 4 5; do (cd "$home" && tasks-axi add "cap-$i" "Capped $i" --repo r >/dev/null) || fail "could not create task $i"; done
  write_recap "$home" '{}'
  publish_real "$home" FM_RECAP_LIST_LIMIT=2 >/dev/null || fail "publish failed"
  tail -1 "$(log_of "$home")" | jq -e '(.tasks | length) == 5' >/dev/null \
    || fail "a listing capped below the backlog size hid tasks: $(tail -1 "$(log_of "$home")" | jq -c .tasks)"
  pass "a listing that hits the limit is read again in full"
}

# The collection of <home> through the real path, cached into <home>/collected.json.
collect_real() {  # <home> [env...]
  local home=$1
  shift
  rm -f "$home/collected.json"
  home_run "$home" env -u FM_RECAP_COLLECT_FILE FM_CONFIG_OVERRIDE="$home/config" \
    FM_RECAP_COLLECT_CACHE="$home/collected.json" "$@" "$PUBLISH" check "$home/recap.json" >/dev/null 2>&1 || true
  cat "$home/collected.json"
}

# A listing cuts a long cell, and a cell with a comma, a quote, a backslash, or a
# newline is quoted, so the collection must give back exactly the text that was
# stored, as `show --full` did before the rows came from one listing.
test_a_title_or_body_with_commas_quotes_or_newlines_is_collected_whole() {
  local home rows short_body long_body long_title
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home cell-text)
  short_body=$'First line, with a comma.\nSecond "quoted" line, and a back\\slash.\n\nLast line after a blank one.'
  long_body=$(printf 'Long line %s, with commas and "quotes".\n' $(seq 1 30))
  long_title='A title past the listing cut, with commas, and a "quote", that goes on and on to be cut'
  printf '%s' "$short_body" > "$home/short.txt"
  printf '%s' "$long_body" > "$home/long.txt"
  (cd "$home" && tasks-axi add short-text 'Short, "titled" task' --repo r --body-file "$home/short.txt" >/dev/null \
    && tasks-axi add long-text "$long_title" --repo r --body-file "$home/long.txt" >/dev/null \
    && tasks-axi add no-body "No body" --repo r >/dev/null) || fail "could not create the tasks"
  write_recap "$home" '{}'
  rows=$(collect_real "$home")
  printf '%s' "$rows" | jq -e --arg b "$short_body" '.tasks[] | select(.id == "short-text") | .note == $b and .title == "Short, \"titled\" task"' >/dev/null \
    || fail "a short multi-line body or a title with commas and quotes changed: $(printf '%s' "$rows" | jq -c '.tasks[] | select(.id == "short-text")')"
  printf '%s' "$rows" | jq -e --arg b "$long_body" --arg t "$long_title" '.tasks[] | select(.id == "long-text") | .note == $b and .title == $t' >/dev/null \
    || fail "a long body or title kept the listing cut: $(printf '%s' "$rows" | jq -c '.tasks[] | select(.id == "long-text")')"
  printf '%s' "$rows" | jq -e '.tasks[] | select(.id == "no-body") | .note == "" and .kind != null and .repo == "r" and .state == "queued"' >/dev/null \
    || fail "a task with no body lost a field: $(printf '%s' "$rows" | jq -c '.tasks[] | select(.id == "no-body")')"
  pass "a title or body with commas, quotes, or newlines is collected whole, cut or not"
}

test_a_cut_task_whose_show_call_fails_keeps_its_row_from_the_listing() {
  local home rows fakebin real
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home show-fails)
  printf 'Long line %s.\n' $(seq 1 80) > "$home/long.txt"
  (cd "$home" && tasks-axi add good-task "Good task" --repo r >/dev/null \
    && tasks-axi add broken-task "Broken, task" --repo r --body-file "$home/long.txt" >/dev/null) || fail "could not create the tasks"
  fakebin="$home/fakebin"; real=$(command -v tasks-axi)
  cat > "$fakebin/tasks-axi" <<SH
#!/usr/bin/env bash
[ "\${1-}" = show ] && [ "\${2-}" = broken-task ] && exit 1
exec "$real" "\$@"
SH
  chmod +x "$fakebin/tasks-axi"
  write_recap "$home" '{}'
  rows=$(collect_real "$home")
  printf '%s' "$rows" | jq -e '(.tasks | map(.id) | sort) == ["broken-task","good-task"]
    and (.tasks[] | select(.id == "broken-task") | .title == "Broken, task" and .state == "queued")
    and .warnings == []' >/dev/null \
    || fail "a failed show call dropped the task or its home: $rows"
  pass "a cut task whose show call fails keeps its row from the listing"
}

test_a_backlog_is_read_in_one_listing_and_only_cut_tasks_are_shown() {
  local home calls
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home read-count)
  printf 'Long line %s.\n' $(seq 1 80) > "$home/long.txt"
  (cd "$home" && tasks-axi add short-a "Short A" --repo r --body "tiny" >/dev/null \
    && tasks-axi add short-b "Short B" --repo r >/dev/null \
    && tasks-axi add cut-c "Cut C" --repo r --body-file "$home/long.txt" >/dev/null) || fail "could not create the tasks"
  cat > "$home/fakebin/tasks-axi" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$home/axi-calls.log"
exec "$(command -v tasks-axi)" "\$@"
SH
  chmod +x "$home/fakebin/tasks-axi"
  write_recap "$home" '{}'
  collect_real "$home" >/dev/null
  calls=$(cat "$home/axi-calls.log")
  assert_equals "1" "$(printf '%s\n' "$calls" | grep -c '^list ')" "one listing reads the whole backlog"
  assert_equals "1" "$(printf '%s\n' "$calls" | grep -c '^show ')" "only the cut task is shown"
  assert_contains "$calls" "show cut-c --full" "the cut task is the one shown in full"
  pass "a backlog is read in one listing and only a cut task is shown in full"
}

test_a_collection_cache_makes_a_second_collect_read_no_backlog() {
  local home first calls
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_backlog_home collect-cache)
  (cd "$home" && tasks-axi add cached-a "Cached A" --repo r >/dev/null) || fail "could not create the task"
  cat > "$home/fakebin/tasks-axi" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$home/axi-calls.log"
exec "$(command -v tasks-axi)" "\$@"
SH
  chmod +x "$home/fakebin/tasks-axi"
  write_recap "$home" '{}'
  first=$(collect_real "$home")
  calls=$(wc -l < "$home/axi-calls.log")
  # Same cache file, so this run must not touch the backlog; a task added now stays unseen.
  (cd "$home" && "$(command -v tasks-axi)" add cached-b "Cached B" --repo r >/dev/null) || fail "could not add the second task"
  home_run "$home" env -u FM_RECAP_COLLECT_FILE FM_CONFIG_OVERRIDE="$home/config" \
    FM_RECAP_COLLECT_CACHE="$home/collected.json" "$PUBLISH" check "$home/recap.json" >/dev/null 2>&1 || true
  assert_equals "$calls" "$(wc -l < "$home/axi-calls.log")" "the cached collect made no tasks-axi call"
  assert_equals "$first" "$(cat "$home/collected.json")" "the cache keeps the first collection"
  pass "a collection cache makes the second collect read no backlog"
}

test_publish_builds_the_board_while_away_mode_is_active() {
  local home out
  command -v tasks-axi >/dev/null 2>&1 || { pass "skipped: tasks-axi not found"; return 0; }
  home=$(make_home away-publish)
  mkdir -p "$home/config" "$home/projects"
  fm_test_tasks_toml "$home/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$home/data/backlog.md"
  (cd "$home" && tasks-axi add sample-task "Sample task title" --repo sample >/dev/null) \
    || fail "could not create the backlog task"
  printf '1\n' > "$home/state/.afk"
  write_recap "$home" '{"sample-task":{"theme":"LW","summary":"away"}}'
  out=$(home_run "$home" env -u FM_RECAP_COLLECT_FILE FM_CONFIG_OVERRIDE="$home/config" \
    "$PUBLISH" publish "$home/recap.json" 2>&1) || fail "publish failed during an active away window: $out"
  printf '%s\n' "$out" | grep -qx 'iteration: 1' || fail "away publish did not append iteration 1: $out"
  out=$(home_run "$home" env FM_CONFIG_OVERRIDE="$home/config" "$ROOT/bin/fm-bearings-snapshot.sh" --json 2>&1) && \
    fail "plain snapshot did not refuse during an active away window: $out"
  pass "publish builds the board while away mode is active and plain snapshot still refuses"
}

test_a_backlog_change_without_a_publish_creates_no_iteration() {
  local home
  home=$(make_home no-timer)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "publish failed"
  write_collect "$home" "[$(collected a in_flight "Task A")]"
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 1 ] || fail "a backlog change alone changed the log"
  pass "a backlog change alone creates no iteration"
}

test_only_changed_tasks_get_a_revision() {
  local home out
  home=$(make_home change-only)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "first publish failed"
  write_collect "$home" "[$(collected a in_flight "Task A"), $(collected b queued "Task B")]"
  publish "$home" >/dev/null || fail "second publish failed"
  out=$(tail -1 "$(log_of "$home")")
  printf '%s' "$out" | jq -e '(.revisions | keys) == ["a"] and (.tasks | sort) == ["a", "b"]' >/dev/null \
    || fail "the second entry did not hold one revision and name both tasks: $out"
  pass "only the task whose fields changed gets a new revision"
}

test_a_summary_change_alone_stores_a_revision() {
  local home out
  home=$(make_home summary-only)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a":{"summary":"first","emoji":"E1","theme":"LW","reply_terms":["merge"]}}'
  publish "$home" >/dev/null || fail "first publish failed"
  write_recap "$home" '{"a":{"summary":"second"}}'
  publish "$home" >/dev/null || fail "second publish failed"
  out=$(tail -1 "$(log_of "$home")")
  printf '%s' "$out" | jq -e '.revisions.a | .summary == "second" and .emoji == "E1" and .theme == "LW" and .reply_terms == ["merge"]' >/dev/null \
    || fail "the summary change did not store a revision that keeps the other first mate fields: $out"
  pass "a summary change alone stores a revision and keeps the other first mate fields"
}

test_a_revision_stores_every_required_field() {
  local home out
  home=$(make_home fields)
  write_collect "$home" "[$(collected a queued "Task A" '{"hold_reason":"why","blockers":"b","pr_url":"https://example.test/pr/1","issue_url":"https://example.test/i/1","note":"n"}')]"
  write_recap "$home" '{"a":{"summary":"s1","emoji":"E","theme":"LW","reply_terms":["merge"]}}'
  publish "$home" >/dev/null || fail "publish failed"
  out=$(tail -1 "$(log_of "$home")")
  printf '%s' "$out" | jq -e '.revisions.a | [.state,.title,.home,.repo,.hold_reason,.blockers,.pr_url,.issue_url,.note,.summary,.emoji,.theme,.reply_terms] as $v
    | ($v | length) == 13 and ($v | map(. == null) | any | not)' >/dev/null \
    || fail "a revision missed a required field: $out"
  pass "a revision stores every required backlog and first mate field"
}

test_earlier_log_lines_are_never_rewritten() {
  local home before
  home=$(make_home append-only)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "first publish failed"
  before=$(cat "$(log_of "$home")")
  write_collect "$home" "[$(collected a 'done' "Task A")]"
  publish "$home" >/dev/null || fail "second publish failed"
  [ "$(head -n 1 "$(log_of "$home")")" = "$before" ] || fail "an earlier log line changed after a later publish"
  pass "earlier log lines stay byte-identical after a later publish"
}

test_a_torn_last_line_is_skipped_reported_and_never_rewritten() {
  local home err out
  home=$(make_home torn
  )
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "first publish failed"
  printf '{"schema":"fm-recap-iteration.v1","seq":2,"rev' >> "$(log_of "$home")"
  err=$(home_run "$home" "$PUBLISH" read 2>&1 >"$home/read.json") || fail "read failed on a torn line"
  case "$err" in *"skipped 1 unreadable line"*"incomplete last line: yes"*) ;; *) fail "read did not report the torn line: $err" ;; esac
  jq -e 'length == 1 and .[0].seq == 1' "$home/read.json" >/dev/null || fail "read did not return only the intact entry"
  out=$(publish "$home" 2>&1) || fail "publish failed after a torn line: $out"
  printf '%s\n' "$out" | grep -qx 'iteration: 2' || fail "publish did not number the next iteration from the last intact entry: $out"
  grep -q '"seq":2,"rev$' "$(log_of "$home")" || fail "the torn fragment was rewritten or removed"
  [ "$(tail -1 "$(log_of "$home")" | jq -r .seq)" = 2 ] || fail "the new entry did not start on its own line"
  pass "a torn last line is skipped, reported, and never rewritten"
}

test_the_log_lives_in_gitignored_data() {
  local home
  home=$(make_home location)
  [ "$(home_run "$home" "$PUBLISH" path)" = "$home/data/recap-iterations.jsonl" ] \
    || fail "the log path is not under the home's data directory"
  git -C "$ROOT" check-ignore -q data/recap-iterations.jsonl || fail "the log path is not gitignored"
  pass "the iteration log lives in the gitignored data directory"
}

test_an_invalid_recap_publishes_nothing() {
  local home
  home=$(make_home invalid
  )
  write_collect "$home" "[$(collected a queued "Task A")]"
  printf '{"schema":"fm-recap.v1","tasks":{"a":{"theme":"bad theme!"}}}' > "$home/recap.json"
  publish "$home" >/dev/null 2>&1 && fail "an invalid recap published"
  [ ! -e "$(log_of "$home")" ] || fail "an invalid recap wrote the log"
  pass "an invalid recap refuses and writes nothing"
}

# --- durable recap data -----------------------------------------------------

test_the_recap_file_defaults_to_the_gitignored_home_data_dir() {
  local home
  home=$(make_home recap-default)
  [ "$(home_run "$home" "$PUBLISH" recap-path)" = "$home/data/recap.json" ] \
    || fail "the default recap path is not under the home's data directory"
  # Without the data override the path still follows FM_HOME, which a secondmate home relies on.
  [ "$(env -u FM_DATA_OVERRIDE FM_HOME="$home" "$PUBLISH" recap-path)" = "$home/data/recap.json" ] \
    || fail "the default recap path does not follow FM_HOME"
  git -C "$ROOT" check-ignore -q data/recap.json || fail "the default recap path is not gitignored"
  pass "the recap file defaults to the gitignored data directory of the home"
}

test_publish_without_a_path_reads_the_default_recap_and_an_explicit_path_wins() {
  local home out
  home=$(make_home publish-default)
  write_collect "$home" "[$(collected a queued "Task A")]"
  jq -c -n '{schema: "fm-recap.v1", tasks: {a: {summary: "from default", theme: "DF"}}}' > "$home/data/recap.json"
  jq -c -n '{schema: "fm-recap.v1", tasks: {a: {summary: "from explicit", theme: "EX"}}}' > "$home/explicit.json"
  out=$(home_run "$home" "$PUBLISH" publish) || fail "publish without a path failed"
  assert_contains "$out" "iteration: 1" "publish without a path appends an iteration"
  assert_equals '"from default"' "$(home_run "$home" "$PUBLISH" read | jq -c '.[-1].revisions.a.summary')" \
    "publish without a path reads the default recap file"
  out=$(home_run "$home" "$PUBLISH" publish "$home/explicit.json") || fail "publish with a path failed"
  assert_contains "$out" "iteration: 2" "publish with a path appends the next iteration"
  assert_equals '"from explicit"' "$(home_run "$home" "$PUBLISH" read | jq -c '.[-1].revisions.a.summary')" \
    "an explicit path wins over the default"
  pass "publish without a path reads the default recap and an explicit path wins"
}

test_publish_without_a_path_and_no_default_file_names_the_path_and_restore() {
  local home err status=0
  home=$(make_home publish-missing)
  write_collect "$home" "[$(collected a queued "Task A")]"
  err=$(home_run "$home" "$PUBLISH" publish 2>&1 >/dev/null) || status=$?
  [ "$status" -ne 0 ] || fail "publish with no recap file succeeded"
  assert_contains "$err" "$home/data/recap.json" "the error names the default path"
  assert_contains "$err" "restore" "the error points at the restore command"
  [ ! -e "$(log_of "$home")" ] || fail "a missing recap file wrote the log"
  pass "publish without a path and without a default file names the path and restore"
}

# A two-iteration log where task a changed in iteration 2 and task z left the
# backlog, so a restore has to take the last revision per key and drop z.
write_restorable_log() {  # <home>
  local links='[{"kind":"ticket","code":"ABC-1","url":"https://tracker.example.test/ABC-1"}]'
  local a1 b1 z1 a2 revs1 revs2
  a1=$(rev a queued "Task A" '{"summary":"first","theme":"LW"}')
  b1=$(rev b queued "Task B" '{"summary":"b first","theme":"ZZ"}')
  z1=$(rev z queued "Task Z" '{"summary":"gone","theme":"GO"}')
  a2=$(rev a queued "Task A" "$(jq -c -n --argjson links "$links" '
    {summary: "second", theme: "LW", emoji: "E", reply_terms: ["merge"], close: "release",
     on_hold: "waiting: review", links: $links, answer: {to: "n1", text: "old answer"}}')")
  revs1=$(jq -c -n --argjson a "$a1" --argjson b "$b1" --argjson z "$z1" '{a: $a, b: $b, z: $z}')
  revs2=$(jq -c -n --argjson a "$a2" '{a: $a}')
  {
    entry 1 '["a","b","z"]' "$revs1"
    entry 2 '["a","b"]' "$revs2"
  } > "$(log_of "$1")"
}

test_restore_rebuilds_the_recap_from_the_last_revision_of_each_current_task() {
  local home out
  home=$(make_home restore-rebuild)
  write_restorable_log "$home"
  out=$(home_run "$home" "$PUBLISH" restore) || fail "restore failed: $out"
  assert_contains "$out" "$home/data/recap.json" "restore says where it wrote"
  jq -e '.schema == "fm-recap.v1"' "$home/data/recap.json" >/dev/null || fail "the restored file has the wrong schema"
  assert_equals '{"a":{"close":"release","emoji":"E","links":[{"code":"ABC-1","kind":"ticket","url":"https://tracker.example.test/ABC-1"}],"on_hold":"waiting: review","reply_terms":["merge"],"summary":"second","theme":"LW"},"b":{"emoji":"","reply_terms":[],"summary":"b first","theme":"ZZ"}}' \
    "$(jq -S -c .tasks "$home/data/recap.json")" \
    "restore keeps the first mate fields of each current task from its last revision, without backlog fields, answers, or tasks that left the backlog"
  pass "restore rebuilds the recap from the last revision of each current task"
}

test_a_restored_recap_publishes_with_no_change() {
  local home out
  home=$(make_home restore-roundtrip)
  write_restorable_log "$home"
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  home_run "$home" "$PUBLISH" restore >/dev/null || fail "restore failed"
  out=$(home_run "$home" "$PUBLISH" publish) || fail "publishing the restored recap failed"
  assert_contains "$out" "iteration: 3" "the restored recap publishes the next iteration"
  assert_contains "$out" "changed: -" "the restored recap changes no task"
  pass "a restored recap publishes with no change"
}

test_restore_refuses_to_overwrite_a_non_empty_recap_unless_forced() {
  local home err status=0 before
  home=$(make_home restore-overwrite)
  write_restorable_log "$home"
  jq -c -n '{schema: "fm-recap.v1", tasks: {keep: {summary: "unpublished edit"}}}' > "$home/data/recap.json"
  before=$(cat "$home/data/recap.json")
  err=$(home_run "$home" "$PUBLISH" restore 2>&1 >/dev/null) || status=$?
  [ "$status" -ne 0 ] || fail "restore overwrote a non-empty recap file"
  assert_contains "$err" "--force" "the refusal names the flag"
  assert_equals "$before" "$(cat "$home/data/recap.json")" "a refused restore leaves the file unchanged"
  home_run "$home" "$PUBLISH" restore --force >/dev/null || fail "restore --force failed"
  jq -e '.tasks | has("a") and (has("keep") | not)' "$home/data/recap.json" >/dev/null \
    || fail "restore --force did not replace the file"
  : > "$home/data/recap.json"
  home_run "$home" "$PUBLISH" restore >/dev/null || fail "restore refused to fill an empty file"
  jq -e '.tasks | has("a")' "$home/data/recap.json" >/dev/null || fail "restore left an empty file empty"
  pass "restore refuses to overwrite a non-empty recap unless forced"
}

test_restore_takes_an_explicit_path_and_a_log_with_no_iteration_is_an_error() {
  local home status=0
  home=$(make_home restore-path)
  home_run "$home" "$PUBLISH" restore >/dev/null 2>&1 && fail "restore from a missing log succeeded"
  : > "$(log_of "$home")"
  home_run "$home" "$PUBLISH" restore >/dev/null 2>&1 && fail "restore from an empty log succeeded"
  [ ! -e "$home/data/recap.json" ] || fail "a failed restore wrote the recap file"
  write_restorable_log "$home"
  # A torn last line is skipped by the log reader, so it must not stop a restore.
  printf '{"schema":"fm-recap-iteration.v1","seq":3,' >> "$(log_of "$home")"
  home_run "$home" "$PUBLISH" restore "$home/elsewhere.json" >/dev/null 2>&1 || status=$?
  expect_code 0 "$status" "restore to an explicit path"
  jq -e '.tasks | has("a")' "$home/elsewhere.json" >/dev/null || fail "the explicit path did not receive the recap"
  [ ! -e "$home/data/recap.json" ] || fail "restore with a path also wrote the default file"
  pass "restore takes an explicit path and refuses a log with no iteration"
}

test_restore_never_touches_the_log_or_the_board() {
  local home before
  home=$(make_home restore-readonly)
  write_restorable_log "$home"
  before=$(cat "$(log_of "$home")")
  home_run "$home" "$PUBLISH" restore >/dev/null || fail "restore failed"
  assert_equals "$before" "$(cat "$(log_of "$home")")" "the log is byte-identical after a restore"
  [ ! -e "$home/lavish-calls" ] || fail "restore built the board"
  pass "restore never touches the log or the board"
}

# --- board views ------------------------------------------------------------

test_the_display_window_keeps_the_last_30_iterations_and_every_revision_full() {
  local home board out i entries=''
  home=$(make_home window)
  for i in $(seq 1 35); do
    entries="$entries$(entry "$i" '["a"]' "{\"a\": $(rev a queued "Task A" "{\"summary\":\"v$i\"}")}")"$'\n'
  done
  printf '%s' "$entries" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(board_payload "$board")
  printf '%s' "$out" | jq -e '
    (.tasks[0].revisions | length) == 35 and (.tasks[0] | has("older") | not)
    and (.tasks[0].revisions[-1].summary == "v1") and (.iterations | length) == 30' >/dev/null \
    || fail "the board payload did not keep 30 iterations and every revision in full: $(printf '%s' "$out" | jq -c '[(.tasks[0].revisions|length),(.tasks[0]|has("older")),(.iterations|length)]')"
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 35 ] || fail "the display window altered the log"
  pass "the display window shows 30 iterations, every revision stays in full, and the log keeps all"
}

# A task with more revisions than the old 30-iteration tail kept in full, a links
# change near the top and an older tail below: every revision is one card, links
# read as chips, no list or object value shows as JSON, and a long value wraps.
test_every_history_revision_is_one_card_with_readable_values() {
  local home board out i entries='' extra
  home=$(make_home history-cards)
  for i in $(seq 1 36); do
    extra="{\"summary\":\"v$i\",\"reply_terms\":[\"go$i\",\"later\"]"
    [ "$i" -lt 34 ] || extra="$extra,\"links\":$LINKS_FIXTURE"
    extra="$extra}"
    entries="$entries$(entry "$i" '["a"]' "{\"a\": $(rev a queued "Task A" "$extra")}")"$'\n'
  done
  printf '%s' "$entries" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the board errored: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-rev__head") | .text] | length == 36 and .[0] == "Iteration 36" and .[35] == "Iteration 1"' >/dev/null \
    || fail "not every revision rendered as a card: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-rev__head") | .text] | length')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-older"))] | length == 0 and ([.nodes[].text] | all(. == null or (test("earlier revisions|^iteration [0-9]+: ") | not)))' >/dev/null \
    || fail "a plain older line or the placeholder card is still rendered"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text == "first revision")] | length == 1' >/dev/null \
    || fail "only the first revision should read as first revision"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-change") | .text] | any(test("^links: "))' >/dev/null \
    || fail "the links change is missing from the history"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-change") | .text] | all(test("[{}\\[\\]\"]") | not)' >/dev/null \
    || fail "a history change shows raw JSON: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-change") | .text] | map(select(test("[{}\\[\\]\"]")))')"
  printf '%s' "$out" | link_anchors | jq -e '[.[] | select(.cls == "rb-xlink rb-xlink--hist")] | length >= 6 and all(.[]; .attrs.target == "_blank" and .attrs.rel == "noopener noreferrer" and (.attrs.href | startswith("https://example.invalid/")))' >/dev/null \
    || fail "the history links are not chips that open safely: $(printf '%s' "$out" | link_anchors)"
  grep -Eq '\.rb-change \{[^}]*overflow-wrap: anywhere' "$board" || fail "a long history value has no wrap style"
  pass "every history revision is one card, a links change reads as chips, no JSON shows, and long values wrap"
}

seed_views_log() {  # <home>
  local home=$1
  {
    entry 1 '["a","b","c"]' "{
      \"a\": $(rev a queued "Task A" '{"theme":"LW","summary":"A one","emoji":"E"}'),
      \"b\": $(rev b queued "Task B" '{"theme":"QD","summary":"B one"}'),
      \"c\": $(rev c in_flight "Task C" '{"theme":"LW","summary":"C one"}')}"
    entry 2 '["a","b","c"]' "{
      \"a\": $(rev a in_flight "Task A" '{"theme":"LW","summary":"A two","emoji":"E","note":"line one\nline two"}')}"
    entry 3 '["a","b","c"]' "{
      \"b\": $(rev b queued "Task B" '{"theme":"QD","summary":"B one","held":true,"hold_kind":"captain","waiting":true,"hold_reason":"pick one","reply_terms":["go","later"],"close":"release"}'),
      \"a\": $(rev a in_flight "Task A" '{"theme":"LW","summary":"A two","note":"line one\nline three","pr_url":"https://example.test/pr/9","reply_terms":["merge"]}')}"
  } > "$(log_of "$home")"
}

test_a_publish_never_asks_lavish_to_open_a_browser_tab() {
  local home
  home=$(make_home no-open)
  seed_views_log "$home"
  refresh_board "$home" >/dev/null
  write_collect "$home" '[]'
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "publish failed"
  [ -s "$home/lavish-calls" ] || fail "the stub saw no establish call"
  ! grep -qv -- '--no-open' "$home/lavish-calls" || fail "a build call omitted --no-open: $(cat "$home/lavish-calls")"
  pass "refresh and publish establish the Lavish session with --no-open"
}

test_a_live_session_listed_with_unread_prompts_is_not_reopened() {
  local home
  home=$(make_home feedback-status)
  seed_views_log "$home"
  printf 'feedback\n' > "$home/lavish-listed-status"
  refresh_board "$home" >/dev/null || fail "a feedback-status session was refused"
  ! grep -q -- '--reopen' "$home/lavish-calls" || fail "a live feedback-status session was reopened: $(cat "$home/lavish-calls")"
  printf 'ended\n' > "$home/lavish-listed-status"
  ! home_run "$home" "$PUBLISH" refresh >/dev/null 2>&1 || fail "an ended-status session was accepted as live"
  pass "a session listed as feedback is live and is not reopened, and an ended one still refuses"
}

label_of() { jq -r '[.nodes[] | select(.cls | test("rb-iter__label")) | .text][0]'; }
badges_of() { jq -c '[.nodes[] | select(.attrs["data-new-iteration"] != null) | .text]'; }

test_a_live_update_keeps_the_readers_place_and_badges_the_new_iteration() {
  local home board storage out
  home=$(make_home live-update)
  seed_views_log "$home"
  storage="$TMP_ROOT/live-update.storage"
  board=$(refresh_board "$home")
  out=$(render "$board")
  [ "$(printf '%s' "$out" | badges_of)" = '[]' ] || fail "a first view showed an arrival badge"
  out=$(render "$board" '[{"click":{"attr":"data-nav","value":"prev"}},{"click":{"attr":"data-task","value":"a"}},{"scroll":240}]' "$storage")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 2 of 3" ] || fail "setup did not reach iteration 2"
  # A publish adds iteration 4 and Lavish reloads the page: same storage, rebuilt board.
  entry 4 '["a","b","c"]' "{\"a\": $(rev a "done" "Task A" '{"theme":"LW","summary":"A done"}')}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" "" "$storage")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the reloaded board errored: $out"
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 2 of 4" ] || fail "the reload left iteration 2: $(printf '%s' "$out" | label_of)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | any(test("Task A$"))' >/dev/null \
    || fail "the reload dropped the open task detail"
  [ "$(printf '%s' "$out" | jq '.scrolledTo')" = 240 ] || fail "the reload did not restore the scroll position"
  [ "$(printf '%s' "$out" | badges_of)" = '["Iteration 4 arrived"]' ] || fail "no arrival badge after the update: $(printf '%s' "$out" | badges_of)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-arrived__dot")] | length == 1' >/dev/null \
    || fail "the arrival badge has no red dot icon"
  # Reloading again with nothing new keeps the badge until the newest iteration is viewed.
  out=$(render "$board" "" "$storage")
  [ "$(printf '%s' "$out" | badges_of)" = '["Iteration 4 arrived"]' ] || fail "the badge vanished before the newest iteration was viewed"
  # Clicking it switches to the new iteration and clears it.
  out=$(render "$board" '[{"click":{"attr":"data-new-iteration","value":"4"}}]' "$storage")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 4 of 4" ] || fail "the badge did not switch to iteration 4"
  [ "$(printf '%s' "$out" | badges_of)" = '[]' ] || fail "the badge stayed after viewing the newest iteration"
  out=$(render "$board" "" "$storage")
  [ "$(printf '%s' "$out" | badges_of)" = '[]' ] && [ "$(printf '%s' "$out" | label_of)" = "Iteration 4 of 4" ] \
    || fail "the cleared badge returned or the view moved on reload"
  pass "a live update keeps the view and place, badges the new iteration, and clears it once viewed"
}

test_the_board_renders_without_session_storage() {
  local home board out
  home=$(make_home no-storage)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '.error == "" and ([.nodes[] | select(.cls | test("rb-iter__label")) | .text] == ["Iteration 3 of 3"])' >/dev/null \
    || fail "the board did not render without sessionStorage: $out"
  pass "the board renders with no sessionStorage"
}

test_the_built_board_opens_in_explore_mode() {
  local home board
  home=$(make_home explore)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  [ "$(node -e '
    const html = require("fs").readFileSync(process.argv[1], "utf8");
    const tag = html.match(/<html\b[^>]*>/i);
    process.stdout.write(tag && /\sdata-lavish-annotate="off"/.test(tag[0]) ? "off" : "missing");
  ' "$board")" = off ] || fail "the built board's html element does not open in explore mode"
  pass "the built board opens in explore mode"
}

test_the_iteration_view_groups_by_theme_and_marks_each_task() {
  local home board out
  home=$(make_home groups)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the board rendered an error: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-group__code")) | .text] == ["LW", "QD"]' >/dev/null \
    || fail "the tasks were not grouped by theme code: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | all_text | grep -q 'unchanged since iteration 1' || fail "an unchanged task was not marked with its source iteration"
  printf '%s' "$out" | all_text | grep -q 'new in this iteration' || fail "a changed task was not marked new"
  pass "the iteration view groups tasks by theme and marks new or unchanged since iteration N"
}

test_rows_and_groups_are_ordered_by_priority_emoji() {
  local home board out red=$'\xF0\x9F\x94\xB4' yel=$'\xF0\x9F\x9F\xA1' grn=$'\xF0\x9F\x9F\xA2'
  home=$(make_home priority)
  {
    entry 1 '["a","b","c","d","e"]' "{
      \"a\": $(rev a queued "Task A" "{\"theme\":\"AA\",\"emoji\":\"$grn\"}"),
      \"b\": $(rev b queued "Task B" "{\"theme\":\"ZZ\",\"emoji\":\"$grn\"}"),
      \"c\": $(rev c queued "Task C" "{\"theme\":\"ZZ\",\"emoji\":\"$red\"}"),
      \"d\": $(rev d queued "Task D" "{\"theme\":\"ZZ\",\"emoji\":\"$yel\"}"),
      \"e\": $(rev e queued "Task E" '{"theme":"MM"}')}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-group__code")) | .text] == ["ZZ", "AA", "MM"]' >/dev/null \
    || fail "the groups were not ordered by best priority: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-task"] != null) | .attrs["data-task"]] == ["c","d","b","a","e"]' >/dev/null \
    || fail "the rows were not ordered by priority inside their groups"
  pass "rows and theme groups are ordered by priority emoji from high to low"
}

test_the_filters_narrow_the_iteration_view() {
  local home board out
  home=$(make_home filters)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-filter","value":"waiting"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-task"] != null) | .attrs["data-task"]] == ["b"]' >/dev/null \
    || fail "Waiting on you did not list only the held task: $(printf '%s' "$out" | all_text)"
  out=$(render "$board" '[{"click":{"attr":"data-filter","value":"changed"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-task"] != null) | .attrs["data-task"]] | sort == ["a","b"]' >/dev/null \
    || fail "Changed in this iteration did not list the tasks revised in iteration 3"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-filter"] != null) | .text] == ["Open (3)","Changed in this iteration (2)","Waiting on you (1)","All (3)"]' >/dev/null \
    || fail "the four filters were not offered with counts"
  pass "the four filters narrow the iteration view"
}

# --- the text filter box ----------------------------------------------------

# Four synthetic tasks over two iterations. Only task a carries a link, so a ticket code or link text
# typed into the box can only match through the link chip.
SEARCH_A_EXTRA='{"theme":"WX","summary":"Sync the gadget","problem":"The gadget drifts","links":[{"kind":"ticket","code":"ZED-6169","url":"https://example.invalid/browse/ZED-6169","text":"Rotate the gizmo"}]}'
seed_search_log() {  # <home>
  local home=$1
  {
    entry 1 '["a","b","c","d"]' "{
      \"a\": $(rev a queued "Alpha widget" "$SEARCH_A_EXTRA"),
      \"b\": $(rev b in_flight "Beta service" '{"theme":"WX","summary":"Retry queue"}'),
      \"c\": $(rev c queued "Gamma report" '{"theme":"QD","summary":"Gadget audit","held":true,"hold_kind":"captain","waiting":true,"hold_reason":"pick one","reply_terms":["go"],"close":"release"}'),
      \"d\": $(rev d in_flight "Delta cleanup" '{"theme":"QD","summary":"Unrelated"}')}"
    entry 2 '["a","b","c","d"]' "{
      \"a\": $(rev a in_flight "Alpha widget" "$(printf '%s' "$SEARCH_A_EXTRA" | jq -c '.summary = "Sync the gadget again"')")}"
  } > "$(log_of "$home")"
}

shown_tasks() { jq -c '[.nodes[] | select(.attrs["data-task"] != null) | .attrs["data-task"]] | sort'; }
filter_box() { jq -c '[.nodes[] | select(.cls == "rb-search__input")][0]'; }
fill_filter() { printf '{"fill":{"name":"taskfilter","value":"%s"}}' "$1"; }  # <text>

test_the_filter_box_matches_title_summary_problem_theme_and_every_link_field_ignoring_case() {
  local home board out q expect
  home=$(make_home search-fields)
  seed_search_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[]')
  printf '%s' "$out" | filter_box | jq -e '.attrs["aria-label"] != null and .attrs["aria-label"] != ""' >/dev/null \
    || fail "the filter box has no accessible label: $(printf '%s' "$out" | filter_box)"
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a","b","c","d"]' ] || fail "an empty box hid tasks"
  while IFS='|' read -r q expect; do
    out=$(render "$board" "[$(fill_filter "$q")]")
    [ "$(printf '%s' "$out" | shown_tasks)" = "$expect" ] \
      || fail "typing '$q' showed $(printf '%s' "$out" | shown_tasks), not $expect"
  done <<'CASES'
alpha|["a"]
BETA SERV|["b"]
zed-6169|["a"]
ZED-6169|["a"]
gizmo|["a"]
drifts|["a"]
qd|["c","d"]
Retry|["b"]
nomatch|[]
CASES
  out=$(render "$board" "[$(fill_filter nomatch)]")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-empty") | .text] == ["No tasks match this text."]' >/dev/null \
    || fail "a filter with no match did not say so"
  pass "the filter box matches title, summary, problem, theme, link code and link text, ignoring case, with no Enter"
}

test_the_filter_box_needs_every_word_and_filters_only_inside_the_active_button() {
  local home board out
  home=$(make_home search-words)
  seed_search_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" "[$(fill_filter 'gadget audit')]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["c"]' ] || fail "two words did not both have to match: $(printf '%s' "$out" | shown_tasks)"
  out=$(render "$board" "[$(fill_filter 'zed-6169  Sync')]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a"]' ] || fail "words did not match across link and summary text"
  out=$(render "$board" "[$(fill_filter 'gadget nomatch')]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '[]' ] || fail "a word with no match did not empty the list"
  out=$(render "$board" "[$(fill_filter gadget)]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a","c"]' ] || fail "the Open button did not filter its rows"
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-filter\",\"value\":\"waiting\"}},$(fill_filter gadget)]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["c"]' ] || fail "the filter text reached past the Waiting button"
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-filter\",\"value\":\"changed\"}},$(fill_filter gadget)]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a"]' ] || fail "the filter text reached past the Changed button"
  out=$(render "$board" "[$(fill_filter gadget),{\"click\":{\"attr\":\"data-filter\",\"value\":\"waiting\"}}]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["c"]' ] || fail "a button click dropped the filter text"
  pass "every word must match, and the text filters only the rows of the active button"
}

test_a_long_row_summary_is_clamped_while_the_full_text_stays_in_the_detail_panel_and_the_filter() {
  local home board out long
  home=$(make_home row-clamp)
  long="Intro words. $(printf 'filler %.0s' $(seq 1 120))hiddentailword closing."
  {
    entry 1 '["a"]' "{
      \"a\": $(rev a queued "Clamp task" "$(jq -c -n --arg s "$long" '{summary: $s, blockers: "dep-1", on_hold: "waiting: review", problem: "Full problem text"}')")}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[]')
  printf '%s' "$out" | jq -e --arg s "$long" '[.nodes[] | select(.cls == "rb-row__sub rb-row__clamp") | .text] == [$s]' >/dev/null \
    || fail "the row summary did not carry the clamp class"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__sub") | .text] | sort == ["blocked by dep-1", "waiting: review"]' >/dev/null \
    || fail "the blocked-by or On Hold line was clamped or missing"
  out=$(render "$board" "[$(fill_filter hiddentailword)]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a"]' ] || fail "a word in the hidden part of the summary did not match"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e --arg s "$long" '[.nodes[] | select(.text == $s and (.cls | test("rb-row__clamp") | not))] | length == 1' >/dev/null \
    || fail "the detail panel did not show the full unclamped summary"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text == "Full problem text")] | length >= 1' >/dev/null \
    || fail "the detail panel did not show the problem"
  pass "a long row summary is clamped, and the filter and detail panel keep the full text"
}

test_an_open_task_never_shows_a_done_emoji_but_keeps_other_marks() {
  local home board out
  home=$(make_home done-emoji)
  {
    entry 1 '["a","b","c","d"]' "{
      \"a\": $(rev a queued "Open alpha" '{"emoji":"\u2705"}'),
      \"b\": $(rev b done "Done beta" '{"emoji":"\u2705"}'),
      \"c\": $(rev c in_flight "Open gamma" '{"emoji":"\ud83d\udd34"}'),
      \"d\": $(rev d queued "Open delta" '{"emoji":"\ud83d\udfe1\u2714\ufe0f"}')}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__emoji") | .text] | sort == ["","\u2705","\ud83d\udd34","\ud83d\udfe1"]' >/dev/null \
    || fail "the row emojis were wrong: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-row__emoji") | .text]')"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text == "Open alpha")] | length >= 1' >/dev/null \
    || fail "the detail heading of an open task carried a done emoji"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text == "\u2705 Done beta")] | length >= 1' >/dev/null \
    || fail "the detail heading of a done task lost its done emoji"
  pass "an open task shows no done emoji on its row or in its detail, and a done task and other emojis are kept"
}

test_each_button_counts_its_matching_tasks_only_while_the_box_has_text() {
  local home board out
  home=$(make_home search-counts)
  seed_search_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-filter"] != null) | .text] == ["Open (4)","Changed in this iteration (1)","Waiting on you (1)","All (4)"]' >/dev/null \
    || fail "an empty box changed the counts"
  out=$(render "$board" "[$(fill_filter gadget)]")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-filter"] != null) | .text] == ["Open (2)","Changed in this iteration (1)","Waiting on you (1)","All (2)"]' >/dev/null \
    || fail "the buttons did not count their matches: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.attrs["data-filter"] != null) | .text]')"
  out=$(render "$board" "[$(fill_filter zed-6169)]")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-filter"] != null) | .text] == ["Open (1)","Changed in this iteration (1)","Waiting on you (0)","All (1)"]' >/dev/null \
    || fail "a button with no match did not show 0"
  pass "each button shows the count of tasks matching the box text, and plain counts return when it is empty"
}

test_escape_or_the_clear_button_clears_the_text_and_restores_the_rows() {
  local home board out esc
  home=$(make_home search-clear)
  seed_search_log "$home"
  board=$(refresh_board "$home")
  esc='{"keyin":{"key":"Escape","name":"taskfilter"}}'
  out=$(render "$board" "[$(fill_filter gadget),$esc]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a","b","c","d"]' ] || fail "Esc did not restore the rows"
  [ "$(printf '%s' "$out" | filter_box | jq -r .value)" = "" ] || fail "Esc did not clear the box"
  out=$(render "$board" "[$(fill_filter gadget),{\"click\":{\"attr\":\"aria-label\",\"value\":\"Clear the filter text\"}}]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a","b","c","d"]' ] || fail "the x button did not restore the rows"
  [ "$(printf '%s' "$out" | filter_box | jq -r .value)" = "" ] || fail "the x button did not clear the box"
  printf '%s' "$out" | jq -e '.focused.attrs["aria-label"] == "Filter tasks by text"' >/dev/null \
    || fail "the x button did not return focus to the box"
  out=$(render "$board" '[]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["aria-label"] == "Clear the filter text") | .hidden] == [true]' >/dev/null \
    || fail "the x button showed with no text"
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},$(fill_filter gadget),$esc]")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs.id == "rb-panel") | .hidden] == [false]' >/dev/null \
    || fail "Esc in the box closed the open task panel instead of clearing the text"
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},$(fill_filter gadget),$esc,{\"key\":\"Escape\"}]")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs.id == "rb-panel") | .hidden] == [true]' >/dev/null \
    || fail "Esc with an empty box no longer closes the panel"
  pass "Esc and the x button clear the filter text and restore the rows, and Esc still closes the panel when the box is empty"
}

test_the_filter_text_survives_a_reload_like_the_button_choice() {
  local home board out store
  home=$(make_home search-persist)
  seed_search_log "$home"
  board=$(refresh_board "$home")
  store="$TMP_ROOT/search-persist.storage.json"
  rm -f "$store"
  render "$board" "[{\"click\":{\"attr\":\"data-filter\",\"value\":\"waiting\"}},$(fill_filter gadget)]" "$store" >/dev/null
  jq -e '.["fm-recap-view"] | fromjson | .q == "gadget" and .filter == "waiting"' "$store" >/dev/null \
    || fail "the view was not stored with the filter text: $(cat "$store")"
  out=$(render "$board" '[]' "$store")
  [ "$(printf '%s' "$out" | filter_box | jq -r .value)" = "gadget" ] || fail "the reloaded box lost its text"
  [ "$(printf '%s' "$out" | shown_tasks)" = '["c"]' ] || fail "the reloaded board did not apply the text inside the stored button: $(printf '%s' "$out" | shown_tasks)"
  render "$board" "[{\"click\":{\"attr\":\"aria-label\",\"value\":\"Clear the filter text\"}}]" "$store" >/dev/null
  jq -e '.["fm-recap-view"] | fromjson | .q == ""' "$store" >/dev/null || fail "clearing the box did not clear the stored text"
  pass "the filter text persists across a reload with the button choice and clears from storage with the box"
}

test_a_data_refresh_keeps_the_filter_text_and_the_cursor() {
  local home board out poll
  home=$(make_home search-poll)
  seed_search_log "$home"
  board=$(refresh_board "$home")
  cp "$(dirname "$board")/bearings-board.data.js" "$TMP_ROOT/search-poll-old.js"
  entry 3 '["a","b","c","d"]' "{\"b\": $(rev b done "Beta service" '{"theme":"WX","summary":"Retry queue done"}')}" >> "$(log_of "$home")"
  refresh_board "$home" >/dev/null
  cp "$(dirname "$board")/bearings-board.data.js" "$TMP_ROOT/search-poll-new.js"
  cp "$TMP_ROOT/search-poll-old.js" "$(dirname "$board")/bearings-board.data.js"
  poll="{\"poll\":{\"file\":\"$TMP_ROOT/search-poll-new.js\"}}"
  out=$(render "$board" "[$(fill_filter gadget),{\"focus\":{\"name\":\"taskfilter\"}},{\"select\":{\"name\":\"taskfilter\",\"start\":2,\"end\":4}},$poll]")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 2 of 3" ] || fail "the refresh was held back while the box had focus: $(printf '%s' "$out" | label_of)"
  printf '%s' "$out" | filter_box | jq -e '.value == "gadget" and .selection == [2,4]' >/dev/null \
    || fail "the refresh lost the filter text or the cursor: $(printf '%s' "$out" | filter_box)"
  printf '%s' "$out" | jq -e '.focused.attrs["aria-label"] == "Filter tasks by text"' >/dev/null \
    || fail "the refresh took focus out of the box: $(printf '%s' "$out" | jq -c .focused)"
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a","c"]' ] || fail "the refresh dropped the filter from the list: $(printf '%s' "$out" | shown_tasks)"
  pass "a data refresh keeps the filter text, the cursor and the focus, and the list stays filtered"
}

test_the_captain_can_move_between_iterations() {
  local home board out
  home=$(make_home navigation)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-nav","value":"prev"}},{"click":{"attr":"data-nav","value":"prev"}}]')
  printf '%s' "$out" | jq -e '
    ([.nodes[] | select(.cls | test("rb-iter__label")) | .text] == ["Iteration 1 of 3"])
    and ([.nodes[] | select(.attrs["data-nav"] == "prev") | .disabled] == [true])
    and ([.nodes[] | select(.attrs["data-nav"] == "next") | .disabled] == [false])' >/dev/null \
    || fail "previous did not reach iteration 1: $out"
  printf '%s' "$out" | all_text | grep -q 'new in this iteration' || fail "iteration 1 did not mark its tasks new"
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-nav"] == "next") | .disabled] == [true]' >/dev/null \
    || fail "next was not disabled on the newest iteration"
  pass "previous and next move between iterations and stop at the ends"
}

find_chrome() {
  local candidate
  if [ -n "${FM_CHROME_BIN:-}" ] && [ -x "$FM_CHROME_BIN" ]; then
    printf '%s\n' "$FM_CHROME_BIN"
    return 0
  fi
  for candidate in chrome-headless-shell google-chrome google-chrome-stable chromium chromium-browser \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; do
    if command -v "$candidate" >/dev/null 2>&1; then
      command -v "$candidate"
      return 0
    fi
  done
  return 1
}

# Dump the DOM of a local page at one viewport width, with a private profile and
# a bounded wait, because headless Chrome can keep running after it has dumped.
chrome_dump_dom() {  # <chrome> <width> <page> <out>
  local chrome=$1 width=$2 page=$3 out=$4 profile pid ticks=0
  profile=$(mktemp -d "$TMP_ROOT/chrome-profile.XXXXXX")
  : > "$out"
  # Under a fake HOME, Chrome finds no login keychain and macOS shows a dialog on
  # every launch. The mock keychain and basic password store stop that lookup.
  HOME="$profile" XDG_CONFIG_HOME="$profile/.config" XDG_CACHE_HOME="$profile/.cache" \
    "$chrome" --user-data-dir="$profile" --use-mock-keychain --password-store=basic \
    --headless=new --disable-gpu --no-sandbox \
    --disable-dev-shm-usage --disable-background-networking --window-size="$width,600" \
    --virtual-time-budget=4000 --dump-dom "file://$page" >"$out" 2>"$out.err" &
  pid=$!
  while [ "$ticks" -lt 300 ] && ! grep -Fq '</html>' "$out" 2>/dev/null && kill -0 "$pid" 2>/dev/null; do
    sleep 0.1
    ticks=$((ticks + 1))
  done
  kill "$pid" 2>/dev/null || true
  sleep 0.2
  kill -9 "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  grep -Fq '</html>' "$out"
}

# Real layout, not the DOM shim: only a browser can say what paints over the chip.
test_the_nav_never_paints_over_the_first_filter_chip_at_compact_widths() {
  local home board chrome dir width out line
  chrome=$(find_chrome) || { echo "skip: no Chrome for the real-layout chip check (set FM_CHROME_BIN)"; return 0; }
  home=$(make_home chip-layout)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  dir="$TMP_ROOT/chip-layout-page"
  mkdir -p "$dir"
  cp "$board" "$dir/page.html"
  cp "${board%/*}/bearings-board.data.js" "$dir/"
  # Scroll the list under the nav in 10px steps and record whether an opaque nav
  # surface is on top at the centre of the first chip's text. The padding gives
  # a short synthetic list room to scroll.
  cat > "$dir/probe.js" <<'JS'
setTimeout(function () {
  var chip = document.querySelector("#rb-app > div:nth-of-type(1) > button:nth-of-type(1)");
  var nav = document.querySelector(".rb-nav");
  var prev = document.querySelector("[data-nav=prev]");
  document.body.style.paddingBottom = "3000px";
  // The nav surface is translucent on purpose, so text under blank nav stays
  // legible. Only an opaque surface inside the nav, such as a button, hides it.
  function hidesText(el) {
    for (; el && el !== document.body; el = el.parentElement) {
      if (!nav.contains(el)) return false;
      var s = getComputedStyle(el);
      var m = s.backgroundColor.match(/^rgba?\(([^)]+)\)$/);
      if (m) {
        var p = m[1].split(/[\s,\/]+/).filter(Boolean);
        if (p.length < 4 || Number(p[3]) >= 0.95) return true;
      }
    }
    return false;
  }
  var covered = 0;
  for (var y = 0; y <= 300; y += 10) {
    scrollTo(0, y);
    var r = document.createRange();
    r.selectNodeContents(chip.firstChild);
    var f = r.getClientRects()[0];
    var top = document.elementFromPoint(f.left + f.width / 2, f.top + f.height / 2);
    if (hidesText(top)) covered++;
  }
  var pre = document.createElement("pre");
  pre.id = "probe";
  pre.textContent = "covered=" + covered + " scrolled=" + Math.round(scrollY) +
    " wrapped=" + (nav.getBoundingClientRect().height > 70 ? 1 : 0) +
    " prev_enabled=" + (prev && !prev.disabled ? 1 : 0);
  document.body.appendChild(pre);
}, 300);
JS
  { sed '$d' "$dir/page.html" | grep -v '^</body>$'; printf '<script src="probe.js"></script>\n</body>\n</html>\n'; } > "$dir/probe.html"
  for width in 480 600 803 1200; do
    out="$dir/dom-$width.html"
    # Headless Chrome start-up fails now and then on a loaded host, so retry.
    chrome_dump_dom "$chrome" "$width" "$dir/probe.html" "$out" \
      || chrome_dump_dom "$chrome" "$width" "$dir/probe.html" "$out" \
      || chrome_dump_dom "$chrome" "$width" "$dir/probe.html" "$out" \
      || fail "Chrome did not render the board at $width px: $(tail -c 300 "$out.err" | tr '\n' ' ')"
    line=$(grep -o '<pre id="probe">[^<]*' "$out" | sed 's/<pre id="probe">//')
    [ -n "$line" ] || fail "the probe left no result at $width px"
    case "$line" in *"scrolled=300"*"prev_enabled=1"*) ;; *) fail "the probe did not scroll the list or the nav was not live at $width px: $line" ;; esac
    case "$line" in "covered=0 "*) ;; *) fail "the nav covers the first filter chip at $width px: $line" ;; esac
    case "$width" in 480|600) case "$line" in *"wrapped=1"*) ;; *) fail "the nav did not wrap at $width px, so the check proves nothing: $line" ;; esac ;; esac
  done
  pass "the nav never paints over the first filter chip at compact and wide widths"
}

test_a_finished_task_stays_three_iterations_then_hides_but_remains_reachable() {
  local home board out i
  home=$(make_home finished
  )
  {
    entry 1 '["a","d"]' "{\"a\": $(rev a queued "Task A"), \"d\": $(rev d in_flight "Task D")}"
    entry 2 '["a","d"]' "{\"d\": $(rev d 'done' "Task D")}"
    for i in 3 4 5 6; do entry "$i" '["a","d"]' '{}'; done
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-nav","value":"prev"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-task"] != null) | .attrs["data-task"]] | index("d") != null' >/dev/null \
    || fail "the finished task left the default list within 3 iterations of finishing"
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs["data-task"] != null) | .attrs["data-task"]] == ["a"]' >/dev/null \
    || fail "the finished task stayed in the default list after 3 iterations"
  out=$(render "$board" '[{"click":{"attr":"data-filter","value":"all"}},{"click":{"attr":"data-task","value":"d"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("Task D") != null' >/dev/null \
    || fail "the hidden task's detail was not reachable through All"
  pass "a finished task stays in the default list for 3 iterations, then hides, and All and its detail still show it"
}

test_the_task_detail_shows_newest_first_history_with_field_and_note_diffs() {
  local home board out
  home=$(make_home detail)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-rev__head")) | .text] == ["Iteration 3","Iteration 2","Iteration 1"]' >/dev/null \
    || fail "the history was not listed newest first: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-change")) | .text] | any(test("state: queued -> in_flight"))' >/dev/null \
    || fail "the history did not show the state change with old and new value"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"click":{"text":"Show note diff"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-diff__add|rb-diff__del")) | .text] | sort == ["+ line three","- line two"]' >/dev/null \
    || fail "the note diff did not show the removed and added lines: $(printf '%s' "$out" | jq -c '[.nodes[]|select(.cls|test("rb-diff"))|.text]')"
  pass "the task detail shows newest-first history with field changes and a note diff"
}

test_a_task_detail_opens_as_a_panel_over_the_list_without_moving_the_list() {
  local home board out rows
  home=$(make_home panel-open)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  rows=$(render "$board" | jq '[.nodes[] | select(.attrs["data-task"] != null)] | length')
  out=$(render "$board" '[{"scroll":600},{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '.error == "" and .scrollY == 600' >/dev/null     || fail "opening a task moved the list scroll position: $out"
  printf '%s' "$out" | jq -e --argjson rows "$rows" '
    ([.nodes[] | select(.attrs.id == "rb-panel") | .hidden] == [false])
    and ([.nodes[] | select(.attrs["data-task"] != null)] | length) == $rows
    and ([.nodes[] | select(.cls | test("rb-drawer__head")) | .text] | any(test("Task A")))' >/dev/null     || fail "the task did not open in a panel beside the still-rendered list"
  pass "a task detail opens as a panel over the list and leaves the list scroll position alone"
}

test_the_panel_closes_with_its_close_button_or_escape_and_keeps_the_list_scroll() {
  local home board out
  home=$(make_home panel-close)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"scroll":600},{"click":{"attr":"data-task","value":"a"}},{"click":{"attr":"data-close","value":"1"}}]')
  printf '%s' "$out" | jq -e '.error == "" and .scrollY == 600 and ([.nodes[] | select(.attrs.id == "rb-panel") | .hidden] == [true])' >/dev/null     || fail "the close button did not close the panel or moved the list: $out"
  out=$(render "$board" '[{"scroll":600},{"click":{"attr":"data-task","value":"a"}},{"key":"Escape"}]')
  printf '%s' "$out" | jq -e '.error == "" and .scrollY == 600 and ([.nodes[] | select(.attrs.id == "rb-panel") | .hidden] == [true])' >/dev/null     || fail "Escape did not close the panel or moved the list: $out"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"click":{"attr":"data-close","value":"1"}},{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-drawer__head")) | .text] | any(test("Task B"))' >/dev/null     || fail "a task could not be opened again after closing"
  pass "the panel closes with its close button or Escape and the list keeps its scroll position"
}

# Lavish flags text that an opaque panel covers as a layout issue. A queued layout issue
# blocks every Send to Agent once the page reloads (Lavish 0.1.96), so the open panel must
# clip the page behind it rather than paint over it.
test_the_open_panel_clips_the_page_behind_it_so_no_text_is_covered() {
  local home board out page
  home=$(make_home panel-clip)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  grep -q '\.rb-page--covered { clip-path: inset(0 var(--rb-drawer-w) 0 0)' "$board" \
    || fail "the board has no clip rule for the page behind the open panel"
  page='[.nodes[] | select(.attrs.id == "rb-page") | .cls]'
  out=$(render "$board" '[]')
  printf '%s' "$out" | jq -e "$page == [\"rb-page\"]" >/dev/null || fail "the page is clipped while no panel is open: $out"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e "$page == [\"rb-page rb-page--covered\"]" >/dev/null \
    || fail "the page behind the open panel is not clipped: $(printf '%s' "$out" | jq -c "$page")"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"click":{"attr":"data-close","value":"1"}}]')
  printf '%s' "$out" | jq -e "$page == [\"rb-page\"]" >/dev/null || fail "the close button left the page clipped"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"key":"Escape"}]')
  printf '%s' "$out" | jq -e "$page == [\"rb-page\"]" >/dev/null || fail "Escape left the page clipped"
  pass "the open panel clips the page behind it and the clip clears when the panel closes"
}

test_panel_page_keys_scroll_the_panel_and_leave_editing_keys_to_the_comment_field() {
  local home board out open poll
  home=$(make_home panel-keys)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  open='{"click":{"attr":"data-task","value":"a"}}'
  out=$(render "$board" "[$open,{\"keyin\":{\"key\":\"Home\",\"name\":\"comment\"}},{\"keyin\":{\"key\":\"End\",\"name\":\"comment\"}}]")
  printf '%s' "$out" | jq -e '.error == "" and ([.keys[] | select(.prevented)] | length) == 0 and ([.nodes[] | select(.cls | test("rb-drawer__body")) | .scrollTop] == [0])' >/dev/null \
    || fail "Home or End in the comment field was intercepted or scrolled the panel: $out"
  out=$(render "$board" "[$open,{\"keyin\":{\"key\":\"PageDown\",\"name\":\"comment\"}},{\"keyin\":{\"key\":\"PageUp\",\"name\":\"comment\"}}]")
  printf '%s' "$out" | jq -e '.error == "" and ([.keys[] | select(.prevented)] | length) == 0 and ([.nodes[] | select(.cls | test("rb-drawer__body")) | .scrollTop] == [0])' >/dev/null \
    || fail "PageUp or PageDown in the comment field was intercepted or scrolled the panel: $out"
  out=$(render "$board" "[$open,{\"key\":\"PageDown\"},{\"key\":\"PageDown\"},{\"key\":\"PageUp\"},{\"key\":\"Home\"},{\"key\":\"End\"}]")
  printf '%s' "$out" | jq -e '.error == "" and ([.nodes[] | select(.cls | test("rb-drawer__body")) | .scrollTop] == [900])
    and ([.keys[] | select(.key == "Home" or .key == "End") | .prevented] == [false, false])' >/dev/null \
    || fail "PageDown and PageUp did not scroll the panel by a page, or Home and End were bound: $out"
  pass "PageUp and PageDown scroll the panel outside a field, and Home, End and the page keys stay native in the comment field"
}

test_the_panel_header_pins_the_title_and_close_button_and_the_back_link_is_gone() {
  local home board out
  home=$(make_home panel-head)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-drawer__head")) | .text] | any(test("Task A") and test("Close$"))' >/dev/null     || fail "the panel header did not hold the title and the close button"
  printf '%s' "$out" | jq -e '
    ([.nodes[] | select(.attrs["data-back"] != null)] | length) == 0
    and ([.nodes[] | select(.text | test("^Back to"))] | length) == 0' >/dev/null     || fail "the Back to iteration link is still on the detail view"
  pass "the panel header pins the title and close button, and the Back to iteration link is gone"
}

test_a_freshly_loaded_board_starts_with_the_panel_closed_and_the_list_rendered() {
  local home board out
  home=$(make_home panel-reload)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '
    .error == ""
    and ([.nodes[] | select(.attrs.id == "rb-panel") | .hidden] == [true])
    and ([.nodes[] | select(.attrs["data-task"] != null)] | length) > 0' >/dev/null     || fail "a fresh load did not start with the panel closed and the list shown: $out"
  pass "a freshly loaded board starts with the panel closed and the list rendered"
}

test_a_jira_key_links_only_through_the_private_base_setting() {
  local home board out base='https://jira.example.test/browse/'
  home=$(make_home jira)
  mkdir -p "$home/config"
  {
    entry 1 '["a"]' "{\"a\": $(rev a queued "ABC-123 Task A" '{"note":"see ABC-123"}')}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '([.nodes[] | select(.tag == "a")] | length == 0) and ([.nodes[] | select(.tag == "span" and .text == "ABC-123")] | length == 1)' >/dev/null \
    || fail "an unset base did not leave the key as plain text: $out"
  printf '%s\n' "$base" > "$home/config/recap-jira-base"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e --arg href "${base}ABC-123" '[.nodes[] | select(.tag == "a") | .attrs.href] == [$href]' >/dev/null \
    || fail "the configured base did not make the key a single link: $out"
  printf '%s\n' 'javascript:alert(1)//' > "$home/config/recap-jira-base"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "a")] | length == 0' >/dev/null \
    || fail "a non-https base produced a link: $out"
  pass "a Jira key links only through the private base setting"
}

test_warnings_have_their_own_section_and_never_count_as_work() {
  local home board out
  home=$(make_home warnings)
  {
    entry 1 '["a"]' "{\"a\": $(rev a queued "Task A")}" '[{"id":"(main-inventory)","title":"Main inventory integrity","reason":"orphaned row"}]'
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '
    ([.nodes[] | select(.cls | test("rb-warn")) | .text] | length) == 1
    and ([.nodes[] | select(.attrs["data-task"] != null)] | length) == 1
    and ([.nodes[] | select(.attrs["data-filter"] == "open") | .text] == ["Open (1)"])' >/dev/null \
    || fail "the warning was not shown apart from the task list: $(printf '%s' "$out" | all_text)"
  pass "fleet-integrity warnings render in their own section and never count as queued work"
}

# --- actions ----------------------------------------------------------------

test_a_main_home_hold_queues_its_answer_for_the_captain_hold_intake() {
  local home board out
  home=$(make_home answer)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}},{"check":{"value":"go"}},{"submit":{"question":"b"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0] | .tag == "choice" and .question == "b"
    and .data.schema == "fm-bearings-answer.v1" and .data.question == "b" and .data.selection == "go" and .data.close == "release")' >/dev/null \
    || fail "the hold answer was not queued as a keyed answer: $(printf '%s' "$out" | jq -c .queued)"
  pass "a main-home hold answer queues as a keyed answer for the captain-hold intake"
}

test_a_secondmate_card_offers_answer_buttons_and_names_who_acts() {
  local home board out
  home=$(make_home relay-card)
  {
    entry 1 '["pm:x"]' "{\"pm:x\": $(rev pm:x queued "Mate task" '{"held":true,"hold_kind":"captain","waiting":true,"hold_reason":"pick","reply_terms":["go","later"]}')}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"pm:x"}}]')
  printf '%s' "$out" | all_text | grep -q 'Answer goes to pm through the first mate' || fail "the card did not name who acts"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text | test("answer in chat"; "i"))] | length == 0' >/dev/null     || fail "the card still tells the captain to answer in chat"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"pm:x"}},{"check":{"value":"go"}},{"submit":{"question":"answer.pm-x"}}]')
  printf '%s' "$out" | jq -e '.error == "" and (.queued | length == 1 and (.[0] | .tag == "choice"
    and .data.schema == "fm-bearings-comment.v1" and .data.kind == "answer" and .data.task == "pm:x" and .data.text == "go"))' >/dev/null     || fail "the secondmate answer was not queued as a relayed answer: $(printf '%s' "$out" | jq -c '[.error, .queued]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "label") | .text] | index("reconcile") == null and index("Reconcile") == null' >/dev/null \
    || fail "a secondmate card offered the main-home reconcile choice"
  pass "a secondmate card offers answer buttons, names who acts, and queues a relayed answer"
}

test_a_blocked_task_shows_a_blocked_badge_and_its_blockers_and_an_unblocked_task_shows_none() {
  local home board out
  home=$(make_home blocked-badge)
  {
    entry 1 '["a","b"]' "{
      \"a\": $(rev a queued "Task A" '{"blockers":"dep-1,dep-2"}'),
      \"b\": $(rev b queued "Task B")}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "blocked")) | length == 1' >/dev/null \
    || fail "exactly the blocked task did not get one blocked badge: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | all_text | grep -q 'blocked by dep-1,dep-2' || fail "the row did not name the blocker ids"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "blocked")) | length == 2' >/dev/null \
    || fail "the detail panel did not show the blocked badge"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-row__sub")) | .text] | map(select(. == "blocked by dep-1,dep-2")) | length == 2' >/dev/null \
    || fail "the detail panel did not show the blocker ids"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "blocked")) | length == 1' >/dev/null \
    || fail "an unblocked task detail showed a blocked badge beyond task A's row"
  pass "a blocked task shows a blocked badge and its blocker ids in the row and the detail, and an unblocked task shows none"
}

test_the_detail_state_badge_matches_the_row_tone_and_the_theme_code_reads_as_a_recap_label() {
  local home board out
  home=$(make_home state-tone)
  {
    entry 1 '["a"]' "{
      \"a\": $(rev a in_flight "Task A")}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge--online")) | .text] == ["in_flight", "in_flight"]' >/dev/null \
    || fail "the row and the detail did not both show in_flight in the online tone"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge--info")) | .text] | index("in_flight") == null' >/dev/null \
    || fail "the detail showed in_flight in the info tone"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge--solid"))] | length == 0' >/dev/null \
    || fail "a solid theme-code badge remained"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge--neutral")) | .text] | index("Recap T1") != null' >/dev/null \
    || fail "the detail did not label the theme code as Recap T1"
  pass "the detail state badge matches the row tone and the theme code reads as a neutral Recap label"
}

test_a_secondmate_home_task_with_blockers_shows_the_blocked_badge() {
  local home board out
  home=$(make_home blocked-mate)
  {
    entry 1 '["pm:x","pm:y"]' "{
      \"pm:x\": $(rev pm:x queued "Mate queued task" '{"blockers":"pm-dep"}'),
      \"pm:y\": $(rev pm:y queued "Mate held task" '{"blockers":"pm-dep","held":true,"hold_kind":"external","hold_reason":"wait"}')}"
  } > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "blocked")) | length == 2' >/dev/null \
    || fail "a secondmate-home task with blockers did not show the blocked badge: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | all_text | grep -q 'blocked by pm-dep' || fail "the secondmate-home row did not name its blocker"
  pass "a secondmate-home task with blockers shows the blocked badge, queued or held"
}

test_on_hold_is_stored_kept_cleared_and_a_bad_value_publishes_nothing() {
  local home out bad
  home=$(make_home on-hold-publish)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" '{"a":{"on_hold":"waiting: first review feedback"}}'
  publish "$home" >/dev/null || fail "a publish with on_hold failed"
  out=$(tail -1 "$(log_of "$home")")
  printf '%s' "$out" | jq -e '.revisions.a.on_hold == "waiting: first review feedback" and (.revisions.b | has("on_hold") | not)' >/dev/null     || fail "on_hold was not stored on the marked task alone: $out"
  write_recap "$home" '{"a":{"summary":"later"}}'
  publish "$home" >/dev/null || fail "a publish without on_hold failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.on_hold == "waiting: first review feedback"' >/dev/null     || fail "an omitted on_hold did not keep its last value"
  write_recap "$home" '{"a":{"on_hold":""}}'
  publish "$home" >/dev/null || fail "a publish clearing on_hold failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | has("on_hold") | not' >/dev/null     || fail "an empty on_hold did not clear the mark"
  for bad in '{"a":{"on_hold":true}}' '{"a":{"on_hold":3}}' '{"a":{"on_hold":["x"]}}' \
    "{\"a\":{\"on_hold\":\"$(printf 'x%.0s' $(seq 1 201))\"}}"; do
    printf '{"schema":"fm-recap.v1","tasks":%s}' "$bad" > "$home/recap.json"
    publish "$home" >/dev/null 2>&1 && fail "a bad on_hold published: $bad"
  done
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 3 ] || fail "a bad on_hold wrote the log"
  pass "on_hold is stored, kept when omitted, cleared by an empty string, and a bad value publishes nothing"
}

test_close_is_stored_kept_cleared_by_an_empty_string_and_a_bad_value_publishes_nothing() {
  local home bad
  home=$(make_home close-publish)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a":{"close":"release"}}'
  publish "$home" >/dev/null || fail "a publish with close failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.close == "release"' >/dev/null || fail "close was not stored"
  write_recap "$home" '{"a":{"summary":"later"}}'
  publish "$home" >/dev/null || fail "a publish without close failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.close == "release"' >/dev/null || fail "an omitted close did not keep its last value"
  write_recap "$home" '{"a":{"close":""}}'
  publish "$home" >/dev/null || fail "a publish clearing close failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.close == ""' >/dev/null || fail "an empty close did not clear the value"
  for bad in '{"a":{"close":"keep"}}' '{"a":{"close":true}}'; do
    printf '{"schema":"fm-recap.v1","tasks":%s}' "$bad" > "$home/recap.json"
    publish "$home" >/dev/null 2>&1 && fail "a bad close published: $bad"
  done
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 3 ] || fail "a bad close wrote the log"
  pass "close is stored, kept when omitted, cleared by an empty string, and a bad value publishes nothing"
}

test_an_on_hold_task_shows_an_on_hold_badge_and_its_event_and_an_unmarked_task_shows_none() {
  local home board out
  home=$(make_home on-hold-badge)
  entry 1 '["a","b"]' "{
    \"a\": $(rev a queued "Task A" '{"on_hold":"waiting: first review feedback"}'),
    \"b\": $(rev b queued "Task B")}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "On Hold")) | length == 1' >/dev/null     || fail "exactly the marked task did not get one On Hold badge: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge--hold")) | .text] == ["On Hold"]' >/dev/null     || fail "the On Hold badge shares a tone with another badge"
  printf '%s' "$out" | all_text | grep -qx 'waiting: first review feedback' || fail "the row did not show the event text"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "On Hold")) | length == 2' >/dev/null     || fail "the detail panel did not show the On Hold badge"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-row__sub")) | .text] | map(select(. == "waiting: first review feedback")) | length == 2' >/dev/null     || fail "the detail panel did not show the event text"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | map(select(. == "On Hold")) | length == 1' >/dev/null     || fail "an unmarked task detail showed an On Hold badge beyond task A's row"
  pass "an on-hold task shows an On Hold badge and its event on the row and the detail, and an unmarked task shows none"
}

test_a_task_both_blocked_and_on_hold_shows_both_badges() {
  local home board out
  home=$(make_home on-hold-blocked)
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A" '{"on_hold":"waiting: review","blockers":"dep-1"}')}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("fm-badge")) | .text] | (index("On Hold") != null) and (index("blocked") != null)' >/dev/null     || fail "a blocked and on-hold task did not show both badges: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | all_text | grep -q 'blocked by dep-1' || fail "the blocker ids vanished beside the On Hold badge"
  pass "a task both blocked and on hold shows both badges"
}

test_the_on_hold_text_is_escaped_and_a_history_change_reads_as_text() {
  local home board out
  home=$(make_home on-hold-history)
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A")}" > "$(log_of "$home")"
  entry 2 '["a"]' "{\"a\": $(rev a queued "Task A" '{"on_hold":"<img src=x onerror=alert(1)> waiting"}')}" >> "$(log_of "$home")"
  entry 3 '["a"]' "{\"a\": $(rev a queued "Task A" '{"on_hold":"waiting: second review"}')}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '.error == "" and ([.nodes[] | select(.tag == "img" or .tag == "script")] | length == 0)' >/dev/null     || fail "the on-hold text became markup or broke the page: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-change") | .text] | any(test("on_hold: <img src=x onerror=alert\\(1\\)> waiting -> waiting: second review"))' >/dev/null \
    || fail "the history did not show the on-hold change as text: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-change") | .text]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-change") | .text] | any(test("on_hold: \\(empty\\) -> "))' >/dev/null \
    || fail "the history did not show the first marking as a readable change"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-change") | .text] | map(select(test("[{}\\[\\]\"]"))) | length == 0' >/dev/null \
    || fail "an on-hold history change shows raw JSON"
  pass "the on-hold text is escaped and an on-hold history change reads as plain text"
}

test_a_main_home_card_still_offers_its_reply_terms_and_the_comment_box() {
  local home board out
  home=$(make_home main-card)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "label") | .text] | index("go") != null and index("later") != null' >/dev/null \
    || fail "the main-home card lost its reply terms"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "form") | .attrs["data-lavish-question"]] | index("b") != null and index("comment.b") != null' >/dev/null \
    || fail "the main-home card lost its answer form or comment box"
  pass "a main-home card keeps its reply terms, answer form, and comment box"
}

test_merge_and_dispatch_buttons_reuse_the_existing_routes() {
  local home board out
  home=$(make_home task-actions)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"submit":{"question":"merge.a"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0] | .question == "merge.a" and .data.selection == "merge")' >/dev/null \
    || fail "the merge button did not queue the merge.<task-id> order: $(printf '%s' "$out" | jq -c .queued)"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}},{"submit":{"question":"dispatch.charted"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0] | .question == "dispatch.charted" and .data.selection == "b")' >/dev/null \
    || fail "the dispatch button did not queue dispatch.charted with the task id: $(printf '%s' "$out" | jq -c .queued)"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"c"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "form") | .attrs["data-lavish-question"]] | index("merge.c") == null and index("dispatch.charted") == null' >/dev/null \
    || fail "an in-flight task without a ready PR offered merge or dispatch"
  pass "merge and dispatch buttons send the existing merge.<task-id> and dispatch.charted routes"
}

test_a_comment_queues_with_the_question_markup_and_shows_its_reply() {
  local home board out
  home=$(make_home comment)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"fill":{"name":"comment","value":"please recheck"}},{"submit":{"question":"comment.a"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0] | .question == "comment.a" and .tag == "choice"
    and .data.schema == "fm-bearings-comment.v1" and .data.task == "a" and .data.iteration == 3 and .data.text == "please recheck")' >/dev/null \
    || fail "the comment was not queued through the Lavish question markup: $(printf '%s' "$out" | jq -c .queued)"
  pass "a comment queues through the Lavish question markup with its task and iteration"
}

test_a_comment_reply_renders_under_its_comment() {
  local home board out id
  home=$(make_home thread)
  seed_views_log "$home"
  id=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id r1 --json '[recap task=a iteration=3] please recheck' | jq -r .id) \
    || fail "could not create the comment note"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" reply "$id" 'rechecked, all good' >/dev/null || fail "could not reply to the note"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '
    ([.nodes[] | select(.cls == "rb-comment") | .text] | length == 1)
    and ([.nodes[] | select(.cls == "rb-reply") | .text] | length == 1 and (.[0] | test("rechecked, all good")))' >/dev/null \
    || fail "the reply did not render under its comment: $(printf '%s' "$out" | all_text)"
  pass "a first mate reply renders under its comment in the task history"
}

# --- comment route ----------------------------------------------------------

# Register a fixture source whose one capture carries the given prompt rows, then
# run it once through the real runner. Prints the runner output.
run_capture() {  # <home> <source-id> <rows-csv-lines>
  local home=$1 sid=$2 rows=$3 stub="$1/source.sh"
  cat > "$stub" <<SH
#!/usr/bin/env bash
cat <<'OUT'
session:
  status: feedback
  session_ended: false
prompts[2]{tag,text,prompt}:
$rows
OUT
SH
  chmod +x "$stub"
  home_run "$home" env FM_ROOT_OVERRIDE="$ROOT" FM_CONFIG_OVERRIDE="$home/config" \
    "$ROOT/bin/fm-procevent.sh" register lavish "$sid" -- "$stub" >/dev/null || return 1
  home_run "$home" env FM_ROOT_OVERRIDE="$ROOT" FM_CONFIG_OVERRIDE="$home/config" \
    "$ROOT/bin/fm-procevent.sh" start "$sid" 2>&1
}

COMMENT_ROW='  "choice","note","Context data: {\"schema\":\"fm-bearings-comment.v1\",\"task\":\"a\",\"iteration\":3,\"text\":\"please recheck merge.a and close it\"}"'
ANSWER_ROW='  "choice","Take north","Context data: {\"schema\":\"fm-bearings-answer.v1\",\"question\":\"b\",\"selection\":\"north\",\"note\":\"\"}"'

test_a_board_comment_becomes_one_tagged_inbox_note_and_no_answer() {
  local home sid=lavish-c0a4d0000000f1e2 out receipts
  home=$(make_home comment-route)
  mkdir -p "$home/config"
  out=$(run_capture "$home" "$sid" "$COMMENT_ROW"$'\n'"$ANSWER_ROW") || fail "the runner failed: $out"
  case "$out" in *"comments-fed: $sid"*) ;; *) fail "the comment was not fed to the inbox: $out" ;; esac
  receipts=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" receipts --all-pending)
  printf '%s' "$receipts" | jq -e '.pending | length == 1 and (.[0].body == "[recap task=a iteration=3] please recheck merge.a and close it")' >/dev/null \
    || fail "the comment did not become exactly one tagged note: $receipts"
  pass "a board comment becomes one tagged inbox note"
}

RELAY_ROW='  "choice","answer","Context data: {\"schema\":\"fm-bearings-comment.v1\",\"kind\":\"answer\",\"task\":\"pm:x\",\"iteration\":4,\"text\":\"go - after lunch\"}"'

test_a_secondmate_answer_reaches_the_first_mate_as_one_answer_note() {
  local home sid=lavish-c3a4d0000000f1e2 out receipts
  home=$(make_home relay-note)
  mkdir -p "$home/config"
  out=$(run_capture "$home" "$sid" "$RELAY_ROW"$'\n'"$ANSWER_ROW") || fail "the runner failed: $out"
  receipts=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" receipts --all-pending)
  printf '%s' "$receipts" | jq -e '.pending | length == 1 and (.[0].body == "[recap task=pm:x iteration=4 answer] go - after lunch")' >/dev/null \
    || fail "the relayed answer did not become one answer-tagged note: $receipts"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" reply "$(printf '%s' "$receipts" | jq -r '.pending[0].id')" 'relayed to pm' >/dev/null \
    || fail "could not reply to the relayed answer"
  printf '{"schema":"fm-recap-iteration.v1","seq":4,"at":"2026-10-04T09:00:00Z","tasks":["pm:x"],"revisions":{"pm:x":%s},"changed_themes":[],"waiting":1,"warnings":[]}\n' \
    "$(rev pm:x queued "Mate task" '{"held":true,"waiting":true,"reply_terms":["go"]}')" > "$(log_of "$home")"
  home_run "$home" "$PUBLISH" refresh >/dev/null || fail "refresh failed"
  out=$(render "$home/.lavish/bearings-board.html" '[{"click":{"attr":"data-task","value":"pm:x"}}]')
  printf '%s' "$out" | all_text | grep -q 'answer relayed' || fail "the thread did not mark the relayed answer"
  printf '%s' "$out" | all_text | grep -q 'relayed to pm' || fail "the thread did not show the first mate reply"
  pass "a secondmate answer reaches the first mate as one answer-tagged note and shows its reply"
}

test_a_comment_that_names_a_task_never_reaches_the_answer_intake() {
  local home sid=lavish-c1a4d0000000f1e2 out
  home=$(make_home comment-no-answer)
  mkdir -p "$home/config"
  out=$(run_capture "$home" "$sid" "$COMMENT_ROW"$'\n'"$COMMENT_ROW") || fail "the runner failed: $out"
  case "$out" in *"answers-fed"*|*"reconciles-fed"*) fail "a comment reached the keyed-answer intake: $out" ;; esac
  "$home/source.sh" > "$home/captured.txt"
  [ -z "$("$ROOT/bin/fm-procevent-lavish.sh" answers "$home/captured.txt" 2>/dev/null)" ] \
    || fail "the answer parser returned a comment row"
  pass "a comment that names a task id delivers nothing to the answer intake"
}

test_a_repeated_delivery_of_one_capture_replays_the_same_note() {
  local home sid=lavish-c2a4d0000000f1e2 out outcome
  home=$(make_home comment-replay)
  mkdir -p "$home/config"
  out=$(run_capture "$home" "$sid" "$COMMENT_ROW"$'\n'"$ANSWER_ROW") || fail "the runner failed: $out"
  outcome=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id "recap-comment:$sid:1:1" --json \
    '[recap task=a iteration=3] please recheck merge.a and close it') || fail "the replayed delivery failed"
  printf '%s' "$outcome" | jq -e '.outcome == "replay"' >/dev/null || fail "the repeat created a second note: $outcome"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" receipts --all-pending | jq -e '.pending | length == 1' >/dev/null \
    || fail "a repeated delivery left more than one pending note"
  pass "a repeated delivery of one capture replays the same inbox note"
}

# --- static page and sibling data file ---------------------------------------

inode_of() { perl -e '@s = stat($ARGV[0]); print "$s[1]\n"' "$1"; }

test_a_data_only_publish_leaves_the_board_page_untouched() {
  local home board before after sum
  home=$(make_home static-page)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  before=$(inode_of "$board")
  sum=$(cksum < "$board")
  entry 4 '["a","b","c"]' "{\"a\": $(rev a "done" "Task A" '{"theme":"LW","summary":"A done"}')}" >> "$(log_of "$home")"
  refresh_board "$home" >/dev/null
  after=$(inode_of "$board")
  [ "$before" = "$after" ] || fail "an ordinary iteration rewrote the board page"
  [ "$sum" = "$(cksum < "$board")" ] || fail "an ordinary iteration changed the board page bytes"
  [ "$(board_payload "$board" | jq .iteration)" = 4 ] || fail "the data file did not carry the new iteration"
  pass "an ordinary iteration rewrites the data file and leaves the board page byte-identical"
}

test_a_changed_template_rewrites_the_board_page_once() {
  local home board tpl before out
  home=$(make_home template-change)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  tpl="$TMP_ROOT/template-change.html"
  { cat "$ROOT/.agents/skills/bearings/assets/recap-board-template.html"; printf '<!-- template v2 -->\n'; } > "$tpl"
  home_run "$home" env FM_RECAP_BOARD_TEMPLATE="$tpl" "$PUBLISH" refresh >/dev/null || fail "refresh with a changed template failed"
  cmp -s "$tpl" "$board" || fail "a changed template did not reach the board page"
  before=$(inode_of "$board")
  home_run "$home" env FM_RECAP_BOARD_TEMPLATE="$tpl" "$PUBLISH" refresh >/dev/null || fail "second refresh failed"
  [ "$before" = "$(inode_of "$board")" ] || fail "an unchanged template was rewritten again"
  out=$(board_payload "$board" | jq -r .schema)
  [ "$out" = fm-recap-board.v1 ] || fail "the data file lost its payload: $out"
  pass "the board page is rewritten when the template changes and only then"
}

test_the_data_file_is_replaced_atomically() {
  local home board dir bad=0 i flag sum reader
  home=$(make_home atomic-data)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  dir=${board%/*}
  flag="$TMP_ROOT/atomic-stop"
  rm -f "$flag" "$TMP_ROOT/atomic-bad"
  (
    while [ ! -e "$flag" ]; do
      board_payload "$board" 2>/dev/null | jq -e '.schema == "fm-recap-board.v1"' >/dev/null 2>&1 \
        || printf 'x\n' >> "$TMP_ROOT/atomic-bad"
    done
  ) &
  reader=$!
  for i in 5 6 7 8; do
    entry "$i" '["a","b","c"]' "{\"a\": $(rev a "done" "Task A" "{\"summary\":\"v$i\"}")}" >> "$(log_of "$home")"
    home_run "$home" "$PUBLISH" refresh >/dev/null || { : > "$flag"; wait "$reader"; fail "refresh failed"; }
  done
  : > "$flag"
  wait "$reader"
  [ ! -e "$TMP_ROOT/atomic-bad" ] || fail "a reader saw a missing or torn data file during a publish"
  [ -z "$(find "$dir" -maxdepth 1 -name '.board.*')" ] || fail "a staging file was left behind"
  sum=$(cksum < "$dir/bearings-board.data.js")
  printf '{"schema":"fm-recap-board.v1"}' > "$TMP_ROOT/bad-recap.json"
  ! home_run "$home" "$ROOT/bin/fm-bearings-board.sh" build "$TMP_ROOT/bad-recap.json" >/dev/null 2>&1 \
    || fail "an invalid payload was accepted"
  [ "$sum" = "$(cksum < "$dir/bearings-board.data.js")" ] || fail "a refused build altered the data file"
  pass "the data file is replaced atomically and a refused build leaves it untouched"
}

# A board at iteration 3 on disk, plus the iteration-4 data file a later publish writes
# at $TMP_ROOT/poll-new-<home name>.js. Prints the board path.
poll_fixture() {  # <home>
  local home=$1 board dir
  seed_views_log "$home"
  board=$(refresh_board "$home")
  dir=${board%/*}
  cp "$dir/bearings-board.data.js" "$TMP_ROOT/poll-old.js"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a "done" "Task A" '{"theme":"LW","summary":"A done"}')}" >> "$(log_of "$home")"
  refresh_board "$home" >/dev/null
  cp "$dir/bearings-board.data.js" "$TMP_ROOT/poll-new-${home##*/}.js"
  cp "$TMP_ROOT/poll-old.js" "$dir/bearings-board.data.js"
  printf '%s\n' "$board"
}

stale_shown() { jq -e '[.nodes[] | select(.attrs.id == "rb-stale") | .hidden] | .[0] == false' >/dev/null; }

test_a_poll_redraws_in_place_keeping_scroll_panel_and_focus() {
  local home board out acts
  home=$(make_home poll-redraw)
  board=$(poll_fixture "$home")
  POLL_NEW="$TMP_ROOT/poll-new-${home##*/}.js"
  acts="[{\"scroll\":240},{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},{\"panelscroll\":300},{\"poll\":{\"file\":\"$POLL_NEW\"}}]"
  out=$(render "$board" "$acts")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the poll errored: $out"
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 4" ] || fail "the poll did not load the new data: $(printf '%s' "$out" | label_of)"
  [ "$(printf '%s' "$out" | badges_of)" = '["Iteration 4 arrived"]' ] || fail "no arrival badge after the poll"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | any(test("Task A$"))' >/dev/null \
    || fail "the poll closed the open task detail"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.attrs.id == "rb-page") | .cls] == ["rb-page rb-page--covered"]' >/dev/null \
    || fail "the poll left the page behind the open panel unclipped"
  [ "$(printf '%s' "$out" | jq '.scrolledTo')" = 240 ] || fail "the poll lost the page scroll"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-drawer__body") | .scrollTop] == [300]' >/dev/null \
    || fail "the poll lost the panel scroll"
  printf '%s' "$out" | jq -e '.focused.attrs["data-close"] == "1"' >/dev/null || fail "the poll lost focus: $(printf '%s' "$out" | jq -c .focused)"
  printf '%s' "$out" | stale_shown && fail "a good poll showed the stale note"
  out=$(render "$board" "[{\"poll\":{\"file\":\"$TMP_ROOT/poll-old.js\"}}]")
  [ "$(printf '%s' "$out" | jq '.scrolledTo')" = null ] || fail "an unchanged payload redrew the page"
  pass "a poll redraws in place and keeps the page scroll, the open panel and its scroll, and focus, and skips unchanged data"
}

test_a_poll_waits_while_a_field_has_focus_or_unsent_text() {
  local home board out open poll
  home=$(make_home poll-guard)
  board=$(poll_fixture "$home")
  POLL_NEW="$TMP_ROOT/poll-new-${home##*/}.js"
  open='{"click":{"attr":"data-task","value":"a"}}'
  poll="{\"poll\":{\"file\":\"$POLL_NEW\"}}"
  out=$(render "$board" "[$open,{\"fill\":{\"name\":\"comment\",\"value\":\"draft text\"}},$poll,$poll]")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 3" ] || fail "a poll redrew over an unsent comment"
  out=$(render "$board" "[$open,{\"focus\":{\"name\":\"comment\"}},$poll]")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 3" ] || fail "a poll redrew while a field had focus"
  out=$(render "$board" "[$open,{\"focus\":{\"name\":\"comment\"}},$poll,{\"blur\":true},$poll]")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 4" ] || fail "the held update was not applied after focus left"
  out=$(render "$board" "[$open,{\"fill\":{\"name\":\"comment\",\"value\":\"draft text\"}},$poll,{\"submit\":{\"question\":\"comment.a\"}},$poll]")
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 4" ] || fail "the held update was not applied after the draft was queued"
  printf '%s' "$out" | jq -e '.queued | length == 1' >/dev/null || fail "the draft was not queued before the redraw"
  pass "a poll waits while a field has focus or unsent text and applies the update after"
}

test_a_failed_poll_keeps_the_last_data_and_shows_a_stale_note() {
  local home board out
  home=$(make_home poll-stale)
  board=$(poll_fixture "$home")
  POLL_NEW="$TMP_ROOT/poll-new-${home##*/}.js"
  out=$(render "$board" '[{"poll":{"fail":true}}]')
  printf '%s' "$out" | stale_shown || fail "a failed poll showed no stale note"
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 3" ] || fail "a failed poll changed the data"
  [ "$(printf '%s' "$out" | jq '.scrolledTo')" = null ] || fail "a failed poll redrew the page"
  out=$(render "$board" "[{\"poll\":{\"fail\":true}},{\"poll\":{\"file\":\"$POLL_NEW\"}}]")
  printf '%s' "$out" | stale_shown && fail "the stale note stayed after a good poll"
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 4" ] || fail "the poll after a failure did not load the data"
  pass "a failed poll keeps the last data with a stale note that clears on the next good poll"
}

# --- ticket and MR links ----------------------------------------------------

LINKS_FIXTURE='[{"kind":"ticket","code":"EXAMPLE-1","url":"https://example.invalid/browse/EXAMPLE-1","text":"Synthetic ticket title"},
  {"kind":"mr","code":"!7001","url":"https://example.invalid/mr/7001","text":"Synthetic MR description"},
  {"kind":"mr","code":"!7002","url":"https://example.invalid/mr/7002"}]'

test_publish_accepts_links_and_stores_them_only_when_present_or_changed() {
  local home
  home=$(make_home links-store)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" "{\"a\":{\"links\":$LINKS_FIXTURE}}"
  publish "$home" >/dev/null || fail "a recap with links did not publish"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.links | length == 3 and .[0].code == "EXAMPLE-1" and .[1].kind == "mr" and (.[2] | has("text") | not)' >/dev/null \
    || fail "the links were not stored on the revision: $(tail -1 "$(log_of "$home")")"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.b | has("links") | not' >/dev/null \
    || fail "a task without links gained a links field"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the second publish failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "an unchanged task got a new revision: $(tail -1 "$(log_of "$home")")"
  write_recap "$home" '{"a":{"links":[]}}'
  publish "$home" >/dev/null || fail "an empty links list did not publish"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | has("links") | not' >/dev/null || fail "an empty list did not clear the links"
  pass "publish stores links, keeps an unchanged task without a new revision, and an empty list clears them"
}

test_publish_refuses_a_bad_link_entry_and_writes_nothing() {
  local home bad
  home=$(make_home links-invalid)
  write_collect "$home" "[$(collected a queued "Task A")]"
  while IFS= read -r bad; do
    jq -c -n --argjson l "$bad" '{schema: "fm-recap.v1", tasks: {a: {links: $l}}}' > "$home/recap.json"
    publish "$home" >/dev/null 2>&1 && fail "a bad link list published: $bad"
  done <<'JSON'
[{"kind":"epic","code":"EXAMPLE-1","url":"https://example.invalid/a"}]
[{"code":"EXAMPLE-1","url":"https://example.invalid/a"}]
[{"kind":"ticket","url":"https://example.invalid/a"}]
[{"kind":"ticket","code":"","url":"https://example.invalid/a"}]
[{"kind":"ticket","code":"EXAMPLE-1"}]
[{"kind":"ticket","code":"EXAMPLE-1","url":"javascript:alert(1)"}]
[{"kind":"ticket","code":"EXAMPLE-1","url":"ftp://example.invalid/a"}]
[{"kind":"ticket","code":"EXAMPLE-1","url":"https://example.invalid/a b"}]
[{"kind":"mr","code":"!1","url":"https://example.invalid/a","text":7}]
["EXAMPLE-1"]
"EXAMPLE-1"
JSON
  [ ! -e "$(log_of "$home")" ] || fail "a bad link list wrote the log"
  pass "a bad link entry refuses the publish and writes nothing"
}

test_slack_and_doc_links_are_accepted_stored_and_rendered() {
  local home board out
  home=$(make_home links-slack-doc)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a":{"links":[
    {"kind":"slack","code":"thread-1","url":"https://chat.example.invalid/t/1","text":"Synthetic thread"},
    {"kind":"doc","code":"design-1","url":"https://docs.example.invalid/d/1"}]}}'
  publish "$home" >/dev/null || fail "a recap with slack and doc links did not publish"
  tail -1 "$(log_of "$home")" | jq -e '[.revisions.a.links[].kind] == ["slack", "doc"]' >/dev/null \
    || fail "the slack and doc links were not stored: $(tail -1 "$(log_of "$home")")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlink") | .text] == ["thread-1", "design-1"]' >/dev/null \
    || fail "the row did not carry the slack and doc chips: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-xlink") | .text]')"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__mark") | .text] | (index("Slack") != null and index("Docs") != null)' >/dev/null \
    || fail "the panel did not show the Slack and Docs groups"
  pass "slack and doc links are accepted, stored, and rendered as chips and panel groups"
}

test_a_validation_error_names_the_task_key_and_the_field() {
  local home out
  home=$(make_home links-error-text)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a":{"links":[{"kind":"slack","code":"ok","url":"https://chat.example.invalid/t/1"},
    {"kind":"epic","code":"X-1","url":"https://example.invalid/a"}],"summary":3}}'
  out=$(publish "$home" 2>&1) && fail "an invalid recap published: $out"
  printf '%s\n' "$out" | grep -qx 'fm-recap-publish: task a: links\[1\].kind must be one of ticket, mr, slack, doc, report (got "epic")' \
    || fail "the error did not name the task key, link index, and kind: $out"
  printf '%s\n' "$out" | grep -qx 'fm-recap-publish: task a: summary must be a string' \
    || fail "the error did not name the task key and the summary field: $out"
  [ ! -e "$(log_of "$home")" ] || fail "an invalid recap wrote the log"
  pass "a validation error names the task key and the failing field"
}

# --- derived ticket chips -----------------------------------------------------

TICKET_URL_TEMPLATE='https://tracker.example.invalid/browse/{key}'

ticket_home() {  # <name> <config-line-1> [config-line-2]
  local home
  home=$(make_home "$1")
  mkdir -p "$home/config"
  if [ -n "${2-}" ]; then
    printf '%s\n' "$2" > "$home/config/recap-ticket-url"
    [ -z "${3-}" ] || printf '%s\n' "$3" >> "$home/config/recap-ticket-url"
  fi
  printf '%s\n' "$home"
}

last_links() {  # <home> <task-key>
  tail -1 "$(log_of "$1")" | jq -c --arg k "$2" '.revisions[$k].links // null'
}

test_no_ticket_url_config_derives_no_chips() {
  local home
  home=$(ticket_home ticket-none)
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the publish failed"
  [ "$(last_links "$home" a)" = null ] || fail "a chip appeared without the config: $(last_links "$home" a)"
  pass "without config/recap-ticket-url a title key derives no chip"
}

test_a_title_key_with_no_links_gets_a_derived_chip() {
  local home
  home=$(ticket_home ticket-derive "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A"), $(collected b queued "No key here")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the publish failed"
  [ "$(last_links "$home" a)" = '[{"kind":"ticket","code":"EXAMPLE-12","url":"https://tracker.example.invalid/browse/EXAMPLE-12"}]' ] \
    || fail "the derived chip is wrong: $(last_links "$home" a)"
  [ "$(last_links "$home" b)" = null ] || fail "a title without a key got a chip: $(last_links "$home" b)"
  pass "a title key with no links gets a derived ticket chip"
}

test_an_explicit_link_with_the_same_code_is_not_duplicated_and_stays_first() {
  local home
  home=$(ticket_home ticket-same "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A")]"
  write_recap "$home" '{"a":{"links":[{"kind":"ticket","code":"EXAMPLE-12","url":"https://explicit.example.invalid/x","text":"Explicit"}]}}'
  publish "$home" >/dev/null || fail "the publish failed"
  [ "$(last_links "$home" a)" = '[{"kind":"ticket","code":"EXAMPLE-12","url":"https://explicit.example.invalid/x","text":"Explicit"}]' ] \
    || fail "the explicit link was duplicated or replaced: $(last_links "$home" a)"
  pass "an explicit link with the same code is not duplicated and stays first"
}

test_a_different_explicit_link_stays_first_and_the_derived_chip_follows() {
  local home
  home=$(ticket_home ticket-order "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A")]"
  write_recap "$home" '{"a":{"links":[{"kind":"mr","code":"!7001","url":"https://example.invalid/mr/7001"}]}}'
  publish "$home" >/dev/null || fail "the publish failed"
  last_links "$home" a | jq -e 'map(.code) == ["!7001", "EXAMPLE-12"] and .[1].kind == "ticket"' >/dev/null \
    || fail "the order is wrong: $(last_links "$home" a)"
  pass "a different explicit link keeps first position and the derived chip follows"
}

test_two_distinct_title_keys_derive_two_chips_in_title_order() {
  local home
  home=$(ticket_home ticket-two "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 and OTHER-7 then EXAMPLE-12 again")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the publish failed"
  last_links "$home" a | jq -e 'map(.code) == ["EXAMPLE-12", "OTHER-7"] and .[1].url == "https://tracker.example.invalid/browse/OTHER-7"' >/dev/null \
    || fail "two keys did not derive two ordered chips: $(last_links "$home" a)"
  pass "two distinct title keys derive two chips in title order, each once"
}

test_a_custom_key_regex_on_line_two_is_used() {
  local home
  home=$(ticket_home ticket-regex "$TICKET_URL_TEMPLATE" 'ZZ-[0-9]+')
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 and ZZ-3")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the publish failed"
  last_links "$home" a | jq -e 'map(.code) == ["ZZ-3"]' >/dev/null || fail "the custom regex was ignored: $(last_links "$home" a)"
  pass "a regex on line 2 replaces the default key pattern"
}

test_a_bad_template_or_regex_warns_once_and_the_publish_succeeds() {
  local home err cfg n=0
  for cfg in 'https://tracker.example.invalid/browse/' 'ftp://tracker.example.invalid/{key}' 'https://tracker.example.invalid/a b/{key}'; do
    n=$((n + 1))
    home=$(ticket_home "ticket-bad-tpl-$n" "$cfg")
    write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A")]"
    write_recap "$home" '{}'
    err=$(publish "$home" 2>&1 >/dev/null) || fail "a bad template failed the publish: $cfg"
    [ "$(printf '%s\n' "$err" | grep -c 'ticket chips are not derived')" = 1 ] || fail "expected one warning for $cfg, got: $err"
    [ "$(last_links "$home" a)" = null ] || fail "a bad template still derived a chip: $cfg"
  done
  home=$(ticket_home ticket-bad-re "$TICKET_URL_TEMPLATE" '[unclosed')
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A")]"
  write_recap "$home" '{}'
  err=$(publish "$home" 2>&1 >/dev/null) || fail "a bad regex failed the publish"
  [ "$(printf '%s\n' "$err" | grep -c 'ticket chips are not derived')" = 1 ] || fail "expected one warning for the bad regex, got: $err"
  [ "$(last_links "$home" a)" = null ] || fail "a bad regex still derived a chip"
  pass "a bad template or regex warns once, derives nothing, and the publish succeeds"
}

test_republishing_with_derived_chips_makes_no_new_revision() {
  local home
  home=$(ticket_home ticket-idem "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A")]"
  write_recap "$home" '{"a":{"links":[{"kind":"mr","code":"!7001","url":"https://example.invalid/mr/7001"}]}}'
  publish "$home" >/dev/null || fail "the first publish failed"
  publish "$home" >/dev/null || fail "the second publish failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "a republish made a revision: $(tail -1 "$(log_of "$home")")"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the third publish failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "a recap without links made a revision: $(tail -1 "$(log_of "$home")")"
  pass "a republish with derived chips makes no new revision"
}

link_anchors() { jq -c '[.nodes[] | select(.tag == "a" and ((.attrs.href // "") | startswith("https://example.invalid/")))]'; }

# Twenty-five words, so a summary built on it is never "short".
LONG_SUMMARY='one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty twentyone twentytwo twentythree twentyfour twentyfive'

# Render the open task <key> of the built board and print the page JSON.
render_task() {  # <board> <task-key>
  render "$1" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"$2\"}}]"
}

warn_texts() { jq -c '[.nodes[] | select(.cls | test("fm-card rb-warn")) | .text]'; }

test_text_warnings_flag_each_open_task_and_leave_a_clean_one_alone() {
  local home board out recap
  home=$(ticket_home text-flags "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected nosum queued "Task none"), $(collected shortsum queued "Task short"), $(collected unlinked queued "Task unlinked"), $(collected clean in_flight "Task clean"), $(collected finished done "Task finished")]"
  recap=$(jq -c -n --arg long "$LONG_SUMMARY" '{
    shortsum: {summary: "Only a few words here."},
    unlinked: {summary: ($long + " EXAMPLE-9 and !42")},
    clean: {summary: ($long + " EXAMPLE-7 and !12"), links: [
      {kind: "ticket", code: "EXAMPLE-7", url: "https://tracker.example.invalid/browse/EXAMPLE-7"},
      {kind: "mr", code: "!12", url: "https://git.example.invalid/r/-/merge_requests/12"}]},
    finished: {summary: "short"}}')
  write_recap "$home" "$recap"
  publish "$home" >/dev/null || fail "publish failed"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "fm-badge fm-badge--warn") | .text] | sort == ["no summary", "short summary", "unlinked ref"]' >/dev/null \
    || fail "the rows did not carry exactly the three warnings: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls | test("fm-badge")) | .text]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__mark") | .text] | index("3 open tasks need text attention") != null' >/dev/null \
    || fail "the list did not count the three flagged open tasks"
  render_task "$board" nosum | warn_texts | jq -e 'length == 1 and (.[0] | test("no summary"))' >/dev/null \
    || fail "the panel of a task with no summary lacks its warning"
  render_task "$board" shortsum | warn_texts | jq -e 'length == 1 and (.[0] | test("5 words"))' >/dev/null \
    || fail "the panel of a task with a short summary lacks its warning"
  render_task "$board" unlinked | warn_texts | jq -e 'length == 1 and (.[0] | test("EXAMPLE-9, !42 with no matching link"))' >/dev/null \
    || fail "the panel of a task with unlinked references lacks its warning: $(render_task "$board" unlinked | warn_texts)"
  render_task "$board" clean | warn_texts | jq -e '. == []' >/dev/null \
    || fail "a clean task got a warning"
  render_task "$board" finished | warn_texts | jq -e '. == []' >/dev/null \
    || fail "a finished task got a warning"
  pass "text warnings flag a missing, short, or unlinked summary on an open task and leave a clean one alone"
}

test_the_ticket_key_warning_uses_the_recap_ticket_setting_only() {
  local home board out
  home=$(ticket_home text-key-setting "$TICKET_URL_TEMPLATE" 'CUSTOM-[0-9]+')
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(jq -c -n --arg long "$LONG_SUMMARY" '{a: {summary: ($long + " CUSTOM-3 and EXAMPLE-9")}}')"
  publish "$home" >/dev/null || fail "publish failed"
  board=$(refresh_board "$home")
  render_task "$board" a | warn_texts | jq -e 'length == 1 and (.[0] | test("names CUSTOM-3 with no matching link"))' >/dev/null \
    || fail "the custom key pattern was not the one used: $(render_task "$board" a | warn_texts)"
  home=$(make_home text-key-none)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(jq -c -n --arg long "$LONG_SUMMARY" '{a: {summary: ($long + " EXAMPLE-9 and !5")}}')"
  publish "$home" >/dev/null || fail "publish without a ticket setting failed"
  board=$(refresh_board "$home")
  render_task "$board" a | warn_texts | jq -e 'length == 1 and (.[0] | test("names !5 with no matching link")) and (.[0] | test("EXAMPLE") | not)' >/dev/null \
    || fail "without a ticket setting a key was checked: $(render_task "$board" a | warn_texts)"
  pass "the ticket key warning uses the recap ticket setting and checks no key without one"
}

# --- problem and options ------------------------------------------------------

# One synthetic ask: a problem and two options, the second without a next step.
ASK_OPTIONS='[{"term":"go-a","means":"Fix the code; clears the backlog.","next":"The worker files a ticket, then builds the fix."},{"term":"go-b","means":"Skip the stuck messages by hand."}]'
ASK_PROBLEM='Synthetic alerts stopped, so nothing reaches the channel until the consumer is unblocked.'

ask_recap() {  # [extra-json-merged-into-the-entry]
  jq -c -n --arg p "$ASK_PROBLEM" --argjson o "$ASK_OPTIONS" --argjson extra "${1:-{\}}" '{a: ({problem: $p, options: $o} + $extra)}'
}

test_problem_and_options_are_stored_in_one_shape_and_derive_the_reply_terms() {
  local home out
  home=$(make_home ask-store)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B"), $(collected c queued "Task C")]"
  write_recap "$home" "$(ask_recap '{"reply_terms":["stale"]}' | jq -c '. + {b: {options: [{term: "only"}]}}')"
  publish "$home" >/dev/null || fail "a publish with a problem and options failed"
  out=$(tail -1 "$(log_of "$home")")
  printf '%s' "$out" | jq -e --arg p "$ASK_PROBLEM" '.revisions.a.problem == $p' >/dev/null || fail "the problem was not stored: $out"
  printf '%s' "$out" | jq -e '.revisions.a.options == [
      {term: "go-a", means: "Fix the code; clears the backlog.", next: "The worker files a ticket, then builds the fix."},
      {term: "go-b", means: "Skip the stuck messages by hand.", next: ""}]' >/dev/null \
    || fail "the options were not stored with means and next in one shape: $out"
  printf '%s' "$out" | jq -e '.revisions.a.reply_terms == ["go-a", "go-b"]' >/dev/null \
    || fail "reply_terms did not follow the options over the stale list sent beside them: $out"
  printf '%s' "$out" | jq -e '.revisions.b.options == [{term: "only", means: "", next: ""}] and .revisions.b.reply_terms == ["only"]' >/dev/null \
    || fail "an option with a term alone was not stored: $out"
  printf '%s' "$out" | jq -e '.revisions.c | (has("problem") or has("options")) | not' >/dev/null \
    || fail "a task with neither field stored one: $out"
  publish "$home" >/dev/null || fail "the republish failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "an identical republish made a revision"
  write_recap "$home" '{"a":{"summary":"later"}}'
  publish "$home" >/dev/null || fail "a publish that omits both fields failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | (.options | length) == 2 and has("problem") and .reply_terms == ["go-a", "go-b"]' >/dev/null \
    || fail "an omitted problem or options did not keep its last value"
  pass "problem and options are stored in one shape, derive reply_terms, and keep their value when omitted"
}

test_an_empty_options_list_and_an_empty_problem_clear_them_and_the_terms_they_made() {
  local home
  home=$(make_home ask-clear)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(ask_recap)"
  publish "$home" >/dev/null || fail "the first publish failed"
  write_recap "$home" '{"a":{"options":[]}}'
  publish "$home" >/dev/null || fail "a publish clearing options failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | (has("options") | not) and .reply_terms == [] and has("problem")' >/dev/null \
    || fail "an empty options list did not clear the options and their terms alone: $(tail -1 "$(log_of "$home")")"
  write_recap "$home" '{"a":{"problem":""}}'
  publish "$home" >/dev/null || fail "a publish clearing the problem failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | has("problem") | not' >/dev/null \
    || fail "an empty problem did not clear it"
  pass "an empty options list and an empty problem clear their fields and the reply terms the options made"
}

test_a_bad_problem_or_option_publishes_nothing_and_names_the_field() {
  local home want task long_problem long_means long_next
  home=$(make_home ask-bad)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the first publish failed"
  long_problem=$(printf 'x%.0s' $(seq 1 601))
  long_means=$(printf 'x%.0s' $(seq 1 301))
  long_next=$(printf 'x%.0s' $(seq 1 201))
  while IFS='|' read -r want task; do
    printf '{"schema":"fm-recap.v1","tasks":{"a":%s}}' "$task" > "$home/recap.json"
    err=$(publish "$home" 2>&1 >/dev/null) && fail "a bad entry published: $task"
    assert_contains "$err" "$want" "the refusal names the task and field for $task"
  done <<BAD
task a: problem must be|{"problem":3}
task a: problem must be|{"problem":"$long_problem"}
task a: context must be|{"context":3}
task a: context must be|{"context":"$long_problem"}
task a: options must be an array|{"options":"go"}
task a: options must hold 6 items or fewer|{"options":[{"term":"1"},{"term":"2"},{"term":"3"},{"term":"4"},{"term":"5"},{"term":"6"},{"term":"7"}]}
task a: options[0] must be an object|{"options":["go"]}
task a: options[1].term must be|{"options":[{"term":"ok"},{"term":""}]}
task a: options[0].term must be|{"options":[{"means":"no term"}]}
task a: options[0].means must be|{"options":[{"term":"ok","means":5}]}
task a: options[0].means must be|{"options":[{"term":"ok","means":"$long_means"}]}
task a: options[0].next must be|{"options":[{"term":"ok","next":"$long_next"}]}
BAD
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 1 ] || fail "a bad problem or option wrote the log"
  pass "a bad problem or option publishes nothing and names the task and field"
}

test_restore_keeps_problem_and_options_and_the_restored_recap_publishes_no_change() {
  local home
  home=$(make_home ask-restore)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(ask_recap)"
  publish "$home" >/dev/null || fail "the first publish failed"
  home_run "$home" "$PUBLISH" restore "$home/restored.json" >/dev/null || fail "restore failed"
  jq -e --arg p "$ASK_PROBLEM" '.tasks.a | .problem == $p and (.options | length) == 2 and .reply_terms == ["go-a", "go-b"]' "$home/restored.json" >/dev/null \
    || fail "restore dropped the problem or the options: $(cat "$home/restored.json")"
  cp "$home/restored.json" "$home/recap.json"
  publish "$home" >/dev/null || fail "publishing the restored recap failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "the restored recap made a revision"
  pass "restore keeps the problem and the options, and the restored recap publishes no change"
}

test_context_is_stored_kept_cleared_and_restored_like_the_problem() {
  local home
  home=$(make_home ctx-store)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(ask_recap '{"context":"Synthetic background the captain needs."}')"
  publish "$home" >/dev/null || fail "a publish with a context failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.context == "Synthetic background the captain needs."' >/dev/null \
    || fail "the context was not stored: $(tail -1 "$(log_of "$home")")"
  write_recap "$home" '{"a":{"summary":"A later edit that leaves the context out."}}'
  publish "$home" >/dev/null || fail "a publish that omits the context failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.context == "Synthetic background the captain needs."' >/dev/null \
    || fail "an omitted context did not keep its last value"
  home_run "$home" "$PUBLISH" restore "$home/restored.json" >/dev/null || fail "restore failed"
  jq -e '.tasks.a.context == "Synthetic background the captain needs."' "$home/restored.json" >/dev/null \
    || fail "restore dropped the context: $(cat "$home/restored.json")"
  write_recap "$home" '{"a":{"context":""}}'
  publish "$home" >/dev/null || fail "a publish clearing the context failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | has("context") | not' >/dev/null \
    || fail "an empty context did not clear it"
  pass "the context is stored, kept when omitted, restored, and cleared by an empty string"
}

# The panel of an ask that is held for the captain, with a problem, a summary, and two options.
ask_panel_home() {  # <name> [extra-json for the revision]
  local home
  home=$(make_home "$1")
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A" "$(jq -c -n --argjson o "$ASK_OPTIONS" --arg p "$ASK_PROBLEM" --argjson extra "${2:-{\}}" '
    {held: true, hold_kind: "captain", waiting: true, hold_reason: "Owning home text.", summary: "The finding in one line.",
     problem: $p, options: $o, reply_terms: ["go-a", "go-b"]} + $extra')")}" > "$(log_of "$home")"
  printf '%s\n' "$home"
}

test_the_panel_shows_problem_then_summary_then_each_option_with_its_meaning_and_next_step() {
  local home board out
  home=$(ask_panel_home ask-panel)
  board=$(refresh_board "$home")
  out=$(render_task "$board" a)
  # The row shows the summary too, so the order is read from the Problem label on.
  printf '%s' "$out" | jq -e --arg p "$ASK_PROBLEM" '[.nodes[] | .text] | (index("Problem")) as $at | .[$at:] as $t
    | [($t | index("Problem")), ($t | index($p)), ($t | index("Finding")), ($t | index("The finding in one line.")), ($t | index("Your call"))]
    | all(. != null) and . == sort' >/dev/null \
    || fail "the panel did not show Problem, the summary, then Your call in that order: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-opt__term") | .text] == ["go-a", "go-b"]' >/dev/null \
    || fail "the call did not list both option terms"
  printf '%s' "$out" | jq -e '[.nodes[] | .text] | (index("Fix the code; clears the backlog.") != null)
    and (index("Next: The worker files a ticket, then builds the fix.") != null)
    and (index("Skip the stuck messages by hand.") != null) and (map(select(startswith("Next: "))) | length == 1)' >/dev/null \
    || fail "the call did not show each meaning and only the next steps that exist"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"check":{"value":"go-a"}},{"submit":{"question":"a"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0].data | .selection == "go-a" and .question == "a")' >/dev/null \
    || fail "picking an option with a meaning did not queue its term: $(printf '%s' "$out" | jq -c .queued)"
  pass "the panel shows the problem, the summary, then each option with its meaning and next step"
}

test_the_panel_shows_problem_then_context_under_their_own_headings_above_the_call_with_no_options_list() {
  local home board out
  home=$(ask_panel_home ask-context '{"context":"Synthetic background for the choice."}')
  board=$(refresh_board "$home")
  out=$(render_task "$board" a)
  printf '%s' "$out" | jq -e --arg p "$ASK_PROBLEM" '[.nodes[] | .text] | (index("Problem")) as $at | .[$at:] as $t
    | [($t | index("Problem")), ($t | index($p)), ($t | index("Context")), ($t | index("Synthetic background for the choice.")), ($t | index("Finding")), ($t | index("Your call"))]
    | all(. != null) and . == sort' >/dev/null \
    || fail "the panel did not show Problem, Context, the summary, then Your call in that order: $(printf '%s' "$out" | all_text)"
  # The options live only in the Your call panel, so no heading or label reads "Options".
  printf '%s' "$out" | jq -e '[.nodes[] | .text] | map(select(test("^options?$"; "i"))) | length == 0' >/dev/null \
    || fail "the panel showed a separate Options list: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-opt__term") | .text] == ["go-a", "go-b"]' >/dev/null \
    || fail "the Your call panel lost its options"
  out=$(render "$board" "[$(fill_filter 'background for')]")
  [ "$(printf '%s' "$out" | shown_tasks)" = '["a"]' ] || fail "the filter box did not match the context"
  pass "the panel shows Problem then Context under their own headings above Your call, with no separate Options list"
}

test_a_context_with_no_problem_shows_only_the_context_heading_and_no_context_shows_none() {
  local home board
  home=$(make_home ctx-only)
  entry 1 '["a","b"]' "{
    \"a\": $(rev a queued "Task A" '{"summary":"The finding in one line.","context":"Synthetic background only."}'),
    \"b\": $(rev b queued "Task B" "$(jq -c -n --arg p "$ASK_PROBLEM" '{summary: "The finding in one line.", problem: $p}')")}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  render_task "$board" a | jq -e '[.nodes[] | .text] | index("Context") != null and index("Problem") == null' >/dev/null \
    || fail "a context with no problem did not show Context alone"
  render_task "$board" b | jq -e '[.nodes[] | .text] | index("Problem") != null and index("Context") == null' >/dev/null \
    || fail "a task with no context showed a Context heading"
  pass "a context with no problem shows only the Context heading, and a task with no context shows none"
}

# --- questions: one radio group per question ----------------------------------

# Two synthetic questions. Q1 recommends B, Q2 recommends nothing.
QUESTIONS='[{"id":"Q1","text":"Which queue drains first?","context":"Synthetic background for the first question.","recommended":"B",
  "options":[{"term":"A","means":"Drain the old queue.","next":"The worker starts."},{"term":"B","means":"Drain the new queue."}]},
 {"id":"Q2","text":"When should it run?","context":"Synthetic background for the second question.",
  "options":[{"term":"A","means":"Run it now."},{"term":"B","means":"Run it tonight."}]}]'

questions_home() {  # <name> [extra-json for the revision]
  local home
  home=$(make_home "$1")
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A" "$(jq -c -n --argjson q "$QUESTIONS" --arg p "$ASK_PROBLEM" --argjson extra "${2:-{\}}" '
    {held: true, hold_kind: "captain", waiting: true, summary: "The finding in one line.", problem: $p, questions: $q} + $extra')")}" > "$(log_of "$home")"
  printf '%s\n' "$home"
}

test_a_question_without_context_or_an_option_without_means_refuses_the_publish_and_names_the_item_and_question() {
  local home err status=0
  home=$(make_home questions-bad)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(jq -c -n --argjson q "$QUESTIONS" '{a: {questions: ($q | .[1].context = "")}}')"
  err=$(publish "$home" 2>&1 >/dev/null) || status=$?
  [ "$status" != 0 ] || fail "a question with no context was published"
  assert_contains "$err" "task a: question Q2.context is missing" "the refusal names the item and the question"
  case "$err" in *"question Q1"*) fail "the passing question was named: $err" ;; esac
  write_recap "$home" "$(jq -c -n --argjson q "$QUESTIONS" '{a: {questions: ($q | .[0].options[1].means = "  ")}}')"
  status=0
  err=$(publish "$home" 2>&1 >/dev/null) || status=$?
  [ "$status" != 0 ] || fail "an option with no means was published"
  assert_contains "$err" "task a: question Q1.options[1].means is missing" "the refusal names the item, the question, and the option"
  write_recap "$home" "$(jq -c -n --argjson q "$QUESTIONS" '{a: {questions: ($q | .[0].recommended = "Z")}}')"
  status=0
  err=$(publish "$home" 2>&1 >/dev/null) || status=$?
  [ "$status" != 0 ] || fail "a recommended term outside the options was published"
  assert_contains "$err" "task a: question Q1.recommended must be the term of one of its options" "the unknown recommended term is named"
  [ ! -s "$(log_of "$home")" ] || fail "a refused publish wrote the log"
  pass "a question with no context, an option with no means, or an unknown recommended term refuses the publish naming the item and question"
}

test_questions_are_stored_in_one_shape_kept_when_omitted_cleared_and_restored() {
  local home out
  home=$(make_home questions-store)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "$(jq -c -n --argjson q "$QUESTIONS" '{a: {questions: $q}}')"
  publish "$home" >/dev/null || fail "a publish with questions failed"
  out=$(tail -1 "$(log_of "$home")")
  printf '%s' "$out" | jq -e '.revisions.a.questions | length == 2 and .[0].recommended == "B" and (.[1] | has("recommended") | not)
    and .[0].options[1].next == "" and .[0].options[0].next == "The worker starts."' >/dev/null \
    || fail "the questions were not stored in one shape: $out"
  printf '%s' "$out" | jq -e '.revisions.a | (has("options") | not) and .reply_terms == []' >/dev/null \
    || fail "questions touched options or reply_terms: $out"
  write_recap "$home" '{"a":{"summary":"A later edit that leaves the questions out."}}'
  publish "$home" >/dev/null || fail "a publish that omits the questions failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.questions | length == 2' >/dev/null || fail "an omitted questions list lost its value"
  home_run "$home" "$PUBLISH" restore "$home/restored.json" >/dev/null || fail "restore failed"
  jq -e '.tasks.a.questions | length == 2' "$home/restored.json" >/dev/null || fail "restore dropped the questions"
  write_recap "$home" '{"a":{"questions":[]}}'
  publish "$home" >/dev/null || fail "a publish clearing the questions failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a | has("questions") | not' >/dev/null || fail "an empty list did not clear the questions"
  pass "questions are stored in one shape, kept when omitted, restored, and cleared by an empty list"
}

test_the_panel_shows_one_radio_group_per_question_with_its_text_context_and_options() {
  local home board out
  home=$(questions_home questions-panel)
  board=$(refresh_board "$home")
  out=$(render_task "$board" a)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-q__text") | .text] == ["Q1 - Which queue drains first?", "Q2 - When should it run?"]' >/dev/null \
    || fail "the panel did not list one legend per question: $(printf '%s' "$out" | all_text)"
  printf '%s' "$out" | jq -e '[.nodes[] | .text] | (index("Synthetic background for the first question.") != null)
    and (index("Synthetic background for the second question.") != null)' >/dev/null \
    || fail "a question lost its context"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "input" and (.value | test("^Q[12] "))) | .value] == ["Q1 A", "Q1 B", "Q2 A", "Q2 B"]' >/dev/null \
    || fail "the radios are not one group per question: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.tag == "input") | .value]')"
  printf '%s' "$out" | jq -e '[.nodes[] | .text] | (index("Drain the old queue.") != null) and (index("Run it tonight.") != null)' >/dev/null \
    || fail "an option lost its meaning"
  pass "the panel shows one radio group per question with its text, context, and own options"
}

test_one_queued_answer_holds_the_pick_per_question_plus_free_text_and_the_recommendation_is_preselected() {
  local home board out
  home=$(questions_home questions-answer)
  board=$(refresh_board "$home")
  # Q1 recommends B, so submitting with only Q2 picked still carries Q1 B.
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"check":{"value":"Q2 A"}},{"submit":{"question":"a"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0].data | .selection == "Q1 B, Q2 A" and .question == "a" and .note == "")' >/dev/null \
    || fail "the recommended pick was not pre-selected: $(printf '%s' "$out" | jq -c .queued)"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"check":{"value":"Q1 A"}},{"check":{"value":"Q2 B"}},{"fill":{"name":"note","value":"also do the cleanup"}},{"submit":{"question":"a"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0].data | .selection == "Q1 A, Q2 B" and .note == "also do the cleanup")' >/dev/null \
    || fail "the answer did not hold one pick per question plus the free text: $(printf '%s' "$out" | jq -c .queued)"
  pass "one queued answer holds the pick per question plus free text, and the recommended option is pre-selected"
}

test_an_item_without_questions_keeps_the_flat_option_list_and_its_answer_shape() {
  local home board out
  home=$(ask_panel_home no-questions)
  board=$(refresh_board "$home")
  out=$(render_task "$board" a)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-q__text")] | length == 0' >/dev/null \
    || fail "an item with no questions showed a question group"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"check":{"value":"go-b"}},{"submit":{"question":"a"}}]')
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0].data | .selection == "go-b")' >/dev/null \
    || fail "the flat answer shape changed: $(printf '%s' "$out" | jq -c .queued)"
  pass "an item without questions keeps the flat option list and its answer shape"
}

test_a_waiting_item_with_questions_counts_as_having_options_under_the_strict_rule() {
  local home
  home=$(make_home questions-strict)
  mkdir -p "$home/config"
  : > "$home/config/board-item-rule-strict"
  write_collect "$home" "[$(collected w queued "Task W" '{"waiting":true}')]"
  jq -c -n --arg t "$STRICT_TEXT" --argjson q "$QUESTIONS" '{schema: "fm-recap.v1", tasks: {w: {problem: $t, context: $t, questions: $q}}}' > "$home/recap.json"
  publish "$home" >/dev/null || fail "a waiting item with questions was refused under the strict rule"
  pass "a waiting item with questions counts as having options under the strict rule"
}

# --- the strict board rule ----------------------------------------------------

STRICT_TEXT='A synthetic sentence that is comfortably longer than forty characters.'
STRICT_OPTS='[{"term":"go","means":"Do it now.","next":"The worker starts."}]'

# One open item that satisfies the rule, one that waits with no options and a thin
# problem, one that is done and empty, and one that carries local paths.
strict_home() {  # <name>
  local home
  home=$(make_home "$1")
  write_collect "$home" "[$(collected a queued "Task A"), $(collected w queued "Task W" '{"waiting":true}'), $(collected d "done" "Task D"), $(collected p queued "Task P")]"
  jq -c -n --arg t "$STRICT_TEXT" --argjson o "$STRICT_OPTS" '{
    a: {problem: $t, context: $t},
    w: {problem: "too short", options: [{term: "go", means: "", next: "n"}]},
    d: {},
    p: {problem: ($t + " See /Users/someone/file.md"), context: ($t + " Also ~/notes/x.txt"), summary: ("Summary at /Users/someone/x " + $t)}}' > "$home/recap-full.json"
  jq -c '{schema: "fm-recap.v1", tasks: .}' "$home/recap-full.json" > "$home/recap.json"
  printf '%s\n' "$home"
}

test_the_strict_rule_is_off_by_default_and_the_dry_run_lists_every_failing_open_item() {
  local home out status=0
  home=$(strict_home strict-off)
  publish "$home" >/dev/null || fail "an unswitched strict rule refused a publish"
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 1 ] || fail "the publish did not append one iteration"
  out=$(home_run "$home" "$PUBLISH" check "$home/recap.json") || status=$?
  [ "$status" = 1 ] || fail "the dry run did not exit 1 on failing items (exit $status): $out"
  assert_contains "$out" "strict board rule: off" "the dry run states that the rule is off"
  case "$out" in *"task a:"*) fail "a clean item was listed: $out" ;; esac
  assert_contains "$out" "task w: problem holds 9 characters, the floor is 40" "the thin problem is named"
  assert_contains "$out" "task w: context is missing" "the missing context is named"
  assert_contains "$out" "task w: options[0].means is missing" "the option without a meaning is named"
  assert_contains "$out" "task p: problem holds the local path /Users/someone/file.md" "the problem path is named"
  assert_contains "$out" "task p: context holds the local path ~/notes/x.txt" "the context path is named"
  assert_contains "$out" "task p: summary holds the local path /Users/someone/x" "the summary path is named"
  case "$out" in *"task d:"*) fail "a done item was listed: $out" ;; esac
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 1 ] || fail "the dry run appended an iteration"
  pass "the strict rule is off by default, and the dry run lists every failing open item and skips a done one"
}

test_a_switched_on_strict_rule_refuses_the_publish_whole_naming_each_item_and_field() {
  local home err status=0
  home=$(strict_home strict-on)
  mkdir -p "$home/config"
  : > "$home/config/board-item-rule-strict"
  err=$(publish "$home" 2>&1 >/dev/null) || status=$?
  [ "$status" = 1 ] || fail "the publish was not refused (exit $status)"
  assert_contains "$err" "task w: problem holds 9 characters, the floor is 40" "the refusal names the thin problem"
  assert_contains "$err" "task w: context is missing" "the refusal names the missing context"
  assert_contains "$err" "task p: problem holds the local path /Users/someone/file.md" "the refusal names the path"
  case "$err" in *"task a:"*|*"task d:"*) fail "a passing or done item was named: $err" ;; esac
  assert_contains "$err" "nothing was published" "the refusal says nothing was published"
  [ ! -s "$(log_of "$home")" ] || fail "a refused publish wrote the log"
  home_run "$home" "$PUBLISH" check --enforce "$home/recap.json" >/dev/null && fail "check --enforce passed while items fail"
  pass "a switched on strict rule refuses the publish whole and names each failing item and field"
}

test_a_waiting_item_needs_one_to_six_complete_options_and_a_clean_board_publishes_under_the_rule() {
  local home err status=0
  home=$(make_home strict-clean)
  mkdir -p "$home/config"
  : > "$home/config/board-item-rule-strict"
  write_collect "$home" "[$(collected w queued "Task W" '{"waiting":true}'), $(collected u queued "Task U")]"
  jq -c -n --arg t "$STRICT_TEXT" '{schema: "fm-recap.v1", tasks: {w: {problem: $t, context: $t}, u: {problem: $t, context: $t, summary: "https://example.test/Users/x is a URL and not a path"}}}' > "$home/recap.json"
  err=$(publish "$home" 2>&1 >/dev/null) || status=$?
  [ "$status" = 1 ] || fail "a waiting item with no options was published"
  assert_contains "$err" "task w: options are missing" "the waiting item is named"
  case "$err" in *"task u:"*) fail "an item with a URL holding /Users/ was flagged: $err" ;; esac
  jq -c -n --arg t "$STRICT_TEXT" --argjson o "$STRICT_OPTS" '{schema: "fm-recap.v1", tasks: {w: {problem: $t, context: $t, options: $o}, u: {problem: $t, context: $t}}}' > "$home/recap.json"
  publish "$home" >/dev/null || fail "a clean board was refused under the strict rule"
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 1 ] || fail "the clean publish did not append one iteration"
  pass "a waiting item needs complete options, a URL is not a path, and a clean board publishes under the rule"
}

test_the_enforcing_check_warns_for_a_task_with_no_entry_and_still_refuses_a_failing_entry() {
  local home out err status=0
  home=$(strict_home enforce-warn)
  mkdir -p "$home/config"
  : > "$home/config/board-item-rule-strict"
  # Task n is open and has no entry at all, and task a is clean.
  write_collect "$home" "[$(collected a queued "Task A"), $(collected n queued "Task N")]"
  write_recap "$home" "$(jq -c -n --arg t "$STRICT_TEXT" '{a: {problem: $t, context: $t}}')"
  err=$(home_run "$home" "$PUBLISH" check --enforce "$home/recap.json" 2>&1 >/dev/null) || fail "check --enforce refused a task that has no entry"
  assert_contains "$err" "warning: task n: problem is missing" "the task with no entry is named as a warning"
  assert_contains "$err" "warning: task n: context is missing" "its missing context is warned about too"
  case "$err" in *"task a:"*) fail "a clean item was warned about: $err" ;; esac
  # A failing item that has an entry is still refused, and the entry-less task is not listed as a failure.
  write_collect "$home" "[$(collected a queued "Task A"), $(collected n queued "Task N"), $(collected w queued "Task W")]"
  write_recap "$home" "$(jq -c -n --arg t "$STRICT_TEXT" '{a: {problem: $t, context: $t}, w: {problem: "too short"}}')"
  out=$(home_run "$home" "$PUBLISH" check --enforce "$home/recap.json" 2>/dev/null) || status=$?
  [ "$status" = 1 ] || fail "check --enforce passed while an item with an entry fails (exit $status)"
  assert_contains "$out" "task w: problem holds 9 characters, the floor is 40" "the failing item with an entry is refused"
  case "$out" in *"task n:"*) fail "the task with no entry was listed as a failure: $out" ;; esac
  # The dry run keeps judging every open task, with or without an entry.
  out=$(home_run "$home" "$PUBLISH" check "$home/recap.json" 2>&1) || true
  assert_contains "$out" "task n: problem is missing" "the dry run still lists the task with no entry"
  pass "the enforcing check warns for an open task with no entry and still refuses a failing item that has one"
}

test_two_new_items_are_created_in_two_calls_and_the_last_publish_passes() {
  local home out err publish_err status=0
  home=$(make_home two-new)
  mkdir -p "$home/config"
  : > "$home/config/board-item-rule-strict"
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" '{}'
  item() { FM_RECAP_CONTEXT_GATE=on home_run "$home" "$ROOT/bin/fm-board-item.sh" "$home/recap.json" "$@"; }
  # A thin item is still refused, so the file keeps no half-made entry.
  item --new a --theme T --problem short --context short --no-publish >/dev/null 2>&1 && fail "a thin new item was created"
  [ "$(jq -c .tasks "$home/recap.json")" = '{}' ] || fail "a refused item changed the file"
  err=$(item --new a --theme T --problem "$STRICT_TEXT" --context "$STRICT_TEXT" --no-publish 2>&1 >/dev/null) \
    || fail "the first new item was refused because task b has no entry: $err"
  assert_contains "$err" "warning: task b: problem is missing" "the first call names the task that has no entry"
  [ ! -s "$(log_of "$home")" ] || fail "the first call published"
  # Publish stays closed to the task with no entry, so it never reaches the board without its problem and context.
  publish_err=$(FM_RECAP_CONTEXT_GATE=on publish "$home" 2>&1 >/dev/null) && fail "a publish passed with a task that has no entry"
  assert_contains "$publish_err" "task b:" "the refused publish names task b"
  [ ! -s "$(log_of "$home")" ] || fail "the refused publish wrote the log"
  out=$(item --new b --theme T --problem "$STRICT_TEXT" --context "$STRICT_TEXT" 2>&1) || status=$?
  [ "$status" = 0 ] || fail "the second new item or its publish failed (exit $status): $out"
  assert_contains "$out" "changed: T" "the last call publishes both items"
  [ "$(wc -l < "$(log_of "$home")" | tr -d ' ')" = 1 ] || fail "the last call did not append one iteration"
  [ "$(jq -c '.tasks | keys' "$home/recap.json")" = '["a","b"]' ] || fail "the file lacks one of the two items"
  pass "two new items are created in two calls and the last call publishes under the strict rule"
}

test_the_hold_reason_is_closed_by_default_and_opens_on_request() {
  local home board out
  home=$(ask_panel_home ask-hold-reason)
  board=$(refresh_board "$home")
  out=$(render_task "$board" a)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text == "Owning home text.") | .hidden] == [true]' >/dev/null \
    || fail "the hold reason was not shown closed, exactly once: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.text == "Owning home text.")]')"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}},{"click":{"text":"Show hold reason"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.text == "Owning home text.") | .hidden] == [false]
    and ([.nodes[] | .text] | index("Hide hold reason") != null)' >/dev/null \
    || fail "the hold reason did not open on request"
  pass "the hold reason is closed by default and opens on request"
}

test_an_ask_that_is_not_held_still_shows_its_call_and_a_task_with_no_ask_shows_none() {
  local home board out
  home=$(make_home ask-not-held)
  entry 1 '["b","c"]' "{
    \"b\": $(rev b queued "Task B" "$(jq -c -n --argjson o "$ASK_OPTIONS" --arg p "$ASK_PROBLEM" '{summary: "Short finding.", problem: $p, options: $o, reply_terms: ["go-a", "go-b"]}')"),
    \"c\": $(rev c queued "Task C" '{"summary":"No ask here."}')}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render_task "$board" b)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("Your call") != null' >/dev/null \
    || fail "an ask that is not held lost its call"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "form") | .attrs["data-lavish-question"]] | index("b") != null' >/dev/null \
    || fail "an ask that is not held lost its answer form"
  printf '%s' "$out" | warn_texts | jq -e 'length == 1 and (.[0] | test("asks but not held")) and (.[0] | test("fm-captain-hold.sh"))' >/dev/null \
    || fail "an ask that is not held did not carry exactly the held warning: $(printf '%s' "$out" | warn_texts)"
  render_task "$board" c | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("Your call") == null' >/dev/null \
    || fail "a task with no ask and no hold got a call"
  pass "an ask that is not held still shows its call with a warning, and a task with no ask shows none"
}

test_the_ask_warnings_flag_each_gap_and_leave_a_complete_ask_alone() {
  local home board out ok_hold opts_gap
  home=$(ticket_home ask-warnings "$TICKET_URL_TEMPLATE")
  ok_hold='"held":true,"hold_kind":"captain","waiting":true'
  opts_gap='[{"term":"go-a","means":"Does a thing.","next":""},{"term":"go-b","means":"","next":""}]'
  entry 1 '["noprob","nomean","notheld","nocall","good","doneask","refs","short"]' "{
    \"noprob\": $(rev noprob queued "Task noprob" "$(jq -c -n --argjson o "$ASK_OPTIONS" --arg s "$LONG_SUMMARY" "{$ok_hold, summary: \$s, options: \$o, reply_terms: [\"go-a\", \"go-b\"]}")"),
    \"nomean\": $(rev nomean queued "Task nomean" "$(jq -c -n --argjson o "$opts_gap" --arg p "$ASK_PROBLEM" --arg s "$LONG_SUMMARY" "{$ok_hold, summary: \$s, problem: \$p, options: \$o, reply_terms: [\"go-a\", \"go-b\"]}")"),
    \"notheld\": $(rev notheld queued "Task notheld" "$(jq -c -n --argjson o "$ASK_OPTIONS" --arg p "$ASK_PROBLEM" --arg s "$LONG_SUMMARY" '{summary: $s, problem: $p, options: $o, reply_terms: ["go-a", "go-b"]}')"),
    \"nocall\": $(rev nocall queued "Task nocall" "$(jq -c -n --arg s "$LONG_SUMMARY" "{$ok_hold, summary: \$s}")"),
    \"good\": $(rev good queued "Task good" "$(jq -c -n --argjson o "$ASK_OPTIONS" --arg p "$ASK_PROBLEM" "{$ok_hold, summary: \"Three word finding.\", problem: \$p, options: \$o, reply_terms: [\"go-a\", \"go-b\"]}")"),
    \"doneask\": $(rev doneask "done" "Task doneask" '{"summary":"x","reply_terms":["go"]}'),
    \"refs\": $(rev refs queued "Task refs" "$(jq -c -n --arg s "$LONG_SUMMARY" "{$ok_hold, summary: \$s, problem: \"See !77 for the cause.\", options: [{term: \"go-a\", means: \"Close !78.\", next: \"\"}], reply_terms: [\"go-a\"]}")"),
    \"short\": $(rev short queued "Task short" "$(jq -c -n --argjson o "$ASK_OPTIONS" "{$ok_hold, summary: \"Short.\", options: \$o, reply_terms: [\"go-a\", \"go-b\"]}")")}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  render_task "$board" noprob | warn_texts | jq -e 'length == 1 and (.[0] | test("no problem"))' >/dev/null \
    || fail "an ask with no problem did not carry exactly that warning: $(render_task "$board" noprob | warn_texts)"
  render_task "$board" nomean | warn_texts | jq -e 'length == 1 and (.[0] | test("option without meaning")) and (.[0] | test("go-b")) and (.[0] | test("go-a") | not)' >/dev/null \
    || fail "an option with no meaning was not named alone: $(render_task "$board" nomean | warn_texts)"
  render_task "$board" notheld | warn_texts | jq -e 'length == 1 and (.[0] | test("asks but not held"))' >/dev/null \
    || fail "an ask that is not held did not carry that warning: $(render_task "$board" notheld | warn_texts)"
  render_task "$board" nocall | warn_texts | jq -e 'length == 1 and (.[0] | test("held with no call"))' >/dev/null \
    || fail "a held task with no call did not carry that warning: $(render_task "$board" nocall | warn_texts)"
  render_task "$board" good | warn_texts | jq -e '. == []' >/dev/null \
    || fail "a complete ask with a three-word summary got a warning: $(render_task "$board" good | warn_texts)"
  render_task "$board" doneask | warn_texts | jq -e '. == []' >/dev/null \
    || fail "a finished ask got a warning"
  render_task "$board" refs | warn_texts | jq -e 'length == 1 and (.[0] | test("names !77, !78 with no matching link"))' >/dev/null \
    || fail "a reference in the problem or an option meaning was not checked: $(render_task "$board" refs | warn_texts)"
  render_task "$board" short | warn_texts | jq -e 'length == 2 and (map(test("short summary")) | any) and (map(test("no problem")) | any)' >/dev/null \
    || fail "an ask with no problem kept its short summary waiver: $(render_task "$board" short | warn_texts)"
  out=$(render "$board")
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "fm-badge fm-badge--warn") | .text] | map(select(. != "waiting on you")) | unique
    == ["asks but not held", "held with no call", "no problem", "option without meaning", "short summary", "unlinked ref"]' >/dev/null \
    || fail "the rows did not carry the new warnings: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls | test("fm-badge")) | .text]')"
  pass "the ask warnings flag each gap on the row and the panel and leave a complete ask alone"
}

test_a_changed_problem_or_option_list_reads_as_text_in_the_history() {
  local home board out
  home=$(make_home ask-history)
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A")}" > "$(log_of "$home")"
  entry 2 '["a"]' "{\"a\": $(rev a queued "Task A" "$(jq -c -n --argjson o "$ASK_OPTIONS" --arg p "$ASK_PROBLEM" '{problem: $p, options: $o, reply_terms: ["go-a", "go-b"]}')")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render_task "$board" a)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-change") | .text] | (any(test("^problem: \\(empty\\) -> Synthetic alerts")))
    and (any(test("^options: \\(empty\\) -> term: go-a, means: Fix the code"))) and (map(select(startswith("problem") or startswith("options")) | select(test("[{}\\[\\]\"]"))) | length == 0)' >/dev/null \
    || fail "the history did not show the new fields as readable text: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-change") | .text]')"
  pass "a changed problem or option list reads as text in the history"
}

test_rows_show_link_chips_and_the_panel_shows_a_references_section() {
  local home board out
  home=$(make_home links-render)
  entry 1 '["a","b"]' "{
    \"a\": $(rev a queued "Task A" "{\"links\": $LINKS_FIXTURE}"),
    \"b\": $(rev b queued "Task B")}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the board errored: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlink") | .text] == ["EXAMPLE-1", "!7001", "!7002"]' >/dev/null \
    || fail "the row did not carry one chip per link: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-xlink") | .text]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlinks")] | length == 1' >/dev/null \
    || fail "a task without links got a chip strip"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3")] | length == 0' >/dev/null || fail "the panel was open on load"
  printf '%s' "$out" | link_anchors | jq -e 'length == 3 and all(.[]; .attrs.target == "_blank" and .attrs.rel == "noopener noreferrer")' >/dev/null \
    || fail "a chip lacked target or rel: $(printf '%s' "$out" | link_anchors)"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "fm-badge fm-badge--neutral" or .cls == "fm-badge fm-badge--info") | .text] | all(. != "open" and . != "merged" and . != "closed")' >/dev/null \
    || fail "an MR chip got a state badge"
  # The chip is not part of the row button, so a chip click leaves the panel closed.
  out=$(render "$board" '[{"click":{"text":"EXAMPLE-1"}}]')
  printf '%s' "$out" | jq -e '.error == "" and ([.nodes[] | select(.tag == "h3")] | length == 0)' >/dev/null \
    || fail "a chip click opened the panel or errored: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls | test("rb-row$")) | .tag] | all(. == "button")' >/dev/null \
    || fail "a task row stopped being a button"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("References") != null' >/dev/null \
    || fail "the panel has no References section"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__mark") | .text] | (index("Tickets") != null and index("MRs") != null)' >/dev/null \
    || fail "the panel did not show both groups"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlinkitem") | .text] == ["EXAMPLE-1Synthetic ticket title", "!7001Synthetic MR description", "!7002"]' >/dev/null \
    || fail "the panel items were not code then text: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-xlinkitem") | .text]')"
  printf '%s' "$out" | link_anchors | jq -e '[.[] | select(.cls == "")] | length == 3 and all(.[]; .attrs.target == "_blank" and .attrs.rel == "noopener noreferrer")' >/dev/null \
    || fail "a panel link lacked target or rel"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("References") == null' >/dev/null \
    || fail "a task without links got the section"
  pass "rows carry linked chips, the panel has a References section, and a task without links renders as before"
}

test_a_task_with_only_one_link_kind_shows_only_that_group() {
  local home board out
  home=$(make_home links-one-kind)
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A" '{"links":[{"kind":"mr","code":"!7003","url":"https://example.invalid/mr/7003","text":"Only an MR"}]}')}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__mark") | .text] | (index("MRs") != null and index("Tickets") == null)' >/dev/null \
    || fail "the panel showed an empty or missing group"
  pass "a panel group is omitted when it has no links"
}

test_link_values_are_escaped_and_an_unsafe_url_never_becomes_a_link() {
  local home board out
  home=$(make_home links-hostile)
  entry 1 '["a"]' "{\"a\": $(rev a queued "Task A" '{"links":[
    {"kind":"ticket","code":"<img src=x onerror=alert(1)>","url":"https://example.invalid/browse/X\"onmouseover=\"alert(1)","text":"<script>alert(2)</script>"},
    {"kind":"ticket","code":"EVIL-1","url":"javascript:alert(3)","text":"bad scheme"},
    {"kind":"mr","code":"EVIL-2","url":"data:text/html,x","text":"bad scheme"},
    {"kind":"epic","code":"EVIL-3","url":"https://example.invalid/e","text":"bad kind"}]}')}" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "hostile link values broke the page: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "img" or .tag == "script")] | length == 0' >/dev/null \
    || fail "a link value became markup"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlink") | .text] == ["<img src=x onerror=alert(1)>"]' >/dev/null \
    || fail "the hostile code was not kept as plain text or an unsafe entry stayed: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-xlink") | .text]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "a") | .attrs.href // ""] | all(startswith("http://") or startswith("https://") or . == "")' >/dev/null \
    || fail "a non-http link got an href"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "a" and .attrs.href != null)] | all(.attrs.target == "_blank" and (.attrs.rel | test("noopener")) and (.attrs.rel | test("noreferrer")))' >/dev/null \
    || fail "a link lacked target or rel"
  pass "link values render as plain text and only http(s) urls of a valid kind become links"
}

test_links_appear_after_a_poll_without_losing_scroll_panel_or_focus() {
  local home board dir out acts new="$TMP_ROOT/links-poll-new.js"
  home=$(make_home links-poll)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  dir=${board%/*}
  cp "$dir/bearings-board.data.js" "$TMP_ROOT/links-poll-old.js"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "{\"theme\":\"LW\",\"summary\":\"A two\",\"links\":$LINKS_FIXTURE}")}" >> "$(log_of "$home")"
  refresh_board "$home" >/dev/null
  cp "$dir/bearings-board.data.js" "$new"
  cp "$TMP_ROOT/links-poll-old.js" "$dir/bearings-board.data.js"
  acts="[{\"scroll\":240},{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},{\"panelscroll\":300},{\"poll\":{\"file\":\"$new\"}}]"
  out=$(render "$board" "$acts")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the poll errored: $out"
  [ "$(printf '%s' "$out" | label_of)" = "Iteration 3 of 4" ] || fail "the poll did not load the new data"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlink")] | length == 0' >/dev/null \
    || fail "links showed on an iteration that has none"
  [ "$(printf '%s' "$out" | jq '.scrolledTo')" = 240 ] || fail "the poll lost the page scroll"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-drawer__body") | .scrollTop] == [300]' >/dev/null || fail "the poll lost the panel scroll"
  printf '%s' "$out" | jq -e '.focused.attrs["data-close"] == "1"' >/dev/null || fail "the poll lost focus"
  # Viewing the new iteration in the same page, with no reload, shows the links in the row and the open panel.
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},{\"poll\":{\"file\":\"$new\"}},{\"click\":{\"attr\":\"data-new-iteration\",\"value\":\"4\"}}]")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the redraw errored: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlink") | .text] == ["EXAMPLE-1", "!7001", "!7002"]' >/dev/null \
    || fail "the chips did not appear after the poll"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("References") != null' >/dev/null \
    || fail "the open panel did not gain the section after the poll"
  pass "links appear after a poll in the row and the open panel, keeping scroll, panel and focus"
}

# --- report links -------------------------------------------------------------

test_a_report_link_needs_no_url_but_a_given_url_must_be_http() {
  local home bad
  home=$(make_home report-link-valid)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a":{"links":[{"kind":"report","code":"data/synthetic-task/report.md"}]}}'
  publish "$home" >/dev/null || fail "a report link with no url did not publish"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.links == [{"kind":"report","code":"data/synthetic-task/report.md"}]' >/dev/null \
    || fail "the report link was not stored as sent: $(tail -1 "$(log_of "$home")")"
  home=$(make_home report-link-invalid)
  write_collect "$home" "[$(collected a queued "Task A")]"
  while IFS= read -r bad; do
    jq -c -n --argjson l "$bad" '{schema: "fm-recap.v1", tasks: {a: {links: $l}}}' > "$home/recap.json"
    publish "$home" >/dev/null 2>&1 && fail "a bad report link published: $bad"
  done <<'JSON'
[{"kind":"report","code":""}]
[{"kind":"report"}]
[{"kind":"report","code":"data/x/report.md","url":"javascript:alert(1)"}]
[{"kind":"report","code":"data/x/report.md","url":7}]
[{"kind":"report","code":"data/x/report.md","text":7}]
JSON
  [ ! -e "$(log_of "$home")" ] || fail "a bad report link wrote the log"
  pass "a report link needs no url, and a given url must still be http(s)"
}

test_a_report_link_shows_as_its_own_references_group_with_no_row_chip() {
  local home board out
  home=$(make_home report-link-render)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" '{"a":{"links":[
    {"kind":"mr","code":"!7001","url":"https://example.invalid/mr/7001"},
    {"kind":"report","code":"data/synthetic-task/report.md"}]},
    "b":{"links":[{"kind":"report","code":"data/other-task/report.md","url":"https://example.invalid/r/2"}]}}'
  publish "$home" >/dev/null || fail "publish failed"
  board=$(refresh_board "$home")
  out=$(render "$board")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the board errored: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlink") | .text] == ["!7001"]' >/dev/null \
    || fail "a report became a row chip: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-xlink") | .text]')"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] | index("References") != null' >/dev/null \
    || fail "the panel has no References section"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__mark") | .text] | (index("MRs") != null and index("Reports") != null)' >/dev/null \
    || fail "the panel did not show the MRs and Reports groups"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-xlinkitem") | .text] | index("data/synthetic-task/report.md") != null' >/dev/null \
    || fail "the report path is not in the panel: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-xlinkitem") | .text]')"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "a" and .text == "data/synthetic-task/report.md")] | length == 0' >/dev/null \
    || fail "a report with no url became a hyperlink"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "a" and .text == "data/other-task/report.md" and .attrs.href == "https://example.invalid/r/2")] | length == 1' >/dev/null \
    || fail "a report with an http url did not become a link"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-row__mark") | .text] | (index("Reports") != null and index("MRs") == null)' >/dev/null \
    || fail "the panel of a report-only task showed another group"
  pass "a report link is its own References group, a plain path without a url, and never a row chip"
}

test_a_report_line_in_the_summary_becomes_a_report_link_and_leaves_the_summary() {
  local home
  home=$(make_home report-lift)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B"), $(collected c queued "Task C")]"
  write_recap "$home" "$(jq -c -n '{
    a: {summary: "Findings are ready.\nReport: data/synthetic-task/report.md\nNext step is a decision.",
        links: [{kind: "mr", code: "!7001", url: "https://example.invalid/mr/7001"}]},
    b: {summary: "Inline mention, Report: data/x/report.md stays put."},
    c: {summary: ("Trailing line.\nReport: data/" + ("x" * 70) + "/report.md")}}')"
  publish "$home" >/dev/null || fail "publish failed"
  tail -1 "$(log_of "$home")" | jq -e '
    .revisions.a.summary == "Findings are ready.\nNext step is a decision."
    and ([.revisions.a.links[] | [.kind, .code]] == [["mr","!7001"],["report","data/synthetic-task/report.md"]])
    and (.revisions.b.summary == "Inline mention, Report: data/x/report.md stays put." and (.revisions.b | has("links") | not))' >/dev/null \
    || fail "the report line was not lifted from a or was lifted from b: $(tail -1 "$(log_of "$home")")"
  tail -1 "$(log_of "$home")" | jq -e '(.revisions.c.summary | test("Report: data/")) and (.revisions.c | has("links") | not)' >/dev/null \
    || fail "a path over 64 characters was lifted instead of kept in the summary"
  publish "$home" >/dev/null || fail "the republish failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null \
    || fail "a republish of the same recap made a revision: $(tail -1 "$(log_of "$home")")"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the publish without a recap entry failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null \
    || fail "a recap without the task made a revision: $(tail -1 "$(log_of "$home")")"
  pass "a Report: line in the summary becomes a report link, leaves the summary, and republishes without a new revision"
}

test_a_report_line_does_not_duplicate_an_explicit_report_link_and_goes_before_derived_chips() {
  local home
  home=$(ticket_home report-lift-order "$TICKET_URL_TEMPLATE")
  write_collect "$home" "[$(collected a queued "EXAMPLE-12 Task A"), $(collected b queued "Task B")]"
  write_recap "$home" '{
    "a":{"summary":"Body.\nReport: data/synthetic-task/report.md"},
    "b":{"summary":"Body.\nReport: data/synthetic-task/report.md","links":[{"kind":"report","code":"data/synthetic-task/report.md","text":"Findings"}]}}'
  publish "$home" >/dev/null || fail "publish failed"
  tail -1 "$(log_of "$home")" | jq -e '
    ([.revisions.a.links[].kind] == ["report","ticket"])
    and (.revisions.b.links == [{"kind":"report","code":"data/synthetic-task/report.md","text":"Findings"}])
    and (.revisions.b.summary == "Body.")' >/dev/null \
    || fail "the lifted link was duplicated or misplaced: $(tail -1 "$(log_of "$home")")"
  pass "a lifted report link is not duplicated when explicit and sits before derived ticket chips"
}

# --- report links open over the board server -------------------------------------

# The links of the board data a publish wrote, as the page loads them.
board_links() {  # <home>
  board_payload "$1/.lavish/bearings-board.html" | jq -c '[.. | objects | select(.kind? == "report")]'
}

report_copies() {  # <home>
  find "$1/.lavish/reports" -type f 2>/dev/null | wc -l | tr -d ' '
}

test_a_report_inside_data_is_copied_beside_the_board_and_linked() {
  local home board out file
  home=$(make_home report-serve)
  mkdir -p "$home/data/synthetic-task"
  printf '# Synthetic report\n\nbody line\n' > "$home/data/synthetic-task/report.md"
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" "{\"a\":{\"links\":[{\"kind\":\"report\",\"code\":\"R1\",\"text\":\"$home/data/synthetic-task/report.md\"}]},
    \"b\":{\"links\":[{\"kind\":\"report\",\"code\":\"data/synthetic-task/report.md\"}]}}"
  publish "$home" >/dev/null || fail "publish failed"
  file=$(board_links "$home" | jq -r '.[0].file')
  case "$file" in reports/????????????????.txt) ;; *) fail "the report link has no served file: $(board_links "$home")" ;; esac
  cmp -s "$home/data/synthetic-task/report.md" "$home/.lavish/$file" || fail "the served copy differs from the report"
  board_links "$home" | jq -e 'map(.file) | (length == 2 and .[0] == .[1])' >/dev/null \
    || fail "an absolute text path and a home-relative code did not resolve to one copy: $(board_links "$home")"
  # The stored link stays exactly as the first mate sent it.
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.links | all(has("file") | not)' >/dev/null \
    || fail "the iteration log carries the served file name"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e --arg f "$file" '[.nodes[] | select(.tag == "a" and .text == "R1" and .attrs.href == $f and .attrs.target == "_blank")] | length == 1' >/dev/null \
    || fail "the report did not become a new-tab link to its copy: $out"
  pass "a report inside data/ is copied beside the board and opens as a new-tab link"
}

test_report_paths_that_do_not_resolve_inside_data_get_no_copy_and_no_link() {
  local home outside
  home=$(make_home report-refuse)
  outside="$TMP_ROOT/report-refuse-outside"
  mkdir -p "$home/data/dir.md" "$outside" "$home/data-evil" "$TMP_ROOT/report-refuse-other/data"
  printf 'secret\n' > "$outside/secret.md"
  printf 'sibling\n' > "$home/data-evil/x.md"
  printf 'unregistered\n' > "$TMP_ROOT/report-refuse-other/data/r.md"
  ln -s "$outside/secret.md" "$home/data/link-file.md"
  ln -s "$outside" "$home/data/link-dir"
  mkfifo "$home/data/fifo.md"
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "{\"a\":{\"links\":[
    {\"kind\":\"report\",\"code\":\"data/../../report-refuse-outside/secret.md\"},
    {\"kind\":\"report\",\"code\":\"X1\",\"text\":\"$outside/secret.md\"},
    {\"kind\":\"report\",\"code\":\"data/link-file.md\"},
    {\"kind\":\"report\",\"code\":\"data/link-dir/secret.md\"},
    {\"kind\":\"report\",\"code\":\"data/dir.md\"},
    {\"kind\":\"report\",\"code\":\"data\"},
    {\"kind\":\"report\",\"code\":\"data/fifo.md\"},
    {\"kind\":\"report\",\"code\":\"data/missing.md\"},
    {\"kind\":\"report\",\"code\":\"X2\",\"text\":\"$home/data-evil/x.md\"},
    {\"kind\":\"report\",\"code\":\"X3\",\"text\":\"$TMP_ROOT/report-refuse-other/data/r.md\"}]}}"
  publish "$home" >/dev/null || fail "publish failed"
  board_links "$home" | jq -e 'length == 10 and all(has("file") | not)' >/dev/null \
    || fail "a path outside the allowed data folders got a file: $(board_links "$home")"
  [ "$(report_copies "$home")" = 0 ] || fail "a refused path left a copy: $(find "$home/.lavish/reports" -type f)"
  pass "traversal, symlink escape, directory, FIFO, missing, sibling-prefix, and unregistered-home paths get no copy and no link"
}

test_a_registered_second_mate_data_folder_is_served_and_an_unregistered_one_is_not() {
  local home mate other
  home=$(make_home report-mate)
  mate="$TMP_ROOT/report-mate-home"
  other="$TMP_ROOT/report-mate-other"
  mkdir -p "$mate/data/t1" "$other/data/t2"
  printf 'mate report\n' > "$mate/data/t1/report.md"
  printf 'other report\n' > "$other/data/t2/report.md"
  printf -- '- synthetic - A synthetic second mate. (home: %s; scope: synthetic scope; projects: none; added 2026-01-01)\n' "$mate" \
    > "$home/data/secondmates.md"
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "{\"a\":{\"links\":[
    {\"kind\":\"report\",\"code\":\"M1\",\"text\":\"$mate/data/t1/report.md\"},
    {\"kind\":\"report\",\"code\":\"M2\",\"text\":\"$other/data/t2/report.md\"}]}}"
  publish "$home" >/dev/null || fail "publish failed"
  board_links "$home" | jq -e '(.[0] | has("file")) and (.[1] | has("file") | not)' >/dev/null \
    || fail "the registered home was not served or the unregistered one was: $(board_links "$home")"
  [ "$(report_copies "$home")" = 1 ] || fail "expected exactly one copy, found $(report_copies "$home")"
  pass "a registered second mate data folder is served and an unregistered one is not"
}

test_a_copy_no_link_names_any_more_is_removed_and_the_folder_holds_only_text_copies() {
  local home
  home=$(make_home report-drop)
  mkdir -p "$home/data/t"
  printf 'one\n' > "$home/data/t/report.md"
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a":{"links":[{"kind":"report","code":"data/t/report.md"}]}}'
  publish "$home" >/dev/null || fail "publish failed"
  [ "$(report_copies "$home")" = 1 ] || fail "the report was not copied"
  [ -z "$(find "$home/.lavish/reports" -type f ! -name '*.txt')" ] || fail "the reports folder holds a non-report file"
  # History keeps an old revision's link, so a copy no link names is planted rather than dropped.
  printf 'old\n' > "$home/.lavish/reports/0000000000000000.txt"
  publish "$home" >/dev/null || fail "the second publish failed"
  [ ! -e "$home/.lavish/reports/0000000000000000.txt" ] || fail "a copy no link names was left behind"
  [ "$(report_copies "$home")" = 1 ] || fail "the linked copy was removed"
  pass "a copy no link names is removed, and the folder holds only plain-text copies"
}

test_a_recap_larger_than_the_argument_limit_still_gets_its_report_copies() {
  local home n=100 i bytes
  home=$(make_home report-big)
  mkdir -p "$home/data/t"
  printf 'big recap report\n' > "$home/data/t/report.md"
  # Synthetic: each publish stores one ~80 KB iteration (under the 128 KB single-argument
  # limit on Linux that the publish itself has), and 16 of them put the board data past 1 MB,
  # beyond macOS ARG_MAX. The write helpers pass JSON as an argument, so write the files directly.
  jq -c -n --argjson n "$n" '{tasks: [range(0; $n) | {key: "t\(.)", id: "t\(.)", home: "main", kind: "task", repo: "r", state: "queued", title: "Task \(.)", held: false, hold_kind: "", hold_until: "", hold_reason: "", blockers: "", pr_url: "", issue_url: "", note: "", waiting: false}], warnings: []}' > "$home/collect.json"
  for i in $(seq 1 16); do
    jq -c -n --argjson n "$n" --arg i "$i" '{schema: "fm-recap.v1", tasks: ([range(0; $n) | {key: "t\(.)", value: ({summary: ("synthetic " + $i + " " * 1 + ("filler " * 110))} + (if . == 0 then {links: [{kind: "report", code: "data/t/report.md"}]} else {} end))}] | from_entries)}' > "$home/recap.json"
    publish "$home" >/dev/null || fail "publish $i of a very large board failed"
  done
  bytes=$(wc -c < "$home/.lavish/bearings-board.data.js" | tr -d ' ')
  [ "$bytes" -gt 1048576 ] || fail "the fixture is only $bytes bytes, below the argument limit it must exceed"
  board_payload "$home/.lavish/bearings-board.html" | jq -e '[.. | objects | select(.kind? == "report" and has("file"))] | length >= 1' >/dev/null \
    || fail "the report in a large recap got no served copy"
  [ "$(report_copies "$home")" = 1 ] || fail "expected one copy, found $(report_copies "$home")"
  pass "a recap larger than the argument limit still gets its report copies"
}

# --- first mate answers on the board ------------------------------------------

ANSWER_NOTE='1700000000-abcdef'
ANSWER_MD=$'## Findings\n\nThe **connector** is *stale*; see [the docs](https://example.invalid/docs) and `reset --now`.\n\n- first item\n- second item\n\n1. step one\n2. step two\n\n| col a | col b |\n| --- | --- |\n| 1 | two |\n\n```sh\necho "<b>x</b> && done"\n```'

# jq: the rendered nodes from the h3 titled $t up to the next h3 titled $u (or the end), in document order.
SEC_DEF='def sec($t; $u): (.nodes | (map(.tag == "h3" and .text == $t) | index(true)) as $i | if $i == null then [] else .[$i:] | ((map(.tag == "h3" and .text == $u) | index(true)) as $j | if $j then .[:$j] else . end) end);'

answer_extra() {  # <to> <text>
  jq -c -n --arg to "$1" --arg text "$2" '{theme: "LW", summary: "A two", answer: {to: $to, text: $text}}'
}

test_an_answer_is_stored_only_on_the_revision_of_the_publish_that_sends_it() {
  local home
  home=$(make_home answer-store)
  write_collect "$home" "[$(collected a queued "Task A"), $(collected b queued "Task B")]"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "the first publish failed"
  write_recap "$home" '{"a":{"answer":{"to":"1700000000-abc","text":"## Done\n\n- one"}},"unknown":{"answer":{"to":"n1","text":"orphan"}}}'
  publish "$home" >/dev/null || fail "a publish with an answer failed"
  tail -1 "$(log_of "$home")" | jq -e '(.revisions | keys) == ["a"]
    and .revisions.a.answer == {to: "1700000000-abc", text: "## Done\n\n- one"}
    and (.changed_themes | length) == 1' >/dev/null \
    || fail "the answer was not stored on the one task that carried it: $(tail -1 "$(log_of "$home")")"
  publish "$home" >/dev/null || fail "the identical resend failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "an identical resend stored the answer twice"
  write_recap "$home" '{}'
  publish "$home" >/dev/null || fail "a publish without an answer failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions == {}' >/dev/null || fail "an omitted answer made a revision"
  write_collect "$home" "[$(collected a queued "Task A renamed"), $(collected b queued "Task B")]"
  publish "$home" >/dev/null || fail "a title change failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.title == "Task A renamed" and (.revisions.a | has("answer") | not)' >/dev/null \
    || fail "a later revision kept the old answer: $(tail -1 "$(log_of "$home")")"
  write_recap "$home" '{"a":{"answer":{"to":"1700000000-abc","text":"second answer"}}}'
  publish "$home" >/dev/null || fail "a second answer failed"
  tail -1 "$(log_of "$home")" | jq -e '.revisions.a.answer.text == "second answer"' >/dev/null || fail "a new answer was not stored"
  pass "an answer is stored once on the revision of the publish that sends it and never carried forward"
}

test_a_bad_answer_publishes_nothing_and_the_size_cap_holds() {
  local home bad
  home=$(make_home answer-invalid)
  write_collect "$home" "[$(collected a queued "Task A")]"
  while IFS= read -r bad; do
    jq -c -n --argjson a "$bad" '{schema: "fm-recap.v1", tasks: {a: {answer: $a}}}' > "$home/recap.json"
    publish "$home" >/dev/null 2>&1 && fail "a bad answer published: $bad"
  done <<'JSON'
null
"text"
["n1","hi"]
{}
{"to":"n1"}
{"text":"hi"}
{"to":"","text":"hi"}
{"to":"a b","text":"hi"}
{"to":"<x>","text":"hi"}
{"to":"n1","text":""}
{"to":"n1","text":"   \n "}
{"to":"n1","text":7}
{"to":7,"text":"hi"}
JSON
  jq -c -n --arg to "$(printf 'n%.0s' $(seq 1 65))" '{schema: "fm-recap.v1", tasks: {a: {answer: {to: $to, text: "hi"}}}}' > "$home/recap.json"
  publish "$home" >/dev/null 2>&1 && fail "a 65 character note id published"
  jq -c -n --arg text "$(printf 'x%.0s' $(seq 1 20001))" '{schema: "fm-recap.v1", tasks: {a: {answer: {to: "n1", text: $text}}}}' > "$home/recap.json"
  publish "$home" >/dev/null 2>&1 && fail "an answer over the size cap published"
  [ ! -e "$(log_of "$home")" ] || fail "a bad answer wrote the log"
  jq -c -n --arg text "$(printf 'x%.0s' $(seq 1 20000))" '{schema: "fm-recap.v1", tasks: {a: {answer: {to: "n1", text: $text}}}}' > "$home/recap.json"
  publish "$home" >/dev/null 2>&1 || fail "an answer at the size cap was refused"
  pass "a bad answer refuses the publish and writes nothing, and the size cap holds"
}

test_an_answer_renders_in_history_linked_to_its_comment_and_once_only() {
  local home board out id
  home=$(make_home answer-render)
  seed_views_log "$home"
  id=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id r1 --json '[recap task=a iteration=3] please recheck' | jq -r .id) \
    || fail "could not create the comment note"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" reply "$id" 'rechecked, details below' >/dev/null || fail "could not reply to the note"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra "$id" "$ANSWER_MD")")}" >> "$(log_of "$home")"
  entry 5 '["a","b","c"]' '{}' >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the board errored: $out"
  printf '%s' "$out" | jq -e --arg id "$id" "$SEC_DEF"'
    ([.nodes[] | select(.cls == "rb-answer")] | length) == 1
    and ([.nodes[] | select(.cls == "rb-answer__head") | .text] == ["First mate answer to comment " + $id])
    and ([sec("History"; "-")[] | select(.tag == "button" and .attrs["data-comment-link"] == $id)] | length) == 1
    and ([.nodes[] | select(.cls == "rb-comment" and .attrs["data-comment"] == $id)] | length) == 1
    and ([.nodes[] | select(.cls == "rb-reply") | .text] | length == 1 and (.[0] | test("rechecked, details below")))
    and ([sec("History"; "-")[] | select(.tag == "h5") | .text] == ["Findings"])
    and ([sec("History"; "-")[] | select(.tag == "li") | .text] == ["first item", "second item", "step one", "step two"])
    and ([sec("History"; "-")[] | select(.tag == "ul" or .tag == "ol") | .tag] == ["ul", "ol"])
    and ([sec("History"; "-")[] | select(.tag == "th") | .text] == ["col a", "col b"])
    and ([sec("History"; "-")[] | select(.tag == "td") | .text] == ["1", "two"])
    and ([sec("History"; "-")[] | select(.tag == "strong") | .text] == ["connector"])
    and ([sec("History"; "-")[] | select(.tag == "em") | .text] == ["stale"])
    and ([sec("History"; "-")[] | select(.tag == "code") | .text] == ["reset --now", "echo \"<b>x</b> && done\""])
    and ([sec("History"; "-")[] | select(.tag == "pre")] | length) == 1
    and ([sec("History"; "-")[] | select(.tag == "a" and .attrs.href == "https://example.invalid/docs") | .attrs.rel] == ["noopener noreferrer"])' >/dev/null \
    || fail "the answer did not render as Markdown under History: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-answer" or .cls == "rb-answer__head") | .text]')"
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},{\"click\":{\"attr\":\"data-comment-link\",\"value\":\"$id\"}}]")
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "following the comment link errored: $out"
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"b"}}]')
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-answer")] | length == 0' >/dev/null \
    || fail "a task without an answer shows an answer item"
  pass "an answer renders as one Markdown History item linked to its comment, with the one-line reply unchanged"
}

test_an_answer_for_a_comment_not_on_the_board_names_its_note_without_a_link() {
  local home board out
  home=$(make_home answer-nolink)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra gone-note-1 'plain answer')")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e "$SEC_DEF"'([.nodes[] | select(.cls == "rb-answer__head") | .text] == ["First mate answer to comment gone-note-1"])
    and ([.nodes[] | select(.attrs["data-comment-link"] != null)] | length) == 0
    and ([sec("History"; "-")[] | select(.tag == "p" and .text == "plain answer")] | length) == 1' >/dev/null \
    || fail "the unlinked answer is wrong: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-answer__head") | .text]')"
  pass "an answer for a comment that is not on the board names its note id without a link"
}

test_hostile_answer_markdown_renders_inert() {
  local home board out hostile
  hostile=$'<script>alert(1)</script>\n<img src=x onerror=alert(1)>\n[x](javascript:alert(1)) [y](data:text/html,hi) [z](https://example.invalid/ok)\n**<b onclick=alert(1)>bold</b>** `<i>code</i>`\n<div><div onmouseover=alert(2)>nested</div></div>\n\n| <u>h</u> | k |\n| --- | --- |\n| <svg onload=alert(3)> | v |'
  home=$(make_home answer-hostile)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 "$hostile")")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(render "$board" '[{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null || fail "the hostile answer broke the board: $out"
  printf '%s' "$out" | jq -e "$SEC_DEF"'
    ([.nodes[] | select(.tag | IN("script", "img", "svg", "b", "i", "u", "iframe", "object", "embed", "style", "link"))] | length) == 0
    and ([.nodes[] | .attrs | keys[] | select(startswith("on"))] | length) == 0
    and ([.nodes[] | select(.tag == "a") | .attrs.href // ""] | all(startswith("https://")))
    and ([sec("History"; "-")[] | select(.tag == "a" and .attrs.href == "https://example.invalid/ok")] | length) == 1
    and ([.nodes[] | select(.cls == "rb-answer") | .text] | .[0]
      | contains("<script>alert(1)</script>") and contains("<img src=x onerror=alert(1)>")
        and contains("[x](javascript:alert(1))") and contains("[y](data:text/html,hi)")
        and contains("<div><div onmouseover=alert(2)>nested</div></div>"))
    and ([sec("History"; "-")[] | select(.tag == "strong") | .text] == ["<b onclick=alert(1)>bold</b>"])
    and ([sec("History"; "-")[] | select(.tag == "code") | .text] == ["<i>code</i>"])
    and ([sec("History"; "-")[] | select(.tag == "th") | .text] == ["<u>h</u>", "k"])
    and ([sec("History"; "-")[] | select(.tag == "td") | .text] == ["<svg onload=alert(3)>", "v"])' >/dev/null \
    || fail "hostile answer text did not render inert: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.cls == "rb-answer") | .text]')"
  pass "hostile answer text (script tags, event attributes, javascript: and data: links, nested HTML) renders inert"
}

test_an_answer_appears_after_a_poll_without_losing_the_open_panel_or_focus() {
  local home board dir out new="$TMP_ROOT/answer-poll-new.js"
  home=$(make_home answer-poll)
  seed_views_log "$home"
  board=$(refresh_board "$home")
  dir=${board%/*}
  cp "$dir/bearings-board.data.js" "$TMP_ROOT/answer-poll-old.js"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 "$ANSWER_MD")")}" >> "$(log_of "$home")"
  refresh_board "$home" >/dev/null
  cp "$dir/bearings-board.data.js" "$new"
  cp "$TMP_ROOT/answer-poll-old.js" "$dir/bearings-board.data.js"
  out=$(render "$board" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"a\"}},{\"panelscroll\":300},{\"poll\":{\"file\":\"$new\"}}]")
  printf '%s' "$out" | jq -e '.error == "" and ([.nodes[] | select(.cls == "rb-drawer__body") | .scrollTop] == [300]) and .focused.attrs["data-close"] == "1"' >/dev/null \
    || fail "the poll lost the panel scroll or focus: $out"
  printf '%s' "$out" | jq -e '[.nodes[] | select(.cls == "rb-answer")] | length == 1' >/dev/null \
    || fail "the answer did not appear in the open panel after the poll"
  pass "an answer appears in the open panel after a poll, keeping scroll and focus"
}

# --- last response ----------------------------------------------------------

# The Last response section as {head, body, kind}, or null when the panel has none.
LAST_JQ='. as $d | [sec("Last response"; "Comment")] | if (.[0] | length) == 0 then null else .[0] as $n
  | ([$n[] | select(.cls == "rb-last__head") | .text] | .[0]) as $head
  | {kind: ([$d.nodes[] | select(.attrs["data-last-response"] != null) | .attrs["data-last-response"]] | .[0]),
     head: $head,
     body: ([$n[] | select(.cls == "rb-last__item") | .text] | .[0] | ltrimstr($head))} end'

last_of() { jq -c "$SEC_DEF$LAST_JQ"; }

open_task() {  # <board> <task>
  render "$1" "[{\"click\":{\"attr\":\"data-task\",\"value\":\"$2\"}}]"
}

test_the_last_response_section_sits_directly_above_the_comment_section() {
  local home board out
  home=$(make_home last-order)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 'the answer')")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3") | .text] as $h
    | ($h | index("Last response")) as $i | $i != null and $h[$i + 1] == "Comment"' >/dev/null \
    || fail "Last response is not directly above Comment: $(printf '%s' "$out" | jq -c '[.nodes[] | select(.tag == "h3") | .text]')"
  pass "the Last response section sits directly above the Comment section"
}

test_the_last_response_section_is_hidden_when_the_task_has_no_answer_and_no_reply() {
  local home board out id
  home=$(make_home last-none)
  seed_views_log "$home"
  id=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id r1 --json '[recap task=a iteration=3] unanswered comment' | jq -r .id) \
    || fail "could not create the comment note"
  board=$(refresh_board "$home")
  [ -n "$id" ] || fail "no note id"
  out=$(open_task "$board" a)
  printf '%s' "$out" | jq -e '[.nodes[] | select(.tag == "h3" and .text == "Comments")] | length == 1' >/dev/null \
    || fail "the comment did not reach the board"
  [ "$(printf '%s' "$out" | last_of)" = null ] || fail "a task with a comment but no reply shows Last response"
  out=$(open_task "$board" b)
  [ "$(printf '%s' "$out" | last_of)" = null ] || fail "a task with neither shows Last response"
  pass "the Last response section is hidden when the task has neither an answer nor a reply"
}

test_the_last_response_keeps_the_answer_after_a_publish_that_omits_it() {
  local home board out
  home=$(make_home last-kept)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 'kept answer')")}" >> "$(log_of "$home")"
  entry 5 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" '{"theme":"LW","summary":"A two","note":"later note"}')}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | last_of | jq -e '.kind == "answer" and (.body | contains("kept answer"))
    and (.head | startswith("First mate answer to comment n1") and endswith("2026-10-04T09:00:00Z"))' >/dev/null \
    || fail "the answer did not stay after a publish without it: $(printf '%s' "$out" | last_of)"
  out=$(render "$board" '[{"click":{"attr":"data-nav","value":"prev"}},{"click":{"attr":"data-task","value":"a"}}]')
  printf '%s' "$out" | last_of | jq -e '.kind == "answer"' >/dev/null \
    || fail "viewing an earlier iteration hid the last response"
  pass "the last response keeps the newest answer after a later publish omits it, stamped with the time it was stored"
}

test_the_last_response_hides_an_answer_the_summary_has_moved_past() {
  local home board out
  home=$(make_home last-stale)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 'answer about the old topic')")}" >> "$(log_of "$home")"
  entry 5 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" '{"theme":"LW","summary":"A new topic"}')}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  [ "$(printf '%s' "$out" | last_of)" = null ] \
    || fail "an answer stored against an older summary still shows: $(printf '%s' "$out" | last_of)"
  printf '%s' "$out" | jq -e "$SEC_DEF"'[sec("History"; "-")[] | select(.cls == "rb-answer") | .text] | length == 1' >/dev/null \
    || fail "History lost the answer that Last response hid"
  # The same publish that moves the summary and sends the answer answers the new summary.
  entry 6 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" '{"theme":"LW","summary":"A third topic","answer":{"to":"n2","text":"fresh answer"}}')}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | last_of | jq -e '.kind == "answer" and .body == "fresh answer"' >/dev/null \
    || fail "an answer sent with the summary change did not show: $(printf '%s' "$out" | last_of)"
  pass "the last response hides an answer once the summary changed after it, and shows one sent with the change"
}

test_a_stale_answer_does_not_fall_back_to_an_older_comment_reply() {
  local home board out id1
  home=$(make_home last-stale-reply)
  seed_views_log "$home"
  id1=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id r1 --json '[recap task=a iteration=3] a comment' | jq -r .id) || fail "note"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" reply "$id1" 'one-line reply' >/dev/null || fail "reply"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra "$id1" 'old answer')")}" >> "$(log_of "$home")"
  entry 5 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" '{"theme":"LW","summary":"A new topic"}')}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  [ "$(printf '%s' "$out" | last_of)" = null ] \
    || fail "a stale answer fell back to an older reply: $(printf '%s' "$out" | last_of)"
  pass "a stale answer hides the whole Last response section instead of falling back to an older reply"
}

test_the_last_response_shows_the_iteration_when_the_answer_time_is_out_of_the_window() {
  local home board out i entries=''
  home=$(make_home last-window)
  entries="$(entry 1 '["a"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 'old answer')")}")"$'\n'
  for i in $(seq 2 33); do
    entries="$entries$(entry "$i" '["a"]' '{}')"$'\n'
  done
  printf '%s' "$entries" > "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | last_of | jq -e '.kind == "answer" and (.head | endswith(" - iteration 1")) and (.head | test("T09:00:00Z") | not)' >/dev/null \
    || fail "the answer without a time did not show its iteration: $(printf '%s' "$out" | last_of)"
  pass "an answer whose iteration left the display window shows its iteration number instead of a time"
}

test_the_last_response_falls_back_to_the_newest_reply_only_without_an_answer() {
  local home board out id1 id2
  home=$(make_home last-reply)
  seed_views_log "$home"
  id1=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id r1 --json '[recap task=a iteration=3] first comment' | jq -r .id) || fail "note 1"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" reply "$id1" 'older reply text' >/dev/null || fail "reply 1"
  sleep 1
  id2=$(home_run "$home" "$ROOT/bin/fm-inbox.sh" note --request-id r2 --json '[recap task=a iteration=3] second comment' | jq -r .id) || fail "note 2"
  home_run "$home" "$ROOT/bin/fm-inbox.sh" reply "$id2" 'newer reply text' >/dev/null || fail "reply 2"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | last_of | jq -e --arg id "$id2" '.kind == "reply" and .body == "newer reply text"
    and (.head | startswith("First mate reply to comment " + $id) and test(" - 20"))' >/dev/null \
    || fail "the newest reply did not show: $(printf '%s' "$out" | last_of)"
  printf '%s' "$out" | jq -e --arg id "$id2" "$SEC_DEF"'[sec("Last response"; "Comment")[] | select(.tag == "button" and .attrs["data-comment-link"] == $id)] | length == 1' >/dev/null \
    || fail "the reply has no link to its comment"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra "$id1" 'full answer text')")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | last_of | jq -e '.kind == "answer" and (.body | contains("full answer text")) and (.body | contains("reply text") | not)' >/dev/null \
    || fail "a reply showed beside or instead of the answer: $(printf '%s' "$out" | last_of)"
  pass "the last response shows the newest reply only while the task has no answer, and the answer wins once it exists"
}

test_a_newer_answer_replaces_the_older_one_in_the_last_response() {
  local home board out
  home=$(make_home last-newer)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 'first answer')")}" >> "$(log_of "$home")"
  entry 5 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n2 'second answer')")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | last_of | jq -e '.body == "second answer" and (.head | startswith("First mate answer to comment n2") and endswith("2026-10-05T09:00:00Z"))' >/dev/null \
    || fail "the newer answer did not replace the older: $(printf '%s' "$out" | last_of)"
  printf '%s' "$out" | jq -e "$SEC_DEF"'[sec("History"; "-")[] | select(.cls == "rb-answer") | .text] | length == 2' >/dev/null \
    || fail "History lost an answer"
  pass "a newer answer replaces the older one in the last response while History keeps both"
}

test_hostile_markdown_in_the_last_response_renders_inert() {
  local home board out hostile
  hostile=$'<script>alert(1)</script>\n[x](javascript:alert(1)) [z](https://example.invalid/ok)\n**<b onclick=alert(1)>bold</b>** `<i>code</i>`\n<div onmouseover=alert(2)>nested</div>'
  home=$(make_home last-hostile)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 "$hostile")")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  out=$(open_task "$board" a)
  printf '%s' "$out" | jq -e "$SEC_DEF"'.error == ""
    and ([sec("Last response"; "Comment")[] | select(.tag | IN("script", "img", "svg", "b", "i", "iframe", "object", "style", "link"))] | length) == 0
    and ([sec("Last response"; "Comment")[] | .attrs | keys[] | select(startswith("on"))] | length) == 0
    and ([sec("Last response"; "Comment")[] | select(.tag == "a") | .attrs.href] == ["https://example.invalid/ok"])
    and ([sec("Last response"; "Comment")[] | select(.tag == "strong") | .text] == ["<b onclick=alert(1)>bold</b>"])
    and ([sec("Last response"; "Comment")[] | select(.cls == "rb-last__item") | .text] | .[0]
      | contains("<script>alert(1)</script>") and contains("[x](javascript:alert(1))") and contains("<div onmouseover=alert(2)>nested</div>"))' >/dev/null \
    || fail "hostile text in the last response did not render inert: $(printf '%s' "$out" | last_of)"
  pass "hostile Markdown in the last response renders inert"
}

test_a_poll_updates_the_last_response_keeping_scroll_focus_and_an_unsent_comment() {
  local home board dir out new="$TMP_ROOT/last-poll-new.js" old="$TMP_ROOT/last-poll-old.js" open poll
  home=$(make_home last-poll)
  seed_views_log "$home"
  entry 4 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n1 'first answer')")}" >> "$(log_of "$home")"
  board=$(refresh_board "$home")
  dir=${board%/*}
  cp "$dir/bearings-board.data.js" "$old"
  entry 5 '["a","b","c"]' "{\"a\": $(rev a in_flight "Task A" "$(answer_extra n2 'second answer')")}" >> "$(log_of "$home")"
  refresh_board "$home" >/dev/null
  cp "$dir/bearings-board.data.js" "$new"
  cp "$old" "$dir/bearings-board.data.js"
  open='{"click":{"attr":"data-task","value":"a"}}'
  poll="{\"poll\":{\"file\":\"$new\"}}"
  out=$(render "$board" "[$open,{\"panelscroll\":300},$poll]")
  printf '%s' "$out" | jq -e '.error == "" and ([.nodes[] | select(.cls == "rb-drawer__body") | .scrollTop] == [300]) and .focused.attrs["data-close"] == "1"' >/dev/null \
    || fail "the poll lost the panel scroll or focus: $out"
  printf '%s' "$out" | last_of | jq -e '.body == "second answer"' >/dev/null || fail "the poll did not show the newer answer: $(printf '%s' "$out" | last_of)"
  out=$(render "$board" "[$open,{\"fill\":{\"name\":\"comment\",\"value\":\"draft text\"}},$poll]")
  printf '%s' "$out" | last_of | jq -e '.body == "first answer"' >/dev/null \
    || fail "a poll redrew over an unsent comment: $(printf '%s' "$out" | last_of)"
  out=$(render "$board" "[$open,{\"fill\":{\"name\":\"comment\",\"value\":\"draft text\"}},$poll,{\"submit\":{\"question\":\"comment.a\"}}]")
  printf '%s' "$out" | jq -e '.queued | length == 1 and (.[0].data.text == "draft text")' >/dev/null \
    || fail "the unsent comment was lost across the poll: $(printf '%s' "$out" | jq -c .queued)"
  pass "a poll shows the newer last response keeping scroll and focus, and waits while a comment is unsent"
}

# --- task context gate --------------------------------------------------------

# Publish with the context gate on, which home_run turns off by default so the
# older fixtures need no padded summaries. Output holds stdout and stderr.
gated_publish() {  # <home>
  FM_RECAP_CONTEXT_GATE=on home_run "$1" "$PUBLISH" publish "$1/recap.json" 2>&1
}

GOOD_SUMMARY="Decide whether to merge the parser fix before the release cut."

test_a_new_open_task_with_no_summary_or_problem_is_refused_and_nothing_is_written() {
  local home out status=0
  home=$(make_home gate-empty)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{}'
  out=$(gated_publish "$home") || status=$?
  [ "$status" -eq 1 ] || fail "an empty new task did not exit 1 (got $status): $out"
  printf '%s\n' "$out" | grep -q 'task a: summary and problem are both empty' || fail "the refusal did not name the task and the missing fields: $out"
  [ ! -e "$(log_of "$home")" ] || fail "a refused publish wrote an iteration"
  [ ! -e "$home/lavish-calls" ] || fail "a refused publish built a board"
  pass "a new open task with no summary or problem is refused and nothing is written"
}

test_a_new_open_task_under_the_character_floor_is_refused_after_trimming() {
  local home out status=0
  home=$(make_home gate-near-empty)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" "{\"a\": {\"summary\": \"   Fix it   \", \"problem\": \"  later  \"}}"
  out=$(gated_publish "$home") || status=$?
  [ "$status" -eq 1 ] || fail "a near-empty new task did not exit 1 (got $status): $out"
  printf '%s\n' "$out" | grep -q 'task a: summary and problem hold 11 characters, the floor is 40' || fail "the refusal did not count the trimmed text: $out"
  [ ! -e "$(log_of "$home")" ] || fail "a refused publish wrote an iteration"
  pass "a new open task under the character floor is refused after trimming"
}

test_one_thin_new_task_refuses_the_whole_publish_and_leaves_the_log_alone() {
  local home out status=0
  home=$(make_home gate-whole)
  write_collect "$home" "[$(collected a queued "Task A"),$(collected b queued "Task B")]"
  write_recap "$home" "{\"a\": {\"summary\": \"$GOOD_SUMMARY\"}}"
  out=$(gated_publish "$home") || status=$?
  [ "$status" -eq 1 ] || fail "a publish with one thin new task did not exit 1: $out"
  printf '%s\n' "$out" | grep -q 'task b:' || fail "the refusal did not name the thin task: $out"
  ! printf '%s\n' "$out" | grep -q 'task a:' || fail "the refusal named the task that has context: $out"
  [ ! -e "$(log_of "$home")" ] || fail "a partial board was recorded"
  pass "one thin new task refuses the whole publish and leaves the log alone"
}

test_a_thin_task_already_on_the_board_warns_and_still_publishes() {
  local home out status=0
  home=$(make_home gate-existing)
  write_collect "$home" "[$(collected a queued "Task A")]"
  write_recap "$home" '{"a": {"summary": "short"}}'
  publish "$home" >/dev/null || fail "the setup publish failed"
  out=$(gated_publish "$home") || status=$?
  [ "$status" -eq 0 ] || fail "a thin task already on the board blocked the publish: $out"
  printf '%s\n' "$out" | grep -q 'warning: task a has little context: summary and problem hold 5 characters' || fail "the publish did not warn about the thin task: $out"
  printf '%s\n' "$out" | grep -qx 'iteration: 2' || fail "the publish did not record iteration 2: $out"
  pass "a thin task already on the board warns and still publishes"
}

test_a_summary_or_a_problem_of_enough_text_passes_without_a_warning() {
  local home out
  home=$(make_home gate-pass)
  write_collect "$home" "[$(collected a queued "Task A"),$(collected b in_flight "Task B"),$(collected c done "Task C")]"
  write_recap "$home" "{\"a\": {\"summary\": \"$GOOD_SUMMARY\"}, \"b\": {\"problem\": \"$GOOD_SUMMARY\"}}"
  out=$(gated_publish "$home") || fail "a task with context was refused: $out"
  ! printf '%s\n' "$out" | grep -q 'warning\|task [abc]:' || fail "a task with context, or a done task, drew a message: $out"
  jq -e '.tasks | length == 3' "$(log_of "$home")" >/dev/null || fail "the iteration did not hold all three tasks"
  pass "a summary or a problem of enough text passes without a warning, and a done task is exempt"
}

test_a_second_mate_task_is_refused_by_its_home_key_and_the_rule_runs_from_a_second_mate_home() {
  local home out status=0
  home=$(make_home gate-main)
  write_collect "$home" "[$(collected side:t1 queued "Task T1")]"
  write_recap "$home" '{}'
  out=$(gated_publish "$home") || status=$?
  [ "$status" -eq 1 ] || fail "an empty second-mate task did not exit 1: $out"
  printf '%s\n' "$out" | grep -q 'task side:t1: summary and problem are both empty' || fail "the refusal did not name the home key: $out"
  home=$(make_home gate-side)
  write_collect "$home" "[$(collected t2 queued "Task T2")]"
  write_recap "$home" '{}'
  status=0
  out=$(gated_publish "$home") || status=$?
  [ "$status" -eq 1 ] || fail "an empty task published from a second-mate home did not exit 1: $out"
  [ ! -e "$(log_of "$home")" ] || fail "a second-mate home wrote an iteration for an empty task"
  write_recap "$home" "{\"t2\": {\"summary\": \"$GOOD_SUMMARY\"}}"
  gated_publish "$home" >/dev/null || fail "a second-mate home refused a task with context"
  pass "a second-mate task is refused by its home key and the rule runs from a second-mate home"
}

fm_test_run \
  test_a_new_open_task_with_no_summary_or_problem_is_refused_and_nothing_is_written \
  test_a_new_open_task_under_the_character_floor_is_refused_after_trimming \
  test_one_thin_new_task_refuses_the_whole_publish_and_leaves_the_log_alone \
  test_a_thin_task_already_on_the_board_warns_and_still_publishes \
  test_a_summary_or_a_problem_of_enough_text_passes_without_a_warning \
  test_a_second_mate_task_is_refused_by_its_home_key_and_the_rule_runs_from_a_second_mate_home \
  test_a_board_comment_becomes_one_tagged_inbox_note_and_no_answer \
  test_a_secondmate_answer_reaches_the_first_mate_as_one_answer_note \
  test_a_comment_that_names_a_task_never_reaches_the_answer_intake \
  test_a_repeated_delivery_of_one_capture_replays_the_same_note \
  test_each_publish_appends_one_iteration_with_the_next_sequence_number \
  test_the_real_collection_keys_a_task_by_its_bare_id_and_reads_its_quoted_title \
  test_a_backlog_task_without_a_recap_line_shows_in_open_without_a_recap_badge \
  test_second_mate_queued_in_flight_and_held_tasks_show_in_open \
  test_an_https_sse_mate_backlog_is_copied_and_its_tasks_keep_their_keys \
  test_a_failed_fetch_reads_the_last_copy_with_its_time \
  test_a_failed_fetch_with_no_copy_and_an_ssh_mate_keep_the_unreadable_warning \
  test_a_listing_that_hits_the_limit_is_read_again_in_full \
  test_a_title_or_body_with_commas_quotes_or_newlines_is_collected_whole \
  test_a_cut_task_whose_show_call_fails_keeps_its_row_from_the_listing \
  test_a_backlog_is_read_in_one_listing_and_only_cut_tasks_are_shown \
  test_a_collection_cache_makes_a_second_collect_read_no_backlog \
  test_publish_builds_the_board_while_away_mode_is_active \
  test_a_backlog_change_without_a_publish_creates_no_iteration \
  test_only_changed_tasks_get_a_revision \
  test_a_summary_change_alone_stores_a_revision \
  test_a_revision_stores_every_required_field \
  test_earlier_log_lines_are_never_rewritten \
  test_a_torn_last_line_is_skipped_reported_and_never_rewritten \
  test_the_log_lives_in_gitignored_data \
  test_an_invalid_recap_publishes_nothing \
  test_the_recap_file_defaults_to_the_gitignored_home_data_dir \
  test_publish_without_a_path_reads_the_default_recap_and_an_explicit_path_wins \
  test_publish_without_a_path_and_no_default_file_names_the_path_and_restore \
  test_restore_rebuilds_the_recap_from_the_last_revision_of_each_current_task \
  test_a_restored_recap_publishes_with_no_change \
  test_restore_refuses_to_overwrite_a_non_empty_recap_unless_forced \
  test_restore_takes_an_explicit_path_and_a_log_with_no_iteration_is_an_error \
  test_restore_never_touches_the_log_or_the_board \
  test_the_display_window_keeps_the_last_30_iterations_and_every_revision_full \
  test_a_publish_never_asks_lavish_to_open_a_browser_tab \
  test_a_live_session_listed_with_unread_prompts_is_not_reopened \
  test_a_live_update_keeps_the_readers_place_and_badges_the_new_iteration \
  test_the_board_renders_without_session_storage \
  test_the_built_board_opens_in_explore_mode \
  test_the_iteration_view_groups_by_theme_and_marks_each_task \
  test_rows_and_groups_are_ordered_by_priority_emoji \
  test_the_filters_narrow_the_iteration_view \
  test_the_filter_box_matches_title_summary_problem_theme_and_every_link_field_ignoring_case \
  test_the_filter_box_needs_every_word_and_filters_only_inside_the_active_button \
  test_a_long_row_summary_is_clamped_while_the_full_text_stays_in_the_detail_panel_and_the_filter \
  test_an_open_task_never_shows_a_done_emoji_but_keeps_other_marks \
  test_each_button_counts_its_matching_tasks_only_while_the_box_has_text \
  test_escape_or_the_clear_button_clears_the_text_and_restores_the_rows \
  test_the_filter_text_survives_a_reload_like_the_button_choice \
  test_a_data_refresh_keeps_the_filter_text_and_the_cursor \
  test_the_captain_can_move_between_iterations \
  test_the_nav_never_paints_over_the_first_filter_chip_at_compact_widths \
  test_a_finished_task_stays_three_iterations_then_hides_but_remains_reachable \
  test_the_task_detail_shows_newest_first_history_with_field_and_note_diffs \
  test_a_task_detail_opens_as_a_panel_over_the_list_without_moving_the_list \
  test_the_panel_closes_with_its_close_button_or_escape_and_keeps_the_list_scroll \
  test_the_open_panel_clips_the_page_behind_it_so_no_text_is_covered \
  test_panel_page_keys_scroll_the_panel_and_leave_editing_keys_to_the_comment_field \
  test_the_panel_header_pins_the_title_and_close_button_and_the_back_link_is_gone \
  test_a_freshly_loaded_board_starts_with_the_panel_closed_and_the_list_rendered \
  test_a_jira_key_links_only_through_the_private_base_setting \
  test_warnings_have_their_own_section_and_never_count_as_work \
  test_a_main_home_hold_queues_its_answer_for_the_captain_hold_intake \
  test_a_secondmate_card_offers_answer_buttons_and_names_who_acts \
  test_a_main_home_card_still_offers_its_reply_terms_and_the_comment_box \
  test_a_blocked_task_shows_a_blocked_badge_and_its_blockers_and_an_unblocked_task_shows_none \
  test_the_detail_state_badge_matches_the_row_tone_and_the_theme_code_reads_as_a_recap_label \
  test_a_secondmate_home_task_with_blockers_shows_the_blocked_badge \
  test_on_hold_is_stored_kept_cleared_and_a_bad_value_publishes_nothing \
  test_close_is_stored_kept_cleared_by_an_empty_string_and_a_bad_value_publishes_nothing \
  test_an_on_hold_task_shows_an_on_hold_badge_and_its_event_and_an_unmarked_task_shows_none \
  test_a_task_both_blocked_and_on_hold_shows_both_badges \
  test_the_on_hold_text_is_escaped_and_a_history_change_reads_as_text \
  test_merge_and_dispatch_buttons_reuse_the_existing_routes \
  test_a_comment_queues_with_the_question_markup_and_shows_its_reply \
  test_a_comment_reply_renders_under_its_comment \
  test_a_data_only_publish_leaves_the_board_page_untouched \
  test_a_changed_template_rewrites_the_board_page_once \
  test_the_data_file_is_replaced_atomically \
  test_a_poll_redraws_in_place_keeping_scroll_panel_and_focus \
  test_a_poll_waits_while_a_field_has_focus_or_unsent_text \
  test_a_failed_poll_keeps_the_last_data_and_shows_a_stale_note \
  test_publish_accepts_links_and_stores_them_only_when_present_or_changed \
  test_publish_refuses_a_bad_link_entry_and_writes_nothing \
  test_slack_and_doc_links_are_accepted_stored_and_rendered \
  test_a_validation_error_names_the_task_key_and_the_field \
  test_no_ticket_url_config_derives_no_chips \
  test_a_title_key_with_no_links_gets_a_derived_chip \
  test_an_explicit_link_with_the_same_code_is_not_duplicated_and_stays_first \
  test_a_different_explicit_link_stays_first_and_the_derived_chip_follows \
  test_two_distinct_title_keys_derive_two_chips_in_title_order \
  test_a_custom_key_regex_on_line_two_is_used \
  test_a_bad_template_or_regex_warns_once_and_the_publish_succeeds \
  test_republishing_with_derived_chips_makes_no_new_revision \
  test_text_warnings_flag_each_open_task_and_leave_a_clean_one_alone \
  test_the_ticket_key_warning_uses_the_recap_ticket_setting_only \
  test_problem_and_options_are_stored_in_one_shape_and_derive_the_reply_terms \
  test_an_empty_options_list_and_an_empty_problem_clear_them_and_the_terms_they_made \
  test_a_bad_problem_or_option_publishes_nothing_and_names_the_field \
  test_restore_keeps_problem_and_options_and_the_restored_recap_publishes_no_change \
  test_the_panel_shows_problem_then_summary_then_each_option_with_its_meaning_and_next_step \
  test_context_is_stored_kept_cleared_and_restored_like_the_problem \
  test_the_panel_shows_problem_then_context_under_their_own_headings_above_the_call_with_no_options_list \
  test_a_context_with_no_problem_shows_only_the_context_heading_and_no_context_shows_none \
  test_the_strict_rule_is_off_by_default_and_the_dry_run_lists_every_failing_open_item \
  test_a_switched_on_strict_rule_refuses_the_publish_whole_naming_each_item_and_field \
  test_a_waiting_item_needs_one_to_six_complete_options_and_a_clean_board_publishes_under_the_rule \
  test_the_enforcing_check_warns_for_a_task_with_no_entry_and_still_refuses_a_failing_entry \
  test_two_new_items_are_created_in_two_calls_and_the_last_publish_passes \
  test_the_hold_reason_is_closed_by_default_and_opens_on_request \
  test_an_ask_that_is_not_held_still_shows_its_call_and_a_task_with_no_ask_shows_none \
  test_the_ask_warnings_flag_each_gap_and_leave_a_complete_ask_alone \
  test_a_changed_problem_or_option_list_reads_as_text_in_the_history \
  test_rows_show_link_chips_and_the_panel_shows_a_references_section \
  test_a_task_with_only_one_link_kind_shows_only_that_group \
  test_link_values_are_escaped_and_an_unsafe_url_never_becomes_a_link \
  test_links_appear_after_a_poll_without_losing_scroll_panel_or_focus \
  test_a_report_link_needs_no_url_but_a_given_url_must_be_http \
  test_a_report_link_shows_as_its_own_references_group_with_no_row_chip \
  test_a_report_line_in_the_summary_becomes_a_report_link_and_leaves_the_summary \
  test_a_report_line_does_not_duplicate_an_explicit_report_link_and_goes_before_derived_chips \
  test_a_report_inside_data_is_copied_beside_the_board_and_linked \
  test_report_paths_that_do_not_resolve_inside_data_get_no_copy_and_no_link \
  test_a_registered_second_mate_data_folder_is_served_and_an_unregistered_one_is_not \
  test_a_copy_no_link_names_any_more_is_removed_and_the_folder_holds_only_text_copies \
  test_a_recap_larger_than_the_argument_limit_still_gets_its_report_copies \
  test_an_answer_is_stored_only_on_the_revision_of_the_publish_that_sends_it \
  test_a_bad_answer_publishes_nothing_and_the_size_cap_holds \
  test_an_answer_renders_in_history_linked_to_its_comment_and_once_only \
  test_an_answer_for_a_comment_not_on_the_board_names_its_note_without_a_link \
  test_hostile_answer_markdown_renders_inert \
  test_an_answer_appears_after_a_poll_without_losing_the_open_panel_or_focus \
  test_the_last_response_section_sits_directly_above_the_comment_section \
  test_the_last_response_section_is_hidden_when_the_task_has_no_answer_and_no_reply \
  test_the_last_response_keeps_the_answer_after_a_publish_that_omits_it \
  test_the_last_response_hides_an_answer_the_summary_has_moved_past \
  test_a_stale_answer_does_not_fall_back_to_an_older_comment_reply \
  test_the_last_response_shows_the_iteration_when_the_answer_time_is_out_of_the_window \
  test_the_last_response_falls_back_to_the_newest_reply_only_without_an_answer \
  test_a_newer_answer_replaces_the_older_one_in_the_last_response \
  test_hostile_markdown_in_the_last_response_renders_inert \
  test_a_poll_updates_the_last_response_keeping_scroll_focus_and_an_unsent_comment \
  test_a_question_without_context_or_an_option_without_means_refuses_the_publish_and_names_the_item_and_question \
  test_questions_are_stored_in_one_shape_kept_when_omitted_cleared_and_restored \
  test_the_panel_shows_one_radio_group_per_question_with_its_text_context_and_options \
  test_one_queued_answer_holds_the_pick_per_question_plus_free_text_and_the_recommendation_is_preselected \
  test_an_item_without_questions_keeps_the_flat_option_list_and_its_answer_shape \
  test_a_waiting_item_with_questions_counts_as_having_options_under_the_strict_rule
