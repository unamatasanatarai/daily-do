import AppKit
import Combine

enum ViewMode: String, CaseIterable, Identifiable, Codable {
    case list = "List", board = "Board", workload = "Workload"

    var id: String { rawValue }

    /// The tab's icon: rows, columns, bars.
    var icon: String {
        ["List": "list.bullet", "Board": "rectangle.split.3x1", "Workload": "chart.bar.xaxis"][rawValue] ?? "list.bullet"
    }
}

/// One tab of the top row: a named List, Board or Workload with its own saved layouts.
/// The three first ones have their kind's name as id, so layouts saved before views could be added still load.
struct SavedView: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var kind: ViewMode

    static let defaults = ViewMode.allCases.map { SavedView(id: $0.rawValue, name: $0.rawValue, kind: $0) }

    /// The longest view name: what a tab shows whole ("to do tomorrow next day" fits). The name prompt stops
    /// typing there, so a tab never cuts a name.
    static let maxName = 24

    static func clip(_ name: String) -> String {
        name.prefix(maxName).trimmingCharacters(in: .whitespaces)
    }
}

/// One board column, list section or workload group: the tasks with one option of the grouping.
struct BoardColumn: Identifiable, Equatable {
    let id: String
    let title: String
    /// The option (or project) this column stands for; nil for "No <field>" and for "All tasks".
    let value: String?
    let colorIndex: Int
    let tasks: [TaskItem]

    var hours: Double {
        tasks.reduce(0) { $0 + ($1.estimateHours ?? 0) }
    }
}

/// How one view is laid out: grouping, sort, filters, list columns and workload options.
/// Saved per project and view in the store's settings, so each view comes back as it was left.
struct ViewState: Codable, Equatable {
    /// "none", "project" or "field:<name>".
    var grouping = "field:Status"
    /// "manual", a TaskSort name, or "field:<name>".
    var sortKey = "manual"
    var ascending = true
    /// "hide", "all" or "recent" (completed in the last 7 days).
    var completed = "hide"
    var due: [String] = []
    var blockedOnly = false
    var fieldFilters: [String: [String]] = [:]
    var hiddenColumns: [String] = []
    var widths: [String: Double] = [:]
    var columnOrder: [String] = []
    var collapsed: [String] = []
    /// "project", "none" or "field:<name>".
    var colorBy = "project"
    var countCompleted = true
    var zoom = WorkloadZoom.daysLarge.rawValue

    /// Views saved while Priority and Estimate were built in name them "priority" and "estimate"; they are the
    /// fields "Priority" and "Estimate" now.
    func upgraded() -> ViewState {
        var state = self
        state.grouping = Self.renamed(grouping)
        state.sortKey = Self.renamed(sortKey)
        state.colorBy = Self.renamed(colorBy)
        state.hiddenColumns = hiddenColumns.map(Self.renamed)
        state.columnOrder = columnOrder.map(Self.renamed)
        state.widths = Dictionary(widths.map { (Self.renamed($0.key), $0.value) }) { first, _ in first }
        return state
    }

    static func renamed(_ key: String) -> String {
        ["priority": "field:Priority", "estimate": "field:Estimate"][key] ?? key
    }
}

/// A task being typed into a section before it exists.
struct NewTaskDraft: Equatable {
    let columnID: String
    var title = ""
    /// True when it goes first in its section (the toolbar's Add task), else last.
    var atTop = false
}

