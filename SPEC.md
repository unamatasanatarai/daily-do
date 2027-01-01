# Daily Do! — Product and technical specification

Version 0.5.0 · 1 January 2027

## 1. Overview

Daily Do! is an offline, single-user macOS task manager with List, Board and Workload views and a task detail panel. An AI assistant can do everything the user can, through an MCP server and a CLI built into the same app. The bundle, executable and data folder are named **DayDo**; everything the user reads says **Daily Do!**.

The app has List, Board and Workload views and a task panel, limited to what this spec lists. The colours are the app’s own pastels (section 9).

### 1.1 Ground rules

- **One user.** There are no people: no assignee, Share, @mentions, likes, followers or notifications. A user who wants an owner makes a single-select custom field.
- **Offline.** Everything lives in one local SQLite database. Nothing syncs or calls the network.
- **The AI has the same power as the user.** Every change the window can make is one Store method, and every Store method has an MCP tool. Changes an agent makes show in an open window within about a second.
- **Complete is separate from Status.** A task is open or complete. Status is an ordinary single-select custom field, seeded with To do, In progress, Waiting and Done.
- **Only Status, Priority and Estimate come seeded, and all three are ordinary custom fields.** Nothing about a task beyond its title, description, completion, project, dates and dependencies is built in, so a project that needs no priority or estimate leaves those fields out (section 2.2).
- **No subtasks.** Blocked-by and blocking links do that job.
- **Estimates in hours.** A task’s size is a number field, Estimate (shown as “6h”), which the workload adds up; Settings › Capacity can point the workload at another number field or none. There is no Duration column; the date range says when.
- **One date format on screen: DD.MM.YYYY**, such as 31.01.2027, with no relative words (“Today”, “Saturday”). Storage, MCP and the CLI use YYYY-MM-DD.
- **Numbers** show at most one decimal (1.5h, 20.8).
- **Titles** are one line: line breaks become spaces and both ends are trimmed.
- **In-app windows** (popovers, sheets) close with Esc or a click on the backdrop.
- **Editing:** leaving a field saves it, like Return; Esc cancels.

### 1.2 Out of scope

Overview, Timeline, Calendar and Dashboard tabs; assignees and the People field type; Reference, Lookup, Formula, ID, Timer, Time tracking and Rollup fields; AI-generated fields and field libraries; subtasks; attachments; rich-text toolbars; emoji, likes and @mentions; due times and recurring tasks; project status; favourites; Share; feedback buttons.

### 1.3 Requirements

| Item | Value |
| --- | --- |
| Platform | macOS 12.7.6 or later |
| Architectures | Universal: arm64 and x86\_64 |
| Language and UI | Swift 5.7, SwiftUI with AppKit-drawn rows, cards and bars |
| Storage | SQLite, one file per user (section 2) |
| Appearance | Light mode only |

## 2. Data model and storage

All data lives in one SQLite file shared by the app, the CLI and the MCP server: `~/Library/Application Support/DayDo/daydo.sqlite`, or the path in `$DAYDO_DB`. The database runs in WAL mode with foreign keys on. The schema version is `PRAGMA user_version` (currently 4) and older files migrate forward in one transaction.

### 2.1 Task

| Property | Type | Rules |
| --- | --- | --- |
| ID | integer | Shown as `DD-<number>`. Parsing accepts `DD-12`, `dd-12`, `DD-012`, `#12` or `12`. |
| Title | text | Required. One line: line breaks become spaces, ends trimmed. |
| Description | text | Markdown, one paragraph per line, may be empty (see 7.5). |
| Completed | yes/no | Separate from Status. `completed_at` is set when completed. |
| Project | one project or none | Naming a project that does not exist creates it. |
| Start date | YYYY-MM-DD | Only for a range; needs a due date and may not be after it. |
| Due date | YYYY-MM-DD | A single date, or the end of a range. |
| Position | number | Manual order across the whole database. |
| Created, modified | timestamps | ISO 8601. |
| Field values | one value per custom field | Checked against the field’s type. |
| Blocks / blocked by | task IDs | No self-links and no cycles. |
| Comments | list | See 2.5. |

A task is **blocked** while any task blocking it is still open.

### 2.2 Custom fields

A field has a unique name (case-insensitive), a type, an order, an optional default applied to new tasks, and the projects that use it (every project unless some are chosen; stored as a JSON list of project ids in `fields.project_ids`, NULL for every project). A task’s project decides which fields it has: a default goes only to new tasks whose project uses the field, and a value can only be set there.

| Type | Stored value | Rules |
| --- | --- | --- |
| Single-select | an option name | At least one option; options unique (case-insensitive) and non-empty. Input matches options case-insensitively. Options are stored as `[{"name", "color"}]` in order. |
| Date | YYYY-MM-DD | Must be a real date. |
| Text | text | Free text. |
| Number | text holding a number | Must parse as a number. An optional prefix and suffix (`fields.prefix`, `fields.suffix`; spaces kept, line breaks become spaces) are shown around the value everywhere it appears (“£12”, “12 zł”) but never stored in it. Other types have none. |

**Status** is seeded as a select field with To do, In progress, Waiting and Done (default To do). **Priority** is seeded as a select field with Urgent, High, Medium and Low (no default) and **Estimate** as a number field with the suffix “h”, which is the workload’s hours field. Schema 4 created both from the built-in priority and estimate every task had before, kept every value (priority 4–1 → Urgent–Low, 0 → none; hours as plain numbers) and dropped the old columns; a field already using either name keeps it and the new one is called “‹name› (built-in)”. Saved views that grouped, sorted, coloured, hid, ordered or sized “priority” or “estimate” now do so with these fields. A new option gets the next of the 7 option colours. Renaming an option moves every task that had it. Deleting an option clears it from its tasks; deleting a field removes its values.

### 2.3 Projects

A project has a unique name (case-insensitive) and one of 15 project colours. A new project takes the next colour in turn. Deleting a project leaves its tasks with no project.

### 2.4 Dependencies

One table of links (blocker, blocked). Linking a task to itself, or adding a link that would close a cycle, is refused.

### 2.5 Comments and activity

- **Comment:** author, body, created time and, once edited, an edited time.
- **Activity:** one line per change, such as “changed Status to Done”, with author and time. It is recorded for creation, completing and reopening, title, description, dates, project and field changes (“changed Priority to High”, “changed Estimate to 2.5”), dependencies added or removed.
- **Authors:** `me` in the app (shown as “You”), `ai` over MCP (“AI”), `cli` from the shell (“CLI”).

### 2.6 Settings

A key/value table holds:

| Key | Meaning | Default |
| --- | --- | --- |
| `capacity_hours` | Hours of work per working day | 8 |
| `working_days` | Weekday numbers, 1 = Sunday … 7 = Saturday | 2–6 (Monday to Friday) |
| `days_off` | Dates with no capacity | none |
| `views` | The views in the top row, in order: id, name and kind (List, Board or Workload) (JSON) | List, Board, Workload |
| `view:<project or *>\|<view id>` | The saved layout of one view in one project (JSON) | see below |

A saved layout holds: grouping (`none`, `project` or `field:<name>`, default `field:Status`), sort key and direction (default manual, ascending), completed filter (`hide`, `all`, `recent` = last 7 days; default `hide`), due filters, blocked-only, field filters, hidden columns, column widths and order, collapsed sections, workload colour-by (default project), count completed (default on) and workload zoom (default Days (large)).

The three first views have the ids `List`, `Board` and `Workload`, so layouts saved before views could be added still load. A view shown in a project with no layout of its own uses the one saved for all projects (`*`), else the defaults. Removing a view deletes every layout saved for it.

### 2.7 Live updates

The app checks SQLite’s `data_version` once a second (also while a menu is open or the user drags). When another process (MCP or CLI) has committed, it reloads, so agents’ changes appear within about a second.

### 2.8 Schema

| Table | Columns |
| --- | --- |
| `tasks` | id, title, description, completed, project\_id, start\_date, due\_date, position, created\_at, updated\_at, completed\_at (schema 4 dropped priority and estimate\_hours) |
| `projects` | id, name (unique, no case), color |
| `fields` | id, name (unique, no case), type, options (JSON), default\_value, position |
| `field_values` | task\_id, field\_id, value (one per pair) |
| `relations` | blocker\_id, blocked\_id (one per pair; not equal) |
| `comments` | id, task\_id, author, body, created\_at, edited\_at |
| `activity` | id, task\_id, author, summary, created\_at |
| `settings` | key, value |

