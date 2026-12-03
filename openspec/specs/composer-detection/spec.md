# composer-detection Specification

## Purpose
Define how the detector reads a Claude composer that has a custom status line below it, so a restart can tell an empty box from a draft or a working agent.
## Requirements
### Requirement: Custom status line under the Claude composer
The detector SHALL read a Claude composer as empty when the box is empty and a user status line sits below its closing rule.
The detector SHALL accept free-text status line rows below the rule only when Claude's mode-hint row is the last row of the run.
The detector SHALL accept one status line row that opens with the proven composer glyph, and only when a path follows the glyph.
The detector SHALL treat `~/` and an absolute path with a second `/` as a path.
Test: tests/fm-composer-lib.test.sh test_claude_custom_statusline_under_the_composer

#### Scenario: Empty box above a glyph-led status line
- **WHEN** the box is empty and the rows below the rule open with the composer glyph and a path and end on the mode-hint row
- **THEN** the detector reads the composer as empty

#### Scenario: Typed box above a glyph-led status line
- **WHEN** the box holds typed text and the same status line sits below the rule
- **THEN** the detector reads the composer as pending

### Requirement: Status line rows never hide activity
IF the run of rows below the rule holds free text and does not end on the mode-hint row, THEN the detector SHALL NOT read the composer as empty.
IF a row below the rule opens with a glyph other than the proven composer glyph, THEN the detector SHALL refuse the footer zone.
IF a glyph-led row below the rule is not followed by a path, THEN the detector SHALL refuse the footer zone.
WHERE the terminal reports a cursor, the detector SHALL move the bare candidate to the glyph row only when the cursor is on that row.
Test: tests/fm-composer-lib.test.sh test_claude_custom_statusline_under_the_composer

#### Scenario: Working agent under a path row
- **WHEN** a path-led glyph row is followed by activity text and no mode-hint row
- **THEN** the detector does not read the composer as empty

#### Scenario: Draft shaped like a path
- **WHEN** the row below the rule is `❯ ~/typed/draft` with no mode-hint row
- **THEN** the detector reads the composer as pending

