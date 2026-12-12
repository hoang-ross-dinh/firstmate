## Context
The bus links two firstmate homes that cannot reach each other directly. A laptop home and a box home exchange messages. This file records every design decision of the bus, D1 to D35, with its reason. The text is public: it names no host, person or company.

Status words: **kept** (still in force), **changed** (a later decision altered it), **superseded** (a later decision replaced it).

## Decisions

### D1 Crew split (superseded by D20, D22)
Decision: keep the domain mates on the laptop and add one remote mate on the box for coding and testing only. Reason: the box has the build tools and the capacity, and research stays near the operator's data. Superseded when the box became the primary home.

### D2 Carrier (superseded by D11)
Decision: a git repository as the message carrier, two branches per mate, one commit per message, no CI. Reason: it needed no new service and no open port, and the box could not be reached by SSH. The git transport stays as a second transport (D17).

### D3 Topology (changed by D20 to D24)
Decision: the box supports each laptop mate over its own pair. Mates talk only to the box, never to each other. The box follows the normal firstmate workflow. Each box task is a backlog item with a silence limit. Reason: one channel per pair keeps ownership clear, and a silent box becomes a normal blocker instead of a hidden stall.

### D4 Egress (kept)
Decision: the box denies outbound traffic by default and allows a list of domains. Reason: a build box that can reach any host can leak code. The list is owned by the platform team of the managed host, so a new domain is requested there.

### D5 Agent login (kept)
Decision: the operator logs in to the agent on the box once, interactively. The token stays on the box. Reason: a credential must never leave its machine.

### D6 Review-request identity (kept)
Decision: the box uses a bot account with developer rights for product merge requests. The box never merges. Reason: a bot limits blast radius, and "never merge" is a rule, not only a permission.

### D7 Operator channel (kept)
Decision: every box event goes out over the bus to the requesting pair. A box-wide problem goes to every active pair. There is no direct box-to-operator channel. Reason: one outbound path is easy to audit and to test.

### D8 Code location (kept)
Decision: the bus is a generic firstmate feature with tests and an OpenSpec change, landed locally and pushed only by the operator. Reason: the feature is useful beyond one fleet, and publishing stays the operator's call.

### D9 Mode and toggle (kept)
Decision: `config/fmbus` declares the role. No home infers its role from a host name or an environment variable. The file is never inherited. Reason: a wrong guess would send work to the wrong machine.

### D10 Rollout (superseded by D20)
Decision: both domain pairs move to the box from day one, selected per mate. Reason: a partial rollout doubles the paths to test. Superseded by the box-primary layout.

### D11 Transport (kept)
Decision: replace the git carrier with a live service on the box, reached over the tailnet with a TCP forward and a self-signed certificate. Reason: a probe showed the tailnet allows port 443, a TCP forward needs no public certificate, and the managed host blocks certificate authority traffic. A live service also removes the polling delay.

### D12 Protocol (kept)
Decision: server-sent events from box to laptop, one HTTPS POST from laptop to box. The service answers 200 only after an append and fsync. The sender retries with the same id. The service stores each id once. Reason: delivery only after a durable write, plus idempotence, makes retries safe.

### D13 Stop the earlier build (kept, process)
Decision: stop the earlier build, rewrite the spec, restart. Reason: building on a superseded design wastes work.

### D14 No long polling (kept)
Decision: neither direction polls on a timer. The service sends a keepalive comment every 30 seconds. A client drops a stream that is silent for 90 seconds and reconnects with a backoff from 1 to 30 seconds. The listener is a standalone daemon, not an event-source child. Reason: a request per event is long polling in disguise, and a keepalive detects a half-open connection.

### D15 One language (kept)
Decision: the tailscale transport is one Python file that imports only the standard library. Reason: the repository already holds standard-library scripts, and a fresh machine needs no package install.

### D16 HTTP client (kept)
Decision: use `http.client` and `ssl`, no third-party client. Reason: the same reason as D15, and the surface is small.

### D17 Two transports (kept)
Decision: keep the git transport as a second transport. `config/fmbus` takes `transport=tailscale|git`, default tailscale. Reason: a home with no tailnet still needs a bus, and the landed git code stays useful.