/// What the window shows and every action it can take. Views stay thin; the decisions live here, tested.
final class AppModel: ObservableObject {
    let store: Store
    let today: String
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var fields: [CustomField] = []
    @Published private(set) var projects: [ProjectSummary] = []
    @Published private(set) var settings = WorkSettings()
    /// The tabs of the top row, in order. Saved in the `views` setting.
    @Published var views = SavedView.defaults
    /// The tab being shown.
    @Published var viewID = ViewMode.list.rawValue {
        didSet { loadState() }
    }
    /// The header's project; nil shows every task.
    @Published var projectFilter: String? {
        didSet { loadState() }
    }
    /// The layout on screen. A change is kept as an unsaved edit (see `drafts`) until Save or Save as new view….
    @Published var state = ViewState() {
        didSet { keepDraft() }
    }
    /// The layout as last saved for the view and project on screen; `state` differs from it while there are edits.
    @Published private(set) var savedState = ViewState()
    /// Unsaved edits by layout key, kept while the app runs so switching tabs or projects does not lose them.
    var drafts: [String: ViewState] = [:]
    /// The open task. Kept in its own object: a click then redraws only the panel and the rows, cards or bars
    /// whose "selected" changed, not every view that watches the model (a click used to lay out the whole list).
    let selection = Selection()
    var selectedID: Int64? {
        get { selection.id }
        set { selection.id = newValue }
    }
    @Published var draft: NewTaskDraft?
    /// Words typed into the toolbar's search: every view shows only the tasks whose title contains them.
    @Published var search = ""
    /// Goes up by one when "/" asks for the search field, which then takes the focus.
    @Published var searchFocus = 0
    /// The single-key shortcuts: action to key ("" when unbound). Saved in the database's settings.
    @Published var shortcuts = ShortcutAction.defaults
    /// The panel editor a shortcut asked to open.
    @Published var panelEdit: PanelEdit?
    /// The Settings tab shown when Settings opens.
    @Published var settingsTab = "Projects"
    @Published var editingTitleID: Int64?
    /// A task waiting for the user to confirm its deletion.
    @Published var pendingDeleteID: Int64?
    /// Any other question before something goes for good (a view, section, field or project).
    @Published var confirmation: Confirmation?
    /// The field being created or edited in the field sheet.
    @Published var fieldSheet: FieldSheetRequest?
    /// The settings sheet: projects, fields and capacity.
    @Published var settingsOpen = false
    /// A name being asked for: a new project or section, or a new name for one.
    @Published var namePrompt: NamePrompt?
    /// The first day the workload shows, and how far past its left edge the timeline is scrolled, in points
    /// (always less than one day). Scrolling moves these, so the timeline never ends in either direction.
    @Published var workloadStart: String
    /// Points scrolled past `workloadStart`. Kept apart from the model's own changes: a scroll moves only the
    /// timeline's picture, not every view that watches the model.
    let workloadScroll = WorkloadScroll()
    var workloadOffset: Double {
        workloadScroll.offset
    }
    /// Days that fit the timeline's width, plus one for the part-day at the edges.
    @Published var workloadVisibleDays = 28
    /// The bar being dragged: it keeps its place even when scrolled out of view, and `dragScroll` counts the
    /// points the timeline has moved under it.
    var draggingBar: Int64?
    /// While a bar is dragged: the day column its left end is over, highlighted down the timeline.
    @Published var dropColumn: Int?
    /// The workload's groups and days for the inputs they were made from (see `workloadData`).
    var listColumnsCache: (fields: [CustomField], state: ViewState, project: String?, columns: [ListColumn])?
    var workloadCache: (key: WorkloadKey, dates: [String], groups: [WorkloadGroup], days: [WorkloadDay])?
    var dragScroll = 0.0
    /// The timeline's left and right edge in the workload's coordinates, for scrolling at the edges while dragging.
    var timelineEdges: ClosedRange<Double> = 0...0
    var edgeTimer: Timer?
    var edgeSpeed = 0.0
    @Published var errorMessage: String?
    /// A task just created from the UI; its title is focused.
    var newTaskID: Int64?
    var dragging: DragItem?
    private var lastVersion: Int64 = -1
    private var timer: Timer?
    private var loadingState = false

    init(store: Store, today: String = Day.today()) {
        defer {
            workloadScroll.scrolled = { [weak self] in self?.workloadScrolled(to: $0) }
            workloadScroll.settled = { [weak self] in self?.workloadSettled() }
        }
        self.store = store
        self.today = today
        workloadStart = Self.workloadAnchor(today)
        reload()
        loadViews()
        loadState()
        loadShortcuts()
    }

    // MARK: - Loading and watching

    func reload() {
        attempt {
            tasks = try store.allTasks()
            fields = try store.fields()
            projects = try store.projects()
            settings = try store.settings()
            lastVersion = try store.db.dataVersion()
        }
    }

    func attempt(_ body: () throws -> Void) {
        do {
            try body()
        } catch {
            errorMessage = "\(error)"
        }
    }

    /// Runs a change, then reloads so every view shows the result.
    func change(_ body: () throws -> Void) {
        attempt(body)
        reload()
    }

