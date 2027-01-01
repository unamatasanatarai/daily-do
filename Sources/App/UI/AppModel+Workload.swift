import AppKit

/// How much time one screen of the workload covers.
enum WorkloadZoom: String, CaseIterable, Identifiable {
    case daysLarge = "Days (large)", daysSmall = "Days (small)", weeks = "Weeks", months = "Months"

    var id: String { rawValue }

    /// Wide to narrow columns: larger and smaller magnifiers, then a week and a month of the calendar.
    var icon: String {
        [.daysLarge: "plus.magnifyingglass", .daysSmall: "minus.magnifyingglass", .weeks: "calendar", .months: "calendar.circle"][self]
            ?? "calendar"
    }

    var dayWidth: Double {
        [.daysLarge: 64, .daysSmall: 40, .weeks: 18, .months: 7][self] ?? 64
    }

    /// Days the ‹ › buttons move.
    var step: Int {
        [.daysLarge: 7, .daysSmall: 14, .weeks: 28, .months: 91][self] ?? 7
    }
}

/// A task drawn on the timeline from day index `first` to `last` (clipped to what is shown).
struct WorkloadBar: Identifiable, Equatable {
    let task: TaskItem
    let first: Int
    let last: Int

    var id: Int64 { task.id }
}

/// One group of the workload: its tasks packed into lanes, and its own hours per day.
struct WorkloadKey: Equatable {
    let tasks: [TaskItem]
    let fields: [CustomField]
    let projects: [ProjectSummary]
    let settings: WorkSettings
    let state: ViewState
    let projectFilter: String?
    let search: String
    let start: String
    let visibleDays: Int
    let draggingBar: Int64?
}

struct WorkloadGroup: Identifiable, Equatable {
    let id: String
    let title: String
    let colorIndex: Int
    let lanes: [[WorkloadBar]]
    let days: [WorkloadDay]
}

/// A month's label over the day numbers.
/// The timeline's sideways scroll. The timeline sits in a native scroll view, drawn a screenful wider on each
/// side than the window, so scrolling is AppKit moving one picture. `offset` is how far past `workloadStart`
/// the view is scrolled; near the drawn edge the model moves the start date and this puts the view back.
final class WorkloadScroll: NSObject, ObservableObject {
    @Published var offset = 0.0
    /// The width of the days drawn before `workloadStart`.
    var margin = 0.0
    private(set) weak var view: NSScrollView?
    /// Hears the user scroll, with the new offset.
    var scrolled: (Double) -> Void = { _ in }
    /// Hears the scroll come to rest, momentum included: only then are days loaded. Loading while it moves puts
    /// the view back under a running scroll, which then races ahead by years.
    var settled: () -> Void = {}
    private var placing = false
    /// A trackpad scroll is under way, its momentum included.
    private(set) var live = false
    private(set) var settleTimer: Timer?

    func attach(_ scrollView: NSScrollView) {
        guard view !== scrollView else { return }
        NotificationCenter.default.removeObserver(self)
        view = scrollView
        scrollView.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        center.addObserver(self, selector: #selector(liveStarted), name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        center.addObserver(self, selector: #selector(liveEnded), name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
        place()
    }

    /// Scrolls the view to where `offset` says.
    func place() {
        guard let view = view else { return }
        placing = true
        view.contentView.scroll(to: NSPoint(x: margin + offset, y: view.contentView.bounds.origin.y))
        view.reflectScrolledClipView(view.contentView)
        placing = false
    }

    @objc func boundsChanged() {
        guard !placing, let x = view?.contentView.bounds.origin.x else { return }
        scrolled(Double(x) - margin)
        settleSoon()
    }

    @objc func liveStarted() {
        live = true
    }

    /// A trackpad scroll ends after its momentum has run out.
    @objc func liveEnded() {
        live = false
        settleSoon()
    }

    /// Waits for the scroll to rest: every scroll step starts the wait again. A mouse wheel sends no live-scroll
    /// notifications, so the quiet time alone says it has stopped.
    func settleSoon() {
        settleTimer?.invalidate()
        settleTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in self?.settle() }
    }

    /// Hands over to the model once nothing scrolls any more.
    func settle() {
        settleTimer = nil
        if !live {
            settled()
        }
    }
}

struct MonthSpan: Equatable {
    let title: String
    let first: Int
    let count: Int
}

extension AppModel {
    var zoom: WorkloadZoom {
        WorkloadZoom(rawValue: state.zoom) ?? .daysLarge
    }

