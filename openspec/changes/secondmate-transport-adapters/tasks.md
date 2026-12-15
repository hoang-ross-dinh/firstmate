## 1. Adapter layer, local and ssh (no behavior change)
- [x] 1.1 Check every host-side `fm-*.sh` exit code: 253 and 254 are free.
- [x] 1.2 Add the optional `transport:` field to the registry parser, with defaults, form validation and tests.
- [x] 1.3 `fm-home-seed.sh validate` accepts the field through the shared parser.
- [x] 1.4 Add `bin/fm-mate.sh` and `bin/mate-transports/ssh.sh`.
- [x] 1.5 Move each `fm-on.sh` call site behind `fm-mate.sh`, one verb per commit, with that verb's existing tests.
- [x] 1.6 Add `bin/mate-transports/local.sh` with the `stop` verb. Leave every other local branch where it is.
- [x] 1.7 Register the new files in the secondmate test family of `bin/fm-test-run.sh`.
