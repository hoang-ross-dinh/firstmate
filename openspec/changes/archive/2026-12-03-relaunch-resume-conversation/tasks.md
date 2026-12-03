## 1. Resume check

- [x] 1.1 Add the folder finder, the resumability check, and the decision text in `bin/fm-relaunch-conversation-lib.sh`
- [x] 1.2 Refuse in `bin/fm-control.sh` before the old agent stops, and add `relaunch --fresh`
- [x] 1.3 Repeat the check in `bin/fm-spawn.sh --relaunch`, resume the found id, and record it

## 2. Documentation

- [x] 2.1 Rewrite the continuity section of `docs/configuration.md` and the relaunch text of `docs/agent-control.md`
- [x] 2.2 Update the `pc-restart` skill (intro, Part B steps 6, 7 and 10) and the stuck-worker recovery step

## 3. Tests

- [x] 3.1 Rewrite `tests/fm-spawn-claude-session-resume.test.sh` for each requirement with synthetic folders and ids
- [x] 3.2 Pass `--fresh` in relaunch tests that start a new conversation on purpose
