#!/usr/bin/env python3
"""Cases for bin/fm-bosun.py, run by tests/fm-bosun.test.sh.

Every case starts the real Bosun on 127.0.0.1 at a free port, with openssl
certificates from the wrapper (FM_BUS_TEST_CERTS) and a stub entrypoint
(FM_BOSUN_ENTRYPOINT) that records each run. Names are synthetic: pair alpha,
mates web and ios.
"""
import base64
import hashlib
import http.client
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

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BOSUN = os.path.join(ROOT, "bin", "fm-bosun.py")
CERTS = os.environ["FM_BUS_TEST_CERTS"]
LOOP = "127.0.0.1"
EMPTY = hashlib.sha256(b"").hexdigest()

# Records one run: decoded root, home and argv, the stdin bytes, and a
# "terminated" line when the Bosun ends it. stub.rc, stub.sleep and stub.touch
# in FM_BOSUN_STUB_DIR set the exit code, a delay, and a file to change.
STUB = r'''#!/usr/bin/env python3
import base64, json, os, signal, sys, time
d = os.environ["FM_BOSUN_STUB_DIR"]
def note(rec):
    with open(os.path.join(d, "runs.jsonl"), "a") as fh:
        fh.write(json.dumps(rec) + "\n")
def term(*_):
    note({"terminated": True})
    sys.exit(143)
signal.signal(signal.SIGTERM, term)
proto, root, home, argv = sys.argv[1:5]
dec = lambda v: base64.b64decode(v)
args = [a.decode() for a in dec(argv).split(b"\0")[:-1]]
data = sys.stdin.buffer.read()
note({"proto": proto, "root": dec(root).decode(), "home": dec(home).decode(), "argv": args,
      "stdin": data.decode("latin-1")})
def read(name, default=""):
    try:
        with open(os.path.join(d, name)) as fh:
            return fh.read().strip()
    except OSError:
        return default
if read("stub.sleep"):
    time.sleep(float(read("stub.sleep")))
if read("stub.touch"):
    with open(read("stub.touch"), "a") as fh:
        fh.write("# changed\n")
if args[0] == "fm-remote-home-provision.sh":
    hp = dec(home).decode()
    os.makedirs(hp, exist_ok=True)
    mate = os.path.basename(hp)
    open(os.path.join(hp, ".fm-secondmate-home"), "w").write(mate + "\n")
    open(os.path.join(hp, ".fm-secondmate-parent"), "w").write("route=remote\n")
sys.stdout.write("out:" + " ".join(args) + "\n")
sys.stderr.write("err:%d\n" % len(data))
sys.exit(int(read("stub.rc", "0")))
'''


def cert(name):
    return os.path.join(CERTS, name + ".crt"), os.path.join(CERTS, name + ".key")


def free_port():
    with socket.socket() as s:
        s.bind((LOOP, 0))
        return s.getsockname()[1]


def tls_client(own):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_flags &= ~ssl.VERIFY_X509_STRICT
    ctx.load_verify_locations(cafile=cert("box")[0])
    ctx.load_cert_chain(*cert(own))
    return ctx


