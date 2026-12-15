#!/usr/bin/env python3
"""tailscale.py - the tailscale transport of the firstmate message bus.

One standard-library file with a service (serve) and a client (send,
listen, check, flush, open-tasks). A client home POSTs each message to the
service. The service pushes server-to-client messages over one held-open
Server-Sent Events (SSE) stream per pair. There is no long polling and no timer
that asks the service for new messages. Both ends use mutual TLS with
self-signed certificates, so no shared secret exists and only public
certificates are ever copied between machines.

Usage (run through bin/fm-bus.sh, which parses config/fmbus):
  tailscale.py serve
  tailscale.py send --kind <kind> [--re <id>] [--id <id>] [--pair <pair>]
                    [--route <mate>] [--requester <mate>]
                    [--body <text> | --body-file <file|->]
  tailscale.py listen
  tailscale.py check
  tailscale.py flush
  tailscale.py open-tasks
  tailscale.py mate-op --op <name> [--mate <id>] [--id <request-id>] [-- <arg>...]
Every verb takes an optional --home <FM_HOME>. The home defaults to FM_HOME.

Config: this script reads no file. bin/fm-bus.sh exports each config/fmbus key
as FMBUS_<KEY in upper case>: FMBUS_ENABLED (default true), FMBUS_ROLE
(client|server), FMBUS_PAIR, FMBUS_PAIRS, FMBUS_URL, FMBUS_SERVER_CERT,
FMBUS_SERVER_KEY, FMBUS_CLIENT_CERT, FMBUS_CLIENT_KEY, FMBUS_CLIENT_CERTS
(<pair>:<cert>,...), FMBUS_LISTEN (default 127.0.0.1:8443), FMBUS_QUEUE_DIR,
FMBUS_DOORBELL_PANE, FMBUS_DOORBELL_MATCH and FMBUS_PEER_UP_AFTER (minutes).
The ack and silence limits belong to the front door and are not read here.
A server home sends and listens with its own server cert and key unless it sets
a client cert and key. The service trusts those for POST /out and for reading
every pair. The code never infers a role from a host name or other variable.

Exit codes: 0 success, 2 usage error (an unsupported verb included), 3 config
error, 4 the network step failed.

State: <home>/state/fmbus/ (outbox/, tasks/, cursor/). Only this file writes it.

serve      Run the service until killed. It binds only 127.0.0.1 and prints
           one "serving" line on stderr. Wire contract:
             POST /in?pair=<p>   client certificate of pair p, one message
             POST /out?pair=<p>  server certificate, one message
             GET  /out?pair=<p>  client certificate of p or server certificate;
                                 SSE, Last-Event-ID replays later messages
             GET  /in?pair=<p>   server certificate; SSE, so a server home
                                 hears client messages without polling
             GET  /health        any trusted certificate
           A message is {"id","kind","re","body"} plus an optional "route"
           on a task. A stored one answers 200 {"seq": n, "duplicate": bool}
           only after an fsync. An older service drops "route" silently, which
           is safe: a route is only a hint.
send       Deliver one message. Either role may send a task, and the sender
           records it, so the ack, done and failed that come back close it.
           A server with exactly one pair needs no --pair.
           --route <mate> is a hint on a task: the receiver may route by scope.
           --requester <mate> names the local mate that asked for the task. It
           stays in the sender's own task record and never goes on the wire:
           the note for each message about the task then names it, so the
           sender can pass the result back to that mate.
           On HTTP 200 it prints "delivered <id> <pair>"
           and exits 0. Otherwise it keeps the message in the home outbox,
           prints nothing on stdout, names the id on stderr and exits 4.
flush      Resend every queued outbox message with its original id. Prints
           nothing. Exits 0 when the outbox is empty, 4 when a send failed.
listen     The daemon. A client reads GET /out for its pair, a server reads
           GET /in for each of its pairs. Each message goes to the home with
           fm-inbox.sh note --request-id <id> before the cursor is saved. The
           note starts "fmbus <kind> pair=<p> id=<id> re=<re>", then
           " route=<mate>" when a task carries one and " requester=<mate>"
           when the task it answers has one.
           WHERE FMBUS_DOORBELL_PANE is set, a note that is new to the home
           also rings that tmux pane once, after the cursor is saved
           (bin/fm-bus-doorbell.sh owns the guards and the fixed line). A
           replayed id rings nothing. At most one ring per 5 seconds. A ring
           that fails or is skipped logs one line and changes nothing else.
           Each time a stream connects, the listener resends the outbox of
           that pair (the flush path, original ids). WHEN the stream was down
           for FMBUS_PEER_UP_AFTER minutes (default 3) or more, it then saves
           one note "fmbus peer-up pair=<p> down=<14m> resent=<n>" and rings
           like any new note. A shorter outage saves nothing, and a break
           saves nothing. Each stream times its own outage, from the moment
           the listener noticed the break.
open-tasks One line per task this home sent and that is not finished:
             <task-id>\t<sent_epoch>\t<ack_epoch or ->\t<last_status_epoch or ->
           A task is finished when its done or failed message is received.
           last_status_epoch is the newest status, question, blocked, done or
           failed message. It reads local state and never touches the network.
check      GET /health with the client certificate. Exit 0 on 200, 4 otherwise.
mate-op    (client) POST /op to the Bosun (bin/fm-bosun.py owns the wire contract)
           with stdin as the op input. It writes the op's stdout and stderr and
           exits with the op's exit code. A 4xx refusal prints "bosun refused:
           <reason>" and exits 254; a lost answer or a 5xx exits 255. Without
           --id it makes a new request id, so unrelated calls never replay.
listen     (client, also) one reply stream per subscribed second mate: a folder
           state/fmbus/replies/<mate>/ subscribes it (rescanned every
           FM_BUS_REPLY_RESCAN seconds, default 30). GET /replies resumes at
           the size of the spool state/fmbus/replies/<mate>/state/parent-replies.status
           with that file's SHA-256 as the prefix. A reply event whose offset
           equals the spool size is appended and fsynced; a lower offset is a
           replay and is skipped; a higher one is a gap. A caught-up event
           writes "<offset> <epoch>" to caught-up, with this host's receive
           time as the epoch. A break event or a gap writes the reason to
           break and stops that stream until the file is removed. Reply events
           write no inbox note and ring no doorbell.

Environment: FM_BUS_INBOX (fm-inbox.sh path), FM_BUS_DOORBELL_GAP (5 s),
FM_BUS_NET_TIMEOUT (10 s),
FM_BUS_KEEPALIVE (30 s), FM_BUS_SILENCE_TIMEOUT (90 s), FM_BUS_BACKOFF_MIN
(1 s), FM_BUS_BACKOFF_MAX (30 s) and FM_BUS_PEER_UP_AFTER_SECONDS (overrides
the peer-up setting). FM_BUS_DOORBELL_GAP and the last five exist so tests can
shrink the ring and stream rules to seconds.
"""
import argparse
import http.client
import http.server
import json
import os
import re
import secrets
import base64
import hashlib
import signal
import ssl
import subprocess
import sys
import threading
import time
import urllib.parse

