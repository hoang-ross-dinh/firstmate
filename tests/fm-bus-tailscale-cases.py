#!/usr/bin/env python3
"""Cases for bin/bus-transports/tailscale.py, run by tests/fm-bus-tailscale.test.sh.

Every case runs the real command line against a real service on 127.0.0.1 with
an ephemeral port. Certificates are made by openssl in the wrapper and passed
in FM_BUS_TEST_CERTS. All names are synthetic: pairs alpha and beta.
"""
import http.client
import importlib.util
import json
import os
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUS = os.path.join(ROOT, "bin", "bus-transports", "tailscale.py")
CERTS = os.environ["FM_BUS_TEST_CERTS"]
LOOP = "127.0.0.1"

# Short stream timers so the 30 s and 90 s rules run in seconds.
FAST = {
    "FM_BUS_KEEPALIVE": "30",
    "FM_BUS_SILENCE_TIMEOUT": "30",
    "FM_BUS_BACKOFF_MIN": "0.2",
    "FM_BUS_BACKOFF_MAX": "1",
    "FM_BUS_NET_TIMEOUT": "5",
}

STUB = """#!/bin/sh
# Stands in for bin/fm-inbox.sh: logs the id, the cursor files and the first body line,
# and answers --json like the real tool: created the first time an id is seen, replay after.
body=$(cat)
outcome=created
[ -e "$FM_HOME/stub.log" ] && cut -f1 "$FM_HOME/stub.log" | grep -qx -- "$3" && outcome=replay
cursors=
for f in "$FM_HOME"/state/fmbus/cursor/*; do
  [ -e "$f" ] && cursors="$cursors${f##*/}=$(cat "$f") "
done
printf '%s\\t%s\\t%s\\n' "$3" "$cursors" "$(printf %s "$body" | head -1)" >> "$FM_HOME/stub.log"
[ -e "$FM_HOME/stub.fail" ] && exit 1
printf '{"outcome":"%s"}\\n' "$outcome"
exit 0
"""


def cert(name):
    return os.path.join(CERTS, name + ".crt"), os.path.join(CERTS, name + ".key")


def wait_for(check, timeout=10.0, what="condition"):
    end = time.time() + timeout
    while time.time() < end:
        value = check()
        if value:
            return value
        time.sleep(0.05)
    raise AssertionError("timed out waiting for " + what)


def tls_client(trust, own=None):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_REQUIRED
    ctx.verify_flags &= ~ssl.VERIFY_X509_STRICT
    ctx.load_verify_locations(cafile=cert(trust)[0])
    if own:
        ctx.load_cert_chain(*cert(own))
    return ctx


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="fm-bus-tailscale.")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.procs = []
        self.addCleanup(self.stop_all)
        self.stub = os.path.join(self.tmp, "inbox-stub.sh")
        with open(self.stub, "w") as fh:
            fh.write(STUB)
        os.chmod(self.stub, 0o755)
        self.shome = os.path.join(self.tmp, "box")
        self.queue = os.path.join(self.tmp, "queue")
        self.port = None
        self.service = None
        self.confs = {}

    # -- helpers --

    def env(self, **extra):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("FM_", "FMBUS_"))}
        env.update(FAST, FM_BUS_INBOX=self.stub)
        env.update(extra)
        return env

    def stop_all(self):
        for p in self.procs:
            if p.poll() is None:
                p.kill()
            p.wait()
            for stream in (p.stdout, p.stderr):
                if stream:
                    stream.close()

    def conf(self, home, **kv):
        # The front door exports each config key as FMBUS_<KEY>; the tests do the same.
        os.makedirs(home, exist_ok=True)
        self.confs[home] = kv

    def fmbus_env(self, home):
        return {"FMBUS_" + k.upper(): v for k, v in self.confs.get(home, {}).items()}

    def server_conf(self, listen, **extra):
        kv = dict(role="server", transport="tailscale", pairs="alpha,beta", listen=listen,
                  queue_dir=self.queue, server_cert=cert("box")[0], server_key=cert("box")[1],
                  client_certs="alpha:%s,beta:%s" % (cert("alpha")[0], cert("beta")[0]))
        kv.update(extra)
        self.conf(self.shome, **kv)

    def start_service(self, port=0, conf=None, **env):
        self.conf_extra = conf or {}
        self.server_conf("%s:%d" % (LOOP, port), **self.conf_extra)
        p = subprocess.Popen([sys.executable, BUS, "serve", "--home", self.shome], text=True,
                             stderr=subprocess.PIPE, env=self.env(**self.fmbus_env(self.shome), **env))
        self.procs.append(p)
        line = p.stderr.readline()
        self.assertIn("serving https://%s:" % LOOP, line)
        self.port = int(line.rsplit(":", 1)[1])
        self.service = p
        self.errlog = []
        threading.Thread(target=lambda: self.errlog.extend(p.stderr), daemon=True).start()
        # A server home reaches its own service with its server certificate.
        self.server_conf("%s:%d" % (LOOP, self.port), url="https://%s:%d" % (LOOP, self.port), **self.conf_extra)
        return p

    def kill_service(self):
        self.service.kill()
        self.service.wait()

    def client_home(self, pair, url=None, **extra):
        home = os.path.join(self.tmp, "home-" + pair)
        kv = dict(role="client", transport="tailscale", pair=pair,
                  url=url or "https://%s:%d" % (LOOP, self.port), server_cert=cert("box")[0],
                  client_cert=cert(pair)[0], client_key=cert(pair)[1])
        kv.update(extra)
        self.conf(home, **kv)
        return home

    def bus(self, home, *args, **env):
        return subprocess.run([sys.executable, BUS, *args, "--home", home], capture_output=True,
                              text=True, timeout=60, env=self.env(**self.fmbus_env(home), **env))

    def spawn(self, home, sub, **env):
        p = subprocess.Popen([sys.executable, BUS, sub, "--home", home], stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, text=True, env=self.env(**self.fmbus_env(home), **env))
        self.procs.append(p)
        return p

    def raw(self, method, path, body=None, who="alpha", trust="box", headers=None):
        conn = http.client.HTTPSConnection(LOOP, self.port, timeout=5, context=tls_client(trust, who))
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            return resp.status, resp.read()
        finally:
            conn.close()

    def post(self, route, pair, msg, who="alpha"):
        status, body = self.raw("POST", "/%s?pair=%s" % (route, pair), json.dumps(msg), who)
        return status, (json.loads(body) if body.startswith(b"{") else None)

    def queue_lines(self, pair, direction):
        path = os.path.join(self.queue, pair, direction + ".jsonl")
        if not os.path.exists(path):
            return []
        with open(path) as fh:
            return [json.loads(line) for line in fh]

    def stub_log(self, home):
        path = os.path.join(home, "stub.log")
        if not os.path.exists(path):
            return []
        with open(path) as fh:
            return [line.rstrip("\n").split("\t") for line in fh]

    def cursor(self, home, name):
        try:
            with open(os.path.join(home, "state", "fmbus", "cursor", name)) as fh:
                return fh.read()
        except FileNotFoundError:
            return None

    def server_send(self, pair, kind, mid, re=""):
        r = self.bus(self.shome, "send", "--kind", kind, "--id", mid, "--pair", pair, "--re", re)
        self.assertEqual(0, r.returncode, r.stderr)



