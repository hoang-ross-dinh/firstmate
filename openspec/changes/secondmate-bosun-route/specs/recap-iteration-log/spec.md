## MODIFIED Requirements
### Requirement: Unreadable second-mate backlog
IF a second-mate backlog is not readable and no copy of it exists, THEN the command SHALL add a warning that names the home and still publish.
Test: `tests/fm-recap-publish.test.sh` - test_a_failed_fetch_with_no_copy_and_an_ssh_mate_keep_the_unreadable_warning

#### Scenario: Remote second mate
- **WHEN** a registered second mate has a host route other than https-sse, or a missing home
- **THEN** the board shows a warning that names the home and the publish succeeds

## ADDED Requirements
### Requirement: Copied backlog of an https-sse second mate
WHEN a registered second mate is on the https-sse route, the command SHALL copy its backlog with `fm-mate.sh fetch-file <id> data/backlog.md 1048576` into `state/remote-backlog/<id>` and show its tasks under `<id>:<task>` keys.
The command SHALL never write the copy back to the box.
Test: `tests/fm-recap-publish.test.sh` - test_an_https_sse_mate_backlog_is_copied_and_its_tasks_keep_their_keys

#### Scenario: https-sse second mate
- **WHEN** a registered second mate is on the https-sse route and its fetch succeeds
- **THEN** the board shows its tasks under `<id>:<task>` keys with no warning

### Requirement: Stale copy after a failed fetch
IF the fetch of an https-sse second mate's backlog fails and a copy exists, THEN the command SHALL read the copy and warn `backlog from <copy time>`.
Test: `tests/fm-recap-publish.test.sh` - test_a_failed_fetch_reads_the_last_copy_with_its_time

#### Scenario: Failed fetch with a copy
- **WHEN** the fetch fails and an earlier copy exists
- **THEN** the board shows the copy's tasks and the warning `backlog from <copy time>`
