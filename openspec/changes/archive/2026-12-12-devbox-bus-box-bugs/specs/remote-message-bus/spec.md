## ADDED Requirements
### Requirement: A server re-run keeps the box client certificate
WHEN `enable` runs again for a tailscale server and the caller passes no `--client-cert` or `--client-key`, `fm-bus.sh` SHALL keep the existing `client_cert` and `client_key` lines.

#### Scenario: enable twice
- GIVEN a server enabled with `--client-cert` and `--client-key`
- WHEN `enable` runs again with neither option
- THEN `config/fmbus` still holds both lines

#### Scenario: new certificate
- GIVEN a server home with a `client_cert` line
- WHEN `enable` runs with a new `--client-cert`
- THEN `config/fmbus` holds the new path once

### Requirement: Default inbox tool
WHERE `FM_BUS_INBOX` is unset, the listener SHALL call `bin/fm-inbox.sh` of the checkout that holds the transport script.

#### Scenario: no variable
- GIVEN `FM_BUS_INBOX` is unset
- THEN the inbox tool path is an executable file in `bin/`

#### Scenario: override
- GIVEN `FM_BUS_INBOX` names a path
- THEN the listener calls that path

### Requirement: Reply-to dash means no task
WHEN `send` receives `--re -`, `fm-bus.sh` SHALL send the message as answering no task.

#### Scenario: status with no task
- GIVEN a tailscale client
- WHEN it sends `--kind status --re -`
- THEN the service stores the message with an empty `re`
- AND the send exits 0