class BusCase(Base):
    # -- cases --

    def test_send_then_200(self):
        self.start_service()
        home = self.client_home("alpha")
        r = self.bus(home, "send", "--kind", "status", "--id", "m1", "--body", "hello")
        self.assertEqual((0, "delivered m1 alpha\n"), (r.returncode, r.stdout))
        lines = self.queue_lines("alpha", "in")
        self.assertEqual([("m1", "status", "hello", 1)],
                         [(m["id"], m["kind"], m["body"], m["seq"]) for m in lines])
        self.assertFalse(os.listdir(os.path.join(home, "state", "fmbus", "outbox")))
        r = self.bus(home, "send", "--kind", "status", "--body", "no id given")
        self.assertEqual(0, r.returncode)
        self.assertRegex(r.stdout, r"^delivered \S+ alpha\n$")

    def test_duplicate_id_is_acknowledged_and_stored_once(self):
        self.start_service()
        msg = {"id": "dup1", "kind": "status", "re": "", "body": "x"}
        self.assertEqual((200, {"seq": 1, "duplicate": False}), self.post("in", "alpha", msg))
        self.assertEqual((200, {"seq": 1, "duplicate": True}), self.post("in", "alpha", msg))
        self.assertEqual(1, len(self.queue_lines("alpha", "in")))

    def test_service_down_keeps_the_message_and_flush_resends_the_same_id(self):
        self.start_service()
        port = self.port
        home = self.client_home("alpha")
        self.kill_service()
        r = self.bus(home, "send", "--kind", "task", "--id", "t-down", "--body", "work")
        self.assertEqual(4, r.returncode)
        self.assertEqual("", r.stdout)
        self.assertIn("t-down", r.stderr)
        self.assertTrue(os.path.exists(os.path.join(home, "state", "fmbus", "outbox", "t-down.json")))
        self.assertEqual(4, self.bus(home, "flush").returncode, "flush fails while the service is down")
        self.start_service(port=port)
        self.assertEqual(0, self.bus(home, "flush").returncode)
        self.assertEqual(["t-down"], [m["id"] for m in self.queue_lines("alpha", "in")])
        self.assertEqual([], os.listdir(os.path.join(home, "state", "fmbus", "outbox")))
        self.assertEqual(0, self.bus(home, "flush").returncode, "an empty outbox flushes to 0")

    def test_replay_after_a_break_and_push_while_open(self):
        self.start_service()
        home = self.client_home("alpha")
        for n in (1, 2, 3):
            self.server_send("alpha", "status", "s%d" % n)
        listener = self.spawn(home, "listen")
        wait_for(lambda: len(self.stub_log(home)) == 3, what="replay of 3 messages")
        self.assertEqual(["s1", "s2", "s3"], [row[0] for row in self.stub_log(home)])
        self.assertEqual("3", self.cursor(home, "out-alpha"))
        # Push: a message stored while the stream is open arrives without a new request.
        self.server_send("alpha", "status", "s4")
        wait_for(lambda: len(self.stub_log(home)) == 4, what="push of s4")
        listener.kill()
        listener.wait()
        self.server_send("alpha", "status", "s5")
        self.spawn(home, "listen")
        wait_for(lambda: len(self.stub_log(home)) == 5, what="replay of s5 only")
        time.sleep(0.5)
        self.assertEqual(["s1", "s2", "s3", "s4", "s5"], [row[0] for row in self.stub_log(home)])
        # A service restart: the listener reconnects with backoff and loses nothing.
        port = self.port
        self.kill_service()
        self.start_service(port=port)
        self.server_send("alpha", "status", "s6")
        wait_for(lambda: len(self.stub_log(home)) == 6, what="delivery after a service restart")
        self.assertEqual("s6", self.stub_log(home)[-1][0])

    def test_last_event_id_replays_later_events_in_order(self):
        self.start_service()
        for n in (1, 2, 3):
            self.server_send("alpha", "status", "r%d" % n)
        conn = http.client.HTTPSConnection(LOOP, self.port, timeout=5, context=tls_client("box", "alpha"))
        conn.request("GET", "/out?pair=alpha", headers={"Last-Event-ID": "1"})
        resp = conn.getresponse()
        self.assertEqual(200, resp.status)
        ids = []
        while len(ids) < 2:
            line = resp.readline().decode()
            if line.startswith("id:"):
                ids.append(int(line[3:]))
        conn.close()
        self.assertEqual([2, 3], ids)

    def test_keepalive_comment_while_a_stream_is_open(self):
        self.start_service(FM_BUS_KEEPALIVE="0.3")
        conn = http.client.HTTPSConnection(LOOP, self.port, timeout=5, context=tls_client("box", "alpha"))
        conn.request("GET", "/out?pair=alpha")
        resp = conn.getresponse()
        start = time.time()
        self.assertEqual(b": ka\n", resp.readline())
        self.assertLess(time.time() - start, 3)
        conn.close()

    def test_wrong_pair_is_403_and_stores_nothing(self):
        self.start_service()
        msg = {"id": "w1", "kind": "status", "re": "", "body": "x"}
        self.assertEqual(403, self.post("in", "beta", msg, who="alpha")[0])
        self.assertEqual(403, self.post("out", "alpha", msg, who="alpha")[0], "a client cannot post a box-out message")
        self.assertEqual(403, self.raw("GET", "/out?pair=beta", who="alpha")[0])
        self.assertEqual(403, self.raw("GET", "/in?pair=alpha", who="alpha")[0])
        self.assertEqual([], self.queue_lines("beta", "in"))
        self.assertEqual([], self.queue_lines("alpha", "out"))
        self.assertEqual((200, {"seq": 1, "duplicate": False}), self.post("out", "beta", msg, who="box"),
                         "the box certificate may post on every pair")
        self.assertEqual(404, self.post("out", "gamma", msg, who="box")[0])

    def test_untrusted_client_fails_the_handshake(self):
        self.start_service()
        msg = json.dumps({"id": "u1", "kind": "status", "re": "", "body": "x"})
        failures = (ssl.SSLError, ConnectionError, http.client.HTTPException, OSError)
        for who in ("stranger", None):
            with self.assertRaises(failures, msg="client %s must fail" % who):
                self.raw("POST", "/in?pair=alpha", msg, who=who)
        # The client also pins the service: a service it does not trust fails too.
        with self.assertRaises(ssl.SSLError):
            self.raw("GET", "/health", who="alpha", trust="stranger")
        self.assertEqual([], self.queue_lines("alpha", "in"))
        self.assertEqual(200, self.raw("GET", "/health", who="alpha")[0])

    def test_listener_saves_the_cursor_only_after_the_inbox_note(self):
        self.start_service()
        home = self.client_home("alpha")
        self.server_send("alpha", "status", "c1")
        self.server_send("alpha", "status", "c2")
        listener = self.spawn(home, "listen")
        wait_for(lambda: len(self.stub_log(home)) == 2, what="two notes")
        # The stub saw the old cursor when it was called for each message.
        self.assertEqual(["", "out-alpha=1 "], [row[1] for row in self.stub_log(home)])
        listener.kill()
        listener.wait()
        # A failing note must leave the cursor alone, so the message comes back.
        os.remove(os.path.join(home, "state", "fmbus", "cursor", "out-alpha"))
        open(os.path.join(home, "stub.fail"), "w").close()
        self.spawn(home, "listen")
        wait_for(lambda: len(self.stub_log(home)) >= 4, what="retries of a failing note")
        self.assertIsNone(self.cursor(home, "out-alpha"))
        os.remove(os.path.join(home, "stub.fail"))
        wait_for(lambda: self.cursor(home, "out-alpha") == "2", what="cursor after the note works again")
        leftovers = [n for n in os.listdir(os.path.join(home, "state", "fmbus", "cursor")) if n.endswith(".tmp")]
        self.assertEqual([], leftovers, "the cursor is written by rename, no temporary file stays")

    def test_server_home_listener_hears_client_messages(self):
        self.start_service()
        home = self.client_home("alpha")
        self.assertEqual(0, self.bus(home, "send", "--kind", "task", "--id", "t-in", "--body", "do it").returncode)
        self.spawn(self.shome, "listen")
        wait_for(lambda: self.stub_log(self.shome), what="server home note")
        self.assertEqual(["t-in"], [row[0] for row in self.stub_log(self.shome)])
        self.assertIn("fmbus task pair=alpha id=t-in", self.stub_log(self.shome)[0][2])
        wait_for(lambda: self.cursor(self.shome, "in-alpha") == "1", what="server cursor")

    def test_the_default_inbox_tool_is_the_one_in_bin(self):
        # An operator who sets no FM_BUS_INBOX must still reach bin/fm-inbox.sh: the
        # default once pointed next to the transport, where no such file exists.
        spec = importlib.util.spec_from_file_location("fm_bus_inbox_under_test", BUS)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        with mock.patch.dict(os.environ):
            os.environ.pop("FM_BUS_INBOX", None)
            self.assertEqual(os.path.join(ROOT, "bin", "fm-inbox.sh"), mod.inbox_script())
            self.assertTrue(os.access(mod.inbox_script(), os.X_OK), mod.inbox_script())
            os.environ["FM_BUS_INBOX"] = "/srv/example/other-inbox.sh"
            self.assertEqual("/srv/example/other-inbox.sh", mod.inbox_script(), "the variable still overrides")

    def test_a_status_with_no_task_sent_with_re_dash_is_delivered(self):
        # "-" is how a caller says "this answers no task"; the front door turns it
        # into the empty re the wire format already uses, so the service accepts it.
        self.start_service()
        home = os.path.join(self.tmp, "home-dash")
        os.makedirs(os.path.join(home, "config"))
        with open(os.path.join(home, "config", "fmbus"), "w") as fh:
            fh.write("enabled=true\nrole=client\ntransport=tailscale\npair=alpha\n"
                     "url=https://%s:%d\nserver_cert=%s\nclient_cert=%s\nclient_key=%s\n"
                     % ((LOOP, self.port, cert("box")[0]) + cert("alpha")))
        front = os.path.join(ROOT, "bin", "fm-bus.sh")
        done = subprocess.run([front, "send", "--kind", "status", "--re", "-", "--id", "s-dash", "--body", "idle"],
                              capture_output=True, text=True, timeout=60, env=self.env(FM_HOME=home))
        self.assertEqual(0, done.returncode, done.stderr)
        self.assertEqual([("s-dash", "")], [(m["id"], m["re"]) for m in self.queue_lines("alpha", "in")])

    def test_malformed_input(self):
        self.start_service()
        ok = {"id": "g1", "kind": "status", "re": "", "body": "x"}
        bad = [
            "not json", "[1,2]", json.dumps(dict(ok, id="")), json.dumps(dict(ok, id="a b")),
            json.dumps({k: v for k, v in ok.items() if k != "id"}), json.dumps(dict(ok, kind="bogus")),
            json.dumps(dict(ok, body="x" * 70000)), json.dumps(dict(ok, body=5)), json.dumps(dict(ok, re="a b")),
            json.dumps(dict(ok, body="glpat-" + "a" * 20)),
            json.dumps(dict(ok, body="-----BEGIN OPENSSH PRIVATE KEY-----")),
        ]
        for text in bad:
            self.assertEqual(400, self.raw("POST", "/in?pair=alpha", text)[0], text[:40])
        self.assertEqual(400, self.raw("POST", "/in?pair=Alpha!", json.dumps(ok))[0])
        self.assertEqual(404, self.raw("GET", "/nowhere")[0])
        self.assertEqual(413, self.raw("POST", "/in?pair=alpha", None, headers={"Content-Length": "99999999"})[0])
        sock = tls_client("box", "alpha").wrap_socket(socket.create_connection((LOOP, self.port), 5))
        sock.sendall(b"POST /in?pair=alpha HTTP/1.0\r\n\r\n")
        self.assertIn(b" 411 ", sock.recv(200))
        sock.close()
        self.assertEqual([], self.queue_lines("alpha", "in"))
        self.assertEqual(200, self.post("in", "alpha", ok)[0], "the service still works")
        home = self.client_home("alpha")
        for args, code in ((["send", "--kind", "bogus"], 2), (["send"], 2),
                           (["send", "--kind", "status", "--body", "token=abcdefghijkl"], 2),
                           (["send", "--kind", "status", "--pair", "beta"], 2),
                           (["send", "--kind", "status", "--id", "bad id"], 2)):
            r = self.bus(home, *args)
            self.assertEqual((code, ""), (r.returncode, r.stdout), args)
        self.assertFalse(os.path.isdir(os.path.join(home, "state", "fmbus", "outbox"))
                         and os.listdir(os.path.join(home, "state", "fmbus", "outbox")), "refused input is never queued")
        empty = os.path.join(self.tmp, "empty")
        os.makedirs(empty)
        self.assertEqual(3, self.bus(empty, "send", "--kind", "status").returncode)
        self.assertEqual(2, subprocess.run([sys.executable, BUS, "check"], capture_output=True,
                                           env=self.env()).returncode, "no home is a usage error")
        bogus = subprocess.run([sys.executable, BUS, "bogus", "--home", empty], capture_output=True, text=True,
                               env=self.env())
        self.assertEqual(2, bogus.returncode, "an unsupported verb exits with a message")
        self.assertIn("invalid choice", bogus.stderr)

    def test_torn_last_line_is_dropped_at_start(self):
        os.makedirs(os.path.join(self.queue, "alpha"))
        path = os.path.join(self.queue, "alpha", "in.jsonl")
        with open(path, "w") as fh:
            fh.write(json.dumps({"seq": 1, "id": "k1", "kind": "status", "re": "", "body": "x"}) + "\n")
            fh.write('{"seq":2,"id":"k2","ki')
        self.start_service()
        self.assertEqual((200, {"seq": 2, "duplicate": False}),
                         self.post("in", "alpha", {"id": "k3", "kind": "status", "re": "", "body": "y"}))
        self.assertEqual(["k1", "k3"], [m["id"] for m in self.queue_lines("alpha", "in")])

    def test_only_loopback_is_ever_bound(self):
        for listen in ("192.0.2.1:8443", "localhost:8443", "::1:8443", "8443"):
            self.server_conf(listen)
            r = self.bus(self.shome, "serve")
            self.assertEqual(3, r.returncode, listen)
        self.start_service()
        self.assertEqual(LOOP, self.service_address())
        spec = importlib.util.spec_from_file_location("fm_bus_under_test", BUS)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        self.server_conf("%s:0" % LOOP)
        with mock.patch.dict(os.environ, self.fmbus_env(self.shome)):
            service = mod.make_service(mod.Config(self.shome))
        self.addCleanup(service.server_close)
        self.assertEqual(LOOP, service.server_address[0])

    def service_address(self):
        # The service reports what it bound, and a connection to that address works.
        self.assertEqual(200, self.raw("GET", "/health")[0])
        return LOOP

    def test_open_tasks_and_disabled_client(self):
        self.start_service()
        home = self.client_home("alpha")
        self.assertEqual("", self.bus(home, "open-tasks").stdout)
        self.assertEqual(0, self.bus(home, "send", "--kind", "task", "--id", "t1", "--body", "a").returncode)
        self.assertEqual(0, self.bus(home, "send", "--kind", "task", "--id", "t2", "--body", "b").returncode)
        rows = [line.split("\t") for line in self.bus(home, "open-tasks").stdout.splitlines()]
        self.assertEqual([["t1"], ["t2"]], [[r[0]] for r in rows])
        self.assertTrue(all(len(r) == 4 and r[1].isdigit() and r[2] == "-" and r[3] == "-" for r in rows), rows)
        self.spawn(home, "listen")
        self.server_send("alpha", "ack", "a1", re="t1")
        wait_for(lambda: self.bus(home, "open-tasks").stdout.split("\n")[0].split("\t")[2] != "-", what="ack epoch")
        self.server_send("alpha", "status", "a2", re="t1")
        wait_for(lambda: self.bus(home, "open-tasks").stdout.split("\n")[0].split("\t")[3] != "-", what="status epoch")
        row = self.bus(home, "open-tasks").stdout.split("\n")[0].split("\t")
        self.assertTrue(row[2].isdigit() and row[3].isdigit(), row)
        self.server_send("alpha", "done", "a3", re="t1")
        wait_for(lambda: [r.split("\t")[0] for r in self.bus(home, "open-tasks").stdout.splitlines()] == ["t2"],
                 what="t1 finished")
        self.server_send("alpha", "failed", "a4", re="t2")
        wait_for(lambda: self.bus(home, "open-tasks").stdout == "", what="t2 failed")
        # A disabled client sends no new task and still sends other kinds.
        self.conf(home, role="client", pair="alpha", url="https://%s:%d" % (LOOP, self.port),
                  server_cert=cert("box")[0], client_cert=cert("alpha")[0], client_key=cert("alpha")[1], enabled="false")
        self.assertEqual(3, self.bus(home, "send", "--kind", "task", "--id", "t9").returncode)
        self.assertEqual(0, self.bus(home, "send", "--kind", "steer", "--id", "st1", "--re", "t2").returncode)

    # -- two-way tasks (R3-3, R3-4, R3-5, R3-7) --

    def test_a_task_sent_by_the_server_is_tracked_and_its_receipts_return(self):
        # The box owns a task it sends: the client's ack and done come back on the
        # box listener (GET /in) and close the task the box recorded.
        self.start_service()
        home = self.client_home("alpha")
        r = self.bus(self.shome, "send", "--kind", "task", "--id", "st1", "--pair", "alpha",
                     "--requester", "mate-y", "--body", "op: demo")
        self.assertEqual((0, "delivered st1 alpha\n"), (r.returncode, r.stdout))
        row = self.bus(self.shome, "open-tasks").stdout.split("\t")
        self.assertEqual(["st1", True, "-", "-"], [row[0], row[1].isdigit(), row[2], row[3].strip()])
        self.spawn(self.shome, "listen")
        self.assertEqual(0, self.bus(home, "send", "--kind", "ack", "--id", "r1", "--re", "st1").returncode)
        wait_for(lambda: self.bus(self.shome, "open-tasks").stdout.split("\t")[2:3] not in ([], ["-"]), what="ack epoch")
        self.assertEqual(0, self.bus(home, "send", "--kind", "done", "--id", "r2", "--re", "st1", "--body", "ok").returncode)
        wait_for(lambda: self.bus(self.shome, "open-tasks").stdout == "", what="the task finished")
        # The requester is a local record: it appears in the note for the result, never on the wire.
        wait_for(lambda: len(self.stub_log(self.shome)) == 2, what="two notes")
        self.assertEqual(["fmbus ack pair=alpha id=r1 re=st1 requester=mate-y",
                          "fmbus done pair=alpha id=r2 re=st1 requester=mate-y"],
                         [row[2] for row in self.stub_log(self.shome)])
        self.assertNotIn("requester", json.dumps(self.queue_lines("alpha", "out")))

    def test_the_route_hint_travels_with_the_task_and_reaches_the_note(self):
        self.start_service()
        home = self.client_home("alpha")
        self.assertEqual(0, self.bus(self.shome, "send", "--kind", "task", "--id", "st2", "--pair", "alpha",
                                     "--route", "mate-x", "--body", "do it").returncode)
        self.assertEqual("mate-x", self.queue_lines("alpha", "out")[0]["route"])
        self.spawn(home, "listen")
        wait_for(lambda: self.stub_log(home), what="client note")
        self.assertEqual("fmbus task pair=alpha id=st2 re=- route=mate-x", self.stub_log(home)[0][2])
        # A client task with a route reaches the server home the same way.
        self.assertEqual(0, self.bus(home, "send", "--kind", "task", "--id", "ct1", "--route", "mate-z").returncode)
        self.spawn(self.shome, "listen")
        wait_for(lambda: self.stub_log(self.shome), what="server note")
        self.assertEqual("fmbus task pair=alpha id=ct1 re=- route=mate-z", self.stub_log(self.shome)[0][2])

    def test_a_message_without_a_route_keeps_the_old_wire_shape(self):
        self.start_service()
        home = self.client_home("alpha")
        self.assertEqual(0, self.bus(home, "send", "--kind", "task", "--id", "plain").returncode)
        self.assertEqual({"seq", "id", "kind", "re", "body"}, set(self.queue_lines("alpha", "in")[0]))

    def test_route_and_requester_are_checked(self):
        self.start_service()
        home = self.client_home("alpha")
        for args in (["--kind", "task", "--route", "Bad Mate"], ["--kind", "task", "--requester", "Bad Mate"],
                     ["--kind", "status", "--route", "mate-x"], ["--kind", "ack", "--requester", "mate-y"]):
            r = self.bus(home, "send", "--id", "bad1", *args)
            self.assertEqual(2, r.returncode, (args, r.stderr))
        self.assertEqual([], self.queue_lines("alpha", "in"))
        # The service refuses a route on the wire too, so a hand-made request cannot smuggle one in.
        msg = {"id": "w1", "kind": "status", "re": "", "body": "", "route": "mate-x"}
        self.assertEqual(400, self.post("in", "alpha", msg)[0])
        msg = {"id": "w2", "kind": "task", "re": "", "body": "", "route": "NOT A NAME"}
        self.assertEqual(400, self.post("in", "alpha", msg)[0])

    def test_a_server_with_one_pair_needs_no_pair_flag_and_a_disabled_server_sends_no_task(self):
        self.start_service(conf=dict(pairs="alpha", client_certs="alpha:%s" % cert("alpha")[0]))
        r = self.bus(self.shome, "send", "--kind", "task", "--id", "solo")
        self.assertEqual((0, "delivered solo alpha\n"), (r.returncode, r.stdout))
        self.conf_extra = dict(self.conf_extra, enabled="false")
        self.server_conf("%s:%d" % (LOOP, self.port), url="https://%s:%d" % (LOOP, self.port), **self.conf_extra)
        self.assertEqual(3, self.bus(self.shome, "send", "--kind", "task", "--id", "solo2").returncode)
        self.assertEqual(0, self.bus(self.shome, "send", "--kind", "steer", "--id", "solo3", "--re", "solo").returncode)

    def test_two_pairs_still_need_the_pair_flag(self):
        self.start_service()
        r = self.bus(self.shome, "send", "--kind", "task", "--id", "amb")
        self.assertEqual(2, r.returncode, r.stderr)

    def test_only_the_box_writes_the_out_queue(self):
        # R3-7: a client reaches the box by POST /in and hears it on the stream; it never writes /out.
        self.start_service()
        msg = {"id": "x1", "kind": "task", "re": "", "body": ""}
        self.assertEqual(403, self.post("out", "alpha", msg)[0])
        self.assertEqual([], self.queue_lines("alpha", "out"))
        self.assertEqual(200, self.post("out", "alpha", msg, who="box")[0])

    def test_check(self):
        self.start_service()
        home = self.client_home("alpha")
        self.assertEqual(0, self.bus(home, "check").returncode)
        self.kill_service()
        self.assertEqual(4, self.bus(home, "check").returncode)

    def test_runs_with_the_standard_library_only(self):
        # -S drops site-packages, so any third-party import would fail here.
        home = self.client_home("alpha", url="https://%s:1" % LOOP)
        r = subprocess.run([sys.executable, "-I", "-S", BUS, "send", "--kind", "status", "--id", "q1", "--home", home],
                           capture_output=True, text=True, env=self.env(**self.fmbus_env(home)))
        self.assertEqual(4, r.returncode, r.stderr)


