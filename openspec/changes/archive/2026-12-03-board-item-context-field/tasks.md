## 1. Context field

- [x] 1.1 Validate, store, keep, clear, and restore `context` in `fm-recap-publish.sh`
- [x] 1.2 Add `--context` to `fm-board-item.sh`
- [x] 1.3 Show Problem then Context under their own headings above the "Your call" panel, and match the filter box on the context

## 2. Strict board rule

- [x] 2.1 Add the rule check and the `check` dry run to `fm-recap-publish.sh`, and refuse a publish while the rule is on
- [x] 2.2 Make `fm-board-item.sh` refuse an edit on the same check, and document the rule in its `--help`

## 3. Verification

- [x] 3.1 Add tests for each requirement with synthetic data
- [x] 3.2 Run `tests/fm-board-item.test.sh` and `tests/fm-recap-publish.test.sh`
