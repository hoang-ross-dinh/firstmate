## ADDED Requirements
### Requirement: Loopback listen only
The Bosun SHALL bind `127.0.0.1` on `FM_BOSUN_LISTEN_PORT` (default 48000) and SHALL bind no other address or port.
IF `FM_BOSUN_LISTEN_PORT` or `FM_BOSUN_PORT` is not a whole number from 1 to 65535, THEN the Bosun SHALL refuse to start and name the variable.

#### Scenario: a bad served port
- GIVEN `FM_BOSUN_PORT=0`
- WHEN the operator starts the Bosun
- THEN it exits nonzero, names `FM_BOSUN_PORT`, and binds nothing

### Requirement: A fixed op table with retire off by default
WHEN the Bosun starts with no op list, it SHALL write one that enables every op except `retire`.
IF a request names an op that is not in the table, THEN the Bosun SHALL answer 400 and run nothing.
IF a request names an op that the op list does not enable, THEN the Bosun SHALL answer 403 and run nothing.

#### Scenario: retire before the operator enables it
- GIVEN a Bosun with its default op list
- WHEN the client sends op `retire` for a registered mate
- THEN the answer is 403 `op disabled: retire; enable it in the bosun config` and nothing runs

### Requirement: Registered mates only
IF a mate op names a mate that is not in the Bosun's mate list, or whose home is missing, a symlink, or marked for another id or another route, THEN the Bosun SHALL answer 403 and run nothing.

#### Scenario: an unknown mate
- GIVEN no mate `ghost` in the mate list
- WHEN the client sends op `state` for `ghost`
- THEN the answer is 403 `unregistered mate: ghost`

### Requirement: Each op is one host job
WHEN the Bosun accepts an op, it SHALL run the op's host command through the remote entrypoint in the mate's home and answer its exit status, stdout and stderr.
IF the client connection closes before the job ends, THEN the Bosun SHALL end the job and store no result.

#### Scenario: the client goes away
- GIVEN a running op
- WHEN the client closes its connection
- THEN the Bosun ends the job and stores nothing for that request id

### Requirement: Write ops replay by request id
WHEN a write op ends, the Bosun SHALL store its result under the request id for 7 days before it answers.
WHEN a later request carries the same id and the same op, mate, arguments and input, the Bosun SHALL answer the stored result and run nothing.
IF a later request carries the same id with other content, THEN the Bosun SHALL answer 409 and run nothing.

#### Scenario: a resent steer
- GIVEN a steer that ran with request id `r1`
- WHEN the client sends the same steer with id `r1` again
- THEN the answer is the stored result with `replayed` true, and the steer ran once

### Requirement: Size limits
IF a request body is above 2 MiB or the op input is above 1 MiB, THEN the Bosun SHALL answer 413 and run nothing.

#### Scenario: an oversized request
- GIVEN a request that declares a 3 MiB body
- WHEN the Bosun reads its headers
- THEN the answer is 413 and the Bosun does not read the body

### Requirement: Provision chooses the home
WHEN the client sends op `provision`, the Bosun SHALL create the home at `<homes_root>/<id>` and register the mate only after the host command succeeds.
IF the expected home in the request differs from `<homes_root>/<id>`, or a project origin is not in the clone allow list, THEN the Bosun SHALL answer with a refusal and run nothing.

#### Scenario: a different expected home
- GIVEN `homes_root=/srv/homes`
- WHEN the client sends op `provision` for `ios` with the expected home `/elsewhere/ios`
- THEN the answer is 400 `home mismatch: bosun uses /srv/homes/ios`

### Requirement: Reply stream
WHEN the pair's client opens `GET /replies` for a registered mate, the Bosun SHALL send each complete line after the requested offset as a `reply` event and send `caught-up` at the end of the file.
WHILE the stream is idle, the Bosun SHALL repeat `caught-up` every `FM_BUS_KEEPALIVE` seconds.
IF the file is truncated, its prefix hash differs, a line exceeds the bound, the file disappears, or it is not a regular file, THEN the Bosun SHALL send one `break` event with the reason and end the stream.

#### Scenario: a rewritten prefix
- GIVEN a client that read 4 bytes with the hash of `one\n`
- WHEN the mate file now starts with other bytes
- THEN the stream sends `break` with reason `prefix-changed` and ends

### Requirement: Restart after a code update
WHEN an `update-code` op changes the Bosun's own code, the Bosun SHALL answer that op, refuse new ops with 503, wait up to 60 seconds for running ops, and exit 0.

#### Scenario: the Bosun updates itself
- GIVEN an `update-code` op that changes `bin/fm-bosun.py`
- WHEN the op ends
- THEN the client gets the op result, and the Bosun exits 0 after the running ops end
