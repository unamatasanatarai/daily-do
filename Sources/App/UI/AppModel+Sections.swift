import AppKit

/// What a view's sections are made of.
/// What the list, board and workload are split by: nothing, the project, or any custom field.
enum Grouping: Equatable {
    case none, project, field(String)

    init(_ text: String) {
        switch text {
        case "none": self = .none
        case "project": self = .project
        default: self = .field(String(text.dropFirst("field:".count)))
        }
    }

    var key: String {
        switch self {
        case .none: return "none"
        case .project: return "project"
        case .field(let name): return "field:" + name
        }
    }

    /// The grouping a list column offers on its menu; nil for columns that cannot group (Name, Due date).
    static func forColumn(_ id: String) -> Grouping? {
        id.hasPrefix("field:") ? Grouping(id) : ["project": Grouping.project][id]
    }
}

/// The due-date filters of the Filter popover.
enum DueFilter: String, CaseIterable {
    case overdue = "Overdue", today = "Due today", thisWeek = "Due this week", nextWeek = "Due next week", none = "No due date"
}

/// One column of the list table.
struct ListColumn: Identifiable, Equatable {
    let id: String
    let title: String
    let width: Double
}

// MARK: - Grouping, filtering and sorting

extension AppModel {
    /// The grouping in force. The board always groups, so "none" falls back to the first select field there; a
    /// field that no longer exists falls back too.
    var grouping: Grouping {
        let chosen = Grouping(state.grouping)
        guard case .field(let name) = chosen, field(name) == nil else {
            return chosen == .none && mode == .board ? fallbackGrouping : chosen
        }
        return fallbackGrouping
    }

    /// Sections can be added, renamed, recoloured, reordered and deleted only when they are projects or the
    /// options of a select field; other groupings show the values the tasks have.
    var sectionsEditable: Bool {
        grouping == .project || groupField?.type == .select
    }

    /// A section with its own menu and double-click rename: an editable one, not "No <field>".
    func canEdit(_ column: BoardColumn) -> Bool {
        sectionsEditable && column.value != nil
    }

    var fallbackGrouping: Grouping {
        selectFields.first.map { .field($0.name) } ?? .project
    }

    var groupField: CustomField? {
        guard case .field(let name) = grouping else { return nil }
        return field(name)
    }

    var groupingTitle: String {
        switch grouping {
        case .none: return "None"
        case .project: return "Project"
        case .field(let name): return name
        }
    }

    /// The Sort menu: Manual, the task's own dates, name and project, then every custom field; the current one ticked.
    var sortItems: [MenuItem] {
        [.action("Manual", icon: .symbol("hand.draw"), checked: isManualSort) { self.setSort("manual") }, .divider]
            + Self.sortKeys.map { key in
                .action(Self.sortNames[key] ?? key, icon: .symbol(Self.sortIcons[key] ?? "arrow.up.arrow.down"), checked: state.sortKey == key) {
                    self.setSort(key)
                }
            }
            + [.divider] + fields.map { field in
                .action(field.name, icon: .symbol(field.type.icon), checked: state.sortKey == "field:" + field.name) {
                    self.setSort("field:" + field.name)
                }
            }
    }

    /// A list column header's right-click menu: group by it (when it can group), sort by it, hide it (not Name).
    func columnItems(_ column: ListColumn) -> [MenuItem] {
        let group: [MenuItem] = Grouping.forColumn(column.id).map { grouping in
            [.action("Group by \(column.title)", icon: .symbol("rectangle.grid.1x2")) { self.setGrouping(grouping) }]
        } ?? []
        let hide: [MenuItem] = column.id == "name" ? [] : [.action("Hide column", icon: .symbol("eye.slash")) { self.toggleColumn(column.id) }]
        return group + [.action("Sort by \(column.title)", icon: .symbol("arrow.up.arrow.down")) { self.setSort(column.id) }] + hide
    }

    /// The Groups menu: None (not on the board, which always groups), Project, then every custom field.
    var groupingItems: [MenuItem] {
        let none: [MenuItem] = mode == .board ? [] : [.action("None", icon: .symbol("circle.slash"), checked: grouping == .none) { self.setGrouping(.none) }]
        return none + [.action("Project", icon: .symbol("folder"), checked: grouping == .project) { self.setGrouping(.project) }]
            + (fields.isEmpty ? [] : [.divider])
            + fields.map { field in
                .action(field.name, icon: .symbol(field.type.icon), checked: grouping == .field(field.name)) { self.setGrouping(.field(field.name)) }
            }
    }

