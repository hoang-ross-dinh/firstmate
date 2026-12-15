## ADDED Requirements
### Requirement: One Bosun op from the client
WHEN a client home runs `fm-bus.sh mate-op --op <name> [--mate <id>] [--id <request-id>] [-- <arg>...]`, the bus client SHALL send the op with its standard input to the server over the pair's client certificate and exit with the op's status.
IF the input is above 1 MiB or the server refuses the op, THEN the client SHALL exit 254.
IF the server cannot be reached or the answer is lost, THEN the client SHALL exit 255.

#### Scenario: a refused op
- GIVEN a Bosun that keeps `retire` off
- WHEN the client runs `fm-bus.sh mate-op --op retire --mate web`
- THEN the client prints `bosun refused: op disabled: retire; enable it in the bosun config` and exits 254

### Requirement: Listener reply streams
WHILE a client listener runs, it SHALL keep one reply stream for each folder under `state/fmbus/replies/` and append each reply at the copy's end with an fsync.
WHEN a stream sends `caught-up` at the copy size, the listener SHALL record the size and the local time.
IF a stream sends `break`, or a reply starts after the copy's end, THEN the listener SHALL write a break marker and stop that stream.

#### Scenario: a new subscription
- GIVEN a running client listener
- WHEN a folder `state/fmbus/replies/web/state` appears
- THEN the listener opens a reply stream for `web` within one rescan
