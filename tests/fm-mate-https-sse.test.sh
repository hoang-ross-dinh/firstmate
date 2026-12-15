#!/usr/bin/env bash
# tests/fm-mate-https-sse.test.sh - the https-sse adapter (bin/mate-transports/https-sse.sh)
# through the real front door bin/fm-mate.sh, the real bus client and a real Bosun
# (bin/fm-bosun.py started by `fm-bus.sh run serve`) on 127.0.0.1 at a free port.
# A stub entrypoint records each host command; one case runs the real entrypoint
# and job worker. Certificates are made by openssl; names are synthetic, and the
# pair is firstmate-bosun.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
TMP_ROOT=$(fm_test_tmproot fm-mate-sse)
mkdir -p "$TMP_ROOT"
TMP_ROOT=$(cd "$TMP_ROOT" && pwd -P)
CERTS="$TMP_ROOT/certs"
LAPTOP="$TMP_ROOT/laptop"
BOX="$TMP_ROOT/bosun"
HOMES="$TMP_ROOT/homes"
STUB="$TMP_ROOT/stub"
REPO="$TMP_ROOT/repo"
REMOTE_ROOT="$TMP_ROOT/remote-root"
JOBS="$TMP_ROOT/remote-jobs"
PAIR=firstmate-bosun
BOSUN_PID=
LISTEN_PID=
mkdir -p "$CERTS" "$LAPTOP/data" "$LAPTOP/config" "$BOX/config" "$HOMES/web/data" "$HOMES/web/state" "$STUB"

teardown() {
  local pid
  for pid in "$BOSUN_PID" "$LISTEN_PID" "$(cat "$JOBS/worker.pid" 2>/dev/null || true)"; do
    [ -n "$pid" ] || continue
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  rm -rf -- "$TMP_ROOT" 2>/dev/null || true
}
trap teardown EXIT

for name in box laptop; do
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
    -subj "/CN=$name.example.invalid" -keyout "$CERTS/$name.key" -out "$CERTS/$name.crt" \
    >/dev/null 2>&1 || fail "openssl could not make the $name certificate"
done

# Records one host command per line as JSON, and acts out the bundle protocol:
# --ask-bundle answers 69 with the have line unless stub.has exists.
cat > "$STUB/entrypoint" <<'PY'
#!/usr/bin/env python3
import base64, json, os, sys
d = os.environ["FM_STUB_DIR"]
argv = [a.decode() for a in base64.b64decode(sys.argv[4]).split(b"\0")[:-1]]
data = sys.stdin.buffer.read()
with open(os.path.join(d, "runs.jsonl"), "a") as fh:
    fh.write(json.dumps({"home": base64.b64decode(sys.argv[3]).decode(), "argv": argv, "stdin_bytes": len(data)}) + "\n")
if "--ask-bundle" in argv and not os.path.exists(os.path.join(d, "stub.has")):
    print("have: %s -" % open(os.path.join(d, "stub.have")).read().strip())
    sys.exit(69)
if "--bundle-stdin" in argv:
    open(os.path.join(d, "code.bundle"), "wb").write(data)
    print("synced: from-bundle")
    sys.exit(0)
if argv[1:2] in (["sync"], ["update"]):
    print("synced: from-origin")
    sys.exit(0)
print("ran: " + " ".join(argv))
rc = open(os.path.join(d, "stub.rc")).read().strip() if os.path.exists(os.path.join(d, "stub.rc")) else "0"
sys.exit(int(rc or "0"))
PY
chmod +x "$STUB/entrypoint"

