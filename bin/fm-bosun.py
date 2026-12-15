#!/usr/bin/env python3
"""fm-bosun.py - the Bosun: the box-side service of the https-sse second-mate route.

One standard-library process. It imports bin/bus-transports/tailscale.py and
runs its bus service (the /in, /out and /health routes, unchanged) with two
more routes for the pair's client certificate:
  POST /op?pair=<p>                 run one operation from a fixed op table
  GET  /replies?pair=<p>&mate=<id>  stream one mate's state/parent-replies.status

Usage (run through bin/fm-bus.sh, which parses config/fmbus):
  FM_HOME=~/.firstmate-bosun FM_BUS_TAILSCALE=<code-root>/bin/fm-bosun.py \\
    <code-root>/bin/fm-bus.sh run serve
The Bosun home's config/fmbus has role=server, the pairs (firstmate-bosun), the
certificate paths and queue_dir, as for the bus server.

Ports. The Bosun binds 127.0.0.1:${FM_BOSUN_LISTEN_PORT:-48000} only and ignores
the listen key of config/fmbus. FM_BOSUN_PORT (default 8000) is the port that
`tailscale serve --bg --tcp=<FM_BOSUN_PORT> tcp://127.0.0.1:<listen port>`
exposes on the tailnet. The Bosun never binds it, never binds another address,
and refuses to start when either value is not a whole number from 1 to 65535.
A systemd user unit runs it with Restart=always, for example:
  [Service]
  Environment=FM_HOME=%h/.firstmate-bosun FM_BUS_TAILSCALE=<code-root>/bin/fm-bosun.py
  ExecStart=<code-root>/bin/fm-bus.sh run serve
  Restart=always

Bosun home (FM_HOME):
  config/mates            "<mate-id> <absolute-home>" lines; only an operator and
                          the Bosun itself (after a successful provision) edit it
  config/ops              enabled op names, one per line; written at first start
                          with every op except retire; a missing file means that
  config/clone-allowlist  origin URLs that provision may clone, one per line
  config/bosun            key=value lines; homes_root=<absolute path>
  state/bosun.log         one line per refusal and per restart
  state/op-results/       stored results of write ops by request id, kept 7 days

POST /op body: {"id": "<request-id>", "op": "<name>", "mate": "<id or empty>",
                "args": ["..."], "stdin": "<base64>"}
  200 {"id", "rc", "stdout": b64, "stderr": b64, "replayed": bool}
  4xx {"error": "<reason>"}: a refusal, nothing ran
Each op runs <code-root>/bin/fm-remote-entrypoint.sh 1 <root-b64> <home-b64>
<argv-b64> with the home from config/mates, so the host job worker, its bounds
and its preemption apply as on the ssh route. ready and repair run with the
Bosun home, provision with <homes_root>/<id>. When the HTTP client goes away,
the Bosun ends the entrypoint, which cancels its job, and stores nothing.
A write op stores its result before it answers. A request with a known id
answers the stored result with "replayed": true and runs nothing again.

Refusals, each with one line in state/bosun.log:
  400 unknown op: <name>
  403 op disabled: <name>; enable it in the bosun config
  403 unregistered mate: <id>   (not in config/mates, home missing or a symlink,
                                 .fm-secondmate-home names another id, or
                                 .fm-secondmate-parent lacks route=remote)
  409 already registered: <id>  (provision)
  409 request id already used for another request   (a write op whose id names
                                 a stored result of other input)
  403 origin not allowed: <origin>   (provision)
  400 home mismatch: bosun uses <path>   (provision)
  400 bad argument for <op>     (also retire --force: a forced retirement is an
                                 operator step on the box)
  413 request above 2 MiB or op input above 1 MiB
  503 bosun restarting
After an update-code op that changes bin/fm-bosun.py or
bin/bus-transports/tailscale.py, the Bosun answers it, refuses new ops with
503, waits up to 60 seconds for running ops, and exits 0 so its unit restarts
it on the new code.

GET /replies events (the event id is a byte offset in the mate's file):
  event: reply      id: <end offset>  data: {"offset": <start>, "b64": "<whole lines>"}
  event: caught-up  id: <offset>      data: {"offset": <offset>, "epoch": <unix s>}
  event: break                        data: {"reason": "<truncated|prefix-changed|missing|line-exceeds-bound|unsafe-file>"}
The request names Last-Event-ID (the next byte to send, default 0) and
X-FM-Prefix-SHA256 (the hash of the bytes before it). A reply event carries at
most 65536 bytes of whole lines. caught-up follows every read to the end of the
file and repeats every FM_BUS_KEEPALIVE seconds (30) while idle. A break event
ends the stream. A newer stream for the same mate ends the older one. The file
is sampled every 0.5 seconds and must be a regular file; an absent file is empty.

docs/remote-secondmates.md owns the transport overview; bin/mate-transports/https-sse.sh
is the laptop side.
"""
import base64
import hashlib
import importlib.util
import json
import os
import re
import select
import socket
import ssl
import stat
import subprocess
import sys
import threading
import time
import urllib.parse