    /// The workload starts the Monday before this week, so the recent past stays in view.
    static func workloadAnchor(_ today: String) -> String {
        Day.adding(-7, to: Day.mondayOfWeek(today) ?? today) ?? today
    }

    var workloadDates: [String] {
        workloadData.dates
    }

    /// Everything the workload's numbers depend on. The view is drawn again on every point of a sideways scroll;
    /// while none of these change the groups and day totals are reused instead of worked out again.
    var workloadKey: WorkloadKey {
        WorkloadKey(tasks: tasks, fields: fields, projects: projects, settings: settings, state: state, projectFilter: projectFilter, search: search,
                    start: workloadStart, visibleDays: workloadVisibleDays, draggingBar: draggingBar)
    }

    var workloadData: (dates: [String], groups: [WorkloadGroup], days: [WorkloadDay]) {
        let key = workloadKey
        if let cache = workloadCache, cache.key == key {
            return (cache.dates, cache.groups, cache.days)
        }
        let first = Day.adding(-workloadPad, to: workloadStart) ?? workloadStart
        let dates = Day.range(first, Day.adding(workloadVisibleDays - 1 + workloadPad, to: workloadStart) ?? workloadStart)
        let groups = makeWorkloadGroups(dates)
        let days = Store.workload(days: dates, tasks: workloadTasks, settings: settings)
        workloadCache = (key, dates, groups, days)
        return (dates, groups, days)
    }

    /// Days drawn beyond each edge: a screenful, so scrolling only moves the picture until it nears their end.
    var workloadPad: Int {
        workloadVisibleDays
    }

    func shiftWorkload(_ direction: Int) {
        workloadStart = Day.adding(direction * zoom.step, to: workloadStart) ?? workloadStart
        workloadScroll.offset = 0
        workloadScroll.place()
    }

    func showToday() {
        workloadStart = Self.workloadAnchor(today)
        workloadScroll.offset = 0
        workloadScroll.place()
    }

    /// Fits the timeline to its width: enough days to fill it, and its edges for dragging.
    func fitTimeline(width: Double, left: Double) {
        let days = Int((width / zoom.dayWidth).rounded(.up)) + 1
        timelineEdges = left...(left + width)
        if days != workloadVisibleDays {
            workloadVisibleDays = days
        }
    }

    /// Scrolls the timeline by points (positive is later). Whole days move the start date, the rest stays as offset.
    /// Scrolls the timeline from code (dragging a bar near an edge).
    func scrollWorkload(by points: Double) {
        dragScroll += points
        moveWorkload(to: workloadOffset + points)
        workloadScroll.place()
    }

    /// The user scrolled the timeline natively: only the picture moves, within the days already drawn.
    func workloadScrolled(to offset: Double) {
        dragScroll += offset - workloadOffset
        workloadScroll.offset = offset
    }

    /// The scroll has stopped. When it ended near the drawn edge, the days move into the start date and the view
    /// is put back by the days the start moved, so what is on screen stays put.
    func workloadSettled() {
        if moveWorkload(to: workloadOffset) {
            workloadScroll.place()
        }
    }

    /// Within three quarters of the drawn margin only the offset changes; past it, whole days move into the
    /// start date (the days are drawn again) and the rest stays as offset. True when the start moved.
    @discardableResult
    private func moveWorkload(to offset: Double) -> Bool {
        if abs(offset) <= Double(workloadPad) * zoom.dayWidth * 0.75 {
            workloadScroll.offset = offset
            return false
        }
        let split = Self.split(offset, dayWidth: zoom.dayWidth)
        workloadStart = Day.adding(split.days, to: workloadStart) ?? workloadStart
        workloadScroll.offset = split.rest
        return true
    }

    /// Whole days in a scroll distance, and the points left over (0 up to one day).
    static func split(_ points: Double, dayWidth: Double) -> (days: Int, rest: Double) {
        let days = Int((points / dayWidth).rounded(.down))
        return (days, points - Double(days) * dayWidth)
    }