printf 'web\n' > "$HOMES/web/.fm-secondmate-home"
printf 'route=remote\n' > "$HOMES/web/.fm-secondmate-parent"
printf 'web %s\n' "$HOMES/web" > "$BOX/config/mates"
printf 'homes_root=%s\n' "$HOMES" > "$BOX/config/bosun"
cat > "$LAPTOP/data/secondmates.md" <<EOF
- web - Web work (transport: https-sse; host: 127.0.0.1; root: /box/root; home: $HOMES/web; scope: web; projects: a; added 2026-12-15)
- ios - iOS work (transport: https-sse; host: 127.0.0.1; root: /box/root; home: /elsewhere/ios; scope: ios; projects: a; added 2026-12-15)
- far - Other box (transport: https-sse; host: other.example.invalid; root: /box/root; home: /h/far; scope: far; projects: a; added 2026-12-15)
EOF

free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }

start_bosun() { # [VAR=value...]: the Bosun the way its unit starts it
  local i
  PORT=$(free_port)
  cat > "$BOX/config/fmbus" <<EOF
transport=tailscale
enabled=true
role=server
pairs=$PAIR
server_cert=$CERTS/box.crt
server_key=$CERTS/box.key
client_certs=$PAIR:$CERTS/laptop.crt
queue_dir=$BOX/queue
EOF
  env "$@" FM_HOME="$BOX" FM_BUS_TAILSCALE="$ROOT/bin/fm-bosun.py" FM_BOSUN_LISTEN_PORT="$PORT" \
    FM_STUB_DIR="$STUB" FM_BUS_KEEPALIVE=1 "$ROOT/bin/fm-bus.sh" run serve 2> "$TMP_ROOT/bosun.err" &
  BOSUN_PID=$!
  i=0
  until grep -q 'bosun serving https://127.0.0.1:' "$TMP_ROOT/bosun.err" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -lt 100 ] || fail "the Bosun did not start: $(cat "$TMP_ROOT/bosun.err")"
    sleep 0.1
  done
  cat > "$LAPTOP/config/fmbus" <<EOF
transport=tailscale
enabled=true
role=client
pair=$PAIR
url=https://127.0.0.1:$PORT
server_cert=$CERTS/box.crt
client_cert=$CERTS/laptop.crt
client_key=$CERTS/laptop.key
EOF
}

stop_bosun() {
  kill "$BOSUN_PID" 2>/dev/null || true
  wait "$BOSUN_PID" 2>/dev/null || true
  BOSUN_PID=
}

mate() { FM_HOME="$LAPTOP" "$ROOT/bin/fm-mate.sh" "$@"; }

last_run() { tail -1 "$STUB/runs.jsonl" | python3 -c 'import json, sys; r = json.load(sys.stdin); print(r["home"] + " | " + " ".join(r["argv"]))'; }
run_count() { if [ -f "$STUB/runs.jsonl" ]; then wc -l < "$STUB/runs.jsonl" | tr -d ' '; else echo 0; fi; }

test_route_checks() {
  local rc=0
  start_bosun FM_BOSUN_ENTRYPOINT="$STUB/entrypoint"
  mate state far > /dev/null 2> "$TMP_ROOT/err" || rc=$?
  expect_code 254 "$rc" "a mate on another host"
  grep -q 'names host other.example.invalid, but the bus url names host 127.0.0.1' "$TMP_ROOT/err" \
    || fail "the host mismatch is not named: $(cat "$TMP_ROOT/err")"
  [ "$(run_count)" = 0 ] || fail "a refused route reached the Bosun"
  pass "an https-sse route whose host is not the bus url host is refused with 254"
}

