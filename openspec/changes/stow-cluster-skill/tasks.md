## 1. Pull step
- [x] 1.1 `bin/fm-stow-pull.sh` fetches the configured backup branch and checks the reported SHA
- [x] 1.2 Refuse key, credential and beads paths before checkout
- [x] 1.3 Tests with a local bare repo and synthetic files

## 2. Skill and docs
- [x] 2.1 Laptop steps, including the offline and late-done paths
- [x] 2.2 Box steps for `op: stow-cluster`
- [x] 2.3 `docs/stow-cluster.md`

## 3. Proof
- [x] 3.1 `bash tests/fm-stow-pull.test.sh`