BIN = os.path.dirname(os.path.abspath(__file__))


def _load_bus():
    spec = importlib.util.spec_from_file_location(
        "fm_bus_tailscale", os.path.join(BIN, "bus-transports", "tailscale.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ts = _load_bus()

CTL = "fm-remote-secondmate-control.sh"
MAX_OP_REQUEST = 2 * 1024 * 1024
MAX_OP_INPUT = 1024 * 1024
MAX_FETCH = 1048576
MAX_REPLY = 65536
RESULT_DAYS = 7
DRAIN_SECONDS = 60
REPLIES_LOG = "state/parent-replies.status"
REPLY_POLL = 0.5

MATE_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
HARNESS_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,31}$")
TOKEN_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:@+=/-]{0,127}$")
COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
INT_RE = re.compile(r"^[0-9]{1,10}$")
KEY_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_+-]{0,31}$")
TRACE_RE = re.compile(r"^[0-9a-f]{2}-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}$")
REL_RE = re.compile(r"^[A-Za-z0-9._][A-Za-z0-9._/-]{0,255}$")
OPTION_RE = re.compile(r"^(--[a-z][a-z0-9-]{0,31}(=[A-Za-z0-9._:@+/,=-]{0,255})?|[A-Za-z0-9._:@+/,=-]{1,256})$")
ID_EVENT_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$")


class Refusal(Exception):
    def __init__(self, code, reason):
        super().__init__(reason)
        self.code, self.reason = code, reason


def bad(op):
    return Refusal(400, "bad argument for %s" % op)


def need(cond, op):
    if not cond:
        raise bad(op)


def is_rel(value):
    return bool(REL_RE.match(value)) and ".." not in value.split("/") and "//" not in value


def is_int(value, low=0, high=None):
    return bool(INT_RE.match(value)) and int(value) >= low and (high is None or int(value) <= high)


# --- op table ---------------------------------------------------------------
# Each builder checks the laptop's arguments and returns the host argv. No
# argument ever names a script, a home or an absolute path.

def b_launch(mate, a):
    need(len(a) in (4, 5) and HARNESS_RE.match(a[0]) and (a[1] == "-" or TOKEN_RE.match(a[1]))
         and (a[2] == "-" or TOKEN_RE.match(a[2])) and a[3] in ("herdr", "rex")
         and (len(a) == 4 or TRACE_RE.match(a[4])), "launch")
    return [CTL, "launch", mate] + a


def b_relaunch(mate, a):
    need(len(a) == 3 and HARNESS_RE.match(a[0]) and all(v == "-" or TOKEN_RE.match(v) for v in a[1:]), "relaunch")
    return [CTL, "relaunch", mate] + a


def b_plain(verb):
    def build(mate, a):
        need(not a, verb)
        return [CTL, verb, mate]
    return build


def b_steer(mate, a):
    need(a in ([], ["fire-and-forget"]), "steer")
    return [CTL, "send-stdin", mate] + a


def b_steer_key(mate, a):
    need(len(a) == 1 and KEY_RE.match(a[0]), "steer-key")
    return [CTL, "key", mate, a[0]]