test_ops_relay_output_and_status() {
  local rc=0 out
  printf '3\n' > "$STUB/stub.rc"
  out=$(mate state web 2> "$TMP_ROOT/err") || rc=$?
  expect_code 3 "$rc" "state with a host status of 3"
  [ "$out" = "ran: fm-remote-secondmate-control.sh state web" ] || fail "state output: $out"
  [ "$(last_run)" = "$HOMES/web | fm-remote-secondmate-control.sh state web" ] || fail "state ran: $(last_run)"
  : > "$STUB/stub.rc"
  printf 'hello\n' | mate --stdin steer web fire-and-forget > /dev/null || fail "steer failed"
  [ "$(last_run)" = "$HOMES/web | fm-remote-secondmate-control.sh send-stdin web fire-and-forget" ] \
    || fail "steer ran: $(last_run)"
  mate key web Escape > /dev/null || fail "key failed"
  [ "$(last_run)" = "$HOMES/web | fm-remote-secondmate-control.sh key web Escape" ] || fail "key ran: $(last_run)"
  mate ready web --fix --automatic --backend herdr > /dev/null || fail "ready --fix failed"
  [ "$(last_run)" = "$BOX | fm-remote-doctor.sh --fix --automatic --backend herdr" ] || fail "repair ran: $(last_run)"
  mate ready web > /dev/null || fail "ready failed"
  [ "$(last_run)" = "$BOX | fm-remote-doctor.sh" ] || fail "ready ran: $(last_run)"
  mate stop web > /dev/null || fail "stop failed"
  [ "$(last_run)" = "$HOMES/web | fm-remote-secondmate-control.sh stop web" ] || fail "stop ran: $(last_run)"
  rc=0
  mate retire web > /dev/null 2> "$TMP_ROOT/err" || rc=$?
  expect_code 254 "$rc" "retire while the Bosun keeps it off"
  grep -q 'bosun refused: op disabled: retire; enable it in the bosun config' "$TMP_ROOT/err" \
    || fail "the retire refusal is not relayed: $(cat "$TMP_ROOT/err")"
  rc=0
  mate provision ios < /dev/null > /dev/null 2> "$TMP_ROOT/err" || rc=$?
  expect_code 254 "$rc" "provision with a registry home the Bosun would not use"
  grep -q "home mismatch: bosun uses $HOMES/ios" "$TMP_ROOT/err" || fail "the home mismatch is not relayed"
  pass "each verb runs its host command in the right home, relays output and status, and a refusal exits 254"
}

test_a_resend_with_the_same_request_id_replays() {
  local before
  before=$(run_count)
  printf 'x\n' | mate --stdin --id steer-req-1 steer web > /dev/null || fail "first steer failed"
  printf 'x\n' | mate --stdin --id steer-req-1 steer web > /dev/null || fail "resent steer failed"
  [ "$(run_count)" = "$((before + 1))" ] || fail "a resent steer with the same request id ran twice"
  mate state web > /dev/null
  mate state web > /dev/null
  [ "$(run_count)" = "$((before + 3))" ] || fail "calls without a request id were replayed"
  pass "a resend with the same request id replays, and calls without one each run"
}

commit_file() { # <repo> <name> <content-file-or-text>
  printf '%s\n' "$3" > "$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -qm "add $2"
  git -C "$1" rev-parse HEAD
}

