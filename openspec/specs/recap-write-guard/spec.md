# recap-write-guard Specification

## Purpose
TBD - created by archiving change board-item-script. Update Purpose after archive.
## Requirements
### Requirement: Deny hand-written recap writes
IF a Bash command writes the recap file by an inline dump, a redirect, `tee`, `sed -i`, or a `cp` or `mv` onto it, THEN the guard SHALL exit 2 and name `bin/fm-board-item.sh` in its reason.
Test: `tests/fm-recap-write-pretool-check.test.sh` - test_denies_writes

#### Scenario: Inline dump
- **WHEN** a command dumps JSON into the recap file with python
- **THEN** the guard denies it

### Requirement: Allow reads, board scripts, and message text
WHEN a command only reads the recap file, copies it to another name, calls `bin/fm-board-item.sh` or `bin/fm-recap-publish.sh`, or hands text to a message command that names the file, the guard SHALL allow it.
Test: `tests/fm-recap-write-pretool-check.test.sh` - test_allows_reads_and_scripts
Test: `tests/fm-recap-write-pretool-check.test.sh` - test_message_text_passes

#### Scenario: A steer that names a dump
- **WHEN** `bin/fm-send.sh` carries text that names the recap file and a dump call
- **THEN** the guard allows it

### Requirement: The guard does not hide a hand dump behind a script call
IF a command calls a board script and also dumps the recap file by hand, THEN the guard SHALL deny it.
Test: `tests/fm-recap-write-pretool-check.test.sh` - test_script_does_not_cover_a_hand_dump

#### Scenario: Script then dump
- **WHEN** a command runs the board script and then a python dump of the recap file
- **THEN** the guard denies it

### Requirement: Fail open
IF the payload is empty or malformed, or jq is missing, THEN the guard SHALL allow the command.
Test: `tests/fm-recap-write-pretool-check.test.sh` - test_stdin_payload_and_fail_open

#### Scenario: Malformed payload
- **WHEN** the payload is not JSON
- **THEN** the guard exits 0 with no output

