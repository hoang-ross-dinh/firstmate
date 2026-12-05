## 1. Check

- [x] 1.1 Let the enforcing check report an open task with no entry in the file as a warning
- [x] 1.2 Print the warnings from `fm-board-item.sh` on stderr

## 2. Test

- [x] 2.1 Assert the enforcing check warns for a task with no entry and refuses a failing item that has one
- [x] 2.2 Assert two new items are created in two calls and the last publish passes

## 3. Spec

- [x] 3.1 Modify the refusal requirement of `board-item-strict-rule`