test_code_sync_sends_a_thin_bundle_or_falls_back() {
  local c1 c2 c3 out rc=0
  git init -q -b main "$REPO"
  git -C "$REPO" config user.email test@example.com
  git -C "$REPO" config user.name Test
  c1=$(commit_file "$REPO" a.txt one)
  c2=$(commit_file "$REPO" b.txt two)
  printf '%s\n' "$c1" > "$STUB/stub.have"
  out=$(FM_ROOT_OVERRIDE="$REPO" mate sync-code web "$c2") || fail "sync-code failed"
  [ "$out" = "synced: from-bundle" ] || fail "sync-code did not send a bundle: $out"
  git init -q --bare "$TMP_ROOT/box-code"
  git -C "$TMP_ROOT/box-code" fetch -q "$REPO" "$c1" || fail "the box fixture cannot fetch $c1"
  git -C "$TMP_ROOT/box-code" bundle verify "$STUB/code.bundle" > /dev/null 2>&1 \
    || fail "the bundle does not verify against a box that has $c1"
  git init -q --bare "$TMP_ROOT/empty-code"
  if git -C "$TMP_ROOT/empty-code" bundle verify "$STUB/code.bundle" > /dev/null 2>&1; then
    fail "the bundle is not thin: it verifies without $c1"
  fi
  git bundle list-heads "$STUB/code.bundle" | grep -q "^$c2 refs/fm-bundle/$c2\$" || fail "the bundle names the wrong ref"
  # Above 1 MiB the adapter sends the plain form, which fetches from the box's origin.
  head -c 1500000 /dev/urandom > "$REPO/big.bin"
  git -C "$REPO" add big.bin
  git -C "$REPO" commit -qm big
  c3=$(git -C "$REPO" rev-parse HEAD)
  out=$(FM_ROOT_OVERRIDE="$REPO" mate sync-code web "$c3" 2> "$TMP_ROOT/err") || rc=$?
  expect_code 0 "$rc" "sync-code with a large bundle"
  [ "$out" = "synced: from-origin" ] || fail "a large bundle did not fall back to the origin form: $out"
  grep -q 'above the 1048576-byte op cap' "$TMP_ROOT/err" || fail "the fallback note is missing"
  [ "$(last_run)" = "$HOMES/web | fm-remote-secondmate-control.sh sync web $c3" ] || fail "fallback ran: $(last_run)"
  # update-code sends this checkout's default-branch commit; a box that has it needs no bundle.
  : > "$STUB/stub.has"
  out=$(FM_ROOT_OVERRIDE="$REPO" mate update-code web) || fail "update-code failed"
  [ "$(last_run)" = "$HOMES/web | fm-remote-secondmate-control.sh update web --commit $c3 --ask-bundle" ] \
    || fail "update-code ran: $(last_run)"
  pass "code sync sends a thin bundle, falls back to the origin form above 1 MiB, and update-code sends the default-branch commit"
}

test_reply_reads_use_the_listener_spool() {
  local log spool out rc=0 hash4 empty
  log="$HOMES/web/state/parent-replies.status"
  spool="$LAPTOP/state/fmbus/replies/web/state/parent-replies.status"
  empty=$(printf '' | shasum -a 256 | awk '{print $1}')
  printf 'one\n' > "$log"
  FM_HOME="$LAPTOP" FM_BUS_REPLY_RESCAN=0.2 FM_BUS_BACKOFF_MIN=0.1 FM_BUS_BACKOFF_MAX=0.5 \
    FM_BUS_INBOX=/usr/bin/true "$ROOT/bin/fm-bus.sh" run listen 2> "$TMP_ROOT/listen.err" &
  LISTEN_PID=$!
  # The first read subscribes the mate: the listener starts its stream on the next scan.
  out=$(mate read-replies web state/parent-replies.status 0 "$empty" 10) || fail "the first reply read failed"
  printf '%s\n' "$out" | grep -qx 'status=delta' || fail "the first read returned no delta: $out"
  printf '%s\n' "$out" | tail -1 | grep -qx 'one' || fail "the first read did not carry the line: $out"
  hash4=$(printf 'one\n' | shasum -a 256 | awk '{print $1}')
  out=$(mate read-replies web state/parent-replies.status 4 "$hash4" 3) || rc=$?
  expect_code 75 "$rc" "an empty window on a live stream"
  kill "$LISTEN_PID" 2>/dev/null || true
  wait "$LISTEN_PID" 2>/dev/null || true
  LISTEN_PID=
  rc=0
  mate read-replies web state/parent-replies.status 4 "$hash4" 2 > /dev/null || rc=$?
  expect_code 76 "$rc" "an empty window with no live stream"
  [ "$(cat "$spool")" = one ] || fail "the spool is not a byte copy of the mate file"
  printf 'prefix-changed\n' > "$LAPTOP/state/fmbus/replies/web/break"
  out=$(mate read-replies web state/parent-replies.status 4 "$hash4" 2) || fail "a broken stream read failed"
  printf '%s\n' "$out" | grep -qx 'status=continuity-broken' || fail "a break marker gave no continuity break: $out"
  printf '%s\n' "$out" | grep -qx 'reason=stream-prefix-changed' || fail "the break reason is lost: $out"
  [ ! -e "$LAPTOP/state/fmbus/replies/web" ] || fail "the broken copy was not moved aside"
  # The caller's recovery restarts at offset 0: that read subscribes again and copies the box file anew.
  printf 'two\n' >> "$log"
  FM_HOME="$LAPTOP" FM_BUS_REPLY_RESCAN=0.2 FM_BUS_BACKOFF_MIN=0.1 FM_BUS_BACKOFF_MAX=0.5 \
    FM_BUS_INBOX=/usr/bin/true "$ROOT/bin/fm-bus.sh" run listen 2>> "$TMP_ROOT/listen.err" &
  LISTEN_PID=$!
  out=$(mate read-replies web state/parent-replies.status 0 "$empty" 10) || fail "the read after a break failed"
  printf '%s\n' "$out" | grep -qx 'status=delta' || fail "the read after a break returned no delta: $out"
  printf '%s\n' "$out" | sed '1,/^$/d' | head -1 | grep -qx 'one' || fail "the new copy does not start at the box file start: $out"
  rc=0
  while [ "$(cat "$spool" 2>/dev/null)" != "$(printf 'one\ntwo')" ]; do
    rc=$((rc + 1))
    [ "$rc" -lt 50 ] || fail "the new copy is not the whole box file: $(cat "$spool")"
    sleep 0.1
  done
  kill "$LISTEN_PID" 2>/dev/null || true
  wait "$LISTEN_PID" 2>/dev/null || true
  LISTEN_PID=
  rc=0
  mate read-replies web state/other.status 0 "$empty" 1 > /dev/null 2>&1 || rc=$?
  expect_code 254 "$rc" "a read of another file"
  pass "reply reads use the listener spool: a delta, 75 only on a live stream, 76 otherwise, and a break that a read from offset 0 recovers"
}