KINDS = ("task", "steer", "answer", "status", "question", "ack", "done", "failed", "blocked")
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
MAX_BODY = 65536
MAX_REQUEST = MAX_BODY * 2  # JSON escaping can double a body.
# Same credential patterns as the git transport, so both refuse the same text.
CRED_RE = re.compile(
    r"(glpat-[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}"
    r"|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|sk-ant-[A-Za-z0-9_-]{10,}"
    r"|sk-[A-Za-z0-9]{32,}|-----BEGIN [A-Z ]*PRIVATE KEY-----"
    r"|[Aa]uthorization:\s*(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{12,}"
    r"|://[^/\s@]+:[^/\s@]+@"
    r"|(password|passwd|secret|token|api[_-]?key)[A-Za-z_-]*\s*=\s*\S{8,})"
)
KNOWN_KEYS = (
    "enabled", "role", "transport", "pair", "pairs", "url", "remote", "server_cert",
    "server_key", "client_cert", "client_key", "client_certs", "listen", "queue_dir",
    "ack_limit", "silence_limit", "doorbell_pane", "doorbell_match", "peer_up_after",
)
PEM_RE = re.compile(r"-----BEGIN CERTIFICATE-----.+?-----END CERTIFICATE-----", re.S)


class ConfigError(Exception):
    """A missing or invalid config value. Exit 3."""


def log(text):
    print("tailscale: " + text, file=sys.stderr, flush=True)


def env_float(name, default):
    try:
        return float(os.environ.get(name, default))
    except ValueError:
        return float(default)


# --- config -----------------------------------------------------------------

class Config:
    def __init__(self, home):
        self.home = home
        # Only bin/fm-bus.sh parses config/fmbus. It exports each key as
        # FMBUS_<KEY>, so this script never reads the file itself.
        self.conf = {k[6:].lower(): v for k, v in os.environ.items() if k.startswith("FMBUS_") and v != ""}
        self.exists = bool(self.conf)
        self.state = os.path.join(home, "state", "fmbus")

    def get(self, key, default=""):
        return self.conf.get(key, default)

    def need(self, key):
        value = self.conf.get(key, "")
        if not value:
            raise ConfigError("FMBUS_%s is not set" % key.upper())
        return value

    @property
    def enabled(self):
        return self.conf.get("enabled", "true").lower() != "false"

    @property
    def role(self):
        role = self.need("role")
        if role not in ("client", "server"):
            raise ConfigError("role must be client or server")
        return role

    @property
    def pairs(self):
        pairs = [p.strip() for p in self.need("pairs").split(",") if p.strip()]
        for p in pairs:
            if not NAME_RE.match(p):
                raise ConfigError("bad pair name %r" % p)
        return pairs

    @property
    def pair(self):
        pair = self.need("pair")
        if not NAME_RE.match(pair):
            raise ConfigError("bad pair name %r" % pair)
        return pair

    @property
    def listen_addr(self):
        host, _, port = self.conf.get("listen", "127.0.0.1:8443").rpartition(":")
        if not host or not port.isdigit():
            raise ConfigError("listen must be 127.0.0.1:<port>")
        return host, int(port)

    def need_exists(self):
        if not self.exists:
            raise ConfigError("no FMBUS_* settings: run this through bin/fm-bus.sh")

    def endpoint(self):
        """Return (url, trusted server cert, own cert, own key) for a client call."""
        self.need_exists()
        if self.role == "client":
            return (self.need("url"), self.need("server_cert"),
                    self.need("client_cert"), self.need("client_key"))
        host, port = self.listen_addr
        return (self.conf.get("url") or "https://%s:%d" % (host, port),
                self.need("server_cert"),
                self.conf.get("client_cert") or self.need("server_cert"),
                self.conf.get("client_key") or self.need("server_key"))


def home_of(args):
    home = args.home or os.environ.get("FM_HOME")
    if not home:
        print("tailscale: no home: pass --home or set FM_HOME", file=sys.stderr)
        sys.exit(2)
    return home


# --- TLS --------------------------------------------------------------------

