# remote-message-bus Specification

## Purpose
A client home and a server home that cannot reach each other directly exchange messages over a selectable transport, `tailscale` by default or `git`, with delivery only after a durable write, each message handled once, and no public exposure.

## Requirements
### Requirement: Transport selection (D17)
A home SHALL use the transport named in its `config/fmbus`, `tailscale` by default or `git`.

#### Scenario: git transport
- GIVEN a client with `transport=git`
- WHEN it sends a task
- THEN the task goes through the git bus and no HTTPS request is made

### Requirement: Push delivery without long polling (D12, D14)
WHERE the transport is `tailscale`, the bus SHALL deliver client-to-server messages by one POST each and server-to-client messages over one held-open event stream per pair, and SHALL NOT poll on a timer.

#### Scenario: server reports status
- GIVEN a client listening on pair `alpha`
- WHEN the server stores a `status` message for `alpha`
- THEN the client receives it on its open stream without sending a new request

### Requirement: Delivery only after a durable write (D12)
The service SHALL acknowledge a message only after the message is appended and flushed to disk, and a sender SHALL treat only that acknowledgement as delivery.

#### Scenario: service down
- GIVEN the service is not reachable
- WHEN the client sends message `7f3a`
- THEN the send reports not delivered
- AND a later retry sends message `7f3a` again

### Requirement: Idempotent by message id (D12)
The service SHALL store each message id at most once per queue, and each receiving home SHALL handle each message id at most once.

#### Scenario: duplicate send
- GIVEN the service holds message `7f3a`
- WHEN the same message `7f3a` is posted again
- THEN the service answers success with `duplicate: true`
- AND the queue holds one copy

### Requirement: Replay after a break (D12)
WHEN a client reconnects with the last sequence number it saved, the service SHALL send every later message in order before new ones.

#### Scenario: server restart
- GIVEN the client saved sequence 3 and the queue holds 4 and 5
- WHEN the server restarts and the client reconnects with sequence 3
- THEN the client receives 4, then 5

### Requirement: Stream health (D14)
WHILE a stream is open, the service SHALL send a keepalive every 30 seconds. IF a stream is silent for 90 seconds, THEN the client SHALL reconnect with backoff from 1 to 30 seconds.

#### Scenario: half-open connection
- GIVEN an open stream whose network path dies without a close
- WHEN 90 seconds pass with no bytes
- THEN the client closes the stream and reconnects

### Requirement: Mutual TLS, no shared secret (auth revision)
The service SHALL accept only clients whose certificate it trusts for the requested pair, and no private key SHALL leave the machine that made it.

#### Scenario: wrong pair
- GIVEN a client certificate trusted for pair `alpha`
- WHEN it posts to pair `beta`
- THEN the service answers 403 and stores nothing

### Requirement: Standard library only (D15, D16)
The bus SHALL be written in Python and SHALL import only the standard library.

#### Scenario: fresh machine
- GIVEN a machine with only python3 installed
- WHEN the bus runs
- THEN no package install is needed

### Requirement: Declared role, off by default (D9)
A home SHALL take part in the bus only when its `config/fmbus` declares a role. The role SHALL never be inferred, and the file SHALL never be inherited.

#### Scenario: no config
- GIVEN a home without `config/fmbus`
- WHEN a ship task is dispatched
- THEN it runs on the home's local workers

#### Scenario: inheritance
- GIVEN a main home with `config/fmbus`
- WHEN inherited config is pushed to a second mate
- THEN `fmbus` is not copied

### Requirement: Client routes ship work only (D9)
WHILE a client role is enabled, the client SHALL send every ship task to the server and SHALL keep other kinds of work local, unless the operator overrides one task.

#### Scenario: scout task
- GIVEN an enabled client
- WHEN a scout task is created
- THEN it runs locally and nothing is sent

### Requirement: Safe disable (D9)
WHEN a client is disabled with open server tasks, the client SHALL send no new task and SHALL keep listening until those tasks end.

#### Scenario: disable mid-task
- GIVEN an open task `7f3a` on the server
- WHEN the client is disabled
- THEN a later `done 7f3a` is still handled

### Requirement: Silence becomes a blocker (D3)
IF a sent task gets no ack within the ack limit, or a running task sends no status within the silence limit, THEN the client SHALL raise a normal blocker. Both limits SHALL be set in `config/fmbus`.

#### Scenario: no ack
- GIVEN an ack limit of 15 minutes
- WHEN 15 minutes pass after a send without an ack
- THEN the client records a blocker for that task