def wait_for(check, timeout=10.0, what="condition"):
    end = time.time() + timeout
    while time.time() < end:
        value = check()
        if value:
            return value
        time.sleep(0.05)
    raise AssertionError("timed out waiting for " + what)


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="fm-bosun.")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.home = os.path.join(self.tmp, "bosun")
        self.homes = os.path.join(self.tmp, "homes")
        self.stubdir = os.path.join(self.tmp, "stub")
        os.makedirs(self.stubdir)
        os.makedirs(self.homes)
        self.stub = os.path.join(self.tmp, "entrypoint-stub.py")
        with open(self.stub, "w") as fh:
            fh.write(STUB)
        os.chmod(self.stub, 0o755)
        self.proc = None
        self.addCleanup(self.stop)
        self.counter = 0

    def stop(self):
        if self.proc and self.proc.poll() is None:
            self.proc.kill()
        if self.proc:
            self.proc.wait()
            self.proc.stderr.close()

    def fmbus(self, **extra):
        kv = dict(role="server", transport="tailscale", pairs="alpha,beta", listen="127.0.0.1:1",
                  queue_dir=os.path.join(self.tmp, "queue"), server_cert=cert("box")[0],
                  server_key=cert("box")[1],
                  client_certs="alpha:%s,beta:%s" % (cert("alpha")[0], cert("beta")[0]))
        kv.update(extra)
        return {"FMBUS_" + k.upper(): v for k, v in kv.items()}

    def env(self, **extra):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("FM_", "FMBUS_"))}
        env.update(self.fmbus(), FM_BOSUN_ENTRYPOINT=self.stub, FM_BOSUN_STUB_DIR=self.stubdir)
        env.update(extra)
        return env

    def start(self, **env):
        self.port = free_port()
        merged = dict(FM_BOSUN_LISTEN_PORT=str(self.port))
        merged.update(env)
        self.proc = subprocess.Popen([sys.executable, BOSUN, "serve", "--home", self.home],
                                     stderr=subprocess.PIPE, text=True, env=self.env(**merged))
        line = self.proc.stderr.readline()
        self.assertIn("bosun serving https://%s:%d" % (LOOP, self.port), line)
        threading.Thread(target=lambda: [None for _ in self.proc.stderr], daemon=True).start()

    def config(self, name, text):
        os.makedirs(os.path.join(self.home, "config"), exist_ok=True)
        with open(os.path.join(self.home, "config", name), "w") as fh:
            fh.write(text)

    def mate(self, mate, marker=None, route="route=remote\n"):
        path = os.path.join(self.homes, mate)
        os.makedirs(path, exist_ok=True)
        with open(os.path.join(path, ".fm-secondmate-home"), "w") as fh:
            fh.write((marker or mate) + "\n")
        with open(os.path.join(path, ".fm-secondmate-parent"), "w") as fh:
            fh.write(route)
        with open(os.path.join(self.home, "config", "mates"), "a") as fh:
            fh.write("%s %s\n" % (mate, path))
        return path

    def conn(self, who="alpha", timeout=10):
        return http.client.HTTPSConnection(LOOP, self.port, timeout=timeout, context=tls_client(who))

    def op(self, op, mate="", args=(), stdin=b"", rid=None, who="alpha", raw=None, pair="alpha"):
        if rid is None:
            self.counter += 1
            rid = "r%d-%d" % (os.getpid(), self.counter)
        body = raw if raw is not None else json.dumps(
            {"id": rid, "op": op, "mate": mate, "args": list(args),
             "stdin": base64.b64encode(stdin).decode()})
        c = self.conn(who)
        try:
            c.request("POST", "/op?pair=" + pair, body=body)
            r = c.getresponse()
            data = json.loads(r.read())
        finally:
            c.close()
        if r.status == 200:
            data["stdout"] = base64.b64decode(data["stdout"]).decode()
            data["stderr"] = base64.b64decode(data["stderr"]).decode()
        return r.status, data

    def runs(self):
        path = os.path.join(self.stubdir, "runs.jsonl")
        if not os.path.exists(path):
            return []
        with open(path) as fh:
            return [json.loads(line) for line in fh]

    def log(self):
        try:
            with open(os.path.join(self.home, "state", "bosun.log")) as fh:
                return fh.read()
        except FileNotFoundError:
            return ""

    def stub_set(self, name, value):
        with open(os.path.join(self.stubdir, name), "w") as fh:
            fh.write(value)


