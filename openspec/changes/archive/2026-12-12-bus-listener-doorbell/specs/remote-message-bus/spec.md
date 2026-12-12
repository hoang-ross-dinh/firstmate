## ADDED Requirements
### Requirement: Optional doorbell after each new note
WHERE `doorbell_pane` is set in `config/fmbus`, the listener of a client home or a server home SHALL ring that tmux pane once after it saves a note that is new to the home and saves the cursor.
WHERE `doorbell_pane` is not set, the listener SHALL call no tmux command.

#### Scenario: idle pane on a server home
- GIVEN a server home listener with `doorbell_pane` naming a pane with an empty composer
- WHEN a client message arrives and its note is saved
- THEN the pane receives the fixed doorbell line and one Enter

#### Scenario: idle pane on a client home
- GIVEN a client home listener with `doorbell_pane` naming a pane with an empty composer
- WHEN a server message arrives and its note is saved
- THEN the pane receives the fixed doorbell line and one Enter

#### Scenario: no key, no tmux call
- GIVEN a listener with no `doorbell_pane`
- WHEN a message arrives
- THEN the listener calls no tmux command

### Requirement: A replayed request id rings nothing
IF the inbox reports that a request id was already saved, THEN the listener SHALL NOT ring the doorbell.

#### Scenario: replay after a lost cursor
- GIVEN a home that saved the note for message `m1` and rang once
- WHEN the cursor is lost and the listener receives `m1` again
- THEN the note count stays one and the pane receives no second ring

### Requirement: The ring carries no message content
The listener SHALL send only a fixed line and one Enter to the pane. The line SHALL NOT contain any part of a message id, kind, reply-to or body.

#### Scenario: hostile body
- GIVEN a message whose body holds shell text and terminal control bytes
- WHEN the listener rings the pane
- THEN the keys sent are the fixed line and one Enter

### Requirement: No ring into a half-typed or wrong pane
IF the composer state of the pane is not `empty`, THEN the listener SHALL skip the ring.
IF the pane does not exist, THEN the listener SHALL skip the ring.
WHERE `doorbell_match` is set, IF the pane title and current command both lack that text, THEN the listener SHALL skip the ring.
IF a ring is skipped, THEN the listener SHALL log one line that names the reason and keep the saved note and the queued wake.

#### Scenario: draft in the composer
- GIVEN a pane whose composer holds typed text
- WHEN a message arrives
- THEN the listener sends no key and logs one line

#### Scenario: wrong pane
- GIVEN `doorbell_match=firstmate` and a pane that runs another program
- WHEN a message arrives
- THEN the listener sends no key

### Requirement: A burst gives one ring
WHILE a ring was attempted less than 5 seconds ago, the listener SHALL NOT attempt another ring.

#### Scenario: three messages in a burst
- GIVEN an idle pane
- WHEN three messages arrive within 2 seconds
- THEN the pane receives one ring and three notes are saved

### Requirement: A ring problem never loses a message
IF the ring fails or tmux is missing, THEN the listener SHALL log one warning line, save the cursor and keep the saved note.

#### Scenario: tmux missing or failing
- GIVEN a listener whose tmux call is missing or exits non-zero
- WHEN a message arrives
- THEN the note exists, the cursor moved and the log names the ring problem

### Requirement: Enable keeps the doorbell keys
WHEN `enable` runs for the `tailscale` transport and the caller passes neither `--doorbell-pane` nor `--doorbell-match`, `fm-bus.sh` SHALL keep the existing doorbell lines.
IF `--doorbell-pane` is not a plain tmux target, THEN `fm-bus.sh` SHALL refuse it with exit 2.
The listener SHALL read both keys at start.

#### Scenario: enable twice
- GIVEN a home enabled with `--doorbell-pane`
- WHEN `enable` runs again with no doorbell option
- THEN `config/fmbus` still holds one `doorbell_pane` line