### Requirement: Server reports only through the bus (D7)
The server SHALL report task outcomes, questions and its own problems only as bus messages. A problem that is not tied to a task SHALL go to every active pair.

#### Scenario: expired login
- GIVEN active pairs `alpha` and `beta`
- WHEN the server finds its agent login expired
- THEN a `blocked` message is stored for `alpha` and for `beta`

### Requirement: Server never merges (D3, D6)
The server SHALL open product changes as draft review requests and SHALL never mark one ready or merge it.

#### Scenario: task done
- GIVEN a finished task
- WHEN the server reports `done`
- THEN the message carries a draft review request URL
- AND that request is still a draft

### Requirement: Either main sends a task and owns it (D21)
The home that sends a task SHALL record it, and the ack, done and failed that come back SHALL update that record, whichever role the home has.

#### Scenario: the box sends a task
- GIVEN a server home that sent task `t1` to pair `firstmate-local`
- WHEN the client sends `ack` and then `done` with `re=t1`
- THEN the server's open tasks list `t1` with an ack time after the ack
- AND the list no longer holds `t1` after the done

### Requirement: Route is a hint (R3-4)
A task MAY carry `route=<mate>`, and the receiving main MAY ignore it and route by scope.

#### Scenario: route reaches the note
- GIVEN a task sent with `--route mate-x`
- WHEN the receiver's listener notes it
- THEN the note header ends with `route=mate-x`

#### Scenario: no route
- GIVEN a task sent without `--route`
- THEN the stored message has no `route` field

### Requirement: Requester stays on the sender (R3-5)
WHEN a task is sent with `--requester <mate>`, the sender SHALL keep the name only in its own task record and SHALL name it in the note for each message about that task.

#### Scenario: result returns to the asker
- GIVEN a task sent with `--requester mate-y`
- WHEN its `done` arrives
- THEN the note header ends with `requester=mate-y`
- AND the queue file holds no requester

### Requirement: Op header for dispatch (R3-6)
A task body MAY start with the line `op: <name>`, where the name is lowercase letters, digits and hyphens, and a receiver SHALL map the name to a routine it already has, never to a command text.

#### Scenario: read the op
- GIVEN a body whose first line is `op: demo-op`
- THEN `fm-bus.sh op` prints `demo-op`

#### Scenario: not an op
- GIVEN a body whose first line is `op: rm -rf x`
- THEN `fm-bus.sh op` prints nothing and exits 1

### Requirement: Directions and writers (R3-7)
Tasks from the client SHALL use POST, tasks from the server SHALL use the event stream, and only the server home SHALL write the out queue.

#### Scenario: client writes out
- WHEN a client posts to the out queue
- THEN the service answers 403

### Requirement: One pair of mains (R3-2)
`status` SHALL report a problem for a server with more than one pair.

#### Scenario: second pair
- GIVEN a server with pairs `firstmate-local,other`
- THEN status prints `problem: more than one pair`

### Requirement: Git transport limits
The git transport SHALL refuse `--route` and `--requester`.

#### Scenario: git route
- GIVEN transport=git
- WHEN a task is sent with `--route mate-x`
- THEN the send exits 3

### Requirement: A server re-run keeps the box client certificate
WHEN `enable` runs again for a tailscale server and the caller passes no `--client-cert` or `--client-key`, `fm-bus.sh` SHALL keep the existing `client_cert` and `client_key` lines.

#### Scenario: enable twice
- GIVEN a server enabled with `--client-cert` and `--client-key`
- WHEN `enable` runs again with neither option
- THEN `config/fmbus` still holds both lines

#### Scenario: new certificate
- GIVEN a server home with a `client_cert` line
- WHEN `enable` runs with a new `--client-cert`
- THEN `config/fmbus` holds the new path once

### Requirement: Default inbox tool
WHERE `FM_BUS_INBOX` is unset, the listener SHALL call `bin/fm-inbox.sh` of the checkout that holds the transport script.

#### Scenario: no variable
- GIVEN `FM_BUS_INBOX` is unset
- THEN the inbox tool path is an executable file in `bin/`

#### Scenario: override
- GIVEN `FM_BUS_INBOX` names a path
- THEN the listener calls that path

### Requirement: Reply-to dash means no task
WHEN `send` receives `--re -`, `fm-bus.sh` SHALL send the message as answering no task.

#### Scenario: status with no task
- GIVEN a tailscale client
- WHEN it sends `--kind status --re -`
- THEN the service stores the message with an empty `re`
- AND the send exits 0