    func setGrouping(_ grouping: Grouping) {
        state.grouping = grouping.key
    }

    var visibleTasks: [TaskItem] {
        var filter = TaskFilter()
        filter.project = projectFilter
        return tasks.filter { Store.matches($0, filter) && passes($0) }
    }

    /// The Filter popover's rules: completed tasks, due dates, blocked only, and select-field values.
    func passes(_ task: TaskItem) -> Bool {
        passesCompleted(task) && passesDue(task) && (!state.blockedOnly || task.isBlocked) && passesFields(task) && passesSearch(task)
    }

    /// The toolbar's search: the title contains the typed text, ignoring case and accents ("zolw" finds "Żółw",
    /// folded as the agents' search folds it). Titles only.
    func passesSearch(_ task: TaskItem) -> Bool {
        let words = Store.fold(search.trimmingCharacters(in: .whitespaces))
        return words.isEmpty || Store.fold(task.title).contains(words)
    }

    func passesCompleted(_ task: TaskItem) -> Bool {
        guard task.completed else { return true }
        let weekAgo = Day.adding(-7, to: today) ?? today
        return state.completed == "all" || (state.completed == "recent" && (task.completedAt ?? "") >= weekAgo)
    }

    func passesDue(_ task: TaskItem) -> Bool {
        state.due.isEmpty || state.due.contains { DueFilter(rawValue: $0).map { matches(task, $0) } ?? false }
    }

    func matches(_ task: TaskItem, _ filter: DueFilter) -> Bool {
        guard let due = task.dueDate else { return filter == .none }
        let monday = Day.mondayOfWeek(today) ?? today
        let results: [DueFilter: Bool] = [
            .overdue: due < today && !task.completed, .today: due == today,
            .thisWeek: Self.inWeek(due, monday, after: 0), .nextWeek: Self.inWeek(due, monday, after: 7)
        ]
        return results[filter] ?? false
    }

    /// True when `day` falls in the 7 days starting `offset` days after `monday`.
    static func inWeek(_ day: String, _ monday: String, after offset: Int) -> Bool {
        guard let first = Day.adding(offset, to: monday), let end = Day.adding(offset + 7, to: monday) else { return false }
        return day >= first && day < end
    }

    func passesFields(_ task: TaskItem) -> Bool {
        state.fieldFilters.allSatisfy { name, values in values.isEmpty || values.contains(task.fields[name] ?? "") }
    }

    var activeFilterCount: Int {
        [state.completed != "hide", !state.due.isEmpty, state.blockedOnly].filter { $0 }.count
            + state.fieldFilters.values.filter { !$0.isEmpty }.count
    }

    func toggleDueFilter(_ filter: DueFilter) {
        state.due = Self.toggled(state.due, filter.rawValue)
    }

    func toggleFieldFilter(_ name: String, _ value: String) {
        state.fieldFilters[name] = Self.toggled(state.fieldFilters[name] ?? [], value)
    }

    static func toggled(_ list: [String], _ item: String) -> [String] {
        list.contains(item) ? list.filter { $0 != item } : list + [item]
    }

    /// ⇧⌘H: show every task, or hide the completed ones again.
    func toggleShowCompleted() {
        state.completed = state.completed == "hide" ? "all" : "hide"
    }

    func clearFilters() {
        state.completed = "hide"
        state.due = []
        state.blockedOnly = false
        state.fieldFilters = [:]
    }

    var isManualSort: Bool {
        state.sortKey == "manual"
    }

    var sortTitle: String {
        switch state.sortKey {
        case "manual": return "Manual"
        case let key where key.hasPrefix("field:"): return String(key.dropFirst("field:".count))
        default: return Self.sortNames[state.sortKey] ?? state.sortKey
        }
    }

    static let sortNames = [
        "start": "Start date", "due": "Due date", "created": "Created on", "updated": "Last modified on",
        "completed": "Completed on", "name": "Name", "project": "Project"
    ]

    static let sortKeys = ["start", "due", "created", "updated", "completed", "name", "project"]

    static let sortIcons = [
        "start": "calendar", "due": "calendar.badge.exclamationmark", "created": "plus.circle", "updated": "clock.arrow.circlepath",
        "completed": "checkmark.circle", "name": "textformat", "project": "folder"
    ]