def b_capture(mate, a):
    need(len(a) <= 1 and all(is_int(v, 1, 100) for v in a), "capture")
    return [CTL, "capture", mate] + a


def b_fetch_file(mate, a):
    need(len(a) == 2 and is_int(a[1], 1, MAX_FETCH)
         and (a[0] == "state/home-summary.json" or (a[0].startswith("data/") and a[0].endswith(".md") and is_rel(a[0]))),
         "fetch-file")
    return ["fm-remote-file.sh", "get"] + a


def backend_args(op, a):
    need(len(a) == 1 and a[0] in ("herdr", "rex", "any"), op)
    return [] if a[0] == "any" else ["--backend", a[0]]


def b_ready(mate, a):
    return ["fm-remote-doctor.sh"] + backend_args("ready", a)


def b_repair(mate, a):
    return ["fm-remote-doctor.sh", "--fix", "--automatic"] + backend_args("repair", a)


def b_provision(mate, a):
    need(len(a) == 1 and a[0].startswith("/"), "provision")
    return ["fm-remote-home-provision.sh"]


def b_sync_code(mate, a):
    need(1 <= len(a) <= 2 and COMMIT_RE.match(a[0]) and (len(a) == 1 or a[1] in ("--ask-bundle", "--bundle-stdin")),
         "sync-code")
    return [CTL, "sync", mate] + a


def b_update_code(mate, a):
    need(2 <= len(a) <= 3 and a[0] == "--commit" and COMMIT_RE.match(a[1])
         and (len(a) == 2 or a[2] in ("--ask-bundle", "--bundle-stdin")), "update-code")
    return [CTL, "update", mate] + a


def b_inherit(mate, a):
    ok = a == ["generation"] or (
        len(a) == 5 and a[0] in ("put", "absent") and is_rel(a[1]) and is_int(a[2], 0, MAX_OP_INPUT)
        and SHA_RE.match(a[3]) and is_int(a[4]))
    need(ok, "inherit")
    return ["fm-remote-inherit.sh"] + a


def b_handoff(mate, a):
    if len(a) == 6 and a[0] == "put":
        need(is_rel(a[1]) and is_int(a[2], 1, MAX_OP_INPUT) and is_int(a[3], 0, MAX_OP_INPUT)
             and SHA_RE.match(a[4]) and is_int(a[5]), "handoff")
        return ["fm-remote-file.sh"] + a
    need(len(a) == 5 and a[0] == "receive" and is_rel(a[1]) and is_int(a[2], 0, MAX_OP_INPUT)
         and SHA_RE.match(a[3]) and is_int(a[4]), "handoff")
    return ["fm-backlog-receive.sh"] + a[1:]


def b_followup(mate, a):
    if len(a) == 2 and a[0] == "drain" and ID_EVENT_RE.match(a[1]):
        return ["fm-public-followup-collect.sh"] + a
    if len(a) == 3 and a[0] == "drop" and ID_EVENT_RE.match(a[1]) and ID_EVENT_RE.match(a[2]):
        return ["fm-public-followup-collect.sh"] + a
    need(len(a) == 2 and a[0] == "clear" and ID_EVENT_RE.match(a[1]), "followup")
    return ["fm-x-followup.sh", "--clear", a[1]]


def b_stow_report(mate, a):
    need(not a, "stow-report")
    return ["fm-startup-memory-budget.sh", "report"]


def b_extension_bind(mate, a):
    need(len(a) <= 16 and all(OPTION_RE.match(v) and ".." not in v for v in a), "extension-bind")
    return ["fm-extension.sh", "receive-transfer-bind"] + a


def b_retire(mate, a):
    # A forced retirement discards unlanded work, so it never crosses the network.
    need(not a, "retire")
    return [CTL, "retire", mate]


class Op:
    def __init__(self, build, kind="mate", write=True, stdin=False):
        self.build, self.kind, self.write, self.stdin = build, kind, write, stdin


