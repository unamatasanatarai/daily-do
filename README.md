# Daily Do!

<p align="center">
  <img src="Resources/logo.png" width="420" alt="Daily Do! logo" />
</p>

An offline, single-user task list for macOS that your AI assistant can drive. Think Asana, but local and simple:
one SQLite file on your Mac, no account, no sync.

The full product and technical specification, colours included, is in [SPEC.md](SPEC.md).

## Screenshots

![List view: tasks in collapsible project sections, with priority, status and custom-field chips](Resources/screenshots/list.png)

| Board | Workload |
|---|---|
| ![Board view: one column per status, cards with chips, dates and estimates](Resources/screenshots/board.png) | ![Workload view: hours per day against capacity, with draggable bars](Resources/screenshots/workload.png) |

![Task panel: dates, dependencies, project, custom fields, description and comments](Resources/screenshots/task.png)

## The app

A light, pastel window modelled on Asana: one top row with the three tabs, the toolbar, a project switcher (all
projects, or one) and a settings cog, and a detail panel beside the view (over it on a narrow window). Settings (⌘,) hold everything you set up
once: projects (add, rename, recolour from 15 warm pastels, delete), fields (add, edit options and colours, delete) and capacity
(hours per day, working days, days off).

- **List**: a table with Name, Due date, Project and one column per custom field (Status, Priority and Estimate come seeded);
  pick the ones to show from the "+" after the last column (only Name is required), including the read-only
  Blocked by, Blocking, Created on, Last modified on and Completed on. A click on a title opens the task, a double
  click renames it. Paste several lines into a new task row to add one task per line. Every cell
  is edited in place (dropdowns for select fields, a month-grid date picker for dates and ranges). Columns resize,
  reorder by dragging their header, and hide from *Options*. Click a column title to sort by it (again to reverse);
right-click it to group, sort or hide. Rows sit in collapsible sections
  (the options of the grouped field, or projects); drag rows between sections and sections to reorder them.
  *Add task* rows let you type one task after another.
- **Board**: one column per section, with task count and hours. Cards show field chips, the due date,
  an hours badge, an hourglass when blocked and the comment count. Drag cards and columns; *Add section* at the end.
- **Workload**: a timeline without ends (Days large/small, Weeks, Months; ‹ Today ›; scroll sideways for as
  long as you like, and drag a bar to an edge to carry it further). The *Total Estimate* row charts hours per
  day against capacity (mint, then butter from 80 %, rose above 100 %); hover a day for hours by project and what is
  left. Each group has its own chart and lanes of bars. Drag a bar to move it (it skips to the next working day;
  hold ⌥ to land anywhere), drag either end to resize it, drag a task from *Unscheduled* onto a day, or a bar back
  to the tray. *Options* sets the colour, whether completed tasks count, hours per day, working days and days off.
- **Detail panel**: Mark complete, the task ID, copy, duplicate, create a follow-up (a copy titled "Followup on: …",
  blocked by the original), delete and close; then the title, due date,
  dependencies (each row's "Blocked by ˅ / Blocking ˅" flips its direction and its task chip swaps the task; loops
  are refused and leave the old dependency in place), project, the fields table, description, and Comments or All
  activity (every change, by you, the AI or the CLI) with a comment box (⌘Return posts). Task IDs there link to
  their task. The description and comments are formatted as you type (stored as Markdown): ⌘B ⌘I ⌘U ⌘E ⌘K, "- ",
  "1. ", "[] ", "# " and "> " at a line's start, a click ticks a checkbox, and selecting text shows a bar of icons.

Board cards show the fields ticked in *Options*; the list picks its columns with "+".
Dates are always shown and typed as DD.MM.YYYY. Filter, Sort and Group are in every view; when one is on it shows
as a tinted pill with its own ×.

*Filter* (completed: hide / last 7 days / all; due dates; blocked only; field values), *Sort* (manual, start, due,
created, modified, completed, name, project or any field; click again to reverse) and *Groups*
belong to the view, per project. A changed view gets a dot on its tab and a *Save* button; its ˅ has *Save as new
view…*. Add as many Lists, Boards and Workloads as you like with "+" after the tabs; drag a tab to reorder; right-click a tab to rename it,
move it left or right, or remove it (the last one of each kind stays). *Search* (press /) sits left of Filter: as you type, every view narrows to the tasks whose title contains it (case and accents ignored), and sections without a match step aside; Return keeps it, Esc or × clears it. Changes made by your AI assistant appear within a second.

Single keys work while you are not typing, and each one can be changed (or removed) in **Settings › Shortcuts**.
Keys that open an editor act on the selected task, in its panel. Custom fields have no shortcuts.

| Key | Action | | Key | Action |
|---|---|---|---|---|
| c | New task | | d | Due date |
| / | Search task titles | | g | Project |
| j / k | Next / previous task | | m | Comment |
| x | Complete or reopen | | y | Copy task ID |
| Delete | Delete (asks first) | | t | Workload: go to today |
| e | Rename | | ? | Show the shortcuts |

The fixed keys:

| Shortcut | Action |
|---|---|
| ⌘N | New task at the top |
| ⌘1 … ⌘9 | The first nine views (at first List / Board / Workload) |
| ↑ / ↓ | Select the previous or next task |
| ⌥↑ / ⌥↓ | Move the selected task up or down (manual sort) |
| ⌘Return | Complete the selected task |
| Esc | Close Settings or a prompt (or click the dimmed backdrop), the new task row, or the panel |
| ⇧⌘H | Show or hide completed tasks |
| ⌘, | Settings |
| ⌘R | Reload |

