## ADDED Requirements
### Requirement: Either main sends a task and owns it (D21)
The home that sends a task SHALL record it, and the ack, done and failed that come back SHALL update that record, whichever role the home has.

#### Scenario: the box sends a task
- GIVEN a server home that sent task `t1` to pair `firstmate-local`
- WHEN the client sends `ack` and then `done` with `re=t1`
- THEN the server's open tasks list `t1` with an ack time after the ack
- AND the list no longer holds `t1` after the done

### Requirement: Route is a hint (R3-4)
A task MAY carry `route=<mate>`, and the receiving main MAY ignore it and route by scope.

#### Scenario: route reaches the note
- GIVEN a task sent with `--route mate-x`
- WHEN the receiver's listener notes it
- THEN the note header ends with `route=mate-x`

#### Scenario: no route
- GIVEN a task sent without `--route`
- THEN the stored message has no `route` field

### Requirement: Requester stays on the sender (R3-5)
WHEN a task is sent with `--requester <mate>`, the sender SHALL keep the name only in its own task record and SHALL name it in the note for each message about that task.

#### Scenario: result returns to the asker
- GIVEN a task sent with `--requester mate-y`
- WHEN its `done` arrives
- THEN the note header ends with `requester=mate-y`
- AND the queue file holds no requester

### Requirement: Op header for dispatch (R3-6)
A task body MAY start with the line `op: <name>`, where the name is lowercase letters, digits and hyphens, and a receiver SHALL map the name to a routine it already has, never to a command text.

#### Scenario: read the op
- GIVEN a body whose first line is `op: demo-op`
- THEN `fm-bus.sh op` prints `demo-op`

#### Scenario: not an op
- GIVEN a body whose first line is `op: rm -rf x`
- THEN `fm-bus.sh op` prints nothing and exits 1

### Requirement: Directions and writers (R3-7)
Tasks from the client SHALL use POST, tasks from the server SHALL use the event stream, and only the server home SHALL write the out queue.

#### Scenario: client writes out
- WHEN a client posts to the out queue
- THEN the service answers 403

### Requirement: One pair of mains (R3-2)
`status` SHALL report a problem for a server with more than one pair.

#### Scenario: second pair
- GIVEN a server with pairs `firstmate-local,other`
- THEN status prints `problem: more than one pair`

### Requirement: Git transport limits
The git transport SHALL refuse `--route` and `--requester`.

#### Scenario: git route
- GIVEN transport=git
- WHEN a task is sent with `--route mate-x`
- THEN the send exits 3