Deleting a task deletes its field values, links, comments and activity.

## 3. App shell

The app is one window with a single top row, the chosen view below it, and the task detail panel on the right when a task is open. It also has a menu bar status item and stays running when its window closes.

```
┌──────────────────────────────────────────────────────────────────────────┐
│ List Board Workload │ [+ Add task ˅] ‹ Today ›  Filter Sort Group Options │ ■ All projects ˅  ⚙ │
├──────────────────────────────────────────────┬────────────────────────────┤
│                 view content                 │   task detail panel        │
└──────────────────────────────────────────────┴────────────────────────────┘
```

### 3.1 Window

| Item | Value |
| --- | --- |
| Default size | 1280 × 820 pt, centred; size and place remembered |
| Minimum size | 960 × 600 pt |
| Title bar | Transparent, title hidden; background is the toolbar colour |
| Appearance | Always light (Aqua), also in dark mode, including popovers, menus and sheets |
| Closing | Hides the window; the app keeps running in the menu bar |
| Detail panel width | 45 % of the window, at least 380 pt, leaving the view at least 520 pt |
| Narrow window (< 960 pt) | The panel slides over the view, at most 440 pt wide, with a soft shadow |
| Compact toolbar | Toolbar buttons show icons only whenever the top row with their words would be wider than the window (measured live, so it follows the view, the pills in effect and the project name). The top row is pinned to the window width, so it can never push the page sideways |
| Errors | A rose banner under the top row with a warning icon, the message (2 lines) and Dismiss |
| No database | A start-up error page instead of the views |

### 3.2 Top row

Left to right, 16 pt side padding and 8 pt vertical padding:

1. **View tabs:** the views in order (at first List, Board, Workload), each with its kind's icon (List: rows, Board: columns, Workload: bars) and its name; a view name is at most 24 characters (“to do tomorrow next day” fits), so a tab always shows it whole; the name prompt stops typing there, and longer names saved earlier are cut to it. The tooltip has the name and the kind. The active tab has a soft accent background; a tab with unsaved changes, in any project, has a 6 pt accent dot after its name. The tabs take at most 480 pt and never scroll: the view on screen always has a tab, then the others from the left while they fit, and the rest are in the menu of a “⋯” icon (its tooltip names them). ⌘1–⌘9 open the first nine. Then a **+** (“New view”) with New List…, New Board…, New Workload…: each asks for a name and adds the view at the end with the default layout. **Drag a tab** onto another to move it there (the order is saved). **Right-click a tab:** Rename… (the name prompt), Move left, Move right (greyed out at either end; the order is saved, and the View menu and ⌘1–⌘9 follow it) and Remove…, which asks first (“Remove ‹name›?” “The view and its saved layouts will be gone. Tasks are not affected.”); Remove is greyed out on the last view of its kind, so there is always at least one List, Board and Workload.
2. A 1 × 20 pt divider.
3. **Add task** button: adds a task at the top of the first section (⌘N). Sections are added with “+ Add section” at the end of the list or board (section 4.6).
4. **Workload only:** ‹ Today › navigation and the zoom menu.
5. **Search:** a text input up to 220 pt wide (narrower when the row is short of room, down to the magnifier alone) with a magnifier and the placeholder “Search” (section 4.8).
6. **Filter, Sort, Group, Options** (Options only on Board and Workload; the List’s “+” column header does that job).
7. **Only while the view has unsaved changes:** a tinted **Save ˅** pill. Save keeps the changes in this view for the project shown. ˅ opens **Save as new view…** (asks for a name, “‹name› copy” at first; a new view of the same kind right after this one, with these changes, saved for this project and for all projects, is shown, and this view keeps its saved layout). There is no revert or reset: filters, sort and grouping are cleared with their pills’ ×, and that is a change like any other.
8. A divider, then the **project switcher**: a 10 pt colour square (grey for all), the project name or “All projects” and ˅. Its menu lists “All projects”, then every project as “Name · open count”, with a ✓ on the current one.
9. The **settings cog** (⌘,).

### 3.3 Toolbar pills

While a filter, sort or grouping is in effect its button becomes a tinted pill with its own × that switches it off.

| Button | Idle | Active | Menu |
| --- | --- | --- | --- |
| Filter | Filter | Filter: 2 × | Popover (below) |
| Sort | Sort | Sort: Due date ↑ × | Manual; Start date, Due date, Created on, Last modified on, Completed on, Name, Project; every custom field |
| Group | Group | Groups: Status × | None (not on the board, which always groups), Project, every custom field (✓ on the current) |
| Options | Options | – | Board: “Show on cards” field toggles. Workload: colour-by and completed tasks |

The board always groups, so its Group pill has no ×. Choosing the same sort again reverses its direction.

**Filter popover** (280 pt wide):

- Completed tasks: Hide, Last 7 days, All (default Hide).
- Due date: Overdue, Due today, Due this week, Due next week, No due date (any ticked matches).
- Blocked tasks only.
- Each single-select field: its options as chips with tick boxes.
- Clear all.

Each view has its own grouping, sort, filters, columns, column widths, collapsed sections and workload options, per project (section 2.6). Any change to them is unsaved until Save or Save as new view… (section 3.2); unsaved changes are kept per view and project while the app runs, so switching tabs or projects keeps them, and are lost on quit.

### 3.4 Settings

Opened by the cog or ⌘,. Drawn inside the window (520 × 520 pt) over a dimmed backdrop; Esc, a backdrop click or Done close it. Four tabs:

- **Projects:** per project a colour square (menu of the 15 project colours), the name (click to rename), “N open”, and delete (asks first: “Its tasks stay, without a project.”). Then a “New project” field with Add project; Return adds and keeps the cursor there.
- **Fields:** each field with its type icon, name and Edit…, then Add field. The field editor (400 pt wide) replaces the tabs: name, type (Single-select, Date, Text, Number) and, for single-select, the options, each with a colour dot menu and a name, reorderable, plus Add option. For a number field, a Prefix and a Suffix box (such as “£”, “$”, “ zł” or “h”) with a preview line (“Shown as £12”); they are only shown, the stored value stays a plain number, and spaces in them are kept so “ zł” shows “12 zł”. Then **Use in**: “Every project” (ticked by default) or, unticked, a scrolling list of projects to tick (140 pt high). In a project that does not use a field, the field is left out of the task panel and the list’s columns (when that project is shown), its cells are empty and do nothing, cards show no chip for it, new tasks get no default for it, and setting it is refused (“‘Price’ is not used in project ‘Home’”); clearing is always allowed, and values a task already has are kept (shown again if the project uses the field later). Renaming a project keeps it chosen; deleting one drops it. Delete field… asks first: “Every task loses its ‹field› value.”
- **Capacity:** hours per working day (number field), “Hours come from” (a menu: None, then every number field; Estimate at first; stored by field id in the `hours_field` setting, so renaming the field keeps it, deleting it leaves None), working days (Mon–Sun toggles), days off (DD.MM.YYYY field, Add day off, a list with × each).
- **Shortcuts:** every single-key shortcut (section 10.2), one row each: its name, its key as a key cap (click to record a new one) and × to remove it; Reset to defaults; then the fixed keys in small grey text. ? opens Settings on this tab.

**Name prompt** (320 pt): one field and Cancel / Save, used for New project, Rename project, New section, Rename section, New ‹kind› view, Save as new view and Rename view. An empty name does nothing.

**Delete task** confirmation: ““‹title›” and its comments will be gone. Completing it keeps it.” with Delete and Cancel.

### 3.5 Menus

| Menu | Items |
| --- | --- |
| Daily Do! | About Daily Do!, Hide Daily Do! (⌘H), Hide Others (⌥⌘H), Show All, Quit Daily Do! (⌘Q) |
| Edit | Undo (⌘Z), Redo (⇧⌘Z), Cut, Copy, Paste, Select All |
| Task | New Task (⌘N), Reload (⌘R) |
| View | Every view by name (⌘1–⌘9 for the first nine), Show Completed Tasks (⇧⌘H) |
| Window | Open Window (⌘O), Close Window (⌘W), Minimize (⌘M) |