# A tmux that keeps one pane in files: the composer text, the typed keys and every call.
FAKE_TMUX = """#!/bin/sh
d="$FAKE_TMUX_DIR"
printf '%s\\n' "$*" >> "$d/calls.log"
[ -e "$d/fail" ] && { echo "tmux: server exited unexpectedly" >&2; exit 1; }
case "$1" in
  list-windows)
    case "$*" in
      *window_id*) [ -e "$d/no-pane" ] || echo '@1|0|main' ;;
      *) [ -e "$d/no-pane" ] || echo main ;;
    esac ;;
  list-panes) [ -e "$d/no-pane" ] || echo 0 ;;
  display-message)
    case "$*" in
      *cursor_y*) echo 1 ;;
      *pane_tty*) ;;
      *pane_title*) echo "${FAKE_TMUX_TITLE:-firstmate} ${FAKE_TMUX_CMD:-claude}" ;;
      *pane_current_command*) echo "${FAKE_TMUX_CMD:-claude}" ;;
    esac ;;
  capture-pane) cat "$d/composer" ;;
  send-keys)
    shift
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -t) shift ;;
        -l) ;;
        Enter) echo "KEY Enter" >> "$d/sent.log"; printf '╭─────╮\\n│ >   │\\n╰─────╯\\n' > "$d/composer" ;;
        *) echo "TYPED $1" >> "$d/sent.log" ;;
      esac
      shift
    done ;;
  *) exit 1 ;;
esac
exit 0
"""
RING_LINE = ": Firstmate bus message waiting: drain your wake queue and inbox, then handle each item."
PANE = "example-session:0.0"