test_a_real_entrypoint_serves_fetch_file() {
  local out
  stop_bosun
  mkdir -p "$REMOTE_ROOT/bin"
  printf 'fixture\n' > "$REMOTE_ROOT/AGENTS.md"
  cp "$ROOT/bin/fm-remote-entrypoint.sh" "$ROOT/bin/fm-remote-job-lib.sh" "$ROOT/bin/fm-remote-job-worker.sh" \
    "$ROOT/bin/fm-remote-file.sh" "$ROOT/bin/fm-wake-lib.sh" "$ROOT/bin/fm-path-lib.sh" "$REMOTE_ROOT/bin/"
  git -C "$REMOTE_ROOT" init -q -b main
  git -C "$REMOTE_ROOT" config user.email test@example.com
  git -C "$REMOTE_ROOT" config user.name Test
  git -C "$REMOTE_ROOT" add AGENTS.md bin
  git -C "$REMOTE_ROOT" commit -qm 'remote code root fixture'
  printf -- '- [ ] t1 a task on the box\n' > "$HOMES/web/data/backlog.md"
  start_bosun FM_BOSUN_ROOT="$REMOTE_ROOT" FM_REMOTE_JOB_PLATFORM_OVERRIDE=Linux FM_REMOTE_JOB_STATE_ROOT="$JOBS"
  out=$(mate fetch-file web data/backlog.md 1048576 2> "$TMP_ROOT/err") \
    || fail "fetch-file through the real entrypoint failed: $(cat "$TMP_ROOT/err")"
  [ "$out" = "- [ ] t1 a task on the box" ] || fail "fetch-file returned: $out"
  pass "a Bosun with the real entrypoint and job worker serves fetch-file from the mate home"
}

fm_test_run \
  test_route_checks \
  test_ops_relay_output_and_status \
  test_a_resend_with_the_same_request_id_replays \
  test_code_sync_sends_a_thin_bundle_or_falls_back \
  test_reply_reads_use_the_listener_spool \
  test_a_real_entrypoint_serves_fetch_file
