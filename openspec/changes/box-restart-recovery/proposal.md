## Why
A box that runs the primary firstmate loses its session, bus service, bus listener, board and Tailscale forwards when it restarts.
The captain has no way to see which of them is down, and no one command that brings back only those.

## What Changes
- `bin/fm-box-recover.sh` reports each box process as up or down and starts only the ones that are down.
- The script prints a systemd user unit, or a cron `@reboot` line, that runs the start at boot.
- `docs/box-recovery.md` is the runbook with the exact commands.
- Process checks and start commands come from `config/box-recovery`, with defaults for the bus, the listener and the forwards.

## Impact
- New capability `box-restart-recovery`.
- The bus code is called, not changed.