class DoorbellCase(Base):
    """The listener rings a tmux pane after each new note. Only a fake tmux is ever called."""

    def setUp(self):
        super().setUp()
        self.fake = os.path.join(self.tmp, "fake")
        os.makedirs(os.path.join(self.fake, "bin"))
        with open(os.path.join(self.fake, "bin", "tmux"), "w") as fh:
            fh.write(FAKE_TMUX)
        os.chmod(os.path.join(self.fake, "bin", "tmux"), 0o755)
        self.composer("empty")

    def composer(self, state):
        text = "╭─────╮\n│ >   │\n╰─────╯\n" if state == "empty" else "╭─────╮\n│ > half typed │\n╰─────╯\n"
        with open(os.path.join(self.fake, "composer"), "w") as fh:
            fh.write(text)

    def flag(self, name):
        open(os.path.join(self.fake, name), "w").close()

    def fenv(self, path=None, **extra):
        return dict(PATH=path or os.path.join(self.fake, "bin") + os.pathsep + os.environ["PATH"],
                    FAKE_TMUX_DIR=self.fake, **extra)

    def lines(self, name):
        try:
            with open(os.path.join(self.fake, name)) as fh:
                return fh.read().splitlines()
        except FileNotFoundError:
            return []

    def listen(self, home, **env):
        return self.spawn(home, "listen", **self.fenv(**env))

    def settle(self, home, cursor, name):
        wait_for(lambda: self.cursor(home, name) == cursor, what="cursor %s" % cursor)
        time.sleep(1.5)  # the ring runs after the cursor and takes about a second

    def stop(self, proc):
        proc.kill()
        proc.wait()
        return proc.stderr.read()

    def test_client_home_rings_one_fixed_line_and_enter(self):
        self.start_service()
        home = self.client_home("alpha", doorbell_pane=PANE)
        self.server_send("alpha", "status", "d1")
        err = self.stop_after(self.listen(home), home, "1", "out-alpha")
        self.assertEqual(["TYPED " + RING_LINE, "KEY Enter"], self.lines("sent.log"), err)

    def test_server_home_rings_the_same_way(self):
        self.start_service(conf={"doorbell_pane": PANE})
        home = self.client_home("alpha")
        self.assertEqual(0, self.bus(home, "send", "--kind", "task", "--id", "t-in", "--body", "do it").returncode)
        err = self.stop_after(self.listen(self.shome), self.shome, "1", "in-alpha")
        self.assertEqual(["TYPED " + RING_LINE, "KEY Enter"], self.lines("sent.log"), err)

    def stop_after(self, proc, home, cursor, name):
        self.settle(home, cursor, name)
        return self.stop(proc)

    def test_a_hostile_body_never_reaches_the_pane(self):
        self.start_service()
        home = self.client_home("alpha", doorbell_pane=PANE)
        body = "$(touch /tmp/pwned); `id` \x1b[2J\x1b]0;x\x07 rm -rf ~"
        r = self.bus(self.shome, "send", "--kind", "status", "--id", "h1", "--pair", "alpha", "--body", body)
        self.assertEqual(0, r.returncode, r.stderr)
        self.stop_after(self.listen(home), home, "1", "out-alpha")
        self.assertEqual(["TYPED " + RING_LINE, "KEY Enter"], self.lines("sent.log"))
        for line in self.lines("calls.log"):
            self.assertNotIn("pwned", line)
            self.assertNotIn("\x1b", line)

    def test_a_replayed_request_id_rings_nothing(self):
        self.start_service()
        home = self.client_home("alpha", doorbell_pane=PANE)
        self.server_send("alpha", "status", "r1")
        self.stop_after(self.listen(home), home, "1", "out-alpha")
        self.assertEqual(2, len(self.lines("sent.log")))
        # Losing the cursor replays the same id; the home already saved that note.
        os.remove(os.path.join(home, "state", "fmbus", "cursor", "out-alpha"))
        self.stop_after(self.listen(home), home, "1", "out-alpha")
        self.assertEqual(2, len(self.stub_log(home)), "the id was delivered twice")
        self.assertEqual(2, len(self.lines("sent.log")), "the replay rang again")

    def test_a_ring_problem_never_blocks_the_note_or_the_cursor(self):
        self.start_service()
        home = self.client_home("alpha", doorbell_pane=PANE)
        no_tmux = os.path.join(self.tmp, "no-tmux")
        os.makedirs(no_tmux)
        for tool in ("bash", "sh", "env", "cat", "sed", "grep", "tr", "sleep", "dirname", "mktemp", "rm",
                     "date", "awk", "ps", "head", "tail", "uname", "mkdir", "cut", "wc", "sort"):
            found = shutil.which(tool)
            if found:
                os.symlink(found, os.path.join(no_tmux, tool))
        cases = {
            "missing pane": ("no-pane", None, "does not exist"),
            "failing tmux": ("fail", None, "does not exist"),
            "missing tmux": (None, no_tmux, "tmux is not installed"),
        }
        for n, (name, (flag, path, reason)) in enumerate(cases.items(), 1):
            for leftover in ("no-pane", "fail"):
                if os.path.exists(os.path.join(self.fake, leftover)):
                    os.remove(os.path.join(self.fake, leftover))
            if flag:
                self.flag(flag)
            self.server_send("alpha", "status", "p%d" % n)
            err = self.stop_after(self.listen(home, path=path), home, str(n), "out-alpha")
            self.assertIn("p%d" % n, [row[0] for row in self.stub_log(home)], name)
            self.assertEqual(str(n), self.cursor(home, "out-alpha"), name)
            self.assertIn(reason, err, name)
            self.assertEqual([], self.lines("sent.log"), name)

    def test_a_burst_gives_one_ring(self):
        self.start_service()
        home = self.client_home("alpha", doorbell_pane=PANE)
        for n in range(3):
            self.server_send("alpha", "status", "b%d" % n)
        self.stop_after(self.listen(home), home, "3", "out-alpha")
        self.assertEqual(3, len(self.stub_log(home)))
        self.assertEqual(["TYPED " + RING_LINE, "KEY Enter"], self.lines("sent.log"))

    def test_guards_skip_a_half_typed_composer_and_a_wrong_pane(self):
        self.start_service()
        home = self.client_home("alpha", doorbell_pane=PANE, doorbell_match="firstmate")
        self.composer("pending")
        self.server_send("alpha", "status", "g1")
        err = self.stop_after(self.listen(home), home, "1", "out-alpha")
        self.assertEqual([], self.lines("sent.log"), "a half-typed draft must not get an Enter")
        self.assertIn("composer", err)
        self.composer("empty")
        self.server_send("alpha", "status", "g2")
        err = self.stop_after(self.listen(home, FAKE_TMUX_TITLE="shell", FAKE_TMUX_CMD="zsh"), home, "2", "out-alpha")
        self.assertEqual([], self.lines("sent.log"), "a pane that does not match is never rung")
        self.assertIn("match", err)
        self.assertIn("g2", [row[0] for row in self.stub_log(home)])

    def test_no_key_means_no_tmux_call(self):
        self.start_service()
        home = self.client_home("alpha")
        self.server_send("alpha", "status", "n1")
        self.stop_after(self.listen(home), home, "1", "out-alpha")
        self.assertEqual(["n1"], [row[0] for row in self.stub_log(home)])
        self.assertFalse(os.path.exists(os.path.join(self.fake, "calls.log")))


