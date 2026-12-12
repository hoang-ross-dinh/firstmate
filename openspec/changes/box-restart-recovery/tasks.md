## 1. Script
- [x] 1.1 `status` prints each process as up or down and exits 1 when one is down
- [x] 1.2 `start` starts only what is down, under one lock, and reports a process that stays down
- [x] 1.3 `units` prints a systemd user unit or a cron `@reboot` line
- [x] 1.4 Refuse a configured command that would expose a port

## 2. Runbook
- [x] 2.1 `docs/box-recovery.md` with setup, restart and manual commands

## 3. Proof
- [x] 3.1 Tests with stubbed process checks and no network
