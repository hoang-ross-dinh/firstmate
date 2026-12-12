# Remote message bus setup

This guide sets up the remote message bus step by step.
Read [Remote message bus](remote-message-bus.md) for the protocol, the duties of each role and the limits.
Read [Configuration](configuration.md#remote-message-bus-configfmbus) for every `config/fmbus` key.
The header of `bin/fm-bus.sh` owns the exact command syntax and exit codes.

All names in this guide are examples.
`box.example.invalid` is the tailnet name of the server box, `alpha` is a pair name and `/srv/example` is a path.
Replace them with your own values.

## 1. What the bus is

The bus carries messages between two firstmate homes that cannot reach each other directly.
The client home is on the laptop and sends tasks.
The server home is on the box and does the work.
The bus carries messages only.
It never carries a credential or token.

A pair is one client home and one server home.
A pair has a name, here `alpha`.
A server can serve several pairs.
In the box-primary fleet only the two main firstmates use the bus, so a server serves one pair, named `firstmate-local`.
Either main may send a task: see [Two mains, two-way tasks](remote-message-bus.md#two-mains-two-way-tasks).

```mermaid
flowchart LR
  subgraph Laptop["Client home (laptop)"]
    C[fm-bus.sh send and listener]
  end
  subgraph Box["Server home (box)"]
    TS[tailscale serve :443]
    SV["service on 127.0.0.1:8443"]
    L[listener]
  end
  G[(Private git repository)]
  C -- "tailscale: HTTPS POST and SSE, mutual TLS" --> TS --> SV
  SV --> L
  C -. "git: push and fetch" .-> G
  G -. "git: push and fetch" .-> L
```

### Which transport to pick

A client and its server must use the same transport.

| Question | `tailscale` (default) | `git` |
| --- | --- | --- |
| Channel | Direct HTTPS between the two homes over the tailnet | A private git repository both homes can push to |
| New message arrives | At once, over a held-open stream | At the next poll, 60 seconds by default |
| Needs | Tailscale on both machines and a service on the box | A private git remote and a git login on both machines |
| Long-running processes | The service and a listener on the server, a listener on the client | None from the bus itself |
| Pick it when | Both machines are on one tailnet | There is no tailnet, or you want the simplest setup |

## 2. Prerequisites

1. Run these commands from a checkout of the firstmate repository on both machines.
2. Set `FM_HOME` to the home that takes part in the bus, on each machine.
3. Install `openssl` and `python3` on both machines (tailscale transport).
4. Install Tailscale on both machines and join both to the same tailnet (tailscale transport).
5. Create a private git repository for the bus (git transport).
   Never put it on a public host.
6. Give both homes a git login that works without a prompt, such as an ssh key (git transport).

Never enable the bus in a home that does ordinary firstmate repository work.
The role is read only from `config/fmbus`.
The file is never copied into another home.

## 3. Tailscale transport setup

Steps marked "not yet run on a real box" need a real tailnet and were not run when this guide was written.
All other commands were run in a throwaway home on loopback.

### 3.1 Make the certificates

Each side makes its own key and certificate.
The key stays on the machine that made it.

1. On the box, make the server certificate.
   Use the tailnet DNS name of the box.
   Find the name with `tailscale status` (not yet run on a real box).

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh certs --role server --host box.example.invalid
   ```

   The command prints only the path of the public certificate.

   ```text
   /srv/example/home/data/fmbus/certs/server.crt
   ```

2. On the box, make a second certificate for the box itself, with the client role.
   The service accepts the box as a sender only with a client certificate.
   See the gap note after step 3.2.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh certs --role client
   ```

3. On the laptop, make the client certificate.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh certs --role client
   ```

   ```text
   /Users/example/home/data/fmbus/certs/client.crt
   ```

4. Check the key files.
   Each `.key` file has mode 600 and never leaves its machine.

   ```bash
   ls -l /srv/example/home/data/fmbus/certs
   ```

An existing certificate and key pair is kept and never replaced.
The command then prints `fm-bus: certificate already exists, kept: <path>` on stderr and the path on stdout.
A server certificate without `--host` fails with `fm-bus: a server certificate needs --host <its tailnet DNS name>` and exit 2.

### 3.2 Exchange the public certificates

Copy only the files that end in `.crt`.
Never copy a file that ends in `.key`.

1. Copy `server.crt` from the box to the laptop, for example to `/Users/example/home/data/fmbus/certs/server.crt`.
2. Copy `client.crt` from the laptop to the box, for example to `/srv/example/home/data/fmbus/certs/alpha-client.crt`.

Use any channel you trust, such as `scp`.
A public certificate is not secret.
Check that you copied the right file.

### 3.3 Enable the server (box side)

1. Run `enable` with the certificates and the pair.
   The `--client-cert` and `--client-key` options name the box client certificate.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh enable --role server --pairs alpha \
     --server-cert /srv/example/home/data/fmbus/certs/server.crt \
     --server-key /srv/example/home/data/fmbus/certs/server.key \
     --client-certs alpha:/srv/example/home/data/fmbus/certs/alpha-client.crt \
     --client-cert /srv/example/home/data/fmbus/certs/client.crt \
     --client-key /srv/example/home/data/fmbus/certs/client.key
   ```

   Expected output:

   ```text
   enabled role=server transport=tailscale
   ```

Run `enable` again later with the same options, or with none of the client options.
It keeps the `client_cert` and `client_key` lines unless you pass new ones.

The box listener needs the client certificate.
The server certificate that `fm-bus.sh certs` makes allows server use only.
If `client_cert` is unset, the box presents the server certificate as a client certificate, and TLS fails with `SSLV3_ALERT_UNSUPPORTED_CERTIFICATE` in the listener log.
The service never listens on any address except `127.0.0.1`.
`--listen` takes only `127.0.0.1:<port>`, and the default is `127.0.0.1:8443`.
Any other address fails with `fm-bus: listen must be 127.0.0.1:<port>: the service never binds another address` and exit 3.
The queue is kept under `data/fmbus/queue` of the server home.
Keep it on a disk that survives a restart, or set `--queue-dir`.

### 3.4 Enable the client (laptop side)

1. Run `enable` with the URL of the box and the three client files.
   The URL has no port, because `tailscale serve` uses port 443.
   The URL holds no login.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh enable --role client --pair alpha \
     --url https://box.example.invalid \
     --server-cert /Users/example/home/data/fmbus/certs/server.crt \
     --client-cert /Users/example/home/data/fmbus/certs/client.crt \
     --client-key /Users/example/home/data/fmbus/certs/client.key \
     --server-transport tailscale
   ```

   Expected output:

   ```text
   enabled role=client transport=tailscale
   ```

2. Optional limits: `--ack-limit-minutes N` and `--silence-limit-minutes N`.
   The defaults are 15 and 120 minutes.

`--server-transport` records what the server uses.
Then `status` reports a mismatch.

### 3.5 Forward port 443 to the service (box side)

The service listens on `127.0.0.1:8443`.
`tailscale serve` forwards tailnet port 443 to it.

1. Run the forward on the box (not yet run on a real box).

   ```bash
   tailscale serve --bg --tcp=443 tcp://127.0.0.1:8443
   ```

2. Check the forward (not yet run on a real box).

   ```bash
   tailscale serve status
   ```

Never use Funnel.
Funnel opens the box to the public internet.
Never bind the service to `0.0.0.0` or to any public address.
The bus needs neither.

### 3.6 Start the service and the listeners

`fm-bus.sh run` is the foreground entry for both daemons.
It reads `config/fmbus`, exports each key as `FMBUS_<KEY>`, sets `FM_BUS_INBOX` to the `fm-inbox.sh` next to it and starts the transport with `--home`.
It needs no wrapper script.
A supervisor keeps it running (section 3.7).
You can also run it in a terminal to test a setup.

1. On the box, start the service.

   ```bash
   FM_HOME=/srv/example/home /srv/example/firstmate/bin/fm-bus.sh run serve
   ```

   The log shows `tailscale: serving https://127.0.0.1:8443`.
   `run serve` needs `role=server`.

2. On the box, start the listener in a second terminal.

   ```bash
   FM_HOME=/srv/example/home /srv/example/firstmate/bin/fm-bus.sh run listen
   ```

3. On the laptop, `enable` already starts the listener (section 3.7).
   To test by hand instead, run `FM_HOME=/Users/example/home /Users/example/firstmate/bin/fm-bus.sh run listen`.

`run` refuses a home without `config/fmbus` (exit 2) and a home with `transport=git` (exit 3), because the git transport has no daemon.
An `FM_BUS_INBOX` that you export yourself is kept.
`run listen` keeps working after `disable` while tasks are open, so the home still hears their answers.

### 3.7 Keep the daemons running

Each machine uses its own supervisor.
Both only keep a process running.
Neither starts a scheduled job.

**Laptop: a launchd agent, installed by `enable`.**
On macOS, `enable` of a tailscale client writes a user agent and loads it.
The agent runs `fm-bus.sh run listen` with `RunAtLoad` and `KeepAlive`, so launchd starts it at login and starts it again after a crash.
It has no interval, calendar or watch key.

- The plist is `~/Library/LaunchAgents/com.example.firstmate-bus.<home folder name>.plist`.
  It holds the absolute paths of this checkout and of the home.
  The log is `state/fmbus-listen.log` of the home.
- Two homes with the same folder name share one label.
  `enable` refuses the second one while the first home still exists, so give each home a folder of its own.
- A later `enable` with options writes the plist again and reloads the agent.
  Run it after you move the home or the checkout.
- `status` prints `agent: loaded <label>`, or `agent: not loaded <label>` with a `problem:` line.
- A new session start loads a missing agent again and never restarts a loaded one, so a healthy stream is never cut.
- `disable` removes the config and then unloads and removes the agent.
  While tasks are open, `disable` keeps both, so the listener keeps reading until the tasks end.
  Run `disable` again after they end.
- On Linux, for a server role or for the git transport, `enable` installs nothing.

**Box: two systemd system units, installed by hand.**
Nothing in the repository installs them.
Replace `box-user` and the paths, then copy each file to `/etc/systemd/system/`.

`PrivateTmp=false` is required.
The doorbell types into the tmux pane of the session, and the tmux socket of that user lives in `/tmp`.
A private `/tmp` would hide it.
Run the units as the user that owns the tmux session, and do not add `ProtectHome`.

```ini
# /etc/systemd/system/fm-bus-serve.service
[Unit]
Description=firstmate message bus service
After=network-online.target
Wants=network-online.target

[Service]
User=box-user
Environment=FM_HOME=/srv/example/home
ExecStart=/srv/example/firstmate/bin/fm-bus.sh run serve
Restart=always
RestartSec=2
PrivateTmp=false

[Install]
WantedBy=multi-user.target
```

```ini
# /etc/systemd/system/fm-bus-listen.service
[Unit]
Description=firstmate message bus listener
After=network-online.target fm-bus-serve.service
Wants=network-online.target

[Service]
User=box-user
Environment=FM_HOME=/srv/example/home
ExecStart=/srv/example/firstmate/bin/fm-bus.sh run listen
Restart=always
RestartSec=2
PrivateTmp=false

[Install]
WantedBy=multi-user.target
```

1. Run `sudo systemctl daemon-reload`.
2. Run `sudo systemctl enable --now fm-bus-serve.service fm-bus-listen.service`.
3. Run `fm-bus.sh status` as the box user.
   It finds both processes by their command line.

The units have no timer.
`disable` does not stop them.
To stop the bus on the box, run `sudo systemctl disable --now fm-bus-listen.service fm-bus-serve.service`.

### 3.8 Ring an idle session (doorbell)

A note and a queued wake do not start a turn in an idle firstmate session.
The doorbell types one fixed line into the tmux pane of that session after the listener saves a new note.
Set it up on the box, where nobody types into the session.
Do not set it on the laptop (see "The laptop sets no doorbell pane" below).
The ring is best effort.
It never blocks the note or the cursor, and the next typed turn drains the inbox anyway.

1. On the side to wake, find the tmux target of the pane that runs the firstmate session.
   Run `tmux list-panes -a -F '#{session_name}:#{window_index}.#{pane_index} #{pane_title}'`.
   This guide uses `example-session:0.0`.
2. Run `enable` again with the same options as before and add the doorbell options.
   The option `--doorbell-match` is optional.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh enable --role server --pairs alpha \
     --server-cert /srv/example/home/data/fmbus/certs/server.crt \
     --server-key /srv/example/home/data/fmbus/certs/server.key \
     --client-certs alpha:/srv/example/home/data/fmbus/certs/alpha.crt \
     --doorbell-pane example-session:0.0 --doorbell-match firstmate
   ```

   A later `enable` without these options keeps both lines.
3. Restart the listener.
   The listener reads `config/fmbus` once at start, so a running listener keeps the old values.
   On the box, run `sudo systemctl restart fm-bus-listen.service`.
4. Run `fm-bus.sh status`.
   It prints `doorbell: example-session:0.0`.

The listener rings only when all of these hold:

- The message is new to the home. A replayed request id rings nothing.
- The pane exists. The listener never picks another pane.
- The pane title or current command contains `doorbell_match`, when you set it.
- The composer is empty, so the Enter key cannot submit a half-typed draft.
- No ring went out in the last 5 seconds, so a burst of messages gives one ring.

The line is a constant that tells the session to drain its wake queue and inbox.
It never holds a message id, kind or body.
The listener has no busy check, because tmux gives no busy verdict.
A session in the middle of a turn queues the line and reads it when the turn ends.
A skipped ring leaves the note and the queued wake in place.

#### The laptop sets no doorbell pane

The laptop client setup in section 3.4 sets no `--doorbell-pane`, on purpose.
A person types into the chat box of the laptop session, and a typed ring would land in the same box.
The composer guard cannot see a draft in every terminal, so typed keys collide with the chat box and can submit or corrupt a half-written message.
The laptop wakes another way.
While `config/fmbus` is enabled, the supervision check reports that supervision is needed, so the Stop hook keeps the watcher armed in an idle home.
The watcher then starts a turn for the queued wake, and nothing types into the chat box.

## 4. Git transport setup

The git transport has no certificates, no service and no listener.

1. Create a private bus repository on a host that both machines can reach.
   Keep it private and never mirror it to a public host.
2. Enable the client on the laptop.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh enable --transport git --role client \
     --remote git@git.example.invalid:example/bus.git --pair alpha
   ```

   ```text
   enabled role=client transport=git
   ```

3. Enable the server on the box.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh enable --transport git --role server \
     --remote git@git.example.invalid:example/bus.git --pairs alpha
   ```

   ```text
   enabled role=server transport=git
   ```

4. Optional: `--poll-interval-seconds N` sets the poll interval, and the limits as in section 3.4.

The remote must not hold a password or a token.
A remote with one fails with `fm-bus: the remote must not embed a password or token` and exit 3.
Use an ssh key or a git credential helper.
The first `send` or `poll` makes the bus clone in `data/gitbus/repo/` of the home.

Each home then reads the bus with the monitoring source.
Run `bin/fm-procevent-git.sh arm` in the home once (the throwaway home printed `registered: git (git)` and `armed: git`).
A home reads messages with `bin/fm-bus.sh poll` and marks each one handled with `bin/fm-bus.sh ack <id>`.

## 5. Verify each step

### Tailscale transport

1. On each machine, run `status`.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh status
   ```

   Expected on the server, with the service and the listener running:

   ```text
   transport: tailscale
   role: server
   enabled: true
   open tasks: 0
   listener: running
   service: running
   ```

   Expected on the client:

   ```text
   transport: tailscale
   role: client
   enabled: true
   open tasks: 0
   server transport: tailscale
   listener: running
   check: ok
   ```

   `check: ok` means the server answered a health request over mutual TLS.
   Each `problem:` line names a fault.
   Section 7 explains them.

2. On the laptop, send a test task.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh send --kind task --id t-one --body "hello from alpha"
   ```

   ```text
   delivered t-one alpha
   ```

3. On the laptop, list the open tasks.
   The columns are task id, sent epoch, ack epoch and last status epoch.
   A dash means none yet.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh open-tasks
   ```

   ```text
   t-one	1796992322	-	-
   ```

4. On the box, the listener writes the message into the server home with `fm-inbox.sh note`.
   Check `state/inbox/` of the server home for a new `.note` file.
5. On the box, send an ack.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh send --kind ack --re t-one --pair alpha --id a-one
   ```

   ```text
   delivered a-one alpha
   ```

   The laptop then shows an ack epoch in `open-tasks`.
6. Close the test task.
   The box sends `--kind done --re t-one --pair alpha --id d-one`.
   `open-tasks` then prints nothing for it.

On the tailscale transport, `poll` and `ack` do nothing.
They print `fm-bus: poll does not apply to transport=tailscale: the listener notes each message` on stderr and exit 0.

### Git transport

1. Run `status` on each machine.

   ```text
   transport: git
   role: client
   enabled: true
   open tasks: 0
   listener: not applicable, the monitoring source polls the bus remote
   ```

2. On the laptop, send a test task.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh send --kind task --id g-one --body "do it"
   ```

   ```text
   delivered g-one alpha/in
   ```

3. On the box, read the bus.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh poll
   ```

   ```text
   alpha/in	g-one	task	-	1796992405
   ```

   The columns are branch, id, kind, re and epoch.
4. On the box, send an ack and mark the task handled.

   ```bash
   FM_HOME=/srv/example/home bin/fm-bus.sh send --kind ack --re g-one --pair alpha --id g-ack
   FM_HOME=/srv/example/home bin/fm-bus.sh ack g-one
   ```

   ```text
   delivered g-ack alpha/out
   ```

5. On the laptop, run `poll`, then `ack g-ack`.
   `poll` prints `alpha/out	g-ack	ack	g-one	<epoch>`.
   `ack` prints nothing and exits 0.

## 6. Disable safely and switch the transport

1. To stop the bus in a home, run `disable`.

   ```bash
   FM_HOME=/Users/example/home bin/fm-bus.sh disable
   ```

   With no open task the output is `disabled: config removed`.
   With open tasks the output is `disabled: 1 open task(s), still reading until they end`.
   The home then sends no new task and keeps reading until the last task ends.
   A new task is refused with `fm-bus: the message bus is disabled: no new task is sent` and exit 3.
2. To turn a disabled home on again, run `fm-bus.sh enable` with no argument.
   It prints `enabled`.
   It works only while the config file exists.
3. To forget open tasks, run `disable --abandon`.
   On the tailscale transport it removes the config and leaves the state alone.
4. On the laptop, `disable` also removes the launchd agent when it removes the config.
   On the box, stop the units by hand (section 3.7).
5. To switch the transport, finish or abandon all open tasks.
   Then run `enable` with the new transport and its settings, on the client and on the server.
   While tasks are open the switch fails with `fm-bus: transport tailscale has open tasks: the home keeps reading it until they end, so the transport cannot change now` and exit 3.
6. Check with `status` that the client and the server use the same transport.

## 7. Troubleshooting

Every message below is produced by the code.
Exit codes: 0 success, 1 `get` found no value, 2 usage or config error, 3 refused, 4 the network step failed.

| Symptom | Cause | Fix |
| --- | --- | --- |
| `off: no <home>/config/fmbus` | The home has no bus config. | Run `enable`. |
| `fm-bus: the message bus is not configured (no <file>)`, exit 2 | `send` ran in a home with no config. | Run `enable`. |
| `fm-bus: <file> is no longer read: rename it to <file> and add the line transport=git`, exit 2 | The home still has the old `config/gitbus`. | Rename it to `config/fmbus` and add `transport=git`. |
| `fm-bus: enable needs --role and the settings of its transport`, exit 2 | `enable` with no argument ran with no config file. | Run the full `enable` command. |
| `problem: the listener daemon is not running` | No listener process for this home. | On the laptop, check `agent:` in `status` and run `enable` again. On the box, check `systemctl status fm-bus-listen.service` (section 3.7). |
| `problem: the service is not running` | No service process for this home. | Check `systemctl status fm-bus-serve.service` (section 3.7). |
| `agent: not loaded <label>` and `problem: the launchd agent is not loaded: run fm-bus.sh enable` | The agent was unloaded, or the load failed. A new session start also loads it. | Run `enable` again. `fm-bus: launchctl could not load <plist>` exits 4 and names the file. |
| `fm-bus: the launchd label <label> belongs to the home <path>, which still exists: ...`, exit 3 | Two homes have the same folder name. | Give this home a folder name of its own. |
| `fm-bus: transport=git has no daemon: ...`, exit 3 | `run` ran in a git transport home. | Use `fm-procevent-git.sh` and `poll` (section 4). |
| `problem: the server did not answer ping`, `check: failed` | The service is down, the forward is missing, or the certificates do not match. | Check the service, `tailscale serve status` and the log. Check that the client holds the current `server.crt`. |
| `tailscale: network step failed: [Errno 61] Connection refused`, then `tailscale: not delivered <id>, kept in the outbox`, exit 4 | The service is not reachable. The message is kept in the outbox. | Fix the connection and send again with the same `--id`. A repeat adds no second message. |
| `problem: transport mismatch: this client uses <a> and its server uses <b>` | The two homes use different transports. | Enable both with the same transport. |
| `fm-bus: transport <t> has open tasks: ...`, exit 3 | A switch with tasks still open. | Finish or `disable --abandon` first. |
| `fm-bus: the message bus is disabled: no new task is sent`, exit 3 | The home is disabled. | Run `enable` with no argument, or send a different kind. |
| `fm-bus: kind must be one of: task steer answer status question ack done failed blocked`, exit 3 | Wrong `--kind`. | Use one of the listed kinds. |
| `fm-bus: the message body looks like it holds a credential or token`, exit 3 | The credential guard matched the body. | Remove the secret. Refer to it by name. |
| `fm-bus: the message body is over 65536 bytes: ...`, exit 3 | The body is too large. | Send a link or a name instead of the content. |
| `tailscale: a server send needs --pair <one of its pairs>`, exit 2 | A server `send` has no valid `--pair`. | Add `--pair alpha`. |
| `fm-bus: listen must be 127.0.0.1:<port>: ...`, exit 3 | `--listen` names another address. | Use `127.0.0.1:<port>`. |
| `fm-bus: a certificate or key option takes a file path, never its content`, exit 3 | A certificate option holds pasted content. | Pass a file path. |
| `fm-bus: a server certificate needs --host <its tailnet DNS name>`, exit 2 | `certs --role server` with no host. | Add `--host`. |
| `fm-bus: only one of <crt> and <key> exists: remove both to start over`, exit 3 | A half-made pair of files. | Remove both files and run `certs` again. |
| `fm-bus: the remote must not embed a password or token`, exit 3 | The git remote holds a login. | Use an ssh key or a credential helper. |
| `fm-gitbus: not delivered: message <id> is queued on <branch>; retry with: ...`, exit 4 | The push failed. | Run `send` again with the same `--id`, or run `poll`. |
| `fm-gitbus: fetch of <remote> failed`, exit 4 | `poll` cannot reach the remote. | Check the network and the git login. |
| `fm-gitbus: no message <id> on the branches this home reads`, exit 2 | `ack` of an unknown id. | Run `poll` and use an id it printed. |
| Listener log: `stream ... broke: [SSL: SSLV3_ALERT_UNSUPPORTED_CERTIFICATE] ...` | The box uses its server certificate as a client certificate, because `client_cert` is unset. | Run `enable` again with `--client-cert` and `--client-key` (section 3.3). |
| Listener log: `stream ... broke: [SSL: TLSV1_ALERT_UNKNOWN_CA] ...` | The service does not trust the certificate that the listener presents. | Check `--client-certs` and `server_cert`, then restart the service. |
| Listener log: `stream ... broke: [Errno 2] No such file or directory: '...fm-inbox.sh'` | `FM_BUS_INBOX` names a file that does not exist. | Fix the path or unset the variable (section 3.6). |
| `tailscale: config error: no FMBUS_* settings: run this through bin/fm-bus.sh`, exit 3 | The transport script ran with no `FMBUS_*` variables. | Start it with `fm-bus.sh run` (section 3.6). |
| `tailscale: config error: FMBUS_<KEY> is not set`, exit 3 | A needed key is missing in `config/fmbus`. | Run `enable` again. |
| Listener log: `tailscale: doorbell skipped: pane <target> does not exist` | `doorbell_pane` names no live pane, or the tmux server is down. | Run `tmux list-panes -a` and correct the key with `enable --doorbell-pane`. Restart the listener. |
| Listener log: `tailscale: doorbell skipped: the composer of pane <target> is <state>, not empty` | The session holds a half-typed draft, or its composer is not recognized. | No action. The next typed turn drains the inbox. |
| Listener log: `tailscale: doorbell failed: tmux is not installed` | The listener runs with a `PATH` that has no tmux. | Start the listener from a shell where `tmux` resolves, then restart it. |
| Inbox note: `fmbus peer-up pair=<p> down=<time> resent=<n>` | The listener reconnected after an outage of `peer_up_after` minutes or more and resent `n` queued messages. | No action. Raise or lower the limit with `peer_up_after` in `config/fmbus` (minutes, default `3`), then restart the listener. |
| Service log: `connection from <ip> refused: ... | A client with an unknown certificate called the service. | Check the exchanged `.crt` files. |

## 8. Security

- Each private key stays on the machine that made it, and `.key` files have mode 600.
- Copy only `.crt` files between machines.
- `config/fmbus` holds file paths and never a key or a token.
  `enable` refuses pasted key content.
- A message never holds a credential.
  The guard in `send` is a backstop, so never put a secret in a body.
- The service binds `127.0.0.1` only.
  Never use Funnel and never bind `0.0.0.0` or a public address.
- The git bus repository is a private company repository.
  The git remote holds no password or token.
- `config/fmbus` is not copied into any other home.