class FakeService:
    """A TLS service that accepts the listener and then misbehaves in a set way."""

    def __init__(self, mode):
        self.mode = mode
        self.times = []
        self.sock = socket.socket()
        self.sock.bind((LOOP, 0))
        self.sock.listen(8)
        self.port = self.sock.getsockname()[1]
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.verify_mode = ssl.CERT_REQUIRED
        ctx.verify_flags &= ~ssl.VERIFY_X509_STRICT
        ctx.load_cert_chain(*cert("box"))
        ctx.load_verify_locations(cafile=cert("alpha")[0])
        self.ctx = ctx
        self.stop = threading.Event()
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while not self.stop.is_set():
            try:
                raw, _ = self.sock.accept()
            except OSError:
                return
            self.times.append(time.time())
            threading.Thread(target=self.serve, args=(raw,), daemon=True).start()

    def serve(self, raw):
        try:
            conn = self.ctx.wrap_socket(raw, server_side=True)
            if self.mode == "close":
                conn.close()
                return
            conn.recv(4096)
            conn.sendall(b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\n\r\n")
            if self.mode == "hold":
                self.stop.wait(30)
            conn.close()
        except OSError:
            pass

    def close(self):
        self.stop.set()
        self.sock.close()


class StreamRulesCase(Base):
    def fake(self, mode):
        fake = FakeService(mode)
        self.addCleanup(fake.close)
        self.port = fake.port
        return fake

    def test_a_silent_stream_is_dropped_after_the_silence_limit_and_reconnects(self):
        fake = self.fake("hold")
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_SILENCE_TIMEOUT="1")
        wait_for(lambda: len(fake.times) >= 2, timeout=8, what="a reconnect after silence")
        self.assertGreaterEqual(fake.times[1] - fake.times[0], 0.9, "no reconnect before the silence limit")
        self.assertLess(fake.times[1] - fake.times[0], 4)

    def test_a_healthy_stream_sends_no_request_on_a_timer(self):
        fake = self.fake("hold")
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_SILENCE_TIMEOUT="30")
        wait_for(lambda: fake.times, what="the first connect")
        time.sleep(3)
        self.assertEqual(1, len(fake.times), "one stream and nothing else")

    def test_backoff_doubles_up_to_the_cap(self):
        fake = self.fake("close")
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_BACKOFF_MIN="0.2", FM_BUS_BACKOFF_MAX="0.8")
        wait_for(lambda: len(fake.times) >= 6, timeout=15, what="six attempts")
        gaps = [b - a for a, b in zip(fake.times, fake.times[1:])]
        self.assertGreater(gaps[1], gaps[0] * 1.4, gaps)
        self.assertGreater(gaps[2], gaps[1] * 1.4, gaps)
        self.assertLess(max(gaps), 1.4, "the wait stops at the cap: %s" % gaps)

    def test_backoff_resets_after_a_good_connect(self):
        fake = self.fake("ok-then-close")
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_BACKOFF_MIN="0.2", FM_BUS_BACKOFF_MAX="5")
        wait_for(lambda: len(fake.times) >= 5, timeout=15, what="five connects")
        gaps = [b - a for a, b in zip(fake.times, fake.times[1:])]
        self.assertLess(max(gaps), 0.7, "each good connect restarts the wait at the minimum: %s" % gaps)


