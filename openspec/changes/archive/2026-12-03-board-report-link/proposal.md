## Why

A report entry in the board References shows a file path the captain cannot click.
The board is an http page on the Lavish server, and a browser blocks a click from an http page to a file path.

## What Changes

- A recap publish copies each report a link names into a `reports/` folder beside the board page, when the path resolves to a regular file inside a permitted `data/` folder.
- The board data carries a `file` name on such a link, and the page makes the entry a link that opens the copy in a new tab as plain text.
- The stored link (kind, code, text) does not change.
- Lavish serves the copy through its existing static route. The change adds no listener, no bind and no route.

Design note: Lavish is a separate program with no route hook, and it serves only files under the board folder.
A server-side check at request time is therefore not possible without a new listener, which the change forbids.
The check runs when the copy is made, and a path that fails it has no copy and so no file for the server to serve.

Out of scope: rendering Markdown (the browser does it), any other link kind, and any change to Lavish.

## Capabilities

### Modified Capabilities

- `recap-board-links`: report links open over the board server, and the gate on which files are copied.

## Impact

`bin/fm-bearings-board.sh` (copy step), the recap board template (link rendering), `tests/fm-recap-publish.test.sh`.
