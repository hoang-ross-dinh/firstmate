## 1. Bus content rule
- [x] 1.1 Remove the product-code and personal-data statements from the two bus docs
- [x] 1.2 State the any-content-except-credential rule and the private remote rule

## 2. Seed scripts
- [x] 2.1 `bin/fm-seed-build.sh` with the scan and the partial-seed removal
- [x] 2.2 `bin/fm-seed-restore.sh` with skip, `--force` and the missing-target refusal
- [x] 2.3 Tests with synthetic fixtures

## 3. Docs
- [x] 3.1 `docs/fleet-seed.md`

## 4. Proof
- [x] 4.1 `bin/fm-test-run.sh` on the new tests and the two bus tests