    /// "Sort", or "Sort: Due date ↑".
    var sortLabel: String {
        isManualSort ? "Sort" : "Sort: \(sortTitle) \(state.ascending ? "↑" : "↓")"
    }

    /// The board always groups, so only the list and workload offer "×".
    var canClearGrouping: Bool {
        grouping != .none && mode != .board
    }

    /// Choosing the current sort again flips its direction.
    /// "↑" or "↓" on the header of the column the list is sorted by, nil on the others.
    func sortArrow(forColumn id: String) -> String? {
        state.sortKey == id ? (state.ascending ? "↑" : "↓") : nil
    }

    /// The "×" on the Sort pill: back to the order tasks were dragged into.
    func clearSort() {
        state.sortKey = "manual"
        state.ascending = true
    }

    func setSort(_ key: String) {
        state.ascending = state.sortKey == key ? !state.ascending : true
        state.sortKey = key
    }

    /// Sorted by the chosen key; tasks without a value stay last whichever way round.
    func sortTasks(_ tasks: [TaskItem]) -> [TaskItem] {
        guard !isManualSort else { return tasks }
        let keyed = tasks.map { ($0, sortValue($0)) }
        let present = keyed.filter { $0.1 != nil }.sorted { ($0.1 ?? "", $0.0.position) < ($1.1 ?? "", $1.0.position) }.map(\.0)
        return (state.ascending ? present : present.reversed()) + keyed.filter { $0.1 == nil }.map(\.0)
    }

    func sortValue(_ task: TaskItem) -> String? {
        if state.sortKey.hasPrefix("field:") {
            return fieldSortValue(task, String(state.sortKey.dropFirst("field:".count)))
        }
        return Self.builtInSortValue(task, state.sortKey)
    }

    static func builtInSortValue(_ task: TaskItem, _ key: String) -> String? {
        guard let value = sortValues[key] else { return TaskSort(rawValue: key).flatMap { Store.sortValue(task, $0) } }
        return value(task)
    }

    private static func padded(_ id: Int64?) -> String? {
        id.map { String(format: "%012lld", $0) }
    }

    /// The keys the store's own sort does not cover.
    private static let sortValues: [String: (TaskItem) -> String?] = [
        "due": { $0.dueDate },
        "created": { padded($0.id) },
        "updated": { $0.updatedAt },
        "blockedBy": { padded($0.blockedBy.min()) },
        "blocking": { padded($0.blocks.min()) }
    ]

    /// Options sort in their own order, numbers by size, everything else as text.
    func fieldSortValue(_ task: TaskItem, _ name: String) -> String? {
        guard let value = task.fields[name], let field = field(name) else { return nil }
        return Self.sortText(value, field)
    }

    static func sortText(_ value: String, _ field: CustomField) -> String {
        switch field.type {
        case .select: return String(format: "%04d", field.options.firstIndex(of: value) ?? 0)
        case .number: return String(format: "%020.4f", (Double(value) ?? 0) + 1e12)
        default: return value.lowercased()
        }
    }

    // MARK: - Sections

    /// One section per option (or project), with "No <field>" first when some tasks have no value.
    func columns() -> [BoardColumn] {
        columns(of: visibleTasks)
    }

    /// The sections the list and board show: while searching, only those with a match, so the results are not
    /// buried among empty sections. Adding and moving still work on every section (`columns()`).
    func shownColumns() -> [BoardColumn] {
        let all = columns()
        return search.isEmpty ? all : all.filter { !$0.tasks.isEmpty }
    }

    func columns(of visible: [TaskItem]) -> [BoardColumn] {
        switch grouping {
        case .none: return [BoardColumn(id: "all", title: "All tasks", value: nil, colorIndex: 0, tasks: sortTasks(visible))]
        case .project: return projectColumns(visible)
        case .field(let name): return fieldColumns(visible, field(name))
        }
    }

    /// A select field's sections are its options, in order, even when empty. Any other field's are the values its
    /// tasks have, sorted (numbers by size, dates in order, text alphabetically).
    func fieldColumns(_ visible: [TaskItem], _ field: CustomField?) -> [BoardColumn] {
        guard let field = field else { return [] }
        let values = field.type == .select ? field.options : Self.distinctValues(visible, field)
        let sections = values.enumerated().map { index, value in
            BoardColumn(id: "option:" + value, title: Self.sectionTitle(value, field), value: value,
                        colorIndex: field.type == .select ? field.color(of: value) : index % 7,
                        tasks: sortTasks(visible.filter { $0.fields[field.name] == value }))
        }
        return withLoose(sections, visible.filter { nonEmpty($0.fields[field.name]) == nil }, "No \(field.name)")
    }

