# spawn-claude-session-resume Specification

## Purpose
`fm-spawn.sh` records the Claude session id at launch, and a relaunch of a ship or scout resumes that conversation, or the newest conversation of the worker's folder when no id is recorded.
When no conversation can be resumed, the relaunch starts nothing and reports a decision, and only `--fresh` starts a new conversation.
## Requirements
### Requirement: Launch records a session id
WHEN `fm-spawn.sh` launches a claude ship or scout, it SHALL pass `--session-id <uuid>` and record the same id as `claude_session=` in the task record.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_fresh_spawn_records_the_session

#### Scenario: Fresh spawn
- **WHEN** a claude ship spawns
- **THEN** the launch line carries `--session-id <uuid>` and the task record holds `claude_session=<uuid>` with the same value

### Requirement: Relaunch resumes the recorded conversation
WHEN a task whose previous harness was claude relaunches onto claude and the recorded id's transcript exists under the Claude config root the launch uses, `fm-spawn.sh --relaunch` SHALL pass `--resume <id>` and keep the recorded id.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_relaunch_resumes_when_the_transcript_exists

#### Scenario: Surviving transcript
- **WHEN** the record holds `claude_session=<id>` and `<id>.jsonl` exists under the config root's `projects/`
- **THEN** the replacement launch carries `--resume <id>`, no `--session-id`, and no fallback notice

### Requirement: Harness switch is not a failed resume
WHEN a task relaunches onto a harness other than its recorded one without `--fresh`, the relaunch tool SHALL start no worker and report a decision, because a conversation cannot continue on another harness.
WHEN the same relaunch passes `--fresh`, the tool SHALL start a new conversation, record the new Claude id if the target is claude, and print no resume notice.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_harness_switch_needs_the_fresh_flag, test_fresh_flag_starts_a_new_conversation

#### Scenario: Codex to claude without the flag
- **WHEN** a codex task relaunches with `--harness claude`
- **THEN** no worker starts, the record is unchanged, and the output names the worker, folder, committed branch and the `--fresh` command

#### Scenario: Codex to claude with the flag
- **WHEN** a codex task relaunches with `--fresh --harness claude`
- **THEN** the launch carries `--session-id`, no `--resume`, and the record holds the new id

### Requirement: Scope
The behavior SHALL apply to ship and scout relaunches.
Only claude launches built from the launch template SHALL record `claude_session`.
A secondmate SHALL relaunch from its charter and SHALL NOT be refused for a missing conversation.
A raw launch command and a first launch SHALL be unchanged.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_fresh_spawn_records_the_session

#### Scenario: Other harness spawn
- **WHEN** a codex ship spawns
- **THEN** its task record holds no `claude_session` line

### Requirement: Launch never fails for lack of an id generator
IF no UUID generator is available, THEN `fm-spawn.sh` SHALL launch without `--session-id` and record no id.
Test: none

#### Scenario: No generator
- **WHEN** `uuidgen` is not on the path
- **THEN** the spawn succeeds and the task record holds no `claude_session` line

### Requirement: Relaunch finds the conversation when none is recorded
WHEN a claude worker is relaunched and its record has no conversation id, the relaunch tool SHALL resume the newest conversation file for the worker's folder under the Claude config root.
The folder is `projects/` plus the worktree path with every non-alphanumeric character replaced by `-`.
The tool SHALL read only top-level `<uuid>.jsonl` files and SHALL ignore files older than the task's latest launch.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_relaunch_resumes_the_newest_folder_conversation_and_records_it, test_finder_ignores_transcripts_older_than_the_launch_and_sub_agent_files

#### Scenario: Newest file wins
- **WHEN** the record holds no id and the folder holds three conversation files
- **THEN** the replacement launch carries `--resume <newest id>` and no `--session-id`

#### Scenario: Earlier task in a reused slot
- **WHEN** the only file in the folder is older than the task's latest launch
- **THEN** the relaunch is refused as in the next requirement

### Requirement: A found conversation is recorded
WHEN the relaunch tool resumes a conversation it found, it SHALL record that id as `claude_session=` in the worker's record.
The tool SHALL keep the window name and the `autocompact_window` of the record.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_relaunch_resumes_the_newest_folder_conversation_and_records_it

#### Scenario: Legacy record
- **WHEN** a record without `claude_session` is relaunched and a conversation is found
- **THEN** the record holds `claude_session=<found id>` and still holds the same `window=` and `autocompact_window=`

### Requirement: No conversation means no worker, and a decision
IF a worker's conversation cannot be found or resumed, THEN the relaunch tool SHALL start no worker, SHALL leave the record unchanged, and SHALL report the failure as a decision with the worker id, the folder and the committed branch.
The cases are: no file for the folder, a recorded id whose file is missing, and a harness other than claude with no session reference recorded by its runtime.
This SHALL apply to every harness.
The tool SHALL decide before it stops the old agent and SHALL exit 3.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_relaunch_refuses_when_the_recorded_transcript_is_gone, test_relaunch_refuses_when_no_id_and_no_file, test_other_harness_without_a_recorded_session_is_refused, test_direct_spawn_relaunch_refuses_without_a_conversation

#### Scenario: Recorded id with no file
- **WHEN** the record holds an id and no file of that id exists under the config root
- **THEN** the relaunch exits 3, sends no launch, leaves the record byte-identical, and the live agent is not stopped

#### Scenario: Another harness
- **WHEN** a codex worker with no recorded session is relaunched
- **THEN** the relaunch is refused with the decision

### Requirement: Fresh start only on request
WHEN a relaunch passes `--fresh`, the relaunch tool SHALL start a new conversation from the instructions on disk and, for claude, SHALL pass a new `--session-id` and record it.
A relaunch without `--fresh` SHALL NOT start a new conversation.
A Pi worker on Herdr SHALL keep passing the session its runtime bound, because a new session identity would freeze the pane's status.
Test: `tests/fm-spawn-claude-session-resume.test.sh` - test_fresh_flag_starts_a_new_conversation

#### Scenario: Explicit fresh start
- **WHEN** a claude worker with a recorded id relaunches with `--fresh`
- **THEN** the launch carries a different `--session-id`, no `--resume`, and the record holds the new id