def cert_der(path):
    try:
        with open(path, encoding="utf-8") as fh:
            m = PEM_RE.search(fh.read())
    except OSError as e:
        raise ConfigError("cannot read certificate %s: %s" % (path, e.strerror))
    if not m:
        raise ConfigError("no certificate in %s" % path)
    return ssl.PEM_cert_to_DER_cert(m.group(0))


def loosen(ctx):
    # The trust store holds exactly one pinned self-signed certificate. The
    # default strict mode rejects a self-signed anchor that lacks CA extensions.
    ctx.verify_flags &= ~ssl.VERIFY_X509_STRICT
    ctx.verify_flags |= ssl.VERIFY_X509_PARTIAL_CHAIN
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    return ctx


def client_context(server_cert, cert, key):
    ctx = loosen(ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT))
    ctx.verify_mode = ssl.CERT_REQUIRED
    # The pinned certificate is the only trust anchor, so a host name check adds nothing.
    ctx.check_hostname = False
    try:
        ctx.load_verify_locations(cafile=server_cert)
        ctx.load_cert_chain(cert, key)
    except (OSError, ssl.SSLError) as e:
        raise ConfigError("cannot load the TLS files: %s" % e)
    return ctx


def server_context(cfg, trusted):
    ctx = loosen(ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER))
    ctx.verify_mode = ssl.CERT_REQUIRED
    try:
        ctx.load_cert_chain(cfg.need("server_cert"), cfg.need("server_key"))
        for path in trusted:
            ctx.load_verify_locations(cafile=path)
    except (OSError, ssl.SSLError) as e:
        raise ConfigError("cannot load the TLS files: %s" % e)
    return ctx


def connect(cfg, timeout):
    url, server_cert, cert, key = cfg.endpoint()
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https" or not u.hostname:
        raise ConfigError("url must be https://<host>[:<port>]")
    return http.client.HTTPSConnection(
        u.hostname, u.port or 443, timeout=timeout,
        context=client_context(server_cert, cert, key))


# --- service: durable queue -------------------------------------------------

