## 1. Spawn and control

- [x] 1.1 Refuse `--autocompact-window` on a new ship spawn
- [x] 1.2 Accept the flag on `fm-control relaunch` and on `fm-spawn --relaunch`, replacing the record
- [x] 1.3 Ignore and drop a recorded window on a ship relaunch
- [x] 1.4 Read `config/crew-default-agent` for a new Claude ship with no `--agent`

## 2. Promotion and inheritance

- [x] 2.1 Drop `autocompact_window` in `fm-promote.sh`
- [x] 2.2 Add `claude-crew-autocompact-window` and `crew-default-agent` to the inherited config set

## 3. Tests

- [x] 3.1 One test per requirement, with synthetic data

## 4. Docs and spec

- [x] 4.1 Update `--help` headers and `docs/configuration.md`
- [x] 4.2 Archive the change into `spawn-autocompact-window` and `crew-default-agent`