class OpCase(Base):
    def test_listen_port_wins_over_config_and_only_loopback_is_bound(self):
        self.start()
        with open(os.path.join(self.home, "config", "ops")) as fh:
            ops = fh.read().split()
        self.assertNotIn("retire", ops)
        self.assertEqual(21, len(ops))
        out = subprocess.run(["lsof", "-nP", "-a", "-p", str(self.proc.pid), "-iTCP", "-sTCP:LISTEN"],
                             capture_output=True, text=True).stdout if shutil.which("lsof") else ""
        if out:
            self.assertIn("127.0.0.1:%d" % self.port, out)
            self.assertNotIn("*:", out)

    def test_a_bad_port_variable_stops_the_start_and_names_the_variable(self):
        for name, value in (("FM_BOSUN_PORT", "0"), ("FM_BOSUN_LISTEN_PORT", "70000"), ("FM_BOSUN_PORT", "x")):
            env = self.env(FM_BOSUN_LISTEN_PORT=str(free_port()))
            env[name] = value
            r = subprocess.run([sys.executable, BOSUN, "serve", "--home", self.home],
                               capture_output=True, text=True, env=env, timeout=20)
            self.assertEqual(3, r.returncode, r.stderr)
            self.assertIn(name, r.stderr)

    def test_refusals_run_nothing_and_log_one_line_each(self):
        self.config("mates", "")
        self.start()
        cases = [
            (dict(op="fetch-export", args=["x"]), 400, "unknown op: fetch-export"),
            (dict(op="read-replies", mate="web"), 400, "unknown op: read-replies"),
            (dict(op="retire", mate="web"), 403, "op disabled: retire; enable it in the bosun config"),
            (dict(op="state", mate="web"), 403, "unregistered mate: web"),
        ]
        for kw, code, reason in cases:
            status, data = self.op(**kw)
            self.assertEqual((code, reason), (status, data.get("error")), kw)
            self.assertIn("refused %d %s" % (code, reason), self.log())
        self.mate("web")
        bad = [
            dict(op="capture", mate="web", args=["101"]),
            dict(op="launch", mate="web", args=["claude", "/etc/passwd", "-", "herdr"]),
            dict(op="fetch-file", mate="web", args=["../x.md", "10"]),
            dict(op="fetch-file", mate="web", args=["data/x.md", "1048577"]),
            dict(op="state", mate="web", args=["extra"]),
            dict(op="steer", mate="web", args=["now"]),
            dict(op="state", mate="web", stdin=b"x"),
            dict(op="ready", mate="web", args=["any"]),
            dict(op="repair", args=[]),
        ]
        for kw in bad:
            status, data = self.op(**kw)
            self.assertEqual((400, "bad argument for " + kw["op"]), (status, data.get("error")), kw)
        self.config("ops", "retire\n")
        status, data = self.op("retire", "web", ["--force"])
        self.assertEqual((400, "bad argument for retire"), (status, data["error"]))
        self.assertEqual([], self.runs())

    def test_a_home_that_fails_a_check_is_unregistered(self):
        self.config("mates", "")
        self.start()
        self.mate("web", marker="other")
        self.mate("ios", route="route=local\n")
        os.symlink(self.homes, os.path.join(self.tmp, "link"))
        with open(os.path.join(self.home, "config", "mates"), "a") as fh:
            fh.write("lnk %s\n" % os.path.join(self.tmp, "link"))
        for mate in ("web", "ios", "lnk", "../web"):
            status, data = self.op("state", mate)
            self.assertEqual(403, status, mate)
            self.assertTrue(data["error"].startswith("unregistered mate:"), data)
        self.assertEqual([], self.runs())

    def test_size_caps_and_certificate_checks(self):
        self.config("mates", "")
        self.start()
        self.mate("web")
        status, data = self.op("steer", "web", stdin=b"x" * (1024 * 1024 + 1))
        self.assertEqual((413, "op input above 1 MiB"), (status, data["error"]))
        # The cap is checked on Content-Length, before any body byte is read.
        c = self.conn()
        c.putrequest("POST", "/op?pair=alpha")
        c.putheader("Content-Length", str(2 * 1024 * 1024 + 1))
        c.endheaders()
        self.assertEqual(413, c.getresponse().status)
        c.close()
        status, data = self.op("state", "web", who="box")
        self.assertEqual(403, status)
        status, data = self.op("state", "web", who="beta")
        self.assertEqual(403, status)
        self.assertEqual([], self.runs())

    def test_an_op_runs_the_entrypoint_with_the_registered_home(self):
        self.config("mates", "")
        self.start(FM_BOSUN_ROOT=os.path.join(self.tmp, "root"))
        os.makedirs(os.path.join(self.tmp, "root"))
        web = self.mate("web")
        status, data = self.op("steer", "web", stdin=b"hello\n")
        self.assertEqual(200, status, data)
        self.assertEqual((0, False), (data["rc"], data["replayed"]))
        self.assertEqual("out:fm-remote-secondmate-control.sh send-stdin web\n", data["stdout"])
        self.assertEqual("err:6\n", data["stderr"])
        run = self.runs()[0]
        self.assertEqual(("1", os.path.join(self.tmp, "root"), web), (run["proto"], run["root"], run["home"]))
        self.assertEqual("hello\n", run["stdin"])
        self.stub_set("stub.rc", "75")
        status, data = self.op("capture", "web", ["40"])
        self.assertEqual((200, 75), (status, data["rc"]))
        self.assertEqual(["fm-remote-secondmate-control.sh", "capture", "web", "40"], self.runs()[1]["argv"])

    def test_a_write_op_replays_by_id_and_a_read_op_runs_again(self):
        self.config("mates", "")
        self.start()
        self.mate("web")
        first = self.op("steer", "web", stdin=b"a\n", rid="steer-1")
        again = self.op("steer", "web", stdin=b"a\n", rid="steer-1")
        self.assertEqual((200, False), (first[0], first[1]["replayed"]))
        self.assertEqual((200, True), (again[0], again[1]["replayed"]))
        self.assertEqual(first[1]["stdout"], again[1]["stdout"])
        self.assertEqual(1, len(self.runs()))
        status, data = self.op("steer", "web", stdin=b"b\n", rid="steer-1")
        self.assertEqual((409, "request id already used for another request"), (status, data["error"]))
        self.op("state", "web", rid="state-1")
        self.op("state", "web", rid="state-1")
        self.assertEqual(3, len(self.runs()))
        self.assertTrue(os.path.exists(os.path.join(self.home, "state", "op-results", "steer-1.json")))
        self.assertFalse(os.path.exists(os.path.join(self.home, "state", "op-results", "state-1.json")))

    def test_stored_results_older_than_seven_days_are_removed(self):
        self.config("mates", "")
        self.start()
        self.mate("web")
        old = os.path.join(self.home, "state", "op-results", "old.json")
        with open(old, "w") as fh:
            fh.write("{}")
        stamp = time.time() - 8 * 86400
        os.utime(old, (stamp, stamp))
        self.op("stop", "web")
        self.assertFalse(os.path.exists(old))

    def test_ready_and_repair_run_in_the_bosun_home(self):
        self.start()
        status, data = self.op("ready", args=["any"])
        self.assertEqual(200, status, data)
        status, data = self.op("repair", args=["herdr"])
        self.assertEqual(200, status, data)
        runs = self.runs()
        self.assertEqual(["fm-remote-doctor.sh"], runs[0]["argv"])
        self.assertEqual(["fm-remote-doctor.sh", "--fix", "--automatic", "--backend", "herdr"], runs[1]["argv"])
        self.assertEqual({self.home}, {r["home"] for r in runs})

    def manifest(self, mate, origins):
        lines = ["schema=fm-remote-home-provision.v1",
                 "id_b64=" + base64.b64encode(mate.encode()).decode(),
                 "project_count=%d" % len(origins)]
        for o in origins:
            enc = lambda v: base64.b64encode(v.encode()).decode()  # noqa: E731
            lines.append("project=%s|%s|%s|%s" % (enc("p"), enc(o), enc("- p"), enc("no-mistakes")))
        return ("\n".join(lines) + "\n").encode()

    def test_provision_checks_the_allowlist_and_the_home_then_registers_and_replays(self):
        self.config("mates", "")
        self.config("bosun", "homes_root=%s\n" % self.homes)
        self.config("clone-allowlist", "git@example.invalid:team/p.git\n")
        self.start()
        want = os.path.join(self.homes, "web")
        good = self.manifest("web", ["git@example.invalid:team/p.git"])
        status, data = self.op("provision", "web", [want], self.manifest("web", ["git@example.invalid:other/p.git"]))
        self.assertEqual((403, "origin not allowed: git@example.invalid:other/p.git"), (status, data["error"]))
        status, data = self.op("provision", "web", ["/elsewhere/web"], good)
        self.assertEqual((400, "home mismatch: bosun uses %s" % want), (status, data["error"]))
        status, data = self.op("provision", "web", [want], self.manifest("ios", []))
        self.assertEqual((400, "bad argument for provision"), (status, data["error"]))
        self.assertEqual([], self.runs())
        status, data = self.op("provision", "web", [want], good, rid="prov-1")
        self.assertEqual((200, 0), (status, data["rc"]), data)
        self.assertEqual(want, self.runs()[0]["home"])
        with open(os.path.join(self.home, "config", "mates")) as fh:
            self.assertEqual("web %s\n" % want, fh.read())
        status, data = self.op("provision", "web", [want], good, rid="prov-1")
        self.assertEqual((200, True, 0), (status, data["replayed"], data["rc"]))
        status, data = self.op("provision", "web", [want], good)
        self.assertEqual((409, "already registered: web"), (status, data["error"]))
        self.assertEqual(1, len(self.runs()))
        status, data = self.op("state", "web")
        self.assertEqual(200, status)

    def test_a_client_that_goes_away_ends_the_entrypoint_and_stores_nothing(self):
        self.config("mates", "")
        self.start()
        self.mate("web")
        self.stub_set("stub.sleep", "30")
        body = json.dumps({"id": "gone-1", "op": "stop", "mate": "web", "args": [], "stdin": ""})
        c = self.conn()
        c.request("POST", "/op?pair=alpha", body=body)
        wait_for(lambda: self.runs(), what="the entrypoint to start")
        c.sock.close()
        c.close()
        wait_for(lambda: any(r.get("terminated") for r in self.runs()), what="the entrypoint to end")
        wait_for(lambda: "cancelled op=stop mate=web id=gone-1" in self.log(), what="the cancel log line")
        self.assertFalse(os.path.exists(os.path.join(self.home, "state", "op-results", "gone-1.json")))

    def test_an_update_that_changes_the_bosun_code_restarts_it(self):
        root = os.path.join(self.tmp, "root")
        os.makedirs(os.path.join(root, "bin", "bus-transports"))
        for rel in ("bin/fm-bosun.py", "bin/bus-transports/tailscale.py"):
            shutil.copy(os.path.join(ROOT, rel), os.path.join(root, rel))
        self.config("mates", "")
        self.start(FM_BOSUN_ROOT=root)
        self.mate("web")
        commit = "a" * 40
        status, data = self.op("update-code", "web", ["--commit", commit])
        self.assertEqual(200, status)
        self.assertIsNone(self.proc.poll())
        self.stub_set("stub.touch", os.path.join(root, "bin", "fm-bosun.py"))
        status, data = self.op("update-code", "web", ["--commit", commit, "--bundle-stdin"], b"bundle")
        self.assertEqual((200, 0), (status, data["rc"]))
        self.assertEqual(0, self.proc.wait(30))
        self.assertIn("restarting: update-code changed the Bosun's own code", self.log())


