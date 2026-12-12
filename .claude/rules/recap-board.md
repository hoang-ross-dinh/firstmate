---
paths:
  - data/recap.json
---

# Fleet Recap board

Edit the board only through `bin/fm-board-item.sh`. Never hand-edit `data/recap.json`. Never write a script that changes it.

- Select the item with `--key <key>`, or create it with `--new <key> --theme <T>`.
- Set the fields with `--summary`, `--problem`, `--context`, `--option term=..,means=..[,next=..]`, and `--add-link kind=..,code=..,url=..`.
- The recap path is positional and optional. The command has no `--file` flag.
- Each call publishes the board. Run `bin/fm-recap-publish.sh publish` only to retry after a failed publish.

The strict board rule needs these values on an open item:

- A problem and a context of 40 to 600 characters each.
- 1 to 6 options on an item that waits for the captain.
- No local absolute path in the problem, context, or summary. Use `--add-link kind=report,code=<folder>/<file>,text=<path>` instead.

Run `bin/fm-board-item.sh` and read its header for the full flag list.