OPS = {
    "launch": Op(b_launch),
    "relaunch": Op(b_relaunch),
    "stop": Op(b_plain("stop")),
    "state": Op(b_plain("state"), write=False),
    "route": Op(b_plain("route"), write=False),
    "observe": Op(b_plain("observe"), write=False),
    "steer": Op(b_steer, stdin=True),
    "steer-key": Op(b_steer_key),
    "capture": Op(b_capture, write=False),
    "fetch-file": Op(b_fetch_file, write=False),
    "read-replies": Op(None, kind="stream", write=False),
    "ready": Op(b_ready, kind="account", write=False),
    "repair": Op(b_repair, kind="account"),
    "provision": Op(b_provision, kind="provision", stdin=True),
    "sync-code": Op(b_sync_code, stdin=True),
    "update-code": Op(b_update_code, stdin=True),
    "inherit": Op(b_inherit, stdin=True),
    "handoff": Op(b_handoff, stdin=True),
    "followup": Op(b_followup),
    "stow-report": Op(b_stow_report, write=False),
    "extension-bind": Op(b_extension_bind, stdin=True),
    "retire": Op(b_retire),
}
DEFAULT_OFF = ("retire",)


# --- Bosun home -------------------------------------------------------------

class Home:
    def __init__(self, path):
        self.path = path
        self.config = os.path.join(path, "config")
        self.state = os.path.join(path, "state")
        self.results = os.path.join(self.state, "op-results")
        self.log_path = os.path.join(self.state, "bosun.log")
        self.mates_lock = threading.Lock()
        self.log_lock = threading.Lock()

    def setup(self):
        os.makedirs(self.config, mode=0o700, exist_ok=True)
        os.makedirs(self.results, mode=0o700, exist_ok=True)
        ops = os.path.join(self.config, "ops")
        if not os.path.exists(ops):
            ts.write_atomic(ops, "".join(n + "\n" for n in OPS if n not in DEFAULT_OFF))

    def lines(self, name):
        try:
            with open(os.path.join(self.config, name), encoding="utf-8") as fh:
                return [ln.strip() for ln in fh if ln.strip() and not ln.lstrip().startswith("#")]
        except FileNotFoundError:
            return None

    def enabled(self, op):
        names = self.lines("ops")
        return op in (names if names is not None else [n for n in OPS if n not in DEFAULT_OFF])

    def mates(self):
        found = {}
        for ln in self.lines("mates") or []:
            parts = ln.split()
            if len(parts) == 2 and MATE_RE.match(parts[0]) and os.path.isabs(parts[1]):
                found[parts[0]] = parts[1]
        return found

    def setting(self, key):
        for ln in self.lines("bosun") or []:
            k, _, v = ln.partition("=")
            if k.strip() == key:
                return v.strip()
        return ""

    def log(self, text):
        # A reason can quote caller bytes (an op name, an origin): one line each, always.
        text = "".join(c if c >= " " and c != "\x7f" else "?" for c in text)
        line = "%s %s\n" % (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), text)
        with self.log_lock:
            try:
                os.makedirs(self.state, mode=0o700, exist_ok=True)
                with open(self.log_path, "a", encoding="utf-8") as fh:
                    fh.write(line)
            except OSError as e:
                ts.log("bosun log failed: %s" % e)

    def register(self, mate, home):
        with self.mates_lock:
            current = "".join(ln + "\n" for ln in (self.lines("mates") or []))
            ts.write_atomic(os.path.join(self.config, "mates"), current + "%s %s\n" % (mate, home))

    def result_path(self, rid):
        return os.path.join(self.results, rid + ".json")

    def prune_results(self):
        cutoff = time.time() - RESULT_DAYS * 86400
        try:
            for name in os.listdir(self.results):
                path = os.path.join(self.results, name)
                if os.stat(path).st_mtime < cutoff:
                    os.remove(path)
        except OSError:
            pass


def read_marker(path):
    try:
        if os.path.islink(path):
            return None
        with open(path, encoding="utf-8") as fh:
            return fh.read()
    except OSError:
        return None


