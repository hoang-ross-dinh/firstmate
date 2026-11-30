## 1. Gate

- [x] 1.1 Add the context check to `fm-recap-publish.sh publish`, before the log append and the board build
- [x] 1.2 Refuse a new open task with a thin body and warn on an existing one
- [x] 1.3 Document the rule in the script header

## 2. Tests

- [x] 2.1 Add tests for refuse empty, refuse near-empty, one thin task among others, warn existing, pass with context, and the second-mate paths
- [x] 2.2 Give the two real-publish item tests a summary that meets the floor
- [x] 2.3 Run `tests/fm-recap-publish.test.sh`, `tests/fm-recap-item.test.sh`, and `tests/fm-board-publish-guard.test.sh` through `bin/fm-test-run.sh`
