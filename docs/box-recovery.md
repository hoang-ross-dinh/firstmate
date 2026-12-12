# Box restart recovery

This runbook covers a box that runs the primary firstmate and is restarted. After a restart, five processes must come back:

| Process | What it is | Default check |
|---|---|---|
| `session` | the firstmate session, in tmux | tmux session `firstmate` exists |
| `bus` | `fm-bus.sh serve`, on `127.0.0.1:8443` | systemd unit `fm-bus@serve` is active, or tmux session `fm-box-bus` exists |
| `listener` | `fm-bus.sh listen` | systemd unit `fm-bus@listen` is active, or tmux session `fm-box-listener` exists |
| `board` | the Recap board, on `127.0.0.1:3000` | the port accepts a connection |
| `forwards` | tailnet ports 443 (bus) and 3000 (board) | `tailscale serve status` lists both targets |

`bin/fm-box-recover.sh` checks and starts these. It starts only what is down, so running it twice is safe.

## The bus under systemd

A box can run the bus and the listener as systemd system units instead of tmux sessions, as [the setup guide](remote-message-bus-setup.md) describes.
The units are instances of one template: `fm-bus@serve.service` runs `fm-bus.sh run serve` and `fm-bus@listen.service` runs `fm-bus.sh run listen`.

The script asks `systemctl is-active` for each unit and never changes one:

| Unit state | `bus` and `listener` | What `start` does |
|---|---|---|
| `active` | up | nothing |
| `activating` | up | nothing |
| `inactive`, `failed`, `deactivating`, or no such unit | down, unless the tmux session exists | starts the tmux service |

`activating` counts as running on purpose. With `Restart=always`, systemd spends the delay between two attempts in that state, and a start in that window would run a second service on the same port.
The default start command also asks the unit again just before it starts the tmux service, so a unit that becomes active between the check and the start is never doubled.

Only system units are checked by default. For a user unit, or other unit names, add your own `bus.check` and `bus.start` lines, which replace the defaults. A box that has no `systemctl` falls back to the tmux sessions.

## Commands

```sh
bin/fm-box-recover.sh status   # "<process>: up|down" per line, exit 1 if any is down
bin/fm-box-recover.sh start    # start the down ones, exit 1 if any stays down
bin/fm-box-recover.sh units    # systemd user unit text
bin/fm-box-recover.sh units --cron   # cron @reboot line
```

Example `status` after a restart, before `start`:

```text
session: down
bus: down
listener: down
board: down
forwards: down
```

## One-time setup

1. Write `config/box-recovery` in the firstmate home. The session and the board have no default start command, because how you launch them differs per box. Use your own commands:

   ```text
   # config/box-recovery
   session.start=tmux new-session -d -s firstmate -c /srv/example/firstmate 'claude'
   board.start=tmux new-session -d -s fm-box-board '/srv/example/recap-board/serve.sh'
   ```

   Any `<process>.check` or `<process>.start` line replaces the default for that process. A check exits 0 when the process is up.

2. Let the Tailscale forwards run without sudo, once: `sudo tailscale set --operator="$USER"`.

3. Install the boot hook. Pick one.

   systemd user unit:

   ```sh
   mkdir -p ~/.config/systemd/user
   FM_HOME=/srv/example/firstmate /srv/example/firstmate/bin/fm-box-recover.sh units > ~/.config/systemd/user/fm-box-recover.service
   loginctl enable-linger "$USER"   # run the user unit at boot with no login
   systemctl --user daemon-reload
   systemctl --user enable --now fm-box-recover.service
   ```

   Cron:

   ```sh
   FM_HOME=/srv/example/firstmate /srv/example/firstmate/bin/fm-box-recover.sh units --cron | crontab -
   ```

   Use `crontab -e` instead if the user already has cron lines.

## After a restart

If the boot hook is installed, wait one minute and run `bin/fm-box-recover.sh status`. All five lines say `up`.

If the hook is not installed, or `status` shows a process down, run:

```sh
bin/fm-box-recover.sh start
bin/fm-box-recover.sh status
```

If `start` prints `still down` for a process, start it by hand and read its output:

| Process | Manual command |
|---|---|
| bus | `bin/fm-bus.sh serve` |
| listener | `bin/fm-bus.sh listen` |
| forwards | `tailscale serve --bg --tcp=443 tcp://localhost:8443` and `tailscale serve --bg --tcp=3000 tcp://localhost:3000` |

If `start` prints `no <process>.start line`, add that line to `config/box-recovery`.

## Safety

- The bus and the board listen on `127.0.0.1`. The forwards use `tailscale serve` only.
- The script refuses a configured command that contains `funnel`, `0.0.0.0` or `[::]`, and it does not run that command.
- The script holds no credential. The bus key and certificate stay in the firstmate home and are never printed.
- Boot output goes to `state/box-recover.log` when you use the cron line.
