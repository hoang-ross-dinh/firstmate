## Context

The row summary, the blocked-by line, and the On Hold line share one style class.
The detail panel and the text filter read the summary from the task data, not from the row.

## Decisions

### Clamp only the summary, with CSS

The summary gets a second class that sets a 3-line clamp with an ellipsis.
The blocked-by and On Hold lines keep the shared class alone, so they stay unclamped.
A CSS clamp needs no script, and it adapts to the row width.

### No change to the filter or the panel

Both read the full text from data, so the clamp cannot hide text from them.