class PeerUpCase(Base):
    """A reconnect resends the outbox, and only a real outage tells the home the peer is back."""

    def peer_ups(self, home):
        return [row for row in self.stub_log(home) if "peer-up" in row[2]]

    def outbox(self, home):
        return sorted(os.listdir(os.path.join(home, "state", "fmbus", "outbox")))

    def warm(self, home):
        """Prove the listener on <home> is connected: a message pushed through the service reaches its inbox."""
        if home == self.shome:
            sender = self.client_home("alpha")
            self.assertEqual(0, self.bus(sender, "send", "--kind", "status", "--id", "warm").returncode)
        else:
            self.server_send("alpha", "status", "warm")
        wait_for(lambda: any(r[0] == "warm" for r in self.stub_log(home)), what="the listener to connect")

    def notes(self, home):
        return [row for row in self.stub_log(home) if row[0] != "warm"]

    def break_link_and_queue(self, home, *ids):
        """Stop the service, then queue messages that cannot be delivered. Return the port."""
        port = self.port
        self.kill_service()
        for mid in ids:
            self.assertEqual(4, self.bus(home, "send", "--kind", "status", "--id", mid).returncode)
        return port

    def test_a_reconnect_resends_the_outbox_with_the_original_ids(self):
        self.start_service()
        home = self.client_home("alpha")
        listener = self.spawn(home, "listen")
        self.warm(home)
        port = self.break_link_and_queue(home, "q1", "q2")
        self.assertEqual(["q1.json", "q2.json"], self.outbox(home))
        self.start_service(port=port)
        wait_for(lambda: len(self.queue_lines("alpha", "in")) == 2, what="the resend")
        self.assertEqual(["q1", "q2"], [m["id"] for m in self.queue_lines("alpha", "in")])
        self.assertEqual([], self.outbox(home))
        self.assertIsNone(listener.poll())

    def test_a_server_listener_resends_only_the_outbox_of_its_own_pair(self):
        self.start_service()
        listener = self.spawn(self.shome, "listen")
        self.warm(self.shome)
        port = self.port
        self.kill_service()
        for pair, mid in (("alpha", "sa"), ("beta", "sb")):
            r = self.bus(self.shome, "send", "--kind", "status", "--id", mid, "--pair", pair)
            self.assertEqual(4, r.returncode, r.stderr)
        self.start_service(port=port)
        wait_for(lambda: self.queue_lines("alpha", "out") and self.queue_lines("beta", "out"), what="both resends")
        self.assertEqual(["sa"], [m["id"] for m in self.queue_lines("alpha", "out")])
        self.assertEqual(["sb"], [m["id"] for m in self.queue_lines("beta", "out")])
        self.assertEqual([], self.outbox(self.shome))
        listener.kill()

    def test_an_outage_at_the_threshold_sends_one_peer_up_with_length_and_count(self):
        self.start_service()
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_PEER_UP_AFTER_SECONDS="1")
        self.warm(home)
        port = self.break_link_and_queue(home, "p1", "p2")
        time.sleep(1.6)
        self.assertEqual([], self.notes(home), "a break sends no notification")
        self.start_service(port=port)
        wait_for(lambda: self.peer_ups(home), what="the peer-up note")
        time.sleep(1.5)  # a second note would show up by now
        rows = self.peer_ups(home)
        self.assertEqual(1, len(rows), rows)
        self.assertRegex(rows[0][2], r"^fmbus peer-up pair=alpha down=[1-9]\d*s resent=2$")
        self.assertEqual(2, len(self.queue_lines("alpha", "in")))

    def test_an_outage_below_the_threshold_sends_no_peer_up_but_still_resends(self):
        self.start_service()
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_PEER_UP_AFTER_SECONDS="30")
        self.warm(home)
        port = self.break_link_and_queue(home, "s1")
        self.start_service(port=port)
        wait_for(lambda: self.queue_lines("alpha", "in"), what="the resend")
        time.sleep(1.5)
        self.assertEqual([], self.notes(home), "a short outage tells the home nothing")

    def test_a_server_home_notifies_for_each_pair_it_listens_on(self):
        self.start_service()
        self.spawn(self.shome, "listen", FM_BUS_PEER_UP_AFTER_SECONDS="1")
        self.warm(self.shome)
        port = self.port
        self.kill_service()
        self.assertEqual(4, self.bus(self.shome, "send", "--kind", "status", "--id", "sx", "--pair", "alpha").returncode)
        time.sleep(1.6)
        self.start_service(port=port)
        wait_for(lambda: len(self.peer_ups(self.shome)) == 2, what="one note for each pair")
        texts = sorted(row[2] for row in self.peer_ups(self.shome))
        self.assertRegex(texts[0], r"^fmbus peer-up pair=alpha down=\d+s resent=1$")
        self.assertRegex(texts[1], r"^fmbus peer-up pair=beta down=\d+s resent=0$")

    def test_the_first_connect_sends_no_peer_up(self):
        self.start_service()
        home = self.client_home("alpha")
        self.spawn(home, "listen", FM_BUS_PEER_UP_AFTER_SECONDS="0.01")
        self.warm(home)
        time.sleep(1)
        self.assertEqual([], self.notes(home))