    /// While a bar is dragged near an edge the timeline scrolls on its own, faster the closer it gets.
    func scrollAtEdge(_ speed: Double) {
        edgeSpeed = speed
        guard speed != 0 else {
            edgeTimer?.invalidate()
            edgeTimer = nil
            return
        }
        guard edgeTimer == nil else { return }
        edgeTimer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            self.map { $0.scrollWorkload(by: $0.edgeSpeed) }
        }
    }

    /// Points per tick: up to 16 inside the 60 points next to an edge, 0 elsewhere.
    static func edgeSpeed(at x: Double, edges: ClosedRange<Double>) -> Double {
        let zone = 60.0
        let before = min(x - edges.lowerBound - zone, 0)
        let after = max(x - edges.upperBound + zone, 0)
        return max(min((before + after) / zone, 1), -1) * 16
    }

    /// The start of a bar drag: the timeline has not moved under it yet.
    /// Moves the highlight to the column under the dragged bar's left end; published only when it changes, so a
    /// drag does not redraw the timeline on every point.
    func hoverColumn(first: Int, offset: Double) {
        let column = first + Int((offset / zoom.dayWidth).rounded())
        if column != dropColumn {
            dropColumn = column
        }
    }

    func beginBarDrag(_ id: Int64) {
        draggingBar = id
        dragScroll = 0
    }

    /// The end of a bar drag: whole days from the pointer's travel plus what the timeline scrolled.
    func endBarDrag(_ translation: Double) -> Int {
        scrollAtEdge(0)
        let days = Int(((translation + dragScroll) / zoom.dayWidth).rounded())
        draggingBar = nil
        dragScroll = 0
        dropColumn = nil
        return days
    }

    /// The filters apply, except that completed tasks follow the "Count completed" option instead.
    var workloadTasks: [TaskItem] {
        var filter = TaskFilter()
        filter.project = projectFilter
        return tasks.filter { Store.matches($0, filter) && passesDue($0) && passesFields($0) && (!state.blockedOnly || $0.isBlocked) }
            .filter { (state.countCompleted || !$0.completed) && passesSearch($0) }
    }

    func workloadDays() -> [WorkloadDay] {
        workloadData.days
    }

    var unscheduledTasks: [TaskItem] {
        workloadTasks.filter { $0.dueDate == nil && !$0.completed }
    }

    /// One group per section of the grouping (a single unnamed group without grouping); empty groups are left out.
    func workloadGroups() -> [WorkloadGroup] {
        workloadData.groups
    }

    private func makeWorkloadGroups(_ dates: [String]) -> [WorkloadGroup] {
        let scheduled = Set(workloadTasks.filter { $0.dueDate != nil }.map(\.id))
        let sections = grouping == .none
            ? [BoardColumn(id: "all", title: "", value: nil, colorIndex: 0, tasks: workloadTasks)]
            : columns(of: workloadTasks)
        return sections.compactMap { section in
            let tasks = section.tasks.filter { scheduled.contains($0.id) }
            let bars = Self.bars(tasks, dates, keep: draggingBar)
            guard !bars.isEmpty else { return nil }
            return WorkloadGroup(id: section.id, title: section.title, colorIndex: section.colorIndex, lanes: Self.pack(bars, pillDays: pillDays),
                                 days: Store.workload(days: dates, tasks: tasks, settings: settings))
        }
    }

    /// Where each dated task sits among `dates`; tasks wholly outside are left out, except `keep` (a bar being
    /// dragged), which stays where it is, unclipped, so it follows the pointer while the timeline scrolls.
    static func bars(_ tasks: [TaskItem], _ dates: [String], keep: Int64? = nil) -> [WorkloadBar] {
        guard let firstDay = dates.first, let lastDay = dates.last else { return [] }
        return tasks.compactMap { $0.id == keep ? unclipped($0, firstDay) : bar($0, firstDay, lastDay) }
    }

    static func bar(_ task: TaskItem, _ firstDay: String, _ lastDay: String) -> WorkloadBar? {
        guard let span = span(of: task), span.due >= firstDay, span.start <= lastDay else { return nil }
        return WorkloadBar(task: task, first: index(max(span.start, firstDay), from: firstDay), last: index(min(span.due, lastDay), from: firstDay))
    }

    static func unclipped(_ task: TaskItem, _ firstDay: String) -> WorkloadBar? {
        span(of: task).map { WorkloadBar(task: task, first: index($0.start, from: firstDay), last: index($0.due, from: firstDay)) }
    }

    /// A task's first and last day; a single due date is both.
    static func span(of task: TaskItem) -> (start: String, due: String)? {
        task.dueDate.map { (task.startDate ?? $0, $0) }
    }

    static func index(_ day: String, from first: String) -> Int {
        Day.offset(from: first, to: day) ?? 0
    }

    /// Days a single-date pill covers at this zoom: it is at least 154 points wide so its title fits.
    var pillDays: Int {
        Int((154 / zoom.dayWidth).rounded(.up))
    }

    /// Fewest lanes with no overlapping bars: each bar goes in the first lane that is free from its first day.
    static func pack(_ bars: [WorkloadBar], pillDays: Int = 1) -> [[WorkloadBar]] {
        var lanes: [[WorkloadBar]] = []
        for bar in bars.sorted(by: { ($0.first, $0.last, $0.task.position) < ($1.first, $1.last, $1.task.position) }) {
            if let index = lanes.firstIndex(where: { reach($0.last, pillDays: pillDays) < bar.first }) {
                lanes[index].append(bar)
            } else {
                lanes.append([bar])
            }
        }
        return lanes
    }

    /// The last day index a lane's last bar covers on screen, its title included when that follows a short bar;
    /// -1 for an empty lane.
    static func reach(_ bar: WorkloadBar?, pillDays: Int) -> Int {
        guard let bar = bar else { return -1 }
        return max(bar.last, bar.first + pillDays - 1)
    }

    func monthSpans() -> [MonthSpan] {
        Self.monthSpans(workloadDates)
    }

    static func monthSpans(_ dates: [String]) -> [MonthSpan] {
        var spans: [MonthSpan] = []
        for (index, day) in dates.enumerated() {
            let title = Format.month(day)
            if spans.last?.title == title, let last = spans.popLast() {
                spans.append(MonthSpan(title: title, first: last.first, count: last.count + 1))
            } else {
                spans.append(MonthSpan(title: title, first: index, count: 1))
            }
        }
        return spans
    }

    // MARK: - Rescheduling

    /// Moves a bar by whole days; when `snap` is on, a start that lands on a day off moves on to the next working day.
    func moveBar(_ id: Int64, by days: Int, snap: Bool) {
        guard days != 0, let task = task(id) else { return }
        let moved = Self.shift(task, by: days, snap: snap, settings: settings)
        setDates(id, start: moved.start, due: moved.due)
    }

    static func shift(_ task: TaskItem, by days: Int, snap: Bool, settings: WorkSettings) -> (start: String?, due: String?) {
        guard let due = task.dueDate else { return (nil, nil) }
        let first = Day.adding(days, to: task.startDate ?? due) ?? due
        let extra = snap ? daysToWork(from: first, settings) : 0
        return (task.startDate.flatMap { Day.adding(days + extra, to: $0) }, Day.adding(days + extra, to: due))
    }

    /// Days from `day` to the next working day (0 when it is one); gives up after a week.
    static func daysToWork(from day: String, _ settings: WorkSettings) -> Int {
        (0..<7).first { Day.adding($0, to: day).map(settings.isWorking) ?? false } ?? 0
    }

    /// A bar let go: on the Unscheduled tray it loses its dates, anywhere else it moves by whole days.
    func finishMove(_ id: Int64, by days: Int, toTray: Bool, snap: Bool) {
        if toTray {
            clearDates(id)
        } else {
            moveBar(id, by: days, snap: snap)
        }
    }

    /// Drags one end of a bar; the ends never cross.
    func resizeBar(_ id: Int64, startEdge: Bool, by days: Int) {
        guard days != 0, let task = task(id), let range = Self.resized(task, startEdge: startEdge, by: days) else { return }
        setDates(id, start: range.start, due: range.due)
    }

    static func resized(_ task: TaskItem, startEdge: Bool, by days: Int) -> (start: String, due: String)? {
        guard let span = span(of: task) else { return nil }
        return startEdge
            ? Day.adding(days, to: span.start).map { (min($0, span.due), span.due) }
            : Day.adding(days, to: span.due).map { (span.start, max(span.start, $0)) }
    }

    /// A task dropped from the Unscheduled tray (or another day) lands on `day`.
    func dropOnTimeline(_ day: String) -> Bool {
        guard case .task(let id, let from)? = takeDragged(), let task = task(id) else { return false }
        let offset = from.flatMap { Day.offset(from: $0, to: day) }
        guard let days = offset, task.dueDate != nil else {
            setDates(id, start: nil, due: day)
            return true
        }
        moveBar(id, by: days, snap: false)
        return true
    }

    func dropOnUnscheduled() -> Bool {
        guard case .task(let id, _)? = takeDragged() else { return false }
        clearDates(id)
        return true
    }

    func day(at index: Int) -> String? {
        let dates = workloadDates
        return dates.indices.contains(index) ? dates[index] : nil
    }
}