### D18 Layout (kept)
Decision: one front door, `bin/fm-bus.sh`, and one script per transport in `bin/bus-transports/`. Reason: config parsing, enable, disable, status and limits live in one place.

### D19 Adapter pointer (kept)
Decision: `bin/fm-procevent-git.sh` only forwards to the git transport. Reason: the event runner finds adapters by file name, so a pointer avoids changing the runner.

### D20 Fleet location (kept)
Decision: the main firstmate runs on the box. The laptop keeps its own main that talks to the box main only over the bus, plus a laptop mate for work that needs the laptop environment. Reason: development needs the box capacity, and some operations need laptop-only tools and credentials.

### D21 Task direction (kept)
Decision: either main may send a task. The sender owns it. The receiver acks, reports and finishes it. Reason: work flows both ways, and one owner per task keeps accountability clear.

### D22 Collaboration model (kept)
Decision: the box main is primary and owns the only backlog. The laptop main is a satellite and the operator's local entry point. Reason: one backlog avoids two sources of truth.

### D23 Operator surface (kept)
Decision: the operator talks to the box main through remote control and a board served from the box over the tailnet. Reason: the operator can reach the box from any device.

### D24 Laptop shape (kept)
Decision: the laptop runs its own main with local mates by domain. There are no remote mates. The bus carries messages only, never remote control. Reason: remote mates need SSH, and the box cannot reach a sleeping laptop.

### D25 Backup (kept)
Decision: the box pushes a snapshot of its data, backlogs and config, never a key or token, to a private repository, and the laptop pulls it. Reason: box state needs a copy off the box.

### D26 Box capacity (kept, risk accepted)
Decision: no worker cap on the box. Reason: the normal workflow applies. The operator accepts that memory exhaustion can stop the whole box.

### D27 Offline peer (kept)
Decision: the online side runs its part at once. A request to an offline side waits on the bus and runs when that side returns. The report marks that half pending. Reason: one sleeping machine must not block the other.

### D28 Backup trigger (kept)
Decision: only the operator starts the cluster stow, and it covers the backup. No cron, launchd or other scheduler starts it. Reason: no hidden job should run without the operator. D35 and D-8 keep this rule for the daemons.

### D29 Box wake gap (kept)
Decision: the listener rings a tmux doorbell into the box session pane. Reason: a queued wake does not start a turn in an idle session. A manual test came first.

### D30 Doorbell proof (kept)
Decision: the doorbell works. A test task sent to the idle box was acked and finished with no box input. Reason: the build waited for this proof.

### D31 Doorbell scope (changed by D34)
Decision: the doorbell is shared code that both roles can use. Reason: one code path is cheaper to test. The laptop half was replaced by D34.

### D32 Record in OpenSpec (kept)
Decision: OpenSpec records the whole bus design and every decision, in public text. Reason: the bus design is important and must outlive the chat history. This file is that record.

### D33 Laptop listener manager (superseded by D35)
Decision: the laptop home manages the listener while the bus is enabled, with no launchd. Reason: it avoided a scheduler. D35 found a safer way.

### D34 Laptop wake (kept)
Decision: an enabled bus keeps the watcher armed, so the hook wakes the idle laptop home. Nothing types into the chat box. Reason: typed keys collide with a person typing. Two test messages passed, and an unsent draft stayed unchanged.

### D35 Daemon supervisors (kept)
Decision: the laptop listener runs under a launchd keep-alive agent that the home manages. `enable` installs and loads it, `disable` unloads and removes it, `status` reports it, and session start loads a missing agent and never restarts a healthy one. The box keeps systemd system units, installed by hand from a template. Both only keep a process running and start no scheduled job. Reason: a crash or a reboot must not leave the bus dead, and keep-alive is not a scheduler, so D28 stands.

## Choices made while building D35
- `disable` with open tasks keeps the config and the agent, so the listener keeps reading until the tasks end (safe disable). The agent leaves with the config.
- The agent label comes from the home folder name, so a moved home keeps one label and `enable` rewrites the plist. A second live home with the same folder name is refused.
- Session start reloads only when the bus is enabled and the agent is missing. It prints nothing. `status` shows a listener that stays down.
- `run` sets the inbox tool path next to `fm-bus.sh`, and an inbox path in the environment wins.
- The units use `PrivateTmp=false` because the doorbell needs the tmux socket of the session user in `/tmp`.