    static func distinctValues(_ tasks: [TaskItem], _ field: CustomField) -> [String] {
        Set(tasks.compactMap { nonEmpty($0.fields[field.name]) }).sorted { sortText($0, field) < sortText($1, field) }
    }

    /// Dates read as "5 Jan 2027"; everything else as typed.
    static func sectionTitle(_ value: String, _ field: CustomField) -> String {
        field.type == .date ? Format.shortDate(value) : field.shown(value)
    }

    func projectColumns(_ visible: [TaskItem]) -> [BoardColumn] {
        let named = projects.map { project in
            BoardColumn(id: "project:" + project.name, title: project.name, value: project.name, colorIndex: Theme.project(project.color),
                        tasks: sortTasks(visible.filter { $0.project == project.name }))
        }
        return withLoose(named, visible.filter { $0.project == nil }, "No project")
    }

    func withLoose(_ columns: [BoardColumn], _ loose: [TaskItem], _ title: String) -> [BoardColumn] {
        guard !loose.isEmpty else { return columns }
        return [BoardColumn(id: "none", title: title, value: nil, colorIndex: 7, tasks: sortTasks(loose))] + columns
    }

    func column(_ id: String) -> BoardColumn? {
        columns().first { $0.id == id }
    }

    func isCollapsed(_ column: BoardColumn) -> Bool {
        state.collapsed.contains(column.id)
    }

    func toggleCollapsed(_ column: BoardColumn) {
        state.collapsed = Self.toggled(state.collapsed, column.id)
    }

    /// The palette slot a task shows as, following the workload's "Colour by" option.
    func colorIndex(of task: TaskItem) -> Int? {
        switch Grouping(state.colorBy) {
        case .none: return nil
        case .project: return task.project.map(projectColor)
        case .field(let name): return field(name).flatMap { field in task.fields[name].map(field.color) }
        }
    }

    /// A card's chips: one per shown column that has a value, in column order (Options on the board picks the
    /// columns, shared with the list). Due date and the hours field are in the footer; the grouped value is the column
    /// the card sits in, so it is left out.
    func chips(for task: TaskItem) -> [Chip] {
        allListColumns.filter { shows($0.id) }.compactMap { chip($0.id, task) }
    }

    /// The workload's name for the hours it adds up: the hours field's name ("Estimate"), or "Hours" without one.
    var hoursTitle: String {
        settings.hoursField ?? "Hours"
    }

    /// Cards show the hours field in their footer, as a badge, while its column is shown.
    var showsHours: Bool {
        settings.hoursField.map { shows("field:" + $0) } ?? false
    }

    /// The task's hours as its field shows them ("6h"), or nil without any.
    func hoursText(_ task: TaskItem) -> String? {
        guard let name = settings.hoursField, let value = task.fields[name] else { return nil }
        return field(name)?.shown(value) ?? value
    }

    /// A card chip: its text, palette slot (7 is the neutral grey, for values without a colour of their own) and,
    /// for the read-only columns, an icon standing in for the column's name.
    typealias Chip = (text: String, color: Int, icon: String?)

    func chip(_ column: String, _ task: TaskItem) -> Chip? {
        if let field = customField(column) {
            guard field.name != groupField?.name, field.name != settings.hoursField, field.applies(to: task.project) else { return nil }
            return task.fields[field.name].map { fieldChip($0, field) }
        }
        return builtInChip(column, task)
    }

    private func fieldChip(_ value: String, _ field: CustomField) -> Chip {
        field.type == .select ? (value, field.color(of: value), nil) : (Self.sectionTitle(value, field), 7, nil)
    }

    private func builtInChip(_ column: String, _ task: TaskItem) -> Chip? {
        switch column {
        case "project":
            return grouping == .project ? nil : task.project.map { ($0, projectColor($0), nil) }
        default:
            return Self.readOnlyChip(column, task).map { ($0, 7, Self.chipIcons[column]?.icon) }
        }
    }