class RepliesCase(Base):
    def setUp(self):
        super().setUp()
        self.config("mates", "")

    def stream(self, mate="web", offset=0, prefix=EMPTY, who="alpha"):
        c = self.conn(who)
        c.request("GET", "/replies?pair=alpha&mate=" + mate,
                  headers={"Last-Event-ID": str(offset), "X-FM-Prefix-SHA256": prefix})
        r = c.getresponse()
        self.addCleanup(c.close)
        return r

    def events(self, resp, count):
        got, ev = [], {}
        while len(got) < count:
            line = resp.fp.readline()
            if not line:
                break
            line = line.decode().rstrip("\n")
            if not line:
                if ev:
                    got.append(ev)
                ev = {}
                continue
            key, _, value = line.partition(": ")
            ev[key] = json.loads(value) if key == "data" else value
        return got

    def append(self, path, data):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "ab") as fh:
            fh.write(data)

    def test_lines_then_caught_up_then_new_lines(self):
        web = self.mate("web")
        log = os.path.join(web, "state", "parent-replies.status")
        self.append(log, b"one\ntwo\npart")
        self.start()
        r = self.stream()
        self.assertEqual(200, r.status)
        reply, caught = self.events(r, 2)
        self.assertEqual(("reply", "8"), (reply["event"], reply["id"]))
        self.assertEqual(0, reply["data"]["offset"])
        self.assertEqual(b"one\ntwo\n", base64.b64decode(reply["data"]["b64"]))
        self.assertEqual(("caught-up", 8), (caught["event"], caught["data"]["offset"]))
        self.append(log, b"ial\n")
        reply, caught = self.events(r, 2)
        self.assertEqual((8, b"partial\n"), (reply["data"]["offset"], base64.b64decode(reply["data"]["b64"])))
        self.assertEqual(16, caught["data"]["offset"])

    def test_resume_at_an_offset_and_an_absent_file_is_empty(self):
        web = self.mate("web")
        self.start(FM_BUS_KEEPALIVE="1")
        r = self.stream()
        first, second = self.events(r, 2)
        self.assertEqual(("caught-up", "caught-up"), (first["event"], second["event"]))
        log = os.path.join(web, "state", "parent-replies.status")
        self.append(log, b"one\ntwo\n")
        r = self.stream(offset=4, prefix=hashlib.sha256(b"one\n").hexdigest())
        reply = self.events(r, 1)[0]
        self.assertEqual((4, b"two\n"), (reply["data"]["offset"], base64.b64decode(reply["data"]["b64"])))

    def test_breaks(self):
        web = self.mate("web")
        log = os.path.join(web, "state", "parent-replies.status")
        self.start()
        self.assertEqual("missing", self.events(self.stream(offset=4, prefix=EMPTY), 1)[0]["data"]["reason"])
        self.append(log, b"one\n")
        self.assertEqual("truncated", self.events(self.stream(offset=9), 1)[0]["data"]["reason"])
        self.assertEqual("prefix-changed", self.events(
            self.stream(offset=4, prefix=hashlib.sha256(b"two\n").hexdigest()), 1)[0]["data"]["reason"])
        self.append(log, b"x" * 70000)
        self.assertEqual("line-exceeds-bound", self.events(
            self.stream(offset=4, prefix=hashlib.sha256(b"one\n").hexdigest()), 1)[0]["data"]["reason"])

    def test_a_newer_stream_ends_the_older_one(self):
        self.mate("web")
        self.start()
        old = self.stream()
        self.assertEqual("caught-up", self.events(old, 1)[0]["event"])
        new = self.stream()
        self.assertEqual("caught-up", self.events(new, 1)[0]["event"])
        self.assertEqual([], self.events(old, 1))

    def test_refusals(self):
        self.mate("web")
        self.start()
        r = self.stream(mate="ios")
        self.assertEqual(403, r.status)
        r = self.stream(who="beta")
        self.assertEqual(403, r.status)
        self.config("ops", "state\n")
        r = self.stream()
        self.assertEqual(403, r.status)
        self.assertIn("op disabled: read-replies", self.log())


