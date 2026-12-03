## ADDED Requirements

### Requirement: Report opens over the board server
WHEN the captain selects a References entry of kind report that has a served copy, the board SHALL open the copy in a new tab over the existing board server as plain text.
The board SHALL leave Markdown rendering to the captain's browser.
Test: `tests/fm-recap-publish.test.sh` - test_a_report_inside_data_is_copied_beside_the_board_and_linked

#### Scenario: Report with a copy
- **WHEN** a task has a report link whose path is a regular file inside the `data/` folder of the home
- **THEN** the entry is a link to `reports/<name>.txt` that opens in a new tab and the copy holds the file bytes

#### Scenario: Report without a copy
- **WHEN** a report link has no served copy
- **THEN** the entry shows the path as plain text

### Requirement: Only data folders are served
The publish SHALL copy a report for serving only when its path resolves, symlinks followed, to a regular file inside the `data/` folder of the main home or of a registered local second mate home.
IF a path is a traversal, a symlink escape, a directory, a FIFO, a missing file or outside those folders, THEN the publish SHALL make no copy and add no `file`, so the server has no file at that name and answers 404.
The path of a link is its `text` when that is absolute, else its `code`, relative to the home when it is not absolute.
Test: `tests/fm-recap-publish.test.sh` - test_report_paths_that_do_not_resolve_inside_data_get_no_copy_and_no_link, test_a_registered_second_mate_data_folder_is_served_and_an_unregistered_one_is_not

#### Scenario: Refused paths
- **WHEN** a report link names a `..` traversal, a symlink to a file or folder outside `data/`, a directory, a FIFO, a missing file, a sibling folder that shares the `data` prefix, or the data folder of an unregistered home
- **THEN** the board data holds no `file` for it and `reports/` holds no copy

#### Scenario: Second mate folder
- **WHEN** a report link names a file inside the `data/` folder of a registered local second mate home
- **THEN** the publish copies it and the entry links to the copy

### Requirement: Read-only serving with no new listener
The board SHALL serve report copies only through the existing Lavish static route, on the existing bind and host.
The board SHALL add no listener, no tunnel, no write route and no directory listing.
Test: none - the route, bind and listing behavior belong to Lavish, which the change does not modify

#### Scenario: Existing route
- **WHEN** the captain opens a report copy
- **THEN** the request goes to the same Lavish server that serves the board page

### Requirement: Stored link unchanged
The publish SHALL add `file` to the board data only, and the recap and the iteration log SHALL keep the link as the first mate sent it.
Test: `tests/fm-recap-publish.test.sh` - test_a_report_inside_data_is_copied_beside_the_board_and_linked

#### Scenario: Log keeps the link
- **WHEN** a report link is copied
- **THEN** the iteration log holds the link with kind, code and text and no `file`

### Requirement: Stale copies are removed
WHEN a publish finishes, the board folder SHALL hold no copy in `reports/` that no link in the board data names.
Test: `tests/fm-recap-publish.test.sh` - test_a_copy_no_link_names_any_more_is_removed_and_the_folder_holds_only_text_copies

#### Scenario: Orphan copy
- **WHEN** `reports/` holds a copy that no link names and a publish runs
- **THEN** the orphan is removed and the named copies stay