    /// The read-only columns' chips show an icon instead of their name, so the value fits: a card is too narrow
    /// for "Created 06.01.2027" in a third of a row. Hovering a chip shows the name (`chipLabel`).
    static let chipIcons: [String: (icon: String, label: String)] = [
        "blockedBy": ("hourglass", "Blocked by"), "blocking": ("hand.raised", "Blocking"),
        "created": ("calendar.badge.plus", "Created on"), "updated": ("pencil", "Last modified on"),
        "completed": ("checkmark.circle", "Completed on")
    ]

    /// The name an icon stands for, such as "Created on".
    static func chipLabel(icon: String) -> String? {
        chipIcons.values.first { $0.icon == icon }?.label
    }

    /// "DD-3, DD-5" or "06.01.2027"; nil for the footer's columns and empty values.
    static func readOnlyChip(_ column: String, _ task: TaskItem) -> String? {
        let ids = ["blockedBy": task.blockedBy, "blocking": task.blocks][column]
        if let list = ids {
            return list.isEmpty ? nil : list.map(TaskID.format).joined(separator: ", ")
        }
        return ["created", "updated", "completed"].contains(column) ? nonEmpty(Format.stamp(ReadOnlyCell.stamp(task, column))) : nil
    }

    // MARK: - Section actions

    func addSection(_ name: String) {
        guard sectionsEditable, let text = nonEmpty(name)?.trimmingCharacters(in: .whitespaces) else { return }
        change {
            if let field = groupField {
                _ = try store.updateField(field.name, options: field.options + [text])
            } else {
                try store.createProject(text)
            }
        }
    }

    func renameSection(_ column: BoardColumn, to name: String) {
        guard sectionsEditable, let value = column.value, let text = nonEmpty(name), text != value else { return }
        change {
            if let field = groupField {
                _ = try store.renameOption(field: field.name, from: value, to: text)
            } else {
                try store.renameProject(value, to: text)
            }
        }
    }

    /// Removes the option (its tasks lose the value) or the project (its tasks lose the project).
    func deleteSection(_ column: BoardColumn) {
        guard sectionsEditable, let value = column.value else { return }
        change {
            if let field = groupField {
                _ = try store.deleteOption(field: field.name, value)
            } else {
                try store.deleteProject(value)
            }
        }
    }

    /// Puts section `value` just before section `target` (or last), by reordering the field's options.
    func moveSection(_ value: String, before target: String?) {
        guard let field = groupField, field.type == .select, value != target else { return }
        var options = field.options.filter { $0 != value }
        options.insert(value, at: target.flatMap { options.firstIndex(of: $0) } ?? options.count)
        change { _ = try store.updateField(field.name, options: options, colors: options.map(field.color)) }
    }

    // MARK: - New tasks typed in place

    /// Opens a new-task row: at the top or end of `column` (the first section when nil), opening the section if
    /// it was collapsed so the row can be seen. The views scroll to it (`draftPlace`).
    func startDraft(in column: BoardColumn?, atTop: Bool = false) {
        guard let column = column ?? columns().first else { return }
        state.collapsed = state.collapsed.filter { $0 != column.id }
        draft = NewTaskDraft(columnID: column.id, atTop: atTop)
    }

    /// Changes whenever the new-task row appears or moves (another task added before it), so the list and board
    /// know to scroll it into view; nil without one.
    var draftPlace: String? {
        draft.map { "\($0.columnID)|\($0.atTop)|\(tasks.count)" }
    }

    /// Creates the drafted task in its section; Return keeps a fresh draft open below for the next one.
    func commitDraft(keepOpen: Bool) {
        guard let draft = draft else { return }
        self.draft = keepOpen ? NewTaskDraft(columnID: draft.columnID, atTop: draft.atTop) : nil
        addTasks(Self.titles(in: draft.title), from: draft)
    }

    /// Typing in the new-task row; pasting several lines adds one task per line, in order, and leaves the row
    /// open and empty for the next.
    func typeDraft(_ text: String) {
        guard let draft = draft else { return }
        guard text.rangeOfCharacter(from: .newlines) != nil else {
            self.draft?.title = text
            return
        }
        self.draft = NewTaskDraft(columnID: draft.columnID, atTop: draft.atTop)
        addTasks(Self.titles(in: text), from: draft)
    }

