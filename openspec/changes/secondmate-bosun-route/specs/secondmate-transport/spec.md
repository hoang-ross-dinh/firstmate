## ADDED Requirements
### Requirement: The https-sse adapter
WHEN a caller runs `fm-mate.sh <verb> <id>` for a mate on the `https-sse` route, the adapter SHALL send the verb as one Bosun op with `fm-bus.sh mate-op` and return the host command's status.
IF the home's bus config is not a tailscale client config, or its url host differs from the mate's registry host, THEN the adapter SHALL exit 254 and send nothing.

#### Scenario: a mate on another host
- GIVEN a bus url on host `a` and a mate whose registry host is `b`
- WHEN a caller runs `fm-mate.sh state <id>`
- THEN the exit status is 254 and the Bosun gets nothing

### Requirement: https-sse status mapping
IF the Bosun refuses the op, THEN the adapter SHALL exit 254.
IF the Bosun cannot be reached or its answer is lost, THEN the adapter SHALL exit 255.
WHERE `FM_MATE_REQUEST_ID` is set, the adapter SHALL send it as the request id.

#### Scenario: a disabled op
- GIVEN a Bosun that keeps `retire` off
- WHEN a caller runs `fm-mate.sh retire <id>`
- THEN the exit status is 254 and the refusal text is printed

### Requirement: The stop verb
WHEN a caller runs `fm-mate.sh stop <id>` for a remote mate, the host SHALL end the mate's agent with `fm-control.sh <id> exit` and keep its home.

#### Scenario: stop on the secure-shell route
- GIVEN a mate `mac` on the default host route
- WHEN a caller runs `fm-mate.sh stop mac`
- THEN the host runs `fm-remote-secondmate-control.sh stop mac`

### Requirement: Code sync with a git bundle
WHEN the adapter syncs a commit, it SHALL ask with `--ask-bundle` first.
IF the host answers 69, THEN the adapter SHALL build a bundle of the commit without the history that the host reports it has.
WHEN the bundle is at most 1048576 bytes, the adapter SHALL resend with `--bundle-stdin` and the bundle as input.
IF the bundle is above 1048576 bytes, THEN the adapter SHALL send the plain form, which fetches from the host's origin, and say to push the commit to the fork.

#### Scenario: a commit the box lacks
- GIVEN a box code root at commit `c1` and a laptop commit `c2` after `c1`
- WHEN a caller runs `fm-mate.sh sync-code <id> c2`
- THEN the adapter sends a bundle that verifies only against a repository with `c1`

### Requirement: Host import of a code bundle
WHEN the host gets `--bundle-stdin`, it SHALL verify the bundle, fetch only `refs/fm-bundle/<commit>`, and remove such refs older than 7 days.
The `update` host form with `--commit` SHALL refuse a dirty tree or a non-fast-forward.

#### Scenario: a damaged bundle
- GIVEN a bundle whose prerequisite the code root lacks
- WHEN the host runs `sync <id> <commit> --bundle-stdin`
- THEN it exits nonzero and fetches nothing

### Requirement: Reply reads from the listener copy
WHEN a caller runs `fm-mate.sh read-replies <id> state/parent-replies.status <offset> <hash> <wait>` on the https-sse route, the adapter SHALL read the listener's copy of the mate's reply file on the laptop.
WHEN the window closes empty, the adapter SHALL exit 75 only if the listener's last `caught-up` names the copy size and arrived during the window.
IF the window closes empty without such a `caught-up`, THEN the adapter SHALL exit 76.

#### Scenario: no live stream
- GIVEN a reply copy and no running listener
- WHEN the read window closes empty
- THEN the exit status is 76

### Requirement: A reply stream break
IF the listener left a break marker, THEN the adapter SHALL print a continuity-break result with the marker's reason and move the copy aside.

#### Scenario: recovery after a break
- GIVEN a break marker for mate `web`
- WHEN one read reports the break and a later read starts at offset 0
- THEN the later read gets a new copy of the box file from its start