### Requirement: Optional doorbell after each new note
WHERE `doorbell_pane` is set in `config/fmbus`, the listener of a client home or a server home SHALL ring that tmux pane once after it saves a note that is new to the home and saves the cursor.
WHERE `doorbell_pane` is not set, the listener SHALL call no tmux command.

#### Scenario: idle pane on a server home
- GIVEN a server home listener with `doorbell_pane` naming a pane with an empty composer
- WHEN a client message arrives and its note is saved
- THEN the pane receives the fixed doorbell line and one Enter

#### Scenario: idle pane on a client home
- GIVEN a client home listener with `doorbell_pane` naming a pane with an empty composer
- WHEN a server message arrives and its note is saved
- THEN the pane receives the fixed doorbell line and one Enter

#### Scenario: no key, no tmux call
- GIVEN a listener with no `doorbell_pane`
- WHEN a message arrives
- THEN the listener calls no tmux command

### Requirement: A replayed request id rings nothing
IF the inbox reports that a request id was already saved, THEN the listener SHALL NOT ring the doorbell.

#### Scenario: replay after a lost cursor
- GIVEN a home that saved the note for message `m1` and rang once
- WHEN the cursor is lost and the listener receives `m1` again
- THEN the note count stays one and the pane receives no second ring

### Requirement: The ring carries no message content
The listener SHALL send only a fixed line and one Enter to the pane. The line SHALL NOT contain any part of a message id, kind, reply-to or body.

#### Scenario: hostile body
- GIVEN a message whose body holds shell text and terminal control bytes
- WHEN the listener rings the pane
- THEN the keys sent are the fixed line and one Enter

### Requirement: No ring into a half-typed or wrong pane
IF the composer state of the pane is not `empty`, THEN the listener SHALL skip the ring.
IF the pane does not exist, THEN the listener SHALL skip the ring.
WHERE `doorbell_match` is set, IF the pane title and current command both lack that text, THEN the listener SHALL skip the ring.
IF a ring is skipped, THEN the listener SHALL log one line that names the reason and keep the saved note and the queued wake.

#### Scenario: draft in the composer
- GIVEN a pane whose composer holds typed text
- WHEN a message arrives
- THEN the listener sends no key and logs one line

#### Scenario: wrong pane
- GIVEN `doorbell_match=firstmate` and a pane that runs another program
- WHEN a message arrives
- THEN the listener sends no key

### Requirement: A burst gives one ring
WHILE a ring was attempted less than 5 seconds ago, the listener SHALL NOT attempt another ring.

#### Scenario: three messages in a burst
- GIVEN an idle pane
- WHEN three messages arrive within 2 seconds
- THEN the pane receives one ring and three notes are saved

### Requirement: A ring problem never loses a message
IF the ring fails or tmux is missing, THEN the listener SHALL log one warning line, save the cursor and keep the saved note.

#### Scenario: tmux missing or failing
- GIVEN a listener whose tmux call is missing or exits non-zero
- WHEN a message arrives
- THEN the note exists, the cursor moved and the log names the ring problem

### Requirement: Enable keeps the doorbell keys
WHEN `enable` runs for the `tailscale` transport and the caller passes neither `--doorbell-pane` nor `--doorbell-match`, `fm-bus.sh` SHALL keep the existing doorbell lines.
IF `--doorbell-pane` is not a plain tmux target, THEN `fm-bus.sh` SHALL refuse it with exit 2.
The listener SHALL read both keys at start.

#### Scenario: enable twice
- GIVEN a home enabled with `--doorbell-pane`
- WHEN `enable` runs again with no doorbell option
- THEN `config/fmbus` still holds one `doorbell_pane` line

### Requirement: Enabled bus keeps supervision needed (W-4)
WHERE `config/fmbus` has `enabled=true`, `fm_supervision_needed` SHALL return true, so the Stop hook arms the watcher in an idle home.

#### Scenario: idle laptop home with a draft
- GIVEN the box answers while the laptop home is idle and the operator has an unsent draft
- WHEN the answer is saved
- THEN the home starts a hook turn within about 30 seconds and the draft is unchanged

### Requirement: No doorbell pane on the laptop (W-5)
The laptop setup SHALL NOT set a doorbell pane. The guide SHALL say why: typed keys collide with the operator's chat box.

#### Scenario: laptop client setup
- GIVEN the guide's client setup
- WHEN a reader follows it
- THEN no `--doorbell-pane` is set and the guide states the reason

