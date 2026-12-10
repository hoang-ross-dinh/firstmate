# git-message-bus Specification

## Purpose
A private git repository carries messages between a client home and a server home that cannot reach each other directly, with one writer per branch, delivery only on a successful push, and each message handled once.

## Requirements
### Requirement: Two single-writer branches per pair
The bus SHALL carry each client-server pair on exactly two branches, `<pair>/in` written only by the client and `<pair>/out` written only by the server.
IF a home without the writer role for a branch tries to send on it, THEN the command SHALL refuse before any push.

#### Scenario: client sends a task
- **GIVEN** a client home configured with `pair=alpha`
- **WHEN** the client sends a task
- **THEN** one commit with one new message file is pushed to `alpha/in`
- **AND** nothing is pushed to `alpha/out`

#### Scenario: wrong writer refused
- **GIVEN** a server home
- **WHEN** it tries to send on `alpha/in`
- **THEN** the command refuses before any push

### Requirement: One message is one commit with one file
A send SHALL commit exactly one new file `msg/<utc>-<id>.md` with front matter `id`, `kind` and `re`.
The `kind` SHALL be one of `task`, `steer`, `answer`, `status`, `question`, `ack`, `done`, `failed`, `blocked`.
A message SHALL NOT contain a credential or token.

#### Scenario: message file
- **WHEN** the client sends a `task` with id `7f3a`
- **THEN** the commit adds `msg/<utc>-7f3a.md` whose front matter holds `id: 7f3a`, `kind: task` and `re: -`

#### Scenario: unknown kind
- **WHEN** a send names a kind outside the list
- **THEN** the command refuses and commits nothing

#### Scenario: credential in the body
- **WHEN** a send body contains a token-shaped string
- **THEN** the command refuses and commits nothing

### Requirement: Delivery only on a successful push
A send SHALL report delivery only when the git push exits 0, and a failed send SHALL stay queued locally and be retried with the same message id.

#### Scenario: push fails
- **GIVEN** the bus remote is unreachable
- **WHEN** the client sends message `7f3a`
- **THEN** the send reports not delivered and exits non-zero
- **AND** a later retry with id `7f3a` delivers it without adding a second message

### Requirement: Idempotent receive
A receiver SHALL handle each message id at most once.
Each home SHALL keep its handled ids and its last handled commit per branch in its own private state, and its bus clone in its private data area, never under `projects/`.

#### Scenario: duplicate id
- **GIVEN** the server has handled message `7f3a`
- **WHEN** a second file with id `7f3a` arrives
- **THEN** a poll does not list it

#### Scenario: poll does not mark
- **WHEN** a home polls twice without acking
- **THEN** both polls print the same unhandled messages

### Requirement: Declared role, off by default
A home SHALL take part in the bus only when its `config/gitbus` declares a role.
The role SHALL never be inferred from a host name or an environment variable, and the file SHALL NOT be on the config inheritance allowlist.

#### Scenario: no config
- **GIVEN** a home without `config/gitbus`
- **WHEN** it polls
- **THEN** nothing is fetched, printed or created

#### Scenario: inheritance
- **WHEN** inherited config is pushed to a second mate
- **THEN** `gitbus` is not copied

### Requirement: Safe disable
WHEN a client is disabled with open tasks, the client SHALL send no new task and SHALL keep reading its `out` branch until those tasks end.
A task SHALL end when its `done` or `failed` message is acked.

#### Scenario: disable mid-task
- **GIVEN** an open task `7f3a`
- **WHEN** the client is disabled
- **THEN** a later `done` for `7f3a` is still delivered by a poll
- **AND** a new `task` is refused

### Requirement: Open tasks expose the timer inputs
The `open-tasks` command SHALL print one line per sent task that is not finished, with the sent time, the first ack time or `-`, and the newest non-ack message time or `-`.

#### Scenario: acked and running task
- **GIVEN** a task with an ack and a status message
- **WHEN** open-tasks runs
- **THEN** its line holds the sent, ack and last status epochs