class Queue:
    """One append-only JSON Lines file. Only the service process writes it."""

    def __init__(self, path):
        self.path = path
        self.cond = threading.Condition()
        # ponytail: the whole queue stays in memory. Fine for a low-volume bus,
        # index file offsets instead if a queue ever outgrows memory.
        self.msgs = []
        self.ids = {}
        self._load()

    def _load(self):
        try:
            with open(self.path, "rb") as fh:
                data = fh.read()
        except FileNotFoundError:
            return
        used = 0
        for line in data.splitlines(keepends=True):
            if not line.endswith(b"\n"):
                break
            used += len(line)
            try:
                rec = json.loads(line)
                if rec["seq"] != len(self.msgs) + 1:
                    raise ValueError("sequence gap")
                self.ids[rec["id"]] = rec["seq"]
                self.msgs.append(rec)
            except (ValueError, KeyError, TypeError):
                log("skipped a bad line in %s" % self.path)
        # A crash can leave a half-written last line. Its sender never got a
        # 200, so dropping it is safe and keeps the next append on a clean line.
        if used < len(data):
            with open(self.path, "r+b") as fh:
                fh.truncate(used)

    def add(self, msg):
        """Append msg and fsync it. Return (seq, duplicate)."""
        with self.cond:
            if msg["id"] in self.ids:
                return self.ids[msg["id"]], True
            seq = len(self.msgs) + 1
            rec = dict(seq=seq, **msg)
            line = (json.dumps(rec, separators=(",", ":")) + "\n").encode()
            fd = os.open(self.path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
            try:
                before = os.fstat(fd).st_size
                try:
                    view = memoryview(line)
                    while view:
                        view = view[os.write(fd, view):]
                    os.fsync(fd)
                except OSError:
                    os.ftruncate(fd, before)  # never leave a torn line behind
                    raise
            finally:
                os.close(fd)
            if seq == 1:
                dfd = os.open(os.path.dirname(self.path), os.O_RDONLY)
                try:
                    os.fsync(dfd)
                finally:
                    os.close(dfd)
            self.msgs.append(rec)
            self.ids[msg["id"]] = seq
            self.cond.notify_all()
            return seq, False

    def after(self, seq):
        return self.msgs[max(seq, 0):]


def parse_message(raw):
    """Return (message, None) or (None, reason)."""
    try:
        obj = json.loads(raw)
    except (ValueError, UnicodeDecodeError):
        return None, "body is not JSON"
    if not isinstance(obj, dict):
        return None, "body is not a JSON object"
    return check_message(obj.get("id"), obj.get("kind"), obj.get("re"), obj.get("body"), obj.get("route"))


def check_message(mid, kind, re_id, body, route=None):
    if not isinstance(mid, str) or not ID_RE.match(mid):
        return None, "bad id"
    if kind not in KINDS:
        return None, "bad kind"
    re_id = "" if re_id is None else re_id
    if not isinstance(re_id, str) or (re_id and not ID_RE.match(re_id)):
        return None, "bad re"
    body = "" if body is None else body
    if not isinstance(body, str) or len(body.encode("utf-8")) > MAX_BODY:
        return None, "bad or oversize body"
    if CRED_RE.search(body):
        return None, "the body looks like it holds a credential"
    msg = {"id": mid, "kind": kind, "re": re_id, "body": body}
    if route is not None:
        # Only a task is routed. The field is added only when set, so a message
        # without a route keeps the wire shape every older peer already reads.
        if kind != "task" or not isinstance(route, str) or not NAME_RE.match(route):
            return None, "bad route"
        msg["route"] = route
    return msg, None


# --- service: HTTP ----------------------------------------------------------

class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "fm-bus"
    timeout = 30

    def setup(self):
        # The handshake runs here, in the connection thread, so one slow or
        # hostile client cannot stall the accept loop.
        self.request.settimeout(10)
        self.request = self.server.tls.wrap_socket(self.request, server_side=True)
        super().setup()

    def finish(self):
        try:
            super().finish()
        finally:
            self.request.close()  # wrap_socket detached the original socket

    def log_message(self, fmt, *args):
        pass

    def reply(self, code, obj=None, text=None):
        body = text.encode() if text is not None else json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain" if text is not None else "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def allowed(self, method, path, pair):
        who = self.server.identities.get(self.request.getpeercert(binary_form=True))
        if who is None:
            return False
        if who == "box":
            return (method, path) in (("POST", "/out"), ("GET", "/out"), ("GET", "/in"))
        return who == pair and (method, path) in (("POST", "/in"), ("GET", "/out"))

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self.reply(411, {"error": "length required"})
        if length < 0 or length > MAX_REQUEST:
            return self.reply(413, {"error": "too large"})
        # Read the body before any answer: closing a socket that still holds
        # unread bytes sends a reset, and the client then loses even a 403.
        self.route("POST", self.rfile.read(length))

    def route(self, method, body=None):
        u = urllib.parse.urlsplit(self.path)
        if u.path == "/health" and method == "GET":
            if self.server.identities.get(self.request.getpeercert(binary_form=True)) is None:
                return self.reply(403, {"error": "forbidden"})
            return self.reply(200, text="fm-bus ok\n")
        if u.path not in ("/in", "/out"):
            return self.reply(404, {"error": "not found"})
        pair = urllib.parse.parse_qs(u.query).get("pair", [""])[0]
        if not NAME_RE.match(pair):
            return self.reply(400, {"error": "bad pair"})
        # Authorize before looking the pair up, so a client learns nothing about other pairs.
        if not self.allowed(method, u.path, pair):
            return self.reply(403, {"error": "forbidden"})
        queues = self.server.queues.get(pair)
        if queues is None:
            return self.reply(404, {"error": "unknown pair"})
        queue = queues[u.path[1:]]
        if method == "POST":
            return self.post(queue, body)
        self.stream(queue)

    def post(self, queue, body):
        msg, why = parse_message(body)
        if msg is None:
            return self.reply(400, {"error": why})
        try:
            seq, duplicate = queue.add(msg)
        except OSError as e:
            log("append failed: %s" % e)
            return self.reply(500, {"error": "storage failure"})
        self.reply(200, {"seq": seq, "duplicate": duplicate})

    def stream(self, queue):
        try:
            cursor = max(int(self.headers.get("Last-Event-ID", "0")), 0)
        except ValueError:
            cursor = 0
        keepalive = env_float("FM_BUS_KEEPALIVE", 30)
        try:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            while True:
                with queue.cond:
                    batch = queue.after(cursor)
                    if not batch:
                        queue.cond.wait(keepalive)
                        batch = queue.after(cursor)
                if not batch:
                    self.wfile.write(b": ka\n\n")
                for rec in batch:
                    self.wfile.write(("id: %d\ndata: %s\n\n" % (
                        rec["seq"], json.dumps(rec, separators=(",", ":")))).encode())
                    cursor = rec["seq"]
        except (OSError, ssl.SSLError):
            return  # the client went away


class Service(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 64

    def handle_error(self, request, client_address):
        log("connection from %s refused: %s" % (client_address[0], sys.exc_info()[1]))


def make_service(cfg):
    cfg.need_exists()
    if cfg.role != "server":
        raise ConfigError("serve needs role=server")
    host, port = cfg.listen_addr
    # The service never listens beyond loopback: tailscale serve forwards to it.
    if host != "127.0.0.1":
        raise ConfigError("listen must use 127.0.0.1")
    pairs = cfg.pairs
    boxes = [cfg.need("server_cert")] + ([cfg.conf["client_cert"]] if cfg.get("client_cert") else [])
    identities = {}
    trusted = list(boxes)
    for path in boxes:
        identities[cert_der(path)] = "box"
    for entry in cfg.need("client_certs").split(","):
        pair, _, path = entry.strip().partition(":")
        if pair not in pairs or not path:
            raise ConfigError("client_certs entry %r does not name a pair of this server" % entry)
        der = cert_der(path)
        if identities.setdefault(der, pair) != pair:
            raise ConfigError("one certificate is trusted for two roles")
        trusted.append(path)
    root = cfg.need("queue_dir")
    queues = {}
    for pair in pairs:
        os.makedirs(os.path.join(root, pair), mode=0o700, exist_ok=True)
        queues[pair] = {d: Queue(os.path.join(root, pair, d + ".jsonl")) for d in ("in", "out")}
    tls = server_context(cfg, trusted)
    service = Service((host, port), Handler)
    service.tls, service.identities, service.queues = tls, identities, queues
    return service


def cmd_serve(cfg, args):
    service = make_service(cfg)
    log("serving https://%s:%d" % service.server_address[:2])
    try:
        service.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


# --- client: state files ----------------------------------------------------

def write_atomic(path, text):
    """Write text so a reader sees the old or the new file, never a torn one."""
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    tmp = "%s.%d.tmp" % (path, os.getpid())
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, text.encode())
        os.fsync(fd)
    finally:
        os.close(fd)
    os.replace(tmp, path)


def read_json(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except FileNotFoundError:
        return None


def task_path(cfg, tid):
    return os.path.join(cfg.state, "tasks", tid + ".json")


def note_task_event(cfg, msg):
    rec = read_json(task_path(cfg, msg["re"])) if msg["re"] else None
    if rec is None:
        return
    now = int(time.time())
    if msg["kind"] == "ack" and rec["ack"] is None:
        rec["ack"] = now
    if msg["kind"] in ("status", "question", "blocked", "done", "failed"):
        rec["status"] = now
    if msg["kind"] in ("done", "failed"):
        rec["finished"] = True
    write_atomic(task_path(cfg, msg["re"]), json.dumps(rec))


def requester_of(cfg, tid):
    rec = read_json(task_path(cfg, tid)) if tid else None
    return (rec or {}).get("requester")


def cmd_open_tasks(cfg, args):
    tasks = []
    tdir = os.path.join(cfg.state, "tasks")
    for name in os.listdir(tdir) if os.path.isdir(tdir) else ():
        rec = read_json(os.path.join(tdir, name)) if name.endswith(".json") else None
        if rec and not rec["finished"]:
            tasks.append((rec["sent"], name[:-5], rec))
    for sent, tid, rec in sorted(tasks):
        print("%s\t%d\t%s\t%s" % (tid, sent, "-" if rec["ack"] is None else rec["ack"],
                                  "-" if rec["status"] is None else rec["status"]))
    return 0


# --- client: send, flush, ping ----------------------------------------------

def post(cfg, route, pair, msg):
    """POST one message. Return the HTTP status, or None when the network step failed."""
    payload = json.dumps(msg).encode()
    conn = connect(cfg, env_float("FM_BUS_NET_TIMEOUT", 10))
    try:
        conn.request("POST", "/%s?pair=%s" % (route, urllib.parse.quote(pair)), body=payload,
                     headers={"Content-Type": "application/json"})
        resp = conn.getresponse()
        resp.read()
        return resp.status
    except (OSError, http.client.HTTPException) as e:
        log("network step failed: %s" % e)
        return None
    finally:
        conn.close()


def outbox_path(cfg, mid):
    return os.path.join(cfg.state, "outbox", mid + ".json")


def cmd_send(cfg, args):
    cfg.need_exists()
    role = cfg.role
    if args.kind not in KINDS:
        print("tailscale: kind must be one of: %s" % " ".join(KINDS), file=sys.stderr)
        return 2
    if args.body is not None and args.body_file is not None:
        print("tailscale: pass --body or --body-file, not both", file=sys.stderr)
        return 2
    if args.body_file is not None:
        try:
            with (sys.stdin if args.body_file == "-" else open(args.body_file, encoding="utf-8")) as fh:
                body = fh.read()
        except OSError as e:
            print("tailscale: cannot read the body file: %s" % e.strerror, file=sys.stderr)
            return 2
    else:
        body = args.body or ""
    if role == "client":
        pair, route = cfg.pair, "in"
        if args.pair and args.pair != pair:
            print("tailscale: a client has one pair: %s" % pair, file=sys.stderr)
            return 2
    else:
        pair, route = args.pair, "out"
        if not pair and len(cfg.pairs) == 1:
            pair = cfg.pairs[0]  # the one-pair fleet needs no flag
        if pair not in cfg.pairs:
            print("tailscale: a server send needs --pair <one of its pairs>", file=sys.stderr)
            return 2
    mid = args.id or "%d-%s" % (time.time(), secrets.token_hex(4))
    msg, why = check_message(mid, args.kind, args.re, body, args.route)
    if msg is None:
        print("tailscale: refused: %s" % why, file=sys.stderr)
        return 2
    if args.requester is not None and (msg["kind"] != "task" or not NAME_RE.match(args.requester)):
        print("tailscale: refused: --requester names a mate and only a task takes it", file=sys.stderr)
        return 2
    if msg["kind"] == "task":
        # Disabling a home stops new tasks but must keep the listener and the
        # other kinds working until the open tasks end.
        if not cfg.enabled:
            raise ConfigError("this home is disabled: it sends no new task")
        # Either main may send a task and the sender owns it, so both roles keep
        # the record that the returning ack, done and failed close.
        if not os.path.exists(task_path(cfg, mid)):
            write_atomic(task_path(cfg, mid), json.dumps(
                {"sent": int(time.time()), "ack": None, "status": None, "finished": False,
                 "requester": args.requester}))
    # Queue first: a crash between here and the 200 leaves the message for flush.
    write_atomic(outbox_path(cfg, mid), json.dumps({"route": route, "pair": pair, "msg": msg}))
    if post(cfg, route, pair, msg) == 200:
        os.remove(outbox_path(cfg, mid))
        print("delivered %s %s" % (mid, pair))
        return 0
    log("not delivered %s, kept in the outbox" % mid)
    return 4


def flush_outbox(cfg, pair=None):
    """Resend the queued outbox messages, each with its original id.

    Return (resent, failed). A pair limits it to that pair's messages, so the
    streams of a server home never resend the same file at the same time.
    """
    odir = os.path.join(cfg.state, "outbox")
    names = sorted((n for n in os.listdir(odir) if n.endswith(".json")),
                   key=lambda n: (os.stat(os.path.join(odir, n)).st_mtime, n)) if os.path.isdir(odir) else []
    resent, failed = 0, False
    for name in names:
        path = os.path.join(odir, name)
        try:
            item = read_json(path)
            route, item_pair, msg = item["route"], item["pair"], item["msg"]
        except FileNotFoundError:
            continue  # a concurrent send or flush already delivered it
        except (ValueError, KeyError, TypeError):
            os.replace(path, path + ".bad")  # never retry a file nobody can read
            log("set aside an unreadable outbox file: %s" % name)
            continue
        if pair is not None and item_pair != pair:
            continue
        status = post(cfg, route, item_pair, msg)
        if status == 200:
            resent += 1
            try:
                os.remove(path)
            except FileNotFoundError:
                pass
        else:
            failed = True
            if status is None:
                break  # the service is unreachable: skip the rest instead of waiting per message
    return resent, failed


def cmd_flush(cfg, args):
    cfg.need_exists()
    return 4 if flush_outbox(cfg)[1] else 0


def cmd_check(cfg, args):
    cfg.need_exists()
    conn = connect(cfg, env_float("FM_BUS_NET_TIMEOUT", 10))
    try:
        conn.request("GET", "/health")
        resp = conn.getresponse()
        resp.read()
        return 0 if resp.status == 200 else 4
    except (OSError, http.client.HTTPException) as e:
        log("check failed: %s" % e)
        return 4
    finally:
        conn.close()


# --- client: listener -------------------------------------------------------

def inbox_script():
    # fm-inbox.sh lives in bin/, the parent of this transports directory.
    return os.environ.get("FM_BUS_INBOX") or os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "fm-inbox.sh")


def save_note(cfg, request_id, text):
    """Save one inbox note. Return True when the note is new to this home."""
    env = dict(os.environ, FM_HOME=cfg.home)
    # --json is the only way fm-inbox.sh tells a new note from a replay of a
    # request id it already saved, and only a new note may ring the doorbell.
    done = subprocess.run([inbox_script(), "note", "--request-id", request_id, "--json", "-"],
                          input=text.encode(), env=env, timeout=60, capture_output=True)
    if done.returncode != 0:
        raise RuntimeError("fm-inbox.sh note exited %d" % done.returncode)
    try:
        return json.loads(done.stdout)["outcome"] == "created"
    except (ValueError, KeyError, TypeError):
        return False  # no proof the note is new, so no ring


def deliver(cfg, pair, msg):
    """Save the inbox note. Return True when the note is new to this home."""
    head = "fmbus %s pair=%s id=%s re=%s" % (msg["kind"], pair, msg["id"], msg["re"] or "-")
    if msg.get("route"):
        head += " route=" + msg["route"]
    requester = requester_of(cfg, msg["re"])
    if requester:
        head += " requester=" + requester
    return save_note(cfg, msg["id"], "%s\n%s" % (head, msg["body"]))


_ring_lock = threading.Lock()
_ring_last = [None]


def doorbell_script():
    return os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "fm-bus-doorbell.sh")


