## 1. Rename

- [x] 1.1 Rename the script and its test with `git mv` and update every live reference

## 2. Recap write guard

- [x] 2.1 Add `bin/fm-recap-write-pretool-check.sh` and register it for Claude in the tracked settings
- [x] 2.2 Add `tests/fm-recap-write-pretool-check.test.sh` and update the turn-end guard registration test

## 3. Operations

- [x] 3.1 Allow an empty `close` in `bin/fm-recap-publish.sh`
- [x] 3.2 Add `--close`, `--clear-close`, `--on-hold`, `--delete`, and `--show` and update the script header
- [x] 3.3 Add tests for each operation, the clear forms, the 200 character limit, and the refusals
- [x] 3.4 Point the bearings skill at the script

## 4. Verification

- [x] 4.1 Run `tests/fm-board-item.test.sh`, `tests/fm-recap-publish.test.sh`, `tests/fm-recap-write-pretool-check.test.sh`, and `tests/fm-turnend-guard.test.sh`