**Quit needs ⌘Q twice within 2 seconds.** The first press shows a dark rounded notice, “Press ⌘Q again to quit” (210 × 38 pt, 13 pt semibold white), centred on the window; it fades in over 0.15 s and out over 0.25 s.

### 3.6 Menu bar item

A status item with the tooltip “Daily Do! — Running”. Its icon is the mark in black and white: the two “D” shapes of `daydo-znak.svg`, solid, 16 pt high in an 18 × 18 pt template image, with a 1.4 pt cut around the front “D” where they overlap. As a template, macOS draws it black on a light menu bar and white on a dark one.

- **Left click:** opens the window.
- **Right click or Control-click:** the menu: “Daily Do! v‹version›”, Open Window, Quit Daily Do!.

## 4. List view

The list is a table of tasks in collapsible sections, with every cell edited in place. Its header row stays at the top and scrolls sideways with the rows.

### 4.1 Columns

| Column | Start width (pt) | Shown at first | Editable |
| --- | --- | --- | --- |
| Name | 340 | always, fixed first | yes |
| Due date | 130 | yes | yes |
| Project | 140 | yes | yes |
| Each custom field | 140 | yes | yes |
| Blocked by | 130 | no | read-only |
| Blocking | 130 | no | read-only |
| Created on | 120 | no | read-only |
| Last modified on | 140 | no | read-only |
| Completed on | 130 | no | read-only |

- **Header:** 34 pt high, titles in grey (dark with an accent ↑/↓ when sorted by that column). A 1 pt line separates columns.
- **Click** a title to sort by it; click again to reverse.
- **Right-click** a title: Group by ‹column› (where it can group), Sort by ‹column›, Hide column (not for Name).
- **Drag** a title onto another to put it before that one (dropped on Name it goes first; Name never moves).
- **Drag** a title’s right edge to resize, from 60 to 600 pt.
- **“+”** after the last column (44 pt) opens “Show columns”: a tick box per column except Name. It stays open while ticking and closes on a click outside. The board’s Options uses the same list.

### 4.2 Rows

Each row is 36 pt high and drawn by one AppKit view. Left to right in the Name column:

| x (pt) | Item | Behaviour |
| --- | --- | --- |
| 6–18 | Drag handle ≡ | Only on hover |
| 24 | Completion circle, 16 pt | Click completes or reopens. Green under the pointer. Tooltip “Mark task complete” / “Mark task incomplete” |
| 46 | Hourglass (amber), when blocked | Tooltip “Blocked” |
| 46, or 62 after the hourglass | Title, 13 pt, one line, cut with … | Click opens the task; double click edits it in place |
| before › | Comment count and speech bubble, 11 pt grey | Only when there are comments |
| Name width − 28 | ›, 24 pt | On hover and when selected |

- **Fill:** plain surface; hover tint on hover; light accent when selected, with an accent outline.
- **Completed task:** filled green circle with a white tick, greyed and struck-through title, faded chips.
- **Cursor:** the pointing hand anywhere on the row.
- **Cells** are clipped to their column with 10 pt of inner padding and separated by 1 pt lines; a hairline runs under each row.
- Hover and highlights count only the row’s visible part, so the part under the detail panel does not light up.

### 4.3 Cells

| Column | Shows | Editing |
| --- | --- | --- |
| Due date | “31.01.2027” or “31.01.2027 – 04.02.2027”. Due today or overdue on an open task: rose. Empty: a dashed circle with a calendar | Due date picker (popover) |
| Project | Colour square and name | Projects menu at the cell |
| Single-select field | Coloured chip, cut with … | Popover: “—” to clear, options as chips with ✓; typing filters |
| Text field | Text | Text field over the cell |
| Number field | The number, left-aligned | Text field over the cell |
| Date field | DD.MM.YYYY | Single-date picker (popover) |
| Blocked by / Blocking | Task IDs in small boxes (mono font) | Click an ID to open that task; tooltip shows its title |
| Created / Modified / Completed on | DD.MM.YYYY | Read-only |

Text fields over a cell save on Return or when focus leaves, and cancel on Esc.

### 4.4 Sections

- Rows are grouped by the view’s grouping (default: Status). Each section header has a ▾/▸ triangle (18 pt), the title (16 pt semibold) and the task count (12 pt grey). Collapsing is remembered.
- Each section ends with a grey **Add task** row (36 pt, text 60 pt from the left). It opens a new-task row in that section: Return saves and opens another; Esc cancels; leaving saves a typed title. Pasting several lines adds one task per line, in order.
- The toolbar’s Add task opens the new row at the top of the first section, opening it if collapsed, and scrolls to it.
- Tasks with no value go into “No ‹field›” at the end.
- With grouping off the list is one table with one Add task row.
- The list ends with **+ Add section** when sections are editable.

### 4.5 Grouping, sorting and filtering

These rules are shared by all three views.

- **Grouping:** None, Project or any custom field. A select field’s sections are its options in order, even when empty (Priority’s: Urgent, High, Medium, Low); Project’s are the projects; any other field’s are the values its tasks have, sorted (numbers by size, dates in order, text alphabetically). Each has a “No ‹field›” section.
- **Sorting:** Manual (default), Start date, Due date, Created on, Last modified on, Completed on, Name, Project or any custom field, ascending or descending. Empty values always sort last.
- **Filtering:** see the Filter popover (section 3.3). Completed tasks are hidden by default.

### 4.6 Sections are options

When grouped by Project or a single-select field (only then), a section is a project or an option:

- “+ Add section” adds an option (with the next colour) or a project.
- Double-clicking a section title renames it, and every task follows.
- The section’s ⋯ menu: Rename… and Delete section… (asks first; the tasks move to “No ‹field›”).
- Dragging section headers (List) or column headers (Board) reorders the options.

Other groupings show the values the tasks have and offer no section editing.

### 4.7 Drag and drop

- Pressing a row and moving it more than 3 pt starts a drag. Drop it within a section to reorder, or in another section to change the grouped value.
- An accent insertion line, 2 pt with a dot at its start, marks where the row will land. It shows only where the drop would change something.
- Reordering is refused under any sort but Manual (changing section still works). A drop that changes nothing is refused and the row slides back.

### 4.8 Search

The toolbar's search field narrows every view (List, Board and Workload) to the tasks whose **title** contains the typed text, as it is typed. It ignores case and accents, folded the same way as the agents' search (“zolw” finds “Żółw”); leading and trailing spaces are ignored. It works together with Filter and the project switcher, and is not saved: it is empty when the app starts.

