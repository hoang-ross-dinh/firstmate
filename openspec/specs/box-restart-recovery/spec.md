# box-restart-recovery Specification

## Purpose
Bring the processes of a firstmate box back after a restart, or name the commands that do.
## Requirements
### Requirement: Report process state
WHEN the operator runs `status`, the script SHALL print one `<process>: up|down` line for each of the session, bus, listener, board and forwards, and SHALL exit 1 if any is down.
Test: `tests/fm-box-recover.test.sh` - test_status_reports_each_process_and_exits_1_when_one_is_down

#### Scenario: One process down
- **WHEN** the listener check fails and the others pass
- **THEN** the output has `listener: down` and the exit code is 1

### Requirement: Start only what is down
WHEN the operator runs `start`, the script SHALL run the start command of each down process in the order session, bus, listener, board, forwards, and SHALL NOT run the start command of an up process.
IF a started process does not report up, THEN the script SHALL print `still down` for it and exit 1, and SHALL still start the later processes.
IF a down process has no start command, THEN the script SHALL name the missing config line and exit 1.
Test: `tests/fm-box-recover.test.sh` - test_start_starts_only_what_is_down_and_a_second_run_starts_nothing
Test: `tests/fm-box-recover.test.sh` - test_start_reports_a_process_that_stays_down
Test: `tests/fm-box-recover.test.sh` - test_start_names_a_missing_start_line

#### Scenario: Second run
- **WHEN** `start` runs a second time and every process is up
- **THEN** no start command runs

### Requirement: One start at a time
WHILE another `start` holds the lock and its process is alive, the script SHALL start nothing and exit 0.
IF the lock owner is dead, THEN the script SHALL take over the lock.
Test: `tests/fm-box-recover.test.sh` - test_a_running_start_blocks_a_second_one_and_a_dead_lock_is_taken_over

#### Scenario: Boot unit and cron together
- **WHEN** a cron `@reboot` start runs while a boot unit start is running
- **THEN** the second start prints that another start is running and launches nothing

### Requirement: No public exposure
IF a configured check or start command contains `funnel`, `0.0.0.0` or `[::]`, THEN the script SHALL exit 2 without running that command.
The script SHALL read `config/box-recovery` as data and SHALL NOT run its lines as code.
Test: `tests/fm-box-recover.test.sh` - test_a_command_that_exposes_a_port_is_refused_and_not_run
Test: `tests/fm-box-recover.test.sh` - test_config_is_parsed_not_executed

#### Scenario: Funnel in config
- **WHEN** `forwards.start` contains `tailscale funnel 443`
- **THEN** the script exits 2 and the command does not run

### Requirement: Boot hook text
WHEN the operator runs `units`, the script SHALL print a systemd user unit whose `ExecStart` runs `start`.
WHEN the operator runs `units --cron`, the script SHALL print one `@reboot` line that runs `start`.
Test: `tests/fm-box-recover.test.sh` - test_units_print_systemd_and_cron_text_for_start

#### Scenario: Cron text
- **WHEN** the operator runs `units --cron`
- **THEN** the output is one `@reboot` line with the home and the script path