def mate_home(home, mate):
    """The registered home of <mate>, or a 403 refusal (section: refusals)."""
    refusal = Refusal(403, "unregistered mate: %s" % mate)
    path = home.mates().get(mate) if MATE_RE.match(mate or "") else None
    if not path or os.path.islink(path) or not os.path.isdir(path):
        raise refusal
    if (read_marker(os.path.join(path, ".fm-secondmate-home")) or "").strip() != mate:
        raise refusal
    if "route=remote" not in (read_marker(os.path.join(path, ".fm-secondmate-parent")) or "").splitlines():
        raise refusal
    return path


def manifest_check(home, mate, data):
    text = data.decode("utf-8", "replace")
    values = dict(ln.partition("=")[::2] for ln in text.splitlines() if "=" in ln and not ln.startswith("project="))
    try:
        id_ok = base64.b64decode(values.get("id_b64", ""), validate=True).decode() == mate
    except (ValueError, UnicodeDecodeError):
        id_ok = False
    if values.get("schema") != "fm-remote-home-provision.v1" or not id_ok:
        raise bad("provision")
    allowed = set(home.lines("clone-allowlist") or [])
    for ln in text.splitlines():
        if not ln.startswith("project="):
            continue
        fields = ln[len("project="):].split("|")
        try:
            origin = base64.b64decode(fields[1], validate=True).decode()
        except (IndexError, ValueError, UnicodeDecodeError):
            raise bad("provision")
        if origin not in allowed:
            raise Refusal(403, "origin not allowed: %s" % origin)


def file_sha256(path):
    try:
        with open(path, "rb") as fh:
            return hashlib.sha256(fh.read()).hexdigest()
    except OSError:
        return None


# --- HTTP -------------------------------------------------------------------