class PeerUpClockCase(unittest.TestCase):
    """The 3 minute boundary and the setting, driven on a fake clock with no waiting."""

    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location("tailscale_under_test", BUS)
        cls.ts = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.ts)

    def run_outage(self, seconds, conf=None, resent=2):
        """Break once, wait <seconds> on a fake clock, reconnect. Return the announce calls."""
        ts = self.ts
        clock = [1000.0]
        calls = []

        class Stop:
            done = False

            def is_set(self):
                return self.done

            def set(self):
                self.done = True

            def wait(self, _timeout):
                clock[0] += seconds  # the whole outage passes while the listener backs off

        stop = Stop()
        attempts = [0]

        def stream_once(cfg, direction, pair, stop_, connected):
            attempts[0] += 1
            if attempts[0] == 1:
                raise ConnectionError("link broke")
            connected()
            stop.set()

        env = {k: v for k, v in os.environ.items() if not k.startswith(("FM_BUS_", "FMBUS_"))}
        with mock.patch.dict(os.environ, env, clear=True), \
                mock.patch.object(ts, "stream_once", stream_once), \
                mock.patch.object(ts.time, "monotonic", lambda: clock[0]), \
                mock.patch.object(ts, "flush_outbox", lambda cfg, pair=None: (resent, False)), \
                mock.patch.object(ts, "announce_peer_up", lambda *a: calls.append(a)), \
                mock.patch.object(ts, "log", lambda text: None):
            cfg = ts.Config("/nonexistent")
            cfg.conf = dict(conf or {})
            ts.run_stream(cfg, "out", "alpha", stop)
        return calls

    def test_three_minutes_notifies_and_just_under_does_not(self):
        self.assertEqual([], self.run_outage(179.9))
        calls = self.run_outage(180)
        self.assertEqual(1, len(calls))
        self.assertEqual(("alpha", 180, 2), calls[0][1:])

    def test_the_setting_moves_the_boundary(self):
        self.assertEqual([], self.run_outage(299, conf={"peer_up_after": "5"}))
        self.assertEqual(1, len(self.run_outage(300, conf={"peer_up_after": "5"})))
        self.assertEqual(1, len(self.run_outage(60, conf={"peer_up_after": "1"})))

    def test_a_bad_setting_falls_back_to_three_minutes(self):
        self.assertEqual([], self.run_outage(179, conf={"peer_up_after": "soon"}))
        self.assertEqual(1, len(self.run_outage(180, conf={"peer_up_after": "soon"})))

    def test_the_note_names_the_outage_length_and_the_resent_count(self):
        ts = self.ts
        saved = []
        with mock.patch.object(ts, "save_note", lambda cfg, rid, text: saved.append((rid, text)) or False):
            ts.announce_peer_up(ts.Config("/nonexistent"), "firstmate-local", 14 * 60 + 20, 2)
            ts.announce_peer_up(ts.Config("/nonexistent"), "firstmate-local", 3660, 0)
        self.assertEqual("fmbus peer-up pair=firstmate-local down=14m resent=2", saved[0][1])
        self.assertEqual("fmbus peer-up pair=firstmate-local down=1h1m resent=0", saved[1][1])
        self.assertTrue(saved[0][0].startswith("peer-up-firstmate-local-"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