    /// Each non-blank line, trimmed.
    static func titles(in text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { nonEmpty($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// New tasks in the draft's section, in the given order, at its top or end.
    private func addTasks(_ titles: [String], from draft: NewTaskDraft) {
        guard !titles.isEmpty, let column = column(draft.columnID) ?? columns().first else { return }
        let after: Int64? = draft.atTop ? nil : column.tasks.last?.id
        change { _ = try store.createTasks(titles: titles, newTaskChanges(in: column), after: .some(after)) }
    }

    /// True when the new-task row belongs in `column`, first or last.
    func showsDraft(in column: BoardColumn, atTop: Bool) -> Bool {
        draft?.columnID == column.id && draft?.atTop == atTop
    }

    func cancelDraft() {
        draft = nil
    }

    /// A task made in a section gets that section's value and the header's project.
    func newTaskChanges(in column: BoardColumn) -> TaskChanges {
        var changes = sectionChange(to: column)
        if grouping != .project {
            changes.project = projectFilter.map { Optional($0) }
        }
        return changes
    }

    // MARK: - List columns

    /// Due date, project, then every custom field; in the saved order, minus hidden ones.
    /// Every row asks for this, so it is worked out once per change of fields or view state.
    var allListColumns: [ListColumn] {
        if let cache = listColumnsCache, cache.fields == fields, cache.state == state, cache.project == projectFilter {
            return cache.columns
        }
        let builtIn = Self.builtInColumns
        let custom = projectFields.map { ("field:" + $0.name, $0.name, 140.0) }
        let all = (builtIn + custom).map { ListColumn(id: $0.0, title: $0.1, width: state.widths[$0.0] ?? $0.2) }
        let columns = all.sorted { order($0.id) < order($1.id) }
        listColumnsCache = (fields, state, projectFilter, columns)
        return columns
    }

    /// The fields the shown project uses; every field when all projects show.
    var projectFields: [CustomField] {
        projectFilter.map { project in fields.filter { $0.applies(to: project) } } ?? fields
    }

    func order(_ id: String) -> Int {
        state.columnOrder.firstIndex(of: id) ?? state.columnOrder.count + (allIDs.firstIndex(of: id) ?? 0)
    }

    private var allIDs: [String] {
        Self.builtInColumns.map(\.0) + projectFields.map { "field:" + $0.name }
    }

    /// The columns every list can show, with their starting widths; the last five are read-only.
    static let builtInColumns = [
        ("due", "Due date", 130.0), ("project", "Project", 140.0),
        ("blockedBy", "Blocked by", 130.0), ("blocking", "Blocking", 130.0),
        ("created", "Created on", 120.0), ("updated", "Last modified on", 140.0), ("completed", "Completed on", 130.0)
    ]

    var listColumns: [ListColumn] {
        allListColumns.filter { shows($0.id) }
    }

    /// These start hidden, so a list doesn't fill up with them; for them the saved list names the shown ones.
    static let hiddenByDefault = ["blockedBy", "blocking", "created", "updated", "completed"]

    func shows(_ id: String) -> Bool {
        state.hiddenColumns.contains(id) == Self.hiddenByDefault.contains(id)
    }

    var nameWidth: Double {
        state.widths["name"] ?? 340
    }

    static let addColumnWidth = 44.0

    /// Name, every shown column and the "+" column.
    var tableWidth: Double {
        nameWidth + listColumns.reduce(0) { $0 + $1.width } + Self.addColumnWidth
    }

    /// The custom field behind a "field:<name>" column.
    func customField(_ columnID: String) -> CustomField? {
        columnID.hasPrefix("field:") ? field(String(columnID.dropFirst("field:".count))) : nil
    }

    func toggleColumn(_ id: String) {
        state.hiddenColumns = Self.toggled(state.hiddenColumns, id)
    }

    /// Column widths stay between 60 and 600 points.
    func resizeColumn(_ id: String, to width: Double) {
        state.widths[id] = min(max(width, 60), 600)
    }

    /// A dragged column header dropped on another moves before it.
    func dropColumn(before target: String) -> Bool {
        guard case .column(let id)? = takeDragged() else { return false }
        moveColumn(id, before: target)
        return true
    }

    /// Puts a column before another; dropped on Name it goes first. Name itself never moves.
    func moveColumn(_ id: String, before target: String) {
        guard id != "name" else { return }
        var ids = allListColumns.map(\.id).filter { $0 != id }
        ids.insert(id, at: ids.firstIndex(of: target) ?? 0)
        state.columnOrder = ids
    }

    // MARK: - Dragging tasks and sections

    func beginDrag(_ item: DragItem) -> NSItemProvider {
        dragging = item
        return NSItemProvider(object: "daydo" as NSString)
    }

    func beginDrag(_ id: Int64, fromDay day: String? = nil) -> NSItemProvider {
        beginDrag(.task(id, day: day))
    }

    func takeDragged() -> DragItem? {
        defer { dragging = nil }
        return dragging
    }

    /// Drops the dragged task into a section, right before `target` (or at its end); a dragged section header
    /// moves before this section instead.
    func drop(on column: BoardColumn, before target: Int64?) -> Bool {
        switch takeDragged() {
        case .task(let id, _)?:
            return dropTask(id, on: column, before: target)
        case .section(let value)?:
            moveSection(value, before: column.value)
            return value != column.value
        default:
            return false
        }
    }

    /// False when the drop would change nothing (same place, or a sorted list where order can't change): the
    /// drop is then refused, and the system slides the dragged row back to where it came from.
    private func dropTask(_ id: Int64, on column: BoardColumn, before target: Int64?) -> Bool {
        let (moves, place) = dropPlan(id, on: column, before: target)
        let reorders = place != nil
        guard moves || reorders else { return false }
        change {
            if moves {
                _ = try store.updateTask(id, sectionChange(to: column))
            }
            if reorders, let place = place {
                try store.moveTask(id, after: place)
            }
        }
        return true
    }

    /// What dropping task `id` before `target` would do: change its section, and the task it would then follow
    /// (nil inside when it goes first) if its manual place changes.
    private func dropPlan(_ id: Int64, on column: BoardColumn, before target: Int64?) -> (moves: Bool, place: Int64??) {
        let anchor = isManualSort ? Self.anchor(placing: id, before: target, column: column.tasks.map(\.id), order: tasks.map(\.id)) : nil
        return (changesSection(id, column), anchor.flatMap { $0 != Self.before(id, tasks) ? .some($0) : nil })
    }

    /// True while a task is dragged over a spot where it would land exactly there: the insertion line shows only
    /// then. Under a sort, or where nothing would change, there is no line (and the drop is refused or lands by
    /// the sort).
    func showsDropLine(in column: BoardColumn, before target: Int64?) -> Bool {
        guard case .task(let id, _)? = dragging, isManualSort else { return false }
        let plan = dropPlan(id, on: column, before: target)
        return plan.moves || plan.place != nil
    }

    private func changesSection(_ id: Int64, _ column: BoardColumn) -> Bool {
        guard column.id != "all", let task = task(id) else { return false }
        return columns().first(where: { $0.tasks.contains(task) })?.id != column.id
    }

    /// What moving a task into a section sets: its project or field value.
    func sectionChange(to column: BoardColumn) -> TaskChanges {
        var changes = TaskChanges()
        switch grouping {
        case .none: break
        case .project: changes.project = .some(column.value)
        case .field(let name): changes.fields = [name: column.value]
        }
        return changes
    }

    /// Where to put task `id` in the shared order: nil means leave it, `.some(nil)` means first, else after that task.
    static func anchor(placing id: Int64, before target: Int64?, column: [Int64], order: [Int64]) -> Int64?? {
        if target == id {
            return nil
        }
        guard let target = target else {
            return column.last { $0 != id }.map { Optional($0) }
        }
        let others = order.filter { $0 != id }
        return others.firstIndex(of: target).map { $0 > 0 ? others[$0 - 1] : nil }
    }

    /// Moves a task one place up or down within its section (manual sort only).
    func nudge(_ id: Int64, by step: Int) {
        guard isManualSort, let section = columns().first(where: { $0.tasks.contains { $0.id == id } }),
              let index = section.tasks.firstIndex(where: { $0.id == id }) else { return }
        let ids = section.tasks.map(\.id)
        let target = index + step
        guard ids.indices.contains(target) else { return }
        change { try store.moveTask(id, after: step < 0 ? (target > 0 ? ids[target - 1] : Self.before(ids[target], tasks)) : ids[target]) }
    }

    /// The task just before `id` in the shared order, or nil when it is first.
    static func before(_ id: Int64, _ tasks: [TaskItem]) -> Int64? {
        tasks.firstIndex { $0.id == id }.flatMap { $0 > 0 ? tasks[$0 - 1].id : nil }
    }
}