class BosunHandler(ts.Handler):
    server_version = "fm-bosun"

    def who(self):
        return self.server.identities.get(self.request.getpeercert(binary_form=True))

    def allowed(self, method, path, pair):
        if (method, path) in (("POST", "/op"), ("GET", "/replies")):
            return self.who() == pair  # only the pair's own client certificate
        return super().allowed(method, path, pair)

    def refuse(self, code, reason, detail=""):
        self.server.home.log("refused %d %s%s" % (code, reason, detail))
        self.reply(code, {"error": reason})

    def pair_of(self, u, method):
        pair = urllib.parse.parse_qs(u.query).get("pair", [""])[0]
        if not ts.NAME_RE.match(pair):
            self.refuse(400, "bad pair")
            return None
        if not self.allowed(method, u.path, pair):
            self.refuse(403, "forbidden")
            return None
        if pair not in self.server.queues:
            self.refuse(404, "unknown pair")
            return None
        return pair

    def do_POST(self):
        u = urllib.parse.urlsplit(self.path)
        if u.path != "/op":
            return super().do_POST()
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self.reply(411, {"error": "length required"})
        if length < 0 or length > MAX_OP_REQUEST:
            return self.refuse(413, "request above 2 MiB")
        body = self.rfile.read(length)
        if self.pair_of(u, "POST") is None:
            return
        try:
            self.run_op(body)
        except Refusal as r:
            self.refuse(r.code, r.reason)

    def route(self, method, body=None):
        u = urllib.parse.urlsplit(self.path)
        if u.path == "/replies" and method == "GET":
            if self.pair_of(u, "GET") is None:
                return
            mate = urllib.parse.parse_qs(u.query).get("mate", [""])[0]
            try:
                if not self.server.home.enabled("read-replies"):
                    raise Refusal(403, "op disabled: read-replies; enable it in the bosun config")
                path = mate_home(self.server.home, mate)
            except Refusal as r:
                return self.refuse(r.code, r.reason)
            return self.replies(mate, path)
        super().route(method, body)

    # --- POST /op ---------------------------------------------------------

    def run_op(self, body):
        server, home = self.server, self.server.home
        try:
            req = json.loads(body)
            rid, name, mate = req["id"], req["op"], req.get("mate") or ""
            args, stdin_b64 = req.get("args") or [], req.get("stdin") or ""
            if not (isinstance(rid, str) and ts.ID_RE.match(rid) and isinstance(name, str)
                    and isinstance(mate, str) and isinstance(args, list) and len(args) <= 16
                    and all(isinstance(a, str) for a in args) and isinstance(stdin_b64, str)):
                raise ValueError
        except (ValueError, KeyError, TypeError):
            raise Refusal(400, "bad request")
        op = OPS.get(name) if ts.NAME_RE.match(name) else None
        if op is None or op.kind == "stream":
            raise Refusal(400, "unknown op: %s" % name[:64])
        if not home.enabled(name):
            raise Refusal(403, "op disabled: %s; enable it in the bosun config" % name)
        if server.draining.is_set():
            return self.reply(503, {"error": "bosun restarting"})
        try:
            data = base64.b64decode(stdin_b64, validate=True)
        except ValueError:
            raise bad(name)
        if len(data) > MAX_OP_INPUT:
            raise Refusal(413, "op input above 1 MiB")
        # The replay lookup comes before the mate and argument checks: a resent
        # provision or retire must get its stored answer, not a refusal caused
        # by the state the first run changed.
        fingerprint = hashlib.sha256(json.dumps([name, mate, args]).encode() + b"\0" + data).hexdigest()
        with server.request_lock(rid):
            if op.write:
                stored = ts.read_json(home.result_path(rid)) if os.path.exists(home.result_path(rid)) else None
                if stored is not None:
                    if stored.get("fingerprint") != fingerprint:
                        raise Refusal(409, "request id already used for another request")
                    return self.reply(200, dict(stored["answer"], replayed=True))
            if data and not op.stdin:
                raise bad(name)
            argv = op.build(mate, args)
            if op.kind == "mate":
                target = mate_home(home, mate)
            elif op.kind == "account":
                need(mate == "", name)
                target = home.path
            else:
                target = self.provision_home(mate, args[0], data)
            watched = server.code_hashes() if name == "update-code" else None
            outcome = self.run_entrypoint(target, argv, data)
            if outcome is None:
                home.log("cancelled op=%s mate=%s id=%s: the client went away" % (name, mate, rid))
                return
            rc, out, err = outcome
            if op.kind == "provision" and rc == 0:
                rc, err = self.register_provisioned(mate, target, rc, err)
            answer = {"id": rid, "rc": rc, "stdout": base64.b64encode(out).decode(),
                      "stderr": base64.b64encode(err).decode(), "replayed": False}
            if op.write:
                home.prune_results()
                ts.write_atomic(home.result_path(rid), json.dumps(
                    {"op": name, "mate": mate, "fingerprint": fingerprint, "answer": answer}))
            self.reply(200, answer)
        if watched is not None and rc == 0 and server.code_hashes() != watched:
            server.restart("update-code changed the Bosun's own code")

    def provision_home(self, mate, expected, data):
        home = self.server.home
        if not MATE_RE.match(mate) or mate in (".", ".."):
            raise bad("provision")
        if mate in home.mates():
            raise Refusal(409, "already registered: %s" % mate)
        root = home.setting("homes_root")
        if not root or not os.path.isabs(root):
            raise Refusal(400, "bad argument for provision: homes_root is not set in the bosun config")
        computed = os.path.join(root, mate)
        if os.path.normpath(expected) != computed:
            raise Refusal(400, "home mismatch: bosun uses %s" % computed)
        manifest_check(home, mate, data)
        return computed

    def register_provisioned(self, mate, path, rc, err):
        try:
            mate_ok = (read_marker(os.path.join(path, ".fm-secondmate-home")) or "").strip() == mate and \
                "route=remote" in (read_marker(os.path.join(path, ".fm-secondmate-parent")) or "").splitlines()
            if not mate_ok:
                raise OSError("the home markers do not name this mate with route=remote")
            self.server.home.register(mate, path)
        except OSError as e:
            return 1, err + ("error: provisioned home was not registered: %s\n" % e).encode()
        return rc, err

    def client_gone(self):
        sock = self.request
        try:
            ready, _, _ = select.select([sock], [], [], 0)
            if not ready:
                return False
            sock.settimeout(0.05)
            try:
                return sock.recv(1) == b""
            finally:
                sock.settimeout(self.timeout)
        except (socket.timeout, ssl.SSLWantReadError):
            return False
        except (OSError, ValueError):
            return True

    def run_entrypoint(self, home_path, argv, data):
        """Run one op. Return (rc, stdout, stderr), or None when the client went away."""
        server = self.server
        enc = lambda raw: base64.b64encode(raw).decode()  # noqa: E731
        cmd = [server.entrypoint, "1", enc(server.root.encode()), enc(home_path.encode()),
               enc(b"\0".join(a.encode() for a in argv) + b"\0")]
        env = {k: v for k, v in os.environ.items() if not k.startswith("FMBUS_")}
        try:
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, env=env, cwd=server.root)
        except OSError as e:
            server.home.log("entrypoint failed to start: %s" % e)
            raise Refusal(500, "cannot start the entrypoint")
        box = {}
        worker = threading.Thread(target=lambda: box.update(out=proc.communicate(data)), daemon=True)
        with server.inflight_lock:
            server.inflight += 1
        try:
            worker.start()
            while worker.is_alive():
                worker.join(0.5)
                if worker.is_alive() and self.client_gone():
                    proc.terminate()
                    try:
                        proc.wait(10)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                    worker.join(5)
                    return None
        finally:
            with server.inflight_lock:
                server.inflight -= 1
        out, err = box.get("out", (b"", b""))
        # A signal death reads as the shell would report it, never as a negative code.
        rc = proc.returncode if proc.returncode >= 0 else 128 - proc.returncode
        return rc, out, err

    # --- GET /replies -----------------------------------------------------

    def event(self, name, data, eid=None):
        text = "event: %s\n" % name
        if eid is not None:
            text += "id: %d\n" % eid
        self.wfile.write((text + "data: %s\n\n" % json.dumps(data, separators=(",", ":"))).encode())

    def replies(self, mate, home_path):
        try:
            sent = max(int(self.headers.get("Last-Event-ID", "0")), 0)
        except ValueError:
            sent = 0
        prefix = (self.headers.get("X-FM-Prefix-SHA256") or hashlib.sha256(b"").hexdigest()).lower()
        path = os.path.join(home_path, REPLIES_LOG)
        token = object()
        self.server.reply_streams[mate] = token  # a newer stream ends this one
        keepalive = ts.env_float("FM_BUS_KEEPALIVE", 30)
        try:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            key, last_caught = "unread", None
            empty = hashlib.sha256(b"").hexdigest()
            while self.server.reply_streams.get(mate) is token:
                new_key = log_key(path)
                if new_key is None:
                    return self.event("break", {"reason": "unsafe-file"})
                if new_key != key:
                    key = new_key
                    if new_key == "absent":
                        if sent or prefix != empty:
                            return self.event("break", {"reason": "missing"})
                        content = b""
                    else:
                        content = read_log(path)
                        if content is None:
                            return self.event("break", {"reason": "unsafe-file"})
                    if len(content) < sent:
                        return self.event("break", {"reason": "truncated"})
                    if hashlib.sha256(content[:sent]).hexdigest() != prefix:
                        return self.event("break", {"reason": "prefix-changed"})
                    chunk = content[sent:sent + MAX_REPLY]
                    whole = chunk[:chunk.rfind(b"\n") + 1]
                    if whole:
                        self.event("reply", {"offset": sent, "b64": base64.b64encode(whole).decode()}, sent + len(whole))
                        sent += len(whole)
                        prefix = hashlib.sha256(content[:sent]).hexdigest()
                        key, last_caught = "unread", None  # look again at once
                        continue
                    if len(content) - sent >= MAX_REPLY:
                        return self.event("break", {"reason": "line-exceeds-bound"})
                now = time.monotonic()
                if last_caught is None or now - last_caught >= keepalive:
                    self.event("caught-up", {"offset": sent, "epoch": int(time.time())}, sent)
                    last_caught = now
                time.sleep(REPLY_POLL)
        except (OSError, ssl.SSLError):
            return  # the client went away
        finally:
            if self.server.reply_streams.get(mate) is token:
                self.server.reply_streams.pop(mate, None)