    /// Polls for commits by other processes (the AI over MCP, the CLI) and reloads when there are any.
    func startWatching(every interval: TimeInterval = 1) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.checkForChanges()
        }
        // Common modes: the check goes on while a menu is open or the user scrolls or drags.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    var isWatching: Bool {
        timer != nil
    }

    func checkForChanges() {
        attempt {
            if try store.db.dataVersion() != lastVersion {
                reload()
            }
        }
    }

    // MARK: - Saved view layouts

    var stateKey: String {
        Self.stateKey(project: projectFilter, view: viewID)
    }

    static func stateKey(project: String?, view: String) -> String {
        "view:\(project ?? "*")|\(view)"
    }

    /// The saved layout of the view in this project, else the one saved for all projects, else the defaults; then
    /// any unsaved edits on top.
    func loadState() {
        loadingState = true
        defer { loadingState = false }
        savedState = (savedLayout(stateKey) ?? savedLayout(Self.stateKey(project: nil, view: viewID)) ?? ViewState()).upgraded()
        drafts[stateKey] = drafts[stateKey] == savedState ? nil : drafts[stateKey]
        state = drafts[stateKey] ?? savedState
    }

    func savedLayout(_ key: String) -> ViewState? {
        (try? store.setting(key)).flatMap { $0 }.flatMap { try? JSONDecoder().decode(ViewState.self, from: Data($0.utf8)) }
    }

    /// Remembers an edit as unsaved; an edit that puts the layout back as saved is no longer one.
    func keepDraft() {
        guard !loadingState else { return }
        drafts[stateKey] = state == savedState ? nil : state
    }

    func writeLayout(_ layout: ViewState, _ key: String) {
        guard let data = try? JSONEncoder().encode(layout) else { return }
        attempt { try store.setSetting(key, String(decoding: data, as: UTF8.self)) }
        lastVersion = (try? store.db.dataVersion()) ?? lastVersion
    }

    // MARK: - Lookups

    func task(_ id: Int64) -> TaskItem? {
        tasks.first { $0.id == id }
    }

    var selectedTask: TaskItem? {
        selectedID.flatMap(task)
    }

    func field(_ name: String) -> CustomField? {
        fields.first { $0.name == name }
    }

    var selectFields: [CustomField] {
        fields.filter { $0.type == .select }
    }

    func project(_ name: String?) -> ProjectSummary? {
        projects.first { $0.name == name }
    }

    func projectColor(_ name: String?) -> Int {
        Theme.project(project(name)?.color ?? 0)
    }

    func activity(for id: Int64) -> [ActivityEntry] {
        (try? store.activity(for: id)) ?? []
    }

    // MARK: - Editing tasks

    func update(_ id: Int64, _ changes: TaskChanges) {
        change { _ = try store.updateTask(id, changes) }
    }

    func setCompleted(_ id: Int64, _ completed: Bool) {
        var changes = TaskChanges()
        changes.completed = completed
        update(id, changes)
    }

    func toggleCompleted(_ id: Int64) {
        setCompleted(id, task(id)?.completed != true)
    }

    func rename(_ id: Int64, _ title: String) {
        guard let text = nonEmpty(title), text != task(id)?.title else { return }
        var changes = TaskChanges()
        changes.title = text
        update(id, changes)
    }

    func setDescription(_ id: Int64, _ text: String) {
        guard text != task(id)?.description else { return }
        var changes = TaskChanges()
        changes.description = text
        update(id, changes)
    }

    func setProject(_ id: Int64, _ project: String?) {
        var changes = TaskChanges()
        changes.project = .some(project)
        update(id, changes)
    }

    func setField(_ id: Int64, _ name: String, _ value: String?) {
        var changes = TaskChanges()
        changes.fields = [name: value]
        update(id, changes)
    }


    func delete(_ id: Int64) {
        change {
            try store.deleteTask(id)
            selectedID = selectedID == id ? nil : selectedID
        }
    }

    /// The question on screen: one asked with `confirmation`, else deleting `pendingDeleteID`.
    var shownConfirmation: Confirmation? {
        confirmation ?? pendingDeleteID.map { id in
            Confirmation(title: "Delete this task?", message: "“\(task(id)?.title ?? "")” and its comments will be gone. Completing it keeps it.",
                         action: "Delete") { [weak self] in self?.delete(id) }
        }
    }

    /// The confirmation's button: closes it, then does what it asked about.
    func confirm() {
        let asked = shownConfirmation
        cancelConfirmation()
        asked?.run()
    }

    func cancelConfirmation() {
        confirmation = nil
        pendingDeleteID = nil
    }

    /// The copy opens in the detail panel. Store.duplicateTask is also the MCP tool duplicate_task.
    func duplicate(_ id: Int64) {
        change { selectedID = try store.duplicateTask(id).id }
    }

    /// A copy titled "Followup on: …", blocked by the original (MCP: follow_up_task).
    func followUp(_ id: Int64) {
        change { selectedID = try store.followUpTask(id).id }
    }

    func copyID(_ id: Int64, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(TaskID.format(id), forType: .string)
    }

    // MARK: - Relations and comments

    func link(blocker: Int64, blocked: Int64) {
        change { try store.link(blocker: blocker, blocks: blocked) }
    }

    func unlink(blocker: Int64, blocked: Int64) {
        change { try store.unlink(blocker: blocker, blocks: blocked) }
    }

    /// Tasks that can become a dependency of `task` in that direction: not itself, not already linked,
    /// and not one that would close a loop. Matching the query the same way search does.
    func dependencyCandidates(for task: TaskItem, blockedBy: Bool, query: String, replacing old: Dependency? = nil) -> [TaskItem] {
        let edges = Self.edges(tasks, without: old.map { Self.pair(task.id, $0.other, blockedBy: $0.blockedBy) })
        let linked = Set(task.blocks + task.blockedBy + [task.id])
        let found = tasks.filter { other in
            !linked.contains(other.id) && Store.matchesText(other, query)
                && !Store.reaches(from: blockedBy ? task.id : other.id, to: blockedBy ? other.id : task.id, edges: edges)
        }
        return Self.exactFirst(found, query: query)
    }

    /// The task whose ID the query names goes to the top, so Return picks it.
    static func exactFirst(_ tasks: [TaskItem], query: String) -> [TaskItem] {
        guard let id = TaskID.parse(query), let index = tasks.firstIndex(where: { $0.id == id }) else { return tasks }
        var ordered = tasks
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    /// Every blocker → blocked pair, leaving out the one being replaced.
    static func edges(_ tasks: [TaskItem], without skip: (blocker: Int64, blocked: Int64)?) -> [(Int64, Int64)] {
        tasks.flatMap { blocker in blocker.blocks.map { (blocker.id, $0) } }.filter { $0.0 != skip?.blocker || $0.1 != skip?.blocked }
    }

    func addDependency(_ task: Int64, _ other: Int64, blockedBy: Bool) {
        let pair = Self.pair(task, other, blockedBy: blockedBy)
        link(blocker: pair.blocker, blocked: pair.blocked)
    }

    /// Who blocks whom: "task is blocked by other", or "task is blocking other".
    static func pair(_ task: Int64, _ other: Int64, blockedBy: Bool) -> (blocker: Int64, blocked: Int64) {
        blockedBy ? (other, task) : (task, other)
    }

    /// Changes an existing dependency in one step: its direction, its other task, or both. A change that would
    /// make a loop is refused and the old dependency stays.
    /// Changes an existing dependency in one step: its direction, its other task, or both; nil removes it.
    /// A change that would make a loop is refused and the old dependency stays.
    func changeDependency(_ task: Int64, from old: Dependency, to new: Dependency?) {
        guard old != new else { return }
        let before = Self.pair(task, old.other, blockedBy: old.blockedBy)
        let after = new.map { Self.pair(task, $0.other, blockedBy: $0.blockedBy) }
        change { try store.replaceLink(before, with: after) }
    }

    /// The task's dependencies: what blocks it, then what it blocks.
    static func dependencies(of task: TaskItem) -> [Dependency] {
        task.blockedBy.map { Dependency(other: $0, blockedBy: true) } + task.blocks.map { Dependency(other: $0, blockedBy: false) }
    }

    func addComment(_ id: Int64, _ body: String) {
        change { try store.addComment(to: id, body: body, author: "me") }
    }

    func editComment(_ commentID: Int64, _ body: String) {
        change { _ = try store.editComment(commentID, body: body) }
    }

    func deleteComment(_ commentID: Int64) {
        change { try store.deleteComment(commentID) }
    }

    // MARK: - Projects

    func createProject(_ name: String) {
        change {
            let project = try store.createProject(name)
            projectFilter = project.name
        }
    }

    func renameProject(_ name: String, to newName: String) {
        change {
            try store.renameProject(name, to: newName)
            moveDrafts(of: name, to: newName.trimmingCharacters(in: .whitespaces))
            projectFilter = projectFilter == name ? newName.trimmingCharacters(in: .whitespaces) : projectFilter
        }
    }

    func setProjectColor(_ name: String, _ color: Int) {
        change { try store.setProjectColor(name, color) }
    }

    func deleteProject(_ name: String) {
        change {
            try store.deleteProject(name)
            moveDrafts(of: name, to: nil)
            projectFilter = projectFilter == name ? nil : projectFilter
        }
    }

    // MARK: - Fields

    /// Creates a field, or replaces an existing one's name, options and option colours.
    /// What the field editor saves: name, options, a number's prefix and suffix, and its projects (nil: all).
    func saveField(original: String?, name: String, type: FieldType, options: [String], colors: [Int], prefix: String = "",
                   suffix: String = "", projects: [String]? = nil) {
        change {
            if let original = original {
                _ = try store.updateField(original, newName: name, options: options, colors: colors, prefix: prefix, suffix: suffix,
                                          projects: .some(projects))
            } else {
                _ = try store.createField(name: name, type: type, options: options, colors: colors, prefix: prefix, suffix: suffix,
                                          projects: projects)
            }
        }
    }

    func deleteField(_ name: String) {
        change { try store.deleteField(name) }
    }

    func saveSettings(_ settings: WorkSettings) {
        change { try store.saveSettings(settings) }
    }

    // MARK: - Dates

    /// Sets a task's dates as picked; a range whose ends meet becomes a single due date.
    func setDates(_ id: Int64, start: String?, due: String?) {
        var changes = TaskChanges()
        changes.startDate = .some(start == due ? nil : start)
        changes.dueDate = .some(due ?? start)
        update(id, changes)
    }

    func clearDates(_ id: Int64) {
        setDates(id, start: nil, due: nil)
    }

    /// The result of clicking `day` in the date picker: it goes into the active field and the other end stays,
    /// unless the two would cross; then the other end moves to the same day (a single date).
    static func pick(_ day: String, start: String?, due: String?, editingStart: Bool) -> (start: String?, due: String?) {
        if editingStart {
            return (day, due.map { max($0, day) } ?? day)
        }
        return (start.map { min($0, day) }, day)
    }
}