- **/** (with no text being edited) puts the focus in it.
- **Return** keeps the search and leaves the field, so ↑ ↓ then walk the matches.
- **Esc** or the **×** inside the field clears it and leaves the field.
- While a search is on, sections, board columns and workload groups without a match are hidden; adding and moving tasks still use every section.

CLI and MCP search (`list_tasks` with `query`) is wider: it matches the ID, title, description, comments and field values, and every word must match.

## 5. Board view

The board shows one column per section of the grouping, with tasks as cards. It always groups; with grouping off it groups by Status.

### 5.1 Columns

- One column per section (section 4.5), plus “No ‹field›” when some tasks lack a value. Columns and their cards are built lazily as they scroll into view.
- **Size:** 290 pt wide with 10 pt padding, 16 pt between columns, 16 pt around the board. The column panel uses the column colour; while a card is dragged over it, a light accent tint.
- **Header (28 pt):** the title (14 pt semibold, one line), the count and summed hours (“To do 2 · 6h”, 12.5 pt grey), then the section menu ⋯. Double-click renames (when sections are editable); dragging the header reorders columns.
- **Body:** the cards 8 pt apart, then “+ Add task” (12.5 pt grey), which opens a new card at the bottom with its title focused. The toolbar’s Add task opens it at the top of the first column and scrolls to it.
- **+ Add section** follows the last column when sections are editable.

### 5.2 Card

Each card is one AppKit view, 270 pt wide, as tall as its content:

| Part | Layout and look |
| --- | --- |
| Card | 12 pt padding, 8 pt corners, 1 pt hairline border, white, no shadow |
| Top line | Completion circle (16 pt) at 12,12; title 24 pt to its right, 13 pt, wraps to at most 3 lines |
| Chips | 9 pt below the title, indented with the title, rows 5 pt apart. Each chip at its natural width, 5 pt apart, as many to a row as fit; the next one that does not fit starts a new row, and a chip wider than the row has it to itself, cut with “…” |
| Footer | 9 pt below the chips, 18 pt high: due date or range (12 pt) on the left; on the right the hours badge (the hours field’s value as it shows, “6h”, while its column is shown), an amber hourglass if blocked, and the comment count with a speech bubble |
| Hours badge | Grey capsule, 11 pt medium dark text, 6 pt side padding |
| Selected | Light accent fill and a 1.5 pt accent outline |
| Completed | Whole card at 75 %; green circle; greyed title; faded chips |

- A card with no date, hours, blocker or comment has no footer.
- **Due colour:** rose when due today or overdue on an open task; grey on a completed task; dark otherwise.
- **Which chips:** Options → “Show on cards” picks from the list’s columns: project, each custom field, Blocked by, Blocking and the three stamps. Select values use their option colour; the project its own; everything else is a grey chip (numbers with their prefix and suffix). Blocked by, Blocking and the three stamps show an icon in place of their name, then the value: hourglass + “DD-3, DD-5” (Blocked by), raised hand (Blocking), calendar with + (Created on), pencil (Last modified on), check circle (Completed on); the icon is 10 pt in the chip’s ink, 15 pt of the chip’s width, and hovering the chip shows the name and value (“Created on 06.01.2027”). The value the board is grouped by is not repeated, and a field the card’s project does not use has no chip. Due date and the hours field go in the footer.
- **Mouse:** the circle completes or reopens (turns green under the pointer); anything else opens the task. Pointing-hand cursor. Tooltips: the circle’s action, “Blocked” on the hourglass, the name and value on an icon chip.
- **Options changes show at once:** ticking or unticking a column in Options redraws the cards already on screen (the card is told the view settings, fields, work settings and projects it is drawn from, so a change to any of them reaches it).

### 5.3 Dragging

- A card drags after 3 pt. Dropped on another card it goes before that card; dropped on a column’s empty area it goes last.
- Moving to another column changes the grouped value.
- While dragging, a 3 pt accent line shows where the card will land, only where the drop would change something. A refused drop slides back.
- Column headers drag to reorder sections (when sections are editable).

## 6. Workload view

The workload shows planned hours per day against daily capacity on an endless timeline, with each task as a bar the user drags to reschedule. It is for a single user: there are no people rows.

### 6.1 Layout

| Area | Size | Content |
| --- | --- | --- |
| Left label column | 210 pt | “Total ‹hours field›”, such as “Total Estimate” (“Total Hours” with none; 13 pt semibold) over “8 h capacity” (11 pt grey); then each group’s title (13 pt semibold) with a collapse triangle |
| Timeline header | 58 pt | Month row (24 pt, 12 pt medium) over the day numbers (34 pt) |
| Total row | 130 pt | Daily totals and the load chart |
| Group row | 52 pt | The group’s own load strip (only when grouped) |
| Lanes | 36 pt per lane + 12 pt | The group’s bars |
| Unscheduled tray | bottom | Collapsible, see 6.7 |

The timeline starts on the Monday before this week, so the recent past stays in view.

### 6.2 Navigation and zoom

| Zoom | Day width | ‹ › moves |
| --- | --- | --- |
| Days (large), default | 64 pt | 7 days |
| Days (small) | 40 pt | 14 days |
| Weeks | 18 pt | 28 days |
| Months | 7 pt | 91 days |

- **‹ Today ›** sits in the toolbar; Today jumps back to the start week. The zoom menu (magnifier icon) shows the current zoom.
- The timeline has no ends. Scrolling sideways (trackpad, or shift and the wheel) moves through days in either direction with native momentum. It is drawn a screenful wider than the window on each side; past three quarters of that margin the start date moves by whole days and the view is put back by the same amount, so nothing jumps.

### 6.3 Header

- The month row names each month (“January 2027”); a month that began off screen keeps its name 8 pt from the visible left edge until 120 pt before its end.
- Day numbers show every day when a day is at least 16 pt wide, otherwise only Mondays. Today’s number is bold over a 5 pt accent dot.
- Weekend and day-off columns are shaded; today’s column is tinted with a 1.5 pt accent line down the whole view. Column lines are 1 pt grid lines.

### 6.4 Total row and load chart

- Each day shows its planned hours (12 pt semibold, at most one decimal, blank when 0) above a stepped area.
- The chart’s height covers the larger of the busiest day and 1.25 × capacity. A dashed line marks capacity.
- Each step has a 1.5 pt top line and a fill at 85 % (100 % while hovered):

| Load | Rule | Line | Fill |
| --- | --- | --- | --- |
| Free | 0 h | border grey | none |
| Light | up to 80 % of capacity | mint ink | mint |
| Full | 80–100 % | butter ink | butter |
| Over | above capacity | danger rose | rose |

- **Hover card** on a day of the total row: the date (13 pt semibold); the hours (labelled with the hours field’s name) broken down by project, each with a 9 pt project-colour square; Capacity; Available capacity (red when negative).
- With grouping on, each group row draws the same stepped area for its own tasks, without numbers or hover.

### 6.5 Hours per day

- A task’s hours are the value of the hours field (Settings › Capacity › “Hours come from”, Estimate at first). A range’s hours are spread evenly over its working days. A range with no working day at all (a weekend job) spreads over all its days.
- A single due date puts all its hours on that day.
- A task with no hours counts 0 h but is still drawn.
- Capacity is the hours per working day; non-working days and days off have 0.
- Filters apply. Completed tasks follow Options → “Show completed tasks” (on by default).

### 6.6 Bars

All of a group’s bars are drawn and handled by one AppKit view.

- **Geometry:** a bar covers its days exactly (day width × days − 4 pt, at least 8 pt), 28 pt high, centred in a 36 pt lane. Bars are packed into the fewest lanes with no overlap. A single-date pill reserves at least 154 pt in its lane so its label fits.
- **Look:** pastel fill in the bar’s colour with a 1 pt border of its ink at 35 %; 6 pt corners. Open: 1.5 pt accent outline. Completed: the whole bar at 45 %, with a ✓ and struck-through title.
- **Label:** an hours badge (11 pt semibold in a white 70 % box, “–” when none), a tick when done, the title (12 pt medium) and, under a single date, “Due 06.01.2027” (10 pt grey). Inside the bar when it is at least 120 pt wide, otherwise just right of it.
- **Colour by** (Options): Project (default), any single-select field, or none (neutral grey).
- **Hover:** the bar under the pointer shows grips at both ends: 8 pt strips in the bar’s border colour with two short lines. Over a grip the cursor is the left-right resize arrows.
- **Click** opens the task. **Right-click:** Open details, Clear dates.
- **Move:** drag a bar more than 3 pt. It keeps its length; the day column under its left end is highlighted from the header down. Near the left or right edge (60 pt) the timeline scrolls, up to 16 pt per frame, faster closer to the edge. On release it moves by whole days; a start that lands on a non-working day moves on to the next working day unless ⌥ is held.
- **Resize:** drag a grip more than 2 pt to move that end by whole days; the ends never cross. Dragging a grip of a single date makes it a range.
- **To the tray:** releasing a bar over the Unscheduled tray clears its dates.

### 6.7 Unscheduled tray

- A collapsible bar at the bottom: ▾/▸, “Unscheduled (N)” (13 pt semibold) and “Drag a task onto a day to schedule it” (11 pt grey).
- Open, it lists the open tasks with no dates as chips (hours 11 pt semibold, title 12 pt).
- Dragging a chip onto a day gives the task that due date.

## 7. Task detail panel

The panel shows and edits everything about one task. It opens on the right when a task is selected (section 3.1 gives its width) and closes with Esc or its close button. Its scrolling body is built lazily.

### 7.1 Top bar

Fixed at the top, 16 pt side padding, 10 pt vertical:

| Control | Behaviour |
| --- | --- |
| ✓ Mark complete | Outline button; when complete it reads “✓ Completed” with a green fill. Toggles completion |
| ID chip | “DD-12”, 11.5 pt mono medium, grey on a badge background |
| Link icon | Copies “DD-12”; the icon turns into a green tick for a second |
| ⋯ | Duplicate task (a full copy titled “Copy of …”), Create follow-up (the same copy titled “Followup on: …”, blocked by the original), Copy task ID, Delete task… (asks first) |
| ⇥ | Close details (Esc) |

### 7.2 Body

In order, 20 pt side padding:

1. **Title:** 21 pt semibold, edited in place, wrapping as it is typed. Return saves; pasted line breaks become spaces. A task just created from the UI opens with its title focused.
2. **Property rows** (label column 110 pt, 12.5 pt grey; values 13 pt):
   - **Due date:** a dashed calendar with “No due date”, or the date or range, followed by × (Clear dates). Click opens the date picker.
   - **Dependencies:** see 7.3.
   - **Projects:** a colour square and the project name with a menu (No project, then every project with ✓); “+ Add to projects” when none.
   - **Fields:** a bordered two-column table: every custom field the task’s project uses, each with its type icon and name, and its value edited as in the list (section 4.3). Empty values show “–”.
3. **Description:** a “Description” heading (13 pt semibold), then a text area (90 pt) with the placeholder “What is this task about?”. It shows a border while focused and saves when it loses focus or another task is picked. Formatted as it is typed (7.5); URLs and task IDs are clickable.
4. **Activity feed:** see 7.4.
5. **Comment composer:** pinned to the panel’s bottom, see 7.4.

### 7.3 Dependencies

- Each link is a row: a direction menu (“⌛ Blocked by ˅” in amber or “⊖ Blocking ˅” in rose; the menu flips it), a task chip with the other task’s circle and title (click to swap the task or open it), and × to remove.
- **Add dependency** opens in place: the direction menu set to Blocked by, a focused “Find a task” field, and the matching tasks (circle, title, project in grey, ID at the right) in a white card floating just under the field, over the rows below (they do not move). Return takes the first match; Esc or × cancels. “No matching tasks” when none.
- The list leaves out the task itself and any task that would make a loop. Typing an ID (“DD-5”, “dd-05”, “#5”, “5”) puts that task first.

### 7.4 Activity and comments

- **Tabs:** Comments | All activity on the left; on the right a Newest/Oldest toggle (newest first by default). A hairline under them. Empty: “No comments yet.” / “No activity yet.”
- **Comment:** a soft rounded card with the time over the text (13 pt), formatted like the description (7.5); a click on a checkbox ticks it and saves the comment. An agent’s comment carries a small “AI” or “CLI” tag (10.5 pt semibold); the user’s own has none. Right-click: Edit comment, Delete comment. Editing shows a text area with “Click away to save · Esc to cancel”.
- **Activity line:** one grey line (12 pt), “You changed Status to Done”, then “· 4h ago” (11 pt, lighter).
- **Times:** Just now; 5m ago; 4h ago; 3d ago; DD.MM.YYYY after 7 days.
- Task IDs (“DD-2”) in comments and activity are links that open that task.
- **Composer:** “Add a comment” in a text area (18 pt tall, 64 pt while focused or filled). A “Comment” button appears while focused, disabled when empty. ⌘Return or Comment posts. Leaving does not post.


### 7.5 Formatted text

The description and comments are stored as Markdown, so the CLI, agents and search read plain text, and shown formatted in the same way when editing and when reading.

- **Lines:** each line is a paragraph. A line may start with `- ` (bullet), `1. ` (numbered, counted from 1 in each run), `- [ ] ` / `- [x] ` (checkbox), `# ` / `## ` (headings, 17 and 15 pt semibold) or `> ` (quote: grey, with a 3 pt bar). Lists, checkboxes and quotes are indented 22 pt with their marker drawn in the indent; a ticked item is grey and struck through.
- **Inline:** `**bold**`, `*italic*`, `~~strikethrough~~`, `` `code` `` (monospaced on a grey tint) and `[text](url)`. A link’s formatting is written outside its brackets. Web and mail addresses and task IDs become links by themselves and are stored as typed.
- **Keys:** ⌘B bold, ⌘I italic, ⌘U strikethrough, ⌘E code, ⌘K link. Pasting an address over selected text links it; pasted Markdown comes in formatted.
- **Links:** ⌘K or the toolbar’s link icon always opens the link card under the text (it never links by itself): an address field and, for an existing link, ↗ (open) and × (unlink). It works on the link the caret or selection is in, or else the selection; the icon is greyed when there is neither, and tinted in a link. The field starts with the link’s address, or for a new link the copied address (or the selected text when it is one). Return applies (“example.com” is taken as https); Return on an empty field unlinks; Esc or a click elsewhere cancels. Links are underlined in the accent ink. Not editing, a click on a link opens it (pointing hand); while editing, a click puts the caret in it so its text can be edited, and ⌘-click opens it.
- **Typing:** `- `, `* `, `1. `, `[] `, `# `, `## ` and `> ` at a line’s start turn it into that block. Return continues a list (an open checkbox after a ticked one, plain text after a heading); Return on an empty item, or Backspace at the start of an item, makes the line plain.
- **Checkboxes:** a click on one ticks or unticks it, also when not editing; that saves at once.
- **Toolbar:** while editing, a row of icons sits just above the text, left-aligned over a hairline, and one outline takes in both the row and the text box; the row covers what is above the box (the “Description” heading), so the text never moves. Icons: bold, italic, strikethrough, code, link | heading, bulleted list, numbered list, checklist, quote. The ones that apply to the caret or the whole selection are tinted; the link icon is greyed when there is nothing to link. A click on it keeps the text in editing. It goes when editing ends.
- Plain text from before stays as it was; a line that merely looks like a marker is written with a backslash (`\- `) once edited.

## 8. Inputs and controls

Every control in the app comes from one shared set of components (`Inputs.swift`, `Components.swift`, `Menus.swift`, `RichText.swift`); no view uses a raw system menu, context menu, alert, picker, text field or text editor. All of them behave the same way. Only the macOS menu bar (Daily Do!, Edit, Task, View, Window) and the menu bar item’s menu stay native.

### 8.1 Behaviour rules

- **Text inputs:** Return saves. Leaving the input (Tab, or a click anywhere else) also saves. Esc cancels and puts back the text from before. The one exception: a new comment posts only with ⌘Return or Comment.
- **Popovers and in-window sheets** close on Esc or a click outside.
- **Every clickable thing** (buttons, menus, chips, task ID links, date fields, list rows, board cards) shows the pointing-hand cursor. Workload bars keep the arrow; their grips show the resize arrows.
- **Pressed** buttons dim to 70 %.
- **Menus** are the app’s own (section 8.4), built when they open, so they always show the current state; the current choice has a ✓.
- **Questions before deleting** (task, section, view, field, project) are the app’s own card (section 8.4), never a system alert.

### 8.2 Components

| Component | Look | Used for |
| --- | --- | --- |
| Toolbar button | 12.5 pt; 9 × 5 pt padding; 6 pt corners; hover fill on hover; accent-soft fill and accent ink, semibold, when active | Toolbar, tabs, menu buttons |
| Clearable pill | Accent-soft rounded pill around the button, with a 9 pt bold × | Active Filter, Sort, Group |
| Outline button | 12.5 pt medium; 10 × 5 pt; white with a border; 6 pt corners. “Filled”: mint with mint-ink text and border | Add task, Cancel, Mark complete / Completed |
| Primary button | 12.5 pt semibold, white text on accent; 12 × 5 pt; 6 pt corners | Save, Comment |
| Icon button | 24 × 24 pt, 13 pt grey icon, 6 pt corners. Copy buttons turn into a green tick for 1 s | Close, clear, ⋯, arrows |
| Segmented choice | A row of toolbar-style tabs, the chosen one tinted | View tabs, Comments / All activity, Hide / Last 7 days / All |
| Check box | 14 pt square, 4 pt corners; accent with a white 9 pt bold tick when on, white with a circle-grey border when off | Filters, column toggles |
| Tab toggle | A toolbar tab that is tinted when on | Working days |
| Colour swatches | 16 pt circles of the 7 option pastels with an ink ring (2 pt on the chosen one) | Option colours |
| Drop menu | A button that opens the app menu (8.4) 4 pt under its bottom-left corner | All drop-down menus |
| Right-click menu | The app menu at the pointer on a right-click or control-click; other clicks pass through | Tabs, list column headers, comments, workload bars |
| Text input | White; 8 × 5 pt padding; 6 pt corners; grey border, accent while focused. Bare form for titles and table cells | All one-line fields |
| Text area | Same frame, multi-line, grey placeholder, always light text colours | Description, comments |
| Wrapping input | A one-line value that wraps and grows as typed | Task title in the panel |
| Inline text | Text that becomes an input when clicked | Panel fields |
| Chip | 12 pt medium; 7 × 2 pt padding; 5 pt continuous corners; pastel fill with dark ink; 55 % when faded | Select values |
| Dashed icon | 24 pt circle, 1 pt dashed stroke (2.5 on, 2 off) in grey at 70 %, with a calendar | Empty dates |
| Hairline | 1 pt border-grey line | Separators |
| Panel | 10 pt continuous corners, filled | Board columns, trays |
| Card | White, 10 pt corners, border, shadow black 8 % with 8 pt blur 3 pt down | Popover cards, hover card |

### 8.3 Date picker

A 290 pt popover with 14 pt padding:

- **Two fields** at the top, Start and Due (12.5 pt), each with × to clear. The active one has a 1.5 pt accent border. Due is active by default; clicking Start makes it active, and after a start is picked Due becomes active again.
- **Month grid**, Monday first, with the month name (13 pt semibold) between ‹ ›. Weekday letters are 11 pt medium. Today is circled; the range’s two ends are filled accent circles; the days between have a light accent band; other months’ days are grey.
- **Click** a day to set the active field. If the ends would cross, the other end moves to the same day (a single date).
- **Drag** from one day to another to set the whole range, shown live. Press and release on one day is a click.
- **Clear** in the footer clears both dates.
- A date field (custom field) uses the same grid with a single date.

### 8.4 Menus and questions

**Menu:** a white card (8 pt corners, 1 pt border, soft shadow) floating over the window, 5 pt inside padding, at least 180 pt wide, 13 pt text. Each entry is 26 pt high: a 16 pt icon column (an SF Symbol in soft ink, or a 10 pt dot in a palette colour for colours and projects), the title, and a ✓ in accent ink on the current choice. **Every entry has an icon.** The entry under the pointer, or chosen with ↑ ↓, gets a lavender (accent-soft) fill with 5 pt corners; Return picks it, Esc closes. An entry that deletes is drawn in the danger red; a greyed-out entry is faint and cannot be picked. Headers are 10.5 pt semibold faint capitals; dividers are 1 pt border lines. The menu opens below its button or the pointer, moved to stay on screen (above when there is no room below). A menu taller than the room on screen scrolls, and ↑ ↓ bring the highlighted entry into view. It closes on a choice, Esc, a click anywhere else (a second click on its own button closes it rather than opening it again), another app, the window moving or resizing, or a scroll anywhere outside the menu.

**Popover:** the same floating panel holding a white card (10 pt corners, 1 pt border, soft shadow) under its button, with no system arrow or frame: the date pickers, select-field options, Filter, Options, the list’s “Show columns” and the dependency picker. It closes like a menu; a drop-down opened inside it (Options › Colour by) leaves it open. Content that grows (the date picker changing months) resizes it from its top edge; a popover taller than the room on screen scrolls.

⌘N and ⌘, do nothing while a question is open.

**Question** (“Delete ‹name›?”): the same in-window card as the name prompt (340 pt), over a dimmed backdrop: a trash mark in a rose circle, the title (16 pt semibold), what will happen (13 pt grey), then Cancel (Esc) and the action in a red primary button (Return). Over Settings it dims Settings once more, and a click beside it cancels only the question.

## 9. Visual design

The app is light-only, with warm off-white surfaces, near-black text, a greyed lavender accent and pastel chips with very dark ink. All colours are sRGB and live in `Theme.swift`; the values were measured from the design wireframes.

### 9.1 Base colours

| Token | Hex | Used for |
| --- | --- | --- |
| background | #F9F6F1 | Warm off-white: title bar, toolbar row, window background |
| surface | #FFFFFF | Rows, cards, inputs, panel, header band of the timeline |
| ink | #1F1E26 | Titles and body text |
| inkSoft | #6C6B73 | Labels, counts, inactive tabs, secondary dates, placeholders |
| inkFaint | #97969A | Completed task titles |
| circle | #A6A2B1 | Empty completion circle, unchecked box border |
| border | #E5E3E8 | Card edges, table lines, hairlines, dividers |
| accent | #8E84BF | Selected outlines, today dot and line, focus border, checked boxes, primary buttons |
| accentInk | #3D3365 | Text on lavender: active tab, active pills |
| accentSoft | #EBE5FA | Active tab, pills, selected list row, drop targets |
| danger | #BE4B48 | Overdue and due-today dates, over capacity, errors |
| dangerSoft | #FBE4E2 | Error banner |
| success | #7DC59E | Ticked completion circle, copy confirmation |
| sunken | #F3F0E9 | Weekend shading, neutral chips, uncoloured bars |
| column | #F9F6F1 | Board columns |
| muted | #F9F8F5 | Workload group rows, Unscheduled tray |
| badge | #EBE9F2 | Hours badges, task ID chip |
| badgeInk | #30303D | Text on badges |
| tableHead | #F9F9FA | List header band |
| grid | #EBEAEC | Day lines on the timeline |
| hover | #F6F4FA | Hovered rows; selected card and bar fill |
| amber | #B47B34 | Blocked hourglass, “Blocked by” |

Derived uses: today’s timeline column is accentSoft at 45 %; working days are surface, non-working days sunken. A completed card is drawn at 75 %, a completed bar at 45 %, a faded chip at 55 %.

### 9.2 Option palette (7 colours)

Single-select options use these seven, in order. A new option takes the next one.

| Slot | Name | Fill (pastel) | Mid tone (ink: lines, bar edges) | Chip text |
| --- | --- | --- | --- | --- |
| 0 | Lavender | #EAE5FB | #8E84BF | #3F3A63 |
| 1 | Mint | #D3F2E3 | #528E72 | #2C5148 |
| 2 | Peach | #FDD9CC | #C27A5A | #5E3325 |
| 3 | Sky | #D3EBF9 | #5A87AD | #23405A |
| 4 | Butter | #FDF0C4 | #AD9034 | #5B451D |
| 5 | Rose | #FAD3E3 | #A65970 | #522739 |
| 6 | Sage | #E5EDD6 | #7A9160 | #3E4A2A |
| 7+ | Neutral | sunken #F3F0E9 | – | inkSoft #6C6B73 |

- **Priority options** (as seeded): Urgent = Rose (5), High = Peach (2), Medium = Butter (4), Low = Sky (3).
- **Bars:** fill = the pastel; border = its mid tone at 35 %.
- **Load chart:** light = Mint line and fill; full = Butter; over = danger line on Rose fill; free = border line, no fill.

### 9.3 Project palette (15 colours)

Projects have their own warm pastels, apricot to seafoam. A new project takes the next one.

| # | Name | Fill | Mid tone | Chip text |
| --- | --- | --- | --- | --- |
| 0 | Apricot | #FDE2CF | #E08A5A | #6B3418 |
| 1 | Melon | #FFDCC8 | #E47D5E | #6E2E1D |
| 2 | Coral | #FCD5CC | #DD6E62 | #6A2722 |
| 3 | Blush | #FAD6DC | #D46F84 | #64283A |
| 4 | Petal | #F7D8E5 | #C76A93 | #5C2643 |
| 5 | Orchid | #EFDAEC | #AC6FA4 | #4F2A4B |
| 6 | Wisteria | #E7DFF5 | #9579C4 | #3F3363 |
| 7 | Cream | #FCF0C6 | #C9A233 | #5B481A |
| 8 | Honey | #FCE6BD | #D79A3A | #63441A |
| 9 | Marigold | #FDDEB8 | #DD8C3C | #663B17 |
| 10 | Terracotta | #F5D7C7 | #C0704E | #5A2F1F |
| 11 | Sand | #F1E5D4 | #A88864 | #4E3D2A |
| 12 | Pistachio | #E9ECCD | #939845 | #46481F |
| 13 | Fern | #DDEBD4 | #6E9A5C | #304A27 |
| 14 | Seafoam | #D5EDE5 | #4F9884 | #23463D |

The project square in the switcher and panel uses the mid tone; chips and bars use the fill with the chip text.

### 9.4 Brand

| Colour | Hex | Use |
| --- | --- | --- |
| Peach light | #FFE3D1 | DMG background gradient (bottom) |
| Coral pastel | #FF9E86 | Mark, first shape |
| Honey | #FFC978 | Mark, second shape |
| Vermilion | #F26B4E | Mark overlap, DMG arrow |
| Navy | #010222 | Wordmark “Daily Do!” |

The mark is two overlapping rounded “D” shapes (`Resources/daydo-znak.svg`). The wordmark is “Daily Do!” in the system font, bold. The README logo is `Resources/logo.png`.

### 9.5 Typography

The system font (SF Pro) throughout; task IDs and dependency IDs use the monospaced system font.

| Element | Size (pt) | Weight |
| --- | --- | --- |
| Panel title | 21 | semibold |
| Settings title | 16 | semibold |
| List section title | 16 | semibold |
| Board column title | 14 | semibold |
| Row and card titles, body, descriptions | 13 | regular |
| Group and tray titles, month name in picker | 13 | semibold |
| Toolbar, buttons, cells, labels | 12.5 | regular / medium |
| Chips, month row, due date on cards | 12 | medium / regular |
| Bar titles | 12 | medium |
| Day totals | 12 | semibold |
| Task ID chip, dependency IDs | 11.5 | medium, monospaced |
| Counts, badges, captions | 11 | regular / medium / semibold |
| Agent tag, bar subtitles | 10–10.5 | semibold / regular |

### 9.6 Spacing and shape

| Element | Value |
| --- | --- |
| List row height | 36 pt |
| List header height | 34 pt |
| Cell inner padding | 10 pt each side |
| Card | 12 pt padding, 8 pt corners, 1 pt border, no shadow |
| Board column | 290 pt wide, 10 pt padding, 16 pt gaps, 10 pt corners |
| Buttons and inputs | 6 pt corners |
| Chips | 5 pt corners |
| Popover cards | 10 pt corners, soft shadow |
| Workload lane / bar | 36 pt / 28 pt, 6 pt bar corners |

### 9.7 Icons

SF Symbols at light or regular weight: checkmark.circle (open) and checkmark.circle.fill (done), hourglass (blocked), bubble.left (comments), calendar in a dashed circle (empty date), chevron.right (open task), line.3.horizontal.decrease (Filter), arrow.up.arrow.down (Sort), rectangle.grid.1x2 (Group), slider.horizontal.3 (Options), gearshape (Settings), link (copy ID), ellipsis (⋯), arrow.right.to.line (close panel), plus (add).

## 10. Keyboard and mouse

Keys on the selected task work only while no text is being edited; while Settings or a name prompt is open, only Esc reaches the app.

### 10.1 Shortcuts

| Keys | Action |
| --- | --- |
| ⌘N | New task (at the top of the first section) |
| ⌘1 … ⌘9 | The first nine views (at first List / Board / Workload) |
| ⇧⌘H | Show or hide completed tasks |
| ⌘R | Reload from the database |
| ⌘, | Settings |
| ↑ ↓ | Select the task above or below, across sections (the first when none is selected) |
| ⌥↑ ⌥↓ | Move the selected task up or down (Manual sort only) |
| ⌘Return | Complete or reopen the selected task; in the composer, post the comment |
| Esc | Closes the newest thing first: the field editor (back to Settings), Settings or a name prompt, a popover, a new-task row, editing (text restored), then the detail panel |
| Return | Save the text being edited; in a new-task row, save and open another |
| ⌘Q twice within 2 s | Quit |
| ⌘O / ⌘W / ⌘M | Open, close, minimise the window |

### 10.2 Single-key shortcuts

One key each, no modifiers; they work only while no text is being edited and no Settings window or prompt is open. Every key can be changed or removed in **Settings › Shortcuts**: click the key cap (it turns lavender and reads “Press a key…”), press the new key; Esc cancels, and keys the app keeps (arrows, Return, Tab, Esc, anything with ⌘ ⌃ ⌥) beep and keep waiting. A key another action had moves to the new one, leaving the old one unbound (“–”). × removes a key; “Reset to defaults” puts them all back. Shift makes a key of its own (“C” is not “c”); Delete and Forward Delete are one key, shown “⌫”; the space bar shows as “Space”. The keys are saved in the database’s settings table (`shortcuts`, JSON of action → key); actions added later start with their default.

| Default | Action | Needs a selected task |
| --- | --- | --- |
| c | New task (at the top of the first section) | – |
| / | Focus the search field | – |
| j / k | Select the next / previous task | – |
| x | Complete or reopen | yes |
| ⌫ | Delete, after confirming | yes |
| e | Rename: focuses the panel’s title | yes |
| d | Opens the panel’s due date | yes |
| g | Opens the panel’s project menu under it | yes |
| m | Focuses the comment box | yes |
| y | Copies the task ID | yes |
| t | Workload only: scroll to today | – |
| ? | Opens Settings › Shortcuts | – |

Keys that edit open the editor in the task panel (shown for the selected task in every view); each press opens it again. Custom fields (Status among them) have no shortcuts.

### 10.3 Mouse

| Target | Click | Double click | Drag | Right-click | Cursor |
| --- | --- | --- | --- | --- | --- |
| List row | Open task (circle: complete; cell: edit; ID: open that task) | Edit title | Reorder or change section (> 3 pt) | – | Pointing hand |
| Column header | Sort (again: reverse) | – | Reorder; right edge resizes | Group by, Sort by, Hide | Pointing hand |
| Section header | Collapse | Rename (editable sections) | Reorder sections | – | Pointing hand |
| Board card | Open task (circle: complete) | – | Move (> 3 pt) | – | Pointing hand |
| Workload bar | Open task | – | Move (> 3 pt); grips resize (> 2 pt) | Open details, Clear dates | Arrow; resize arrows on grips |
| Tray chip | – | – | Onto a day to schedule | – | Pointing hand |
| Total row day | Hover shows the day’s card | – | – | – | Arrow |
| Backdrop of Settings | Close | – | – | – | Arrow |

Hover tints rows and shows the drag handle and ›; the completion circle turns green under the pointer. Tooltips: the circle’s action, “Blocked”, a dependency’s title, the due date, and every icon button’s name.

## 11. Agent interface: MCP and CLI

The same executable is the app, an MCP server and a command-line tool, and all three share the database. MCP can do everything the window can: every change the window makes is one Store method, and every Store method has an MCP tool. A test (`AgentTests.parity`) fails when a Store method has no tool or a UI file opens its own transaction.

### 11.1 Running it

| Command | What it does |
| --- | --- |
| `DayDo` | Starts the app |
| `DayDo mcp` | MCP server over stdin/stdout (JSON-RPC), for Claude Code, Claude Desktop, Codex, Antigravity |
| `DayDo tools` | Lists every tool and its arguments (\* = required) |
| `DayDo <tool or shortcut> [key=value…]` | Runs one tool and prints pretty JSON; exit code 1 and “daydo: ‹error›” on failure |
| `DayDo help` | Usage |

- **MCP:** supports protocol versions 2025-06-18, 2025-03-26 and 2024-11-05; methods `initialize`, `ping`, `tools/list`, `tools/call`. Server name “daydo” with the app version. The initialize result carries instructions that explain the model (Status vs completed, dates, IDs).
- **CLI arguments:** `key=value` words. Objects, arrays, quoted strings, true, false and null are read as JSON; anything else is text. One bare word fills the tool’s main argument (`DayDo show DD-4`).
- **CLI shortcuts:** list, search → list\_tasks; add → create\_task; show → get\_task; update; delete; comment → add\_comment; link; unlink; projects; fields; history → get\_activity; settings → get\_settings; project → create\_project; duplicate; followup.
- **Authors:** MCP changes are recorded as “AI”, CLI changes as “CLI”.
- Task IDs are accepted as `DD-4`, `dd-04`, `#4` or `4`; dates as YYYY-MM-DD.

### 11.2 Tools

| Tool | Arguments (\* = required) | Does |
| --- | --- | --- |
| list\_tasks | query, project, completed, blocked, fields, due\_after, due\_before, sort, limit (default 50) | Lists or searches tasks; every filter must match. Search covers ID, title, description, project, field values and comments, ignoring case and accents |
| get\_task | id\* | One task with comments, relations and the latest 20 activity entries |
| create\_task | title\*, description, completed, project, start\_date, due\_date, fields, after | Creates a task; fields its project uses and that have a default get it. The retired arguments `priority` and `estimate_hours` are refused with a message pointing to fields={"Priority": …} / {"Estimate": …} |
| update\_task | id\*, and any of the create properties | Changes only what is given; null clears |
| create\_tasks | titles\* (a list, or one text with a title per line; blanks skipped), plus shared properties | Several tasks in order, like pasting lines |
| duplicate\_task | id\* | Copy titled “Copy of …” right after it |
| follow\_up\_task | id\* | Copy titled “Followup on: …”, blocked by the original |
| delete\_task | id\* | Deletes with comments and links |
| add\_comment | id\*, body\*, author (default ai) | Adds a comment |
| edit\_comment | comment\_id\*, body\* | Replaces a comment’s text |
| delete\_comment | comment\_id\* | Deletes a comment |
| get\_activity | id\*, limit | The task’s history, oldest first |
| link\_tasks | blocker\*, blocked\* | blocker blocks blocked (no self-links, no loops) |
| unlink\_tasks | blocker\*, blocked\* | Removes the link |
| workload | from, to, include\_completed | Planned hours per day (default today + 13 days) with capacity, available and a per-project breakdown |
| get\_settings | – | Capacity hours, working weekdays, days off, hours\_field (the number field the workload adds up, or null) |
| set\_settings | capacity\_hours (0–24), working\_days (\[“mon”,…\]), days\_off, hours\_field (a number field’s name; null for none) | Changes only what is given |
| list\_projects | – | Projects with colour and open and total counts |
| create\_project | name\*, color (0–14) | Creates a project |
| update\_project | name\*, new\_name, color | Renames or recolours |
| rename\_project | name\*, new\_name\* | Renames (alias) |
| delete\_project | name\* | Deletes; tasks stay without a project |
| list\_fields | – | Fields with type, options (with colours), default, prefix and suffix (numbers, when set) and projects (when not every project) |
| create\_field | name\*, type\* (text, number, select, date), options (names or {name, color}), default, prefix, suffix, projects (names) | Adds a field |
| update\_field | name\*, new\_name, options (full list, in order), default, rename\_option\_from + rename\_option\_to, prefix, suffix (“” removes), projects (null: every project) | Renames, reorders or recolours options, sets the default, prefix, suffix and projects; tasks follow a renamed option |
| delete\_option | name\*, option\* | Removes an option; tasks lose that value |
| delete\_field | name\* | Deletes a field and its values |

**Sort values** for list\_tasks: position (default, the manual order), due, updated, created, start, completed, name, project.

### 11.3 Examples

```
DayDo add "Write report" due_date=2027-01-15 'fields={"Priority":"High","Estimate":"3"}'
DayDo update DD-4 'fields={"Status":"In progress"}'
DayDo search invoice
DayDo link blocker=DD-2 blocked=DD-4
DayDo workload from=2027-01-04 to=2027-01-10
```

## 12. Performance

On macOS 12, SwiftUI makes a real AppKit view for almost every text, shape and click area, and rebuilds its tables of clickable things on every scroll step. The cost of a screen is therefore the number of interactive views on it, and the architecture keeps that number small.

### 12.1 Rules

- **Draw rows, cards and bars; don’t build them.** A list row (`TaskRowView`), a board card (`TaskCardView`) and a workload group’s bars (`BarLanesView`) are each one AppKit view that draws its content and handles its own clicks, drags, hover, cursor and tooltips. SwiftUI adds an editor only when a click asks for one. These views take the mouse only over their items, so drops and scrolling reach what is underneath.
- **Make only what can be seen.** List rows and board columns and cards are lazy.
- **No invisible views.** Hover-only or drag-only pieces are left out, not drawn at zero opacity.
- **Scroll natively.** The workload timeline is a real scroll view; day numbers and totals are drawn in one `Canvas`.
- **Keep the selection apart.** The open task lives in its own small object (`Selection`); a click redraws only the panel and the rows, cards and bars whose “selected” changed.
- **Build the panel lazily.** Comments and activity below the fold are made only when scrolled to.
- **Work out shared values once.** List columns, workload groups and totals, and parsed dates are cached.
- **Tried and dropped:** keeping hidden views alive (switching got slower, edits about 3× slower); hosting the panel separately (no gain); an optimised build (no gain; the time is inside SwiftUI).

### 12.2 Targets

Measured off-screen on 86 real tasks, 1440 × 900, debug build:

| Measure | Target |
| --- | --- |
| List scroll, trackpad step (4 pt) | ≤ 4 ms |
| List scroll, row-sized step (40 pt) | ≤ 7 ms |
| List jump of 2000 pt | ≤ 20 ms |
| Switch to List | ≤ 110 ms |
| Switch to Board | ≤ 135 ms |
| Switch to Workload | ≤ 130 ms |
| Editing a number field with the list shown | ≤ 60 ms |
| Workload drop-column change while dragging | ≤ 40 ms |

The first SwiftUI window in a process has a one-time warm-up of about 1.2 s.

## 13. Build, packaging, release and testing

The app builds with plain `swiftc` scripts (no Xcode project) into a universal, ad-hoc signed bundle for macOS 12.7.6 and later. Current version: 0.5.0.

### 13.1 Bundle

| Setting | Value |
| --- | --- |
| Display name | Daily Do! |
| Executable, data folder | DayDo |
| Bundle ID | com.unamatasanatarai.daydo |
| Minimum macOS | 12.7.6 (LSMinimumSystemVersion and the binary’s minos) |
| Architectures | arm64 + x86\_64 for release; the host only for development |
| Signing | Ad-hoc (`-`) unless an identity is set |
| Dock icon | Shown (LSUIElement false), plus the menu bar item |
| Version | `VERSION` (semver); `BUILD_NUMBER` goes up by one on every build |
| Resources in the bundle | AppIcon.icns, AppIcon.png, VERSION, BUILD\_NUMBER, en.lproj only |

### 13.2 Commands

| Command | Does |
| --- | --- |
| `make build` | Release bundle in `build/Daily Do!.app` (`ARCHS="arm64 x86_64"` for universal) |
| `make debug` | Fast single-architecture debug build (-Onone) |
| `make run` | Kill the running app, debug build, launch |
| `make test` | Native Swift test suite |
| `make coverage` | Tests with coverage (`build/coverage/export.json`) |
| `make dmg` | Styled DMG `DayDo-‹version›.dmg` |
| `crap check` | Quality gate: every function’s CRAP score must be ≤ 6 against the baseline (`--recompute` reruns coverage; `crap baseline` records it) |
| `ggrel` | Release |

### 13.3 DMG

Volume name “Daily Do!”, with the app icon as volume icon. The window is 768 × 512 pt, icon view, 100 pt icons: the app at (200, 304) and an Applications link at (568, 304). The background (`Resources/dmg_background.png` and `@2x`, 768 × 512 at 72 dpi and 1536 × 1024 at 144 dpi, combined into one HiDPI TIFF) shows the mark and “Daily Do!” with Offline, Private and MCP Connector pills, and two rounded boxes for the icons joined by a coral arrow, over a pastel gradient with faint cards at the edges.

### 13.4 Done means

A change is done when:

- `make test` passes and the tests never open a window on screen or a Finder window (UI checks render off-screen).
- `crap check --recompute` reports nothing new or worse.
- A universal build passes `lipo -info` (x86\_64 arm64) and `vtool -show-build` (minos 12.7.6).
- UI changes match this spec.
- Commits go straight to master with a detailed message, and each feature or fix comes with a suggested semver bump.

### 13.5 Tests

The test runner is a custom executable (`RunSwiftTests`) with suites for the store, data migrations, the model, the UI (rendered off-screen), the agent tools and the app. `AgentTests.parity` keeps MCP and the app in step (section 11).