def ring_doorbell(cfg):
    """Ring the configured pane once. Best effort: log a problem, never raise."""
    pane = cfg.get("doorbell_pane")
    if not pane:
        return
    # A server home runs one stream per pair, each on its own thread, so the
    # gap is claimed under a lock. The slot is taken before the helper runs, so
    # a skipped or failing ring also holds back the next 5 seconds of messages:
    # their notes and wakes are saved either way, and this bounds the tmux
    # calls a dead pane can cost.
    with _ring_lock:
        now = time.monotonic()
        last = _ring_last[0]
        if last is not None and now - last < env_float("FM_BUS_DOORBELL_GAP", 5):
            return
        _ring_last[0] = now
    try:
        done = subprocess.run([doorbell_script(), pane, cfg.get("doorbell_match")],
                              stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=30)
    except (OSError, subprocess.SubprocessError) as e:
        log("doorbell failed: %s" % e)
        return
    if done.returncode != 0:
        log((done.stderr.strip().splitlines() or ["doorbell exited %d" % done.returncode])[-1])


def cursor_path(cfg, direction, pair):
    return os.path.join(cfg.state, "cursor", "%s-%s" % (direction, pair))


def read_cursor(cfg, direction, pair):
    try:
        with open(cursor_path(cfg, direction, pair), encoding="utf-8") as fh:
            return int(fh.read().strip() or 0)
    except (FileNotFoundError, ValueError):
        return 0