### Requirement: Foreground daemon entry (D-1)
The repository SHALL provide `fm-bus.sh run serve|listen`, a foreground entry that reads `config/fmbus`, sets the inbox tool path and execs the transport. It SHALL replace any box-local wrapper script.

#### Scenario: run listen
- GIVEN an enabled client home
- WHEN `fm-bus.sh run listen` starts
- THEN the transport runs with that home, the config keys and the inbox tool path

#### Scenario: no daemon for git
- GIVEN a home with `transport=git`
- WHEN `fm-bus.sh run listen` starts
- THEN it refuses with exit 3

### Requirement: Launchd agent for the macOS client (D-2)
WHEN `fm-bus.sh enable` runs on macOS with `role=client` and `transport=tailscale`, fm-bus SHALL install and load a user launchd agent with `RunAtLoad` and `KeepAlive` that runs `fm-bus.sh run listen`. On another system, for a server role or for the git transport, `enable` SHALL install nothing.

#### Scenario: listener killed
- GIVEN the laptop listener process is killed
- WHEN launchd notices
- THEN launchd starts it again and the stream replays from the last event id

#### Scenario: moved home
- GIVEN a home that moved to a new path and a plist for the old path
- WHEN `enable` runs again with options
- THEN the plist names the new path

### Requirement: Disable removes the agent (D-3)
WHEN `fm-bus.sh disable` removes the config, fm-bus SHALL unload and remove the agent. WHILE tasks are open, `disable` SHALL keep the config and the agent, so the listener keeps reading.

#### Scenario: disable with no open task
- GIVEN a loaded agent and no open task
- WHEN `disable` runs
- THEN the agent is unloaded and its plist is removed

### Requirement: Status reports the agent (D-4)
`fm-bus.sh status` SHALL report whether the agent is loaded and SHALL name a missing agent of an enabled client as a problem.

#### Scenario: agent not loaded
- GIVEN an enabled client whose agent is not loaded
- WHEN `status` runs
- THEN it prints `agent: not loaded <label>` and a problem line

### Requirement: Session start reloads, never restarts (D-5)
WHILE the bus is enabled, session start SHALL reload a missing agent and SHALL NOT restart a loaded one.

#### Scenario: healthy agent
- GIVEN a loaded agent
- WHEN a session starts
- THEN no launchctl bootstrap or bootout call is made

### Requirement: Box unit template (D-6)
The setup guide SHALL give a systemd unit template for the box that calls `fm-bus.sh run serve|listen`, with `Restart=always` and `PrivateTmp=false`, because the doorbell needs the user tmux socket.

#### Scenario: template check
- GIVEN the guide's unit blocks
- WHEN they are read
- THEN each has `Restart=always` and `PrivateTmp=false`

### Requirement: Recovery respects the systemd bus (D-7)
The box recovery script SHALL treat an active systemd bus as running and SHALL NOT start a second service.

#### Scenario: units active
- GIVEN the systemd bus units are active
- WHEN the recovery script runs
- THEN it starts no second service

### Requirement: Supervisors only keep processes running (D-8)
The agent and the units SHALL only keep processes running. They SHALL NOT start any scheduled job.

#### Scenario: plist keys
- GIVEN the generated plist
- WHEN its keys are read
- THEN it has no interval, calendar, watch-path or queue-directory key

### Requirement: Archived design record (S-1)
WHEN the bus work lands, the repository SHALL hold an archived OpenSpec change with these requirements and a design file that lists every decision D1 to D35 with its reason, and no internal hostnames, people or company names.

#### Scenario: design file
- GIVEN the archived change
- WHEN its design file is read
- THEN it holds one entry for each of D1 to D35, each with a reason

### Requirement: Bus content limit (D39)
The bus SHALL accept any message body up to 64 KiB, including product code and customer data, except a credential or token.
The docs SHALL NOT state a rule that restricts product code or customer data in a message.
WHERE `transport=git`, the bus remote SHALL be a private company repository.
A receiver SHALL NOT execute a message body.
Check: `docs/remote-message-bus.md` and `docs/remote-message-bus-setup.md` state these rules and no other content rule.

#### Scenario: code in a body
- **GIVEN** a body that holds a source file and a customer record
- **WHEN** a home sends it and the body is under 64 KiB
- **THEN** the bus delivers it

#### Scenario: credential in a body
- **GIVEN** a body that holds a token-shaped string
- **WHEN** a home sends it
- **THEN** the credential guard refuses the send

#### Scenario: public git remote
- **GIVEN** a git transport whose bus remote is a public repository
- **WHEN** the operator reads the docs
- **THEN** the docs tell the operator the remote must be a private company repository
