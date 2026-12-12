## 1. Bus core
- [x] 1.1 Track tasks sent by either role and close them from ack, done and failed.
- [x] 1.2 Add `--route`, `--requester` and `--op` to `send`, and the `op` command.
- [x] 1.3 Name `requester` and `route` in the note for each message.
- [x] 1.4 Flag a server with more than one pair in `status`.

## 2. Verification
- [x] 2.1 Cases against a real service for both directions, route, requester and write limits.
- [x] 2.2 Front door tests for options, `op` and the git refusals.
- [x] 2.3 Document the op convention, the dispatch rule and the personal-data rule.
