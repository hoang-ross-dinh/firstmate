## Context

The board page renders from one inline template and redraws the whole list whenever the active button, the iteration, or the data changes.
The reader's place is saved in `sessionStorage` under one key, and a poll redraws in place only when the reader is not in a field.

## Decisions

### Match on what the row renders

A task is searchable by its title, summary, problem, and theme, plus the code and text of every link the row or panel shows.
A ticket code that appears only in a link chip therefore finds its task.
The page builds the searchable text from the same revision fields it already renders, so the filter cannot match text the captain cannot see.
Notes, hold reasons, and option text are left out because the captain scans titles and summaries, and broader matching returns noise.

### Case-insensitive words, all required

The text splits on whitespace, and a task matches only when every word is a case-insensitive substring of its searchable text.
Pasting a lowercase ticket code finds an uppercase one.
A blank or whitespace-only text filters nothing.

### Filter inside the active button

The text narrows the rows of the active button and never widens them.
Each button counts its own matching tasks while the box has text, so the captain sees at once which button holds the match.
The counts return to plain counts when the box is empty.
The "needs text attention" line counts open tasks and ignores the text, because it reports board health and not the search.

### One persistent input

The box is built once and re-attached each time the list redraws, so its text survives a refresh.
A browser drops focus and the selection when a field leaves the page, so the redraw reads both before it clears the list and restores them after.
The refresh guard that waits while a field has focus exempts this box.
Without the exemption a reader who leaves the cursor in the box would freeze the board until they click away.

### Persistence reuses the saved view

The text is one more field of the saved view, so reload, restore, and the storage-absent case follow the existing path.
The stored text is capped at 200 characters.

### Escape order

Esc in the box, or anywhere while the box has text and no panel is open, clears the text.
Esc with an open panel and an empty box still closes the panel, as before.
The text composes with input method editors: the filter waits for the composition to end.