/// A question before something goes for good, drawn by `ModalLayer` as the app's own card: title, message, and
/// the button that does it (in the danger colour) beside Cancel.
struct Confirmation {
    let title: String
    let message: String
    let action: String
    let run: () -> Void
}

/// One dependency as the task's panel shows it: the other task, and whether it blocks this one.
struct Dependency: Equatable {
    let other: Int64
    let blockedBy: Bool
}

/// Opens the field sheet for a new field (nil) or an existing one.
struct FieldSheetRequest: Identifiable, Equatable {
    let id = UUID()
    let field: CustomField?
}

/// A one-line question for a name.
enum NamePrompt: Identifiable, Equatable {
    case newProject, renameProject(String), newSection, renameSection(BoardColumn)
    case newView(ViewMode), saveViewAs(SavedView), renameView(SavedView)

    var id: String {
        title + initial
    }

    /// View names have a length limit; project and section names do not.
    var maxLength: Int? {
        viewTitle.isEmpty ? nil : SavedView.maxName
    }

    /// What the name field keeps of the typed text: all of it, or up to the limit.
    func limit(_ text: String) -> String {
        maxLength.map { String(text.prefix($0)) } ?? text
    }

    var title: String {
        switch self {
        case .newProject: return "New project"
        case .renameProject: return "Rename project"
        case .newSection: return "New section"
        case .renameSection: return "Rename section"
        default: return viewTitle
        }
    }

