## Why
The bus daemons need a supervisor on each machine, and an idle home on each side needs a wake path. The box listener ran from a box-local wrapper that nothing in the repository owned. The laptop listener had no supervisor at all.

## What Changes
- `fm-bus.sh run serve|listen`: a foreground entry that reads `config/fmbus`, sets the inbox tool path and execs the transport.
- On macOS, `enable` of a tailscale client installs a user launchd agent (`RunAtLoad`, `KeepAlive`, no schedule key). `disable` removes it with the config. `status` reports it. Session start loads a missing agent and never restarts a loaded one.
- The setup guide gives systemd unit templates for the box (`Restart=always`, `PrivateTmp=false`) and says why the laptop sets no doorbell pane.
- Two requirements for the supervision library and the box recovery script are specified here and built by the supervision change: an enabled bus keeps supervision needed (W-4), and recovery treats an active systemd bus as running (D-7).
- `design.md` records decisions D1 to D35 with their reasons.

## Impact
- Capability `remote-message-bus` modified.
- Changed: `bin/fm-bus.sh`, `bin/fm-session-start.sh`, `tests/fm-bus.test.sh`, the bus guides.
- New: `tests/fm-bus-run-launchd.test.sh`.
- Already in the capability: the doorbell requirements W-1 to W-3.