class ClientCase(Base):
    """The laptop side in bin/bus-transports/tailscale.py: mate-op and the reply streams."""

    BUS = os.path.join(ROOT, "bin", "bus-transports", "tailscale.py")

    def setUp(self):
        super().setUp()
        self.config("mates", "")
        self.client = os.path.join(self.tmp, "laptop")
        os.makedirs(self.client)

    def client_env(self, **extra):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("FM_", "FMBUS_"))}
        kv = dict(role="client", transport="tailscale", pair="alpha",
                  url="https://%s:%d" % (LOOP, self.port), server_cert=cert("box")[0],
                  client_cert=cert("alpha")[0], client_key=cert("alpha")[1])
        env.update({"FMBUS_" + k.upper(): v for k, v in kv.items()})
        env.update(FM_BUS_BACKOFF_MIN="0.1", FM_BUS_BACKOFF_MAX="0.5", FM_BUS_REPLY_RESCAN="0.2",
                   FM_BUS_INBOX="/usr/bin/true")
        env.update(extra)
        return env

    def mate_op(self, *argv, stdin=b"", **env):
        return subprocess.run([sys.executable, self.BUS, "mate-op", "--home", self.client, *argv],
                              input=stdin, capture_output=True, timeout=60, env=self.client_env(**env))

    def test_mate_op_relays_output_and_exit_code_and_maps_refusals(self):
        self.mate("web")
        self.start()
        self.stub_set("stub.rc", "7")
        r = self.mate_op("--op", "steer", "--mate", "web", "--id", "s-1", stdin=b"hi\n")
        self.assertEqual(7, r.returncode, r.stderr)
        self.assertEqual(b"out:fm-remote-secondmate-control.sh send-stdin web\n", r.stdout)
        self.assertEqual(b"err:3\n", r.stderr)
        r = self.mate_op("--op", "update-code", "--mate", "web", "--", "--commit", "b" * 40, "--ask-bundle")
        self.assertEqual(["--commit", "b" * 40, "--ask-bundle"], self.runs()[-1]["argv"][3:])
        r = self.mate_op("--op", "retire", "--mate", "web")
        self.assertEqual(254, r.returncode)
        self.assertIn(b"bosun refused: op disabled: retire; enable it in the bosun config", r.stderr)
        r = self.mate_op("--op", "state", "--mate", "web")
        r2 = self.mate_op("--op", "state", "--mate", "web")
        self.assertEqual(2, len([x for x in self.runs() if x.get("argv", [""])[1:2] == ["state"]]))
        self.stop()
        r = self.mate_op("--op", "state", "--mate", "web")
        self.assertEqual(255, r.returncode)
        self.assertIn(b"bosun unreachable", r.stderr)

    def test_the_listener_mirrors_a_mate_reply_file_into_its_spool(self):
        web = self.mate("web")
        log = os.path.join(web, "state", "parent-replies.status")
        os.makedirs(os.path.dirname(log))
        with open(log, "wb") as fh:
            fh.write(b"one\ntwo\n")
        self.start(FM_BUS_KEEPALIVE="1")
        folder = os.path.join(self.client, "state", "fmbus", "replies", "web")
        os.makedirs(folder)
        os.makedirs(os.path.join(self.client, "state", "fmbus", "replies", ".hidden"))
        listener = subprocess.Popen([sys.executable, self.BUS, "listen", "--home", self.client],
                                    stderr=subprocess.DEVNULL, env=self.client_env())
        self.addCleanup(lambda: (listener.poll() is None and listener.kill(), listener.wait()))
        spool = os.path.join(folder, "state", "parent-replies.status")

        def spool_is(data):
            try:
                with open(spool, "rb") as fh:
                    return fh.read() == data
            except FileNotFoundError:
                return False

        wait_for(lambda: spool_is(b"one\ntwo\n"), what="the first lines in the spool")
        with open(log, "ab") as fh:
            fh.write(b"three\n")
        wait_for(lambda: spool_is(b"one\ntwo\nthree\n"), what="a new line in the spool")
        caught = os.path.join(folder, "caught-up")
        wait_for(lambda: os.path.exists(caught) and open(caught).read().split()[0] == "14", what="caught-up")
        offset, epoch = open(caught).read().split()
        self.assertLessEqual(abs(int(epoch) - time.time()), 5)
        self.assertFalse(os.path.exists(os.path.join(self.client, "state", "fmbus", "replies", ".hidden", "state")))
        with open(log, "wb") as fh:
            fh.write(b"ONE\ntwo\nthree\nfour\n")
        brk = os.path.join(folder, "break")
        wait_for(lambda: os.path.exists(brk), what="the break marker")
        self.assertEqual("prefix-changed\n", open(brk).read())
        self.assertTrue(spool_is(b"one\ntwo\nthree\n"))


if __name__ == "__main__":
    unittest.main()