    var viewTitle: String {
        switch self {
        case .newView(let kind): return "New \(kind.rawValue.lowercased()) view"
        case .saveViewAs: return "Save as new view"
        case .renameView: return "Rename view"
        default: return ""
        }
    }

    var initial: String {
        switch self {
        case .renameProject(let name): return name
        case .renameSection(let column): return column.title
        default: return viewInitial
        }
    }

    var viewInitial: String {
        switch self {
        case .newView(let kind): return kind.rawValue
        case .saveViewAs(let view): return "\(view.name) copy"
        case .renameView(let view): return view.name
        default: return ""
        }
    }
}

extension AppModel {
    func submit(_ prompt: NamePrompt, _ text: String) {
        namePrompt = nil
        switch prompt {
        case .newProject: createProject(text)
        case .renameProject(let name): renameProject(name, to: text)
        case .newSection: addSection(text)
        case .renameSection(let column): renameSection(column, to: text)
        default: submitView(prompt, text)
        }
    }

    func submitView(_ prompt: NamePrompt, _ text: String) {
        switch prompt {
        case .newView(let kind): createView(kind, name: text)
        case .saveViewAs: saveViewAsNew(text)
        case .renameView(let view): renameView(view.id, to: text)
        default: break
        }
    }
}

/// What is being dragged: a task (from a workload day when `day` is set), a section header or a list column.
enum DragItem: Equatable {
    case task(Int64, day: String?)
    case section(String)
    case column(String)
    case view(String)
}

/// The task open in the detail panel (see `AppModel.selection`).
final class Selection: ObservableObject {
    @Published var id: Int64?

    /// Whether `task` is the open one, sent only when that changes: each row listens to its own answer.
    func isSelected(_ task: Int64) -> AnyPublisher<Bool, Never> {
        $id.map { $0 == task }.removeDuplicates().eraseToAnyPublisher()
    }
}
