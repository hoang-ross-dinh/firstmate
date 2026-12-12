## ADDED Requirements
### Requirement: A reconnect resends the outbox
WHEN a listener stream connects to its peer, the listener SHALL resend the outbox messages of that pair, each with its original id.

#### Scenario: messages queued during an outage
- GIVEN a listener whose service went down and an outbox that holds two messages
- WHEN the service returns and the stream connects
- THEN the service stores both messages once, with their original ids, and the outbox is empty

### Requirement: Peer-up note after a real outage
WHEN a listener reconnects after an outage of `peer_up_after` minutes or more, the listener SHALL save one inbox note `fmbus peer-up pair=<pair> down=<length> resent=<count>` and ring the doorbell as for any new note.
The default of `peer_up_after` SHALL be 3 minutes.

#### Scenario: outage of 14 minutes
- GIVEN a listener that was down for 14 minutes with 2 queued messages
- WHEN it reconnects
- THEN the home receives `fmbus peer-up pair=firstmate-local down=14m resent=2`

### Requirement: No note for a short outage or a break
IF an outage lasts less than `peer_up_after`, THEN the listener SHALL NOT save a peer-up note.
WHEN the link to the peer breaks, the listener SHALL NOT save a note.

#### Scenario: outage of 179 seconds
- GIVEN the default setting
- WHEN a listener reconnects after 179 seconds
- THEN it resends the outbox and saves no peer-up note