def handle_event(cfg, direction, pair, event_id, data, cursor):
    """Handle one event. Return the cursor after it."""
    try:
        msg = json.loads(data)
        seq = int(event_id if event_id is not None else msg["seq"])
        checked, why = check_message(msg.get("id"), msg.get("kind"), msg.get("re"), msg.get("body"), msg.get("route"))
    except (ValueError, KeyError, TypeError, AttributeError):
        checked, why, seq = None, "unreadable event", None
    if seq is None or seq <= cursor:
        return cursor  # a replayed event this home already handled
    if checked is not None:
        # Order matters: the cursor must never pass a message the home has not
        # saved, so a crash here replays the message and the note dedupes by id.
        fresh = deliver(cfg, pair, checked)
        # Both mains send tasks, so the receipts for one arrive in either direction.
        note_task_event(cfg, checked)
    else:
        fresh = False
        log("skipped event %d: %s" % (seq, why))
    write_atomic(cursor_path(cfg, direction, pair), str(seq))
    # Last on purpose: the ring takes about a second and may fail, and neither
    # may delay or lose the cursor that the saved note already earned.
    if fresh:
        ring_doorbell(cfg)
    return seq


def stream_once(cfg, direction, pair, stop, connected):
    # The socket timeout is the silence rule: the service sends a keepalive
    # every 30 seconds, so 90 seconds without a byte means a dead path.
    conn = connect(cfg, env_float("FM_BUS_SILENCE_TIMEOUT", 90))
    try:
        cursor = read_cursor(cfg, direction, pair)
        conn.request("GET", "/%s?pair=%s" % (direction, urllib.parse.quote(pair)),
                     headers={"Last-Event-ID": str(cursor), "Accept": "text/event-stream"})
        resp = conn.getresponse()
        if resp.status != 200:
            raise ConnectionError("the service answered HTTP %d" % resp.status)
        connected()
        event_id, data = None, []
        while not stop.is_set():
            line = resp.readline()
            if not line:
                raise ConnectionError("the service closed the stream")
            line = line.decode("utf-8", "replace").rstrip("\r\n")
            if line == "":
                if data:
                    cursor = handle_event(cfg, direction, pair, event_id, "\n".join(data), cursor)
                event_id, data = None, []
            elif line.startswith("id:"):
                event_id = line[3:].strip()
            elif line.startswith("data:"):
                data.append(line[5:].removeprefix(" "))
    finally:
        conn.close()