## What a task has

| Property | Notes |
|---|---|
| ID | `DD-12`. Everywhere also accepts `12` or `dd-12` |
| Title, description | The description is Markdown (lists, checkboxes, headings, quotes, bold, italic, strike, code, links) |
| Completed | Open or complete, like Asana. **Not** tied to Status |
| Project | One per task; created on first use |
| Due date | One `due_date`, or a range from `start_date` to `due_date` |
| Custom fields | Your own fields of type text, number, select or date. Three come seeded: **Status** (*To do, In progress, Waiting, Done*), **Priority** (*Urgent, High, Medium, Low*) and **Estimate** (hours, shown as "6h"); rename, reorder, delete or add freely. The workload adds up Estimate, spread evenly over each task's date range (Settings › Capacity can pick another number field). Number fields can show a prefix or suffix (£12, $12, 12 zł). Each field is used in every project, or only in the projects you pick |
| Blocks / blocked by | "DD-2 blocks DD-4". A task is *blocked* while any task blocking it is still open. Cycles are refused |
| Comments | Each one records who wrote it: you, the AI or the CLI |

Search (CLI and MCP) matches every word anywhere in the ID, title, description, project, field values and comments, ignoring case
and accents (`zolw` finds `Żółw`). A word written as a task ID (`DD-5`, `dd-05`, `#5`) finds that task.

## Let an AI assistant use it (MCP)

`DayDo mcp` is a [Model Context Protocol](https://modelcontextprotocol.io) server. Your assistant starts it and gets
27 tools: `list_tasks`, `get_task`, `create_task`, `create_tasks`, `update_task`, `duplicate_task`, `follow_up_task`,
`delete_task`, `add_comment`, `edit_comment`,
`delete_comment`, `get_activity`, `link_tasks`, `unlink_tasks`, `list_projects`, `create_project`, `update_project`,
`rename_project`, `delete_project`, `workload`, `get_settings`, `set_settings`, `list_fields`, `create_field`,
`update_field`, `delete_option` and `delete_field`. Anything you can do in the window, the assistant can do too.

The examples assume the app is in `/Applications`. The bundle is `Daily Do!.app`; the program inside it, the
command and the data folder keep the plain name `DayDo`.

**Claude Code**

```sh
claude mcp add daydo --scope user -- '/Applications/Daily Do!.app/Contents/MacOS/DayDo' mcp
```

**Claude Desktop**: Settings → Developer → Edit Config (`~/Library/Application Support/Claude/claude_desktop_config.json`), then restart Claude:

```json
{
  "mcpServers": {
    "daydo": { "command": "/Applications/Daily Do!.app/Contents/MacOS/DayDo", "args": ["mcp"] }
  }
}
```

**Codex**: `~/.codex/config.toml`

```toml
[mcp_servers.daydo]
command = "/Applications/Daily Do!.app/Contents/MacOS/DayDo"
args = ["mcp"]
```

**Antigravity**: Agent panel → `…` → MCP Servers → Manage MCP Servers → View raw config, and add the same
`"daydo"` entry as for Claude Desktop under `"mcpServers"`.

Then just ask: *"What's due this week?"*, *"Add 'Renew passport' for next Friday, 2 hours, high priority"*,
*"Move DD-7 to In progress"*, *"Which tasks are blocked and by what?"*, *"How heavy is my next week?"*

## Command line

The same tools work from a shell, which also suits agents that prefer commands to MCP:

```sh
sudo ln -s '/Applications/Daily Do!.app/Contents/MacOS/DayDo' /usr/local/bin/daydo

daydo add "Write report" start_date=2027-01-11 due_date=2027-01-15 project=Work 'fields={"Priority":"High","Estimate":"10"}'
daydo update DD-4 'fields={"Status":"In progress"}'
daydo search invoice
daydo link blocker=DD-2 blocked=DD-4
daydo workload from=2027-01-11 to=2027-01-17
daydo tools          # every tool and its arguments
```

Output is JSON. `key=null` clears a value; objects and arrays are JSON (`'options=["A","B"]'` or `options=A,B`).

## Data

Everything lives in `~/Library/Application Support/DayDo/daydo.sqlite` (set `DAYDO_DB` to use another file).
SQLite was chosen over a JSON file because the app and the AI write at the same time: SQLite keeps their writes from
overwriting each other and never leaves a half-written file. JSON export and import are planned for backups.

## Roadmap

1. ~~Data layer: tasks, custom fields, relations, comments, search, workload~~
2. ~~CLI and MCP server~~
3. ~~Board view with drag and drop, task detail panel~~
4. ~~List view with search and filters~~
5. ~~Workload view: hours per day, drag to reschedule~~
6. ~~Asana-style redesign: list table, sections, filters, workload timeline with capacity, activity history~~
7. JSON export/import

## Development

| Command | What it does |
|---|---|
| `make test` | Unit tests (no windows are opened) |
| `make debug` / `make run` | Fast single-architecture build / build and launch |
| `ARCHS="arm64 x86_64" make build` | Universal release build |
| `crap check` | Quality gate: CRAP score ≤ 6 for every function |
| `ggrel` | Release (tests, DMG, GitHub release) |

Swift 5.7+, AppKit window hosting SwiftUI views, system SQLite, no dependencies. Minimum macOS 12.7.6.
UI tests render every view off-screen into a bitmap; no test opens a window.

## License

GPL-2.0. See [LICENSE](LICENSE).