def log_key(path):
    """The change key of the reply log: "absent", a stat tuple, or None when it is not a regular file."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return "absent"
    except OSError:
        return None
    if not stat.S_ISREG(st.st_mode):
        return None
    return (st.st_size, st.st_mtime_ns, st.st_ctime_ns, st.st_ino, st.st_dev)


def read_log(path):
    """The bytes of a regular reply log, or None when it changed into something else."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    except OSError:
        return None
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        chunks = []
        while True:
            block = os.read(fd, 1 << 20)
            if not block:
                return b"".join(chunks)
            chunks.append(block)
    finally:
        os.close(fd)


# --- service ----------------------------------------------------------------

def port_from(name, default):
    raw = os.environ.get(name, "") or str(default)
    if not raw.isdigit() or not 1 <= int(raw) <= 65535:
        raise ts.ConfigError("%s must be a whole number from 1 to 65535, not %r" % (name, raw))
    return int(raw)


def make_bosun(cfg):
    listen_port = port_from("FM_BOSUN_LISTEN_PORT", 48000)
    port_from("FM_BOSUN_PORT", 8000)  # only tailscale serve uses it, but a bad value is a setup error
    # The Bosun owns its bind address: the listen key of config/fmbus is ignored.
    cfg.conf["listen"] = "127.0.0.1:%d" % listen_port
    service = ts.make_service(cfg)
    service.RequestHandlerClass = BosunHandler
    home = Home(cfg.home)
    home.setup()
    service.home = home
    service.root = os.environ.get("FM_BOSUN_ROOT") or os.path.dirname(BIN)
    service.entrypoint = os.environ.get("FM_BOSUN_ENTRYPOINT") or os.path.join(
        service.root, "bin", "fm-remote-entrypoint.sh")
    service.reply_streams = {}
    service.inflight, service.inflight_lock = 0, threading.Lock()
    service.draining = threading.Event()
    locks, locks_guard = {}, threading.Lock()

    class RequestLock:
        def __init__(self, rid):
            self.rid = rid

        def __enter__(self):
            with locks_guard:
                entry = locks.setdefault(self.rid, [threading.Lock(), 0])
                entry[1] += 1
            entry[0].acquire()

        def __exit__(self, *exc):
            with locks_guard:
                entry = locks[self.rid]
                entry[0].release()
                entry[1] -= 1
                if entry[1] == 0:
                    del locks[self.rid]

    service.request_lock = RequestLock
    watched = [os.path.join(service.root, "bin", "fm-bosun.py"),
               os.path.join(service.root, "bin", "bus-transports", "tailscale.py")]
    service.code_hashes = lambda: [file_sha256(p) for p in watched]

    def restart(reason):
        if service.draining.is_set():
            return
        service.draining.set()
        home.log("restarting: %s" % reason)

        def drain():
            deadline = time.monotonic() + ts.env_float("FM_BOSUN_DRAIN_SECONDS", DRAIN_SECONDS)
            while time.monotonic() < deadline:
                with service.inflight_lock:
                    if service.inflight <= 0:
                        break
                time.sleep(0.2)
            service.shutdown()

        threading.Thread(target=drain, daemon=True).start()

    service.restart = restart
    return service


def cmd_serve(cfg, args):
    service = make_bosun(cfg)
    ts.log("bosun serving https://%s:%d" % service.server_address[:2])
    try:
        service.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if not argv or argv[0] != "serve":
        print("fm-bosun.py: only serve is supported; run it through bin/fm-bus.sh run serve", file=sys.stderr)
        return 2
    args = ts.build_parser().parse_args(argv)
    cfg = ts.Config(ts.home_of(args))
    try:
        return cmd_serve(cfg, args)
    except ts.ConfigError as e:
        print("fm-bosun.py: config error: %s" % e, file=sys.stderr)
        return 3


if __name__ == "__main__":
    sys.exit(main())