def peer_up_after(cfg):
    """Seconds an outage must last before the home hears the peer is back."""
    if os.environ.get("FM_BUS_PEER_UP_AFTER_SECONDS"):  # lets tests shrink the minutes
        return env_float("FM_BUS_PEER_UP_AFTER_SECONDS", 180)
    try:
        return float(cfg.get("peer_up_after") or 3) * 60  # bin/fm-bus.sh normalizes it to minutes
    except ValueError:
        return 180.0


def fmt_duration(seconds):
    seconds = int(seconds)
    if seconds < 60:
        return "%ds" % seconds
    minutes = seconds // 60
    if minutes < 60:
        return "%dm" % minutes
    return "%dh%s" % (minutes // 60, "%dm" % (minutes % 60) if minutes % 60 else "")


def announce_peer_up(cfg, pair, outage, resent):
    """Tell the home the peer is back after a real outage. Best effort."""
    text = "fmbus peer-up pair=%s down=%s resent=%d" % (pair, fmt_duration(outage), resent)
    try:
        fresh = save_note(cfg, "peer-up-%s-%d" % (pair, time.time()), text)
    except (OSError, RuntimeError, subprocess.SubprocessError) as e:
        log("peer-up note failed: %s" % e)
        return
    if fresh:
        ring_doorbell(cfg)


def run_stream(cfg, direction, pair, stop):
    low, high = env_float("FM_BUS_BACKOFF_MIN", 1), env_float("FM_BUS_BACKOFF_MAX", 30)
    wait = [low]
    # When this stream first failed after being up, or from the start. None while it is up.
    # The clock runs from the moment the listener notices the break, not from the last byte.
    down = [None]

    def connected():
        wait[0] = low  # a good connect resets the backoff
        outage, down[0] = (None if down[0] is None else time.monotonic() - down[0]), None
        # Resend on every connect, not only after an outage: a listener that was
        # stopped while the outbox held messages must not strand them either.
        try:
            resent = flush_outbox(cfg, pair)[0]
        except OSError as e:
            log("resend failed: %s" % e)
            resent = 0
        # A short outage is routine, so only a real one reaches the home.
        if outage is not None and outage >= peer_up_after(cfg):
            announce_peer_up(cfg, pair, outage, resent)

    while not stop.is_set():
        try:
            stream_once(cfg, direction, pair, stop, connected)
        except (OSError, http.client.HTTPException, RuntimeError, subprocess.SubprocessError) as e:
            log("stream %s/%s broke: %s" % (direction, pair, e))
        if down[0] is None:
            down[0] = time.monotonic()
        stop.wait(wait[0])
        wait[0] = min(wait[0] * 2, high)


# --- client: second-mate ops and reply streams (the Bosun, bin/fm-bosun.py) --

MAX_OP_INPUT = 1024 * 1024
MATE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
REFUSED, UNAVAILABLE = 254, 255  # bin/fm-mate.sh exit contract


def cmd_mate_op(cfg, args):
    cfg.need_exists()
    if cfg.role != "client":
        raise ConfigError("mate-op needs role=client")
    data = sys.stdin.buffer.read(MAX_OP_INPUT + 1)
    if len(data) > MAX_OP_INPUT:
        print("bosun refused: op input above 1 MiB", file=sys.stderr)
        return REFUSED
    body = json.dumps({"id": args.id or "op-%d-%s" % (time.time(), secrets.token_hex(8)), "op": args.op, "mate": args.mate or "",
                       "args": args.args, "stdin": base64.b64encode(data).decode()}).encode()
    # The front door's budget bounds the call; this timeout only ends a dead path.
    conn = connect(cfg, env_float("FM_BUS_OP_TIMEOUT", 3600))
    try:
        conn.request("POST", "/op?pair=%s" % urllib.parse.quote(cfg.pair), body=body,
                     headers={"Content-Type": "application/json"})
        resp = conn.getresponse()
        status, raw = resp.status, resp.read()
    except (OSError, http.client.HTTPException) as e:
        print("bosun unreachable or its answer was lost: %s" % e, file=sys.stderr)
        return UNAVAILABLE
    finally:
        conn.close()
    try:
        answer = json.loads(raw)
    except ValueError:
        answer = {}
    if 400 <= status < 500:
        print("bosun refused: %s" % answer.get("error", "HTTP %d" % status), file=sys.stderr)
        return REFUSED
    if status != 200 or not isinstance(answer.get("rc"), int):
        print("bosun failed: HTTP %d %s" % (status, answer.get("error", "")), file=sys.stderr)
        return UNAVAILABLE
    sys.stdout.buffer.write(base64.b64decode(answer.get("stdout", "")))
    sys.stderr.buffer.write(base64.b64decode(answer.get("stderr", "")))
    return answer["rc"]


def reply_folder(cfg, mate):
    return os.path.join(cfg.home, "state", "fmbus", "replies", mate)


def sse_events(resp, stop):
    """Yield (event, data) for each Server-Sent Event until the stream ends."""
    name, data = "message", []
    while not stop.is_set():
        line = resp.readline()
        if not line:
            raise ConnectionError("the service closed the stream")
        line = line.decode("utf-8", "replace").rstrip("\r\n")
        if line == "":
            if data:
                yield name, "\n".join(data)
            name, data = "message", []
        elif line.startswith("event:"):
            name = line[6:].strip()
        elif line.startswith("data:"):
            data.append(line[5:].removeprefix(" "))


def reply_stream_once(cfg, mate, stop):
    """Read one mate's reply stream into its spool. Return True when a break stops it."""
    folder = reply_folder(cfg, mate)
    spool = os.path.join(folder, "state", "parent-replies.status")
    os.makedirs(os.path.dirname(spool), mode=0o700, exist_ok=True)
    with open(spool, "ab+") as fh:
        fh.seek(0)
        held = fh.read()
    size, digest = len(held), hashlib.sha256(held)
    conn = connect(cfg, env_float("FM_BUS_SILENCE_TIMEOUT", 90))
    try:
        conn.request("GET", "/replies?pair=%s&mate=%s" % (urllib.parse.quote(cfg.pair), urllib.parse.quote(mate)),
                     headers={"Last-Event-ID": str(size), "X-FM-Prefix-SHA256": digest.hexdigest(),
                              "Accept": "text/event-stream"})
        resp = conn.getresponse()
        if resp.status != 200:
            raise ConnectionError("the service answered HTTP %d" % resp.status)
        for name, raw in sse_events(resp, stop):
            try:
                event = json.loads(raw)
                offset = int(event.get("offset", -1))
            except (ValueError, TypeError, AttributeError):
                raise ConnectionError("malformed %s event" % name)
            if name == "reply":
                if offset < size:
                    continue  # a replay of bytes the spool already holds
                if offset > size:
                    write_atomic(os.path.join(folder, "break"), "gap: offset %d above spool size %d\n" % (offset, size))
                    return True
                payload = base64.b64decode(event.get("b64", ""))
                with open(spool, "ab") as fh:
                    fh.write(payload)
                    fh.flush()
                    os.fsync(fh.fileno())
                size += len(payload)
            elif name == "caught-up" and offset == size:
                write_atomic(os.path.join(folder, "caught-up"), "%d %d\n" % (size, int(time.time())))
            elif name == "break":
                write_atomic(os.path.join(folder, "break"), "%s\n" % str(event.get("reason", "unknown"))[:200])
                return True
    finally:
        conn.close()
    return False


def run_reply_stream(cfg, mate, stop):
    low, high = env_float("FM_BUS_BACKOFF_MIN", 1), env_float("FM_BUS_BACKOFF_MAX", 30)
    wait = low
    folder = reply_folder(cfg, mate)
    while not stop.is_set() and os.path.isdir(folder) and not os.path.exists(os.path.join(folder, "break")):
        started = time.monotonic()
        try:
            if reply_stream_once(cfg, mate, stop):
                log("reply stream %s stopped: continuity break" % mate)
                return
        except (OSError, http.client.HTTPException, ValueError) as e:
            log("reply stream %s broke: %s" % (mate, e))
        if time.monotonic() - started > high:
            wait = low  # it was up for a while: a fresh outage starts the backoff again
        stop.wait(wait)
        wait = min(wait * 2, high)


def watch_reply_streams(cfg, stop):
    """Start one reply stream per subscribed mate folder, and rescan for new ones."""
    root = os.path.join(cfg.home, "state", "fmbus", "replies")
    live = {}
    while not stop.is_set():
        try:
            names = os.listdir(root)
        except OSError:
            names = []
        for mate in names:
            folder = os.path.join(root, mate)
            if not MATE_RE.match(mate) or os.path.islink(folder) or not os.path.isdir(folder):
                continue
            if os.path.exists(os.path.join(folder, "break")) or (mate in live and live[mate].is_alive()):
                continue
            live[mate] = threading.Thread(target=run_reply_stream, args=(cfg, mate, stop), daemon=True)
            live[mate].start()
        stop.wait(env_float("FM_BUS_REPLY_RESCAN", 30))


def cmd_listen(cfg, args):
    cfg.need_exists()
    streams = [("out", cfg.pair)] if cfg.role == "client" else [("in", p) for p in cfg.pairs]
    cfg.endpoint()  # fail on a config error before any thread starts
    stop = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: stop.set())
    threads = [threading.Thread(target=run_stream, args=(cfg, d, p, stop), daemon=True) for d, p in streams]
    if cfg.role == "client":
        threads.append(threading.Thread(target=watch_reply_streams, args=(cfg, stop), daemon=True))
    for t in threads:
        t.start()
    stop.wait()
    return 0


