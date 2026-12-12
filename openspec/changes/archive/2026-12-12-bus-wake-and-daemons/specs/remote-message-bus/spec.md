## ADDED Requirements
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
