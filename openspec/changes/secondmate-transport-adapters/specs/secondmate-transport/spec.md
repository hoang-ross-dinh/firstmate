## ADDED Requirements
### Requirement: Optional transport field in a second-mate route
A route record in `data/secondmates.md` MAY start its field list with `transport: <name>`.
WHERE the field is absent, the parser SHALL set the transport to `local` for a home-only record and to `ssh` for a host record.
A home-only record SHALL allow `local`. A host record SHALL allow `ssh` and `https-sse`.
IF the value is outside the allowed set for the record, THEN the parser SHALL treat the line as malformed.

#### Scenario: records without the field keep their meaning
- GIVEN the record `- web - Web work (home: /h/web; scope: web; projects: a; added 2026-12-15)`
- AND the record `- mac - Mac (host: mac1; root: /r; home: /h/mac; scope: mac; projects: a; added 2026-12-15)`
- WHEN the parser reads them
- THEN the transports are `local` and `ssh`

#### Scenario: a transport that the form does not allow
- GIVEN a home-only record that says `transport: ssh`
- WHEN the parser reads it
- THEN the line is malformed

### Requirement: One front door for second-mate operations
WHEN a caller runs `fm-mate.sh <verb> <mate-id> [args]`, the front door SHALL read the mate's route, export `FM_MATE_ID`, `FM_MATE_TRANSPORT`, `FM_MATE_HOST`, `FM_MATE_ROOT`, `FM_MATE_HOME`, `FM_MATE_STDIN` and `FM_MATE_REQUEST_ID`, and run the adapter of the route's transport.
WHERE `--stdin` is absent, the verb SHALL read `/dev/null`.
WHERE `--budget <seconds>` is present, the front door SHALL stop the attempt at the budget and exit 124.

#### Scenario: a host record without a transport field
- GIVEN a mate `mac` with a host record and no `transport:` field
- WHEN a caller runs `fm-mate.sh state mac`
- THEN the ssh adapter runs `fm-on.sh mac fm-remote-secondmate-control.sh state mac` and returns its exit status

### Requirement: Exit-code contract
The front door SHALL exit 253 when the mate's transport does not support the verb and nothing ran.
IF the verb is unknown, the mate id is unsafe or unregistered, the route line is malformed, or the transport has no installed adapter, THEN the front door SHALL exit 254 and run nothing.
Any other status SHALL be the host-side script's own status, passed through unchanged, including 255 for an unavailable transport.

#### Scenario: an unregistered mate
- GIVEN no record for `ghost`
- WHEN a caller runs `fm-mate.sh state ghost`
- THEN the exit status is 254 and nothing runs

### Requirement: A verb moves only without a behavior change
WHEN a caller's local branch cannot move into the local adapter without a behavior change, the local adapter SHALL answer 253 for that verb and the caller SHALL keep its branch.
The ssh adapter SHALL add no retry and no status mapping to the `fm-on.sh` call.

#### Scenario: a local mate and a verb that has not moved
- GIVEN a local mate and the verb `read-replies`
- WHEN a caller runs `fm-mate.sh read-replies web ...`
- THEN the exit status is 253 and nothing ran