# --- command line -----------------------------------------------------------

def build_parser():
    parser = argparse.ArgumentParser(prog="tailscale.py", description="firstmate tailscale message bus transport")
    sub = parser.add_subparsers(dest="sub", required=True)

    def add(name, fn):
        p = sub.add_parser(name)
        p.add_argument("--home")
        p.set_defaults(fn=fn)
        return p

    add("serve", cmd_serve)
    p = add("send", cmd_send)
    p.add_argument("--kind", required=True)
    p.add_argument("--re", default="")
    p.add_argument("--id")
    p.add_argument("--pair")
    p.add_argument("--route")
    p.add_argument("--requester")
    p.add_argument("--body")
    p.add_argument("--body-file")
    add("flush", cmd_flush)
    add("listen", cmd_listen)
    add("open-tasks", cmd_open_tasks)
    add("check", cmd_check)
    p = add("mate-op", cmd_mate_op)
    p.add_argument("--op", required=True)
    p.add_argument("--mate", default="")
    p.add_argument("--id")
    p.add_argument("args", nargs="*")
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    cfg = Config(home_of(args))
    try:
        return args.fn(cfg, args)
    except ConfigError as e:
        print("tailscale: config error: %s" % e, file=sys.stderr)
        return 3


if __name__ == "__main__":
    sys.exit(main())
