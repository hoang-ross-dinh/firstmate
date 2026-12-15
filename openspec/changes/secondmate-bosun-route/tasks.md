## 1. Host verbs
- [x] 1.1 Add the `stop` host verb and map it on the ssh adapter.
- [x] 1.2 Add the bundle forms of `sync` and `update`, with exit 69 behind `--ask-bundle` only.

## 2. Bosun
- [x] 2.1 Add `bin/fm-bosun.py` with the op table, refusals, request-id replay and client-loss cancel.
- [x] 2.2 Write the default op list at first start, with `retire` off.
- [x] 2.3 Add `GET /replies` with continuity checks and a `caught-up` keepalive.
- [x] 2.4 Restart after `update-code` changes the Bosun's own code, after a drain.
- [x] 2.5 Test against a Bosun on `127.0.0.1` with test certificates and a stub entrypoint.

## 3. Laptop side
- [x] 3.1 Add `fm-bus.sh mate-op` and the listener reply streams.
- [x] 3.2 Add `bin/mate-transports/https-sse.sh` and its test through the front door, including one case with the real entrypoint.
- [x] 3.3 Copy an https-sse mate's backlog in `fm-recap-publish.sh`, with the stale and missing cases.
- [x] 3.4 Register the new tests in the secondmate test family.

## 4. Follow-ups, not in this change
- [ ] 4.1 Record the route transport in each task record.
- [ ] 4.2 Ship the Bosun's user unit as a file.
- [ ] 4.3 Move callers to `fm-mate.sh stop`.
- [ ] 4.4 Check the expected home on the `route` op.
- [ ] 4.5 Remove a retired mate's reply copy on the laptop.
