import SwiftUI

/// Hours planned per day against capacity, as a timeline. Bars drag to move (⌥ keeps weekends) and their ends drag
/// to resize; tasks from the Unscheduled tray drop onto a day; a bar dropped on the tray loses its dates.
/// The timeline has no ends: it draws only the days that fit, and scrolling sideways (trackpad, or shift and the
/// wheel) moves its start date. Dragging a bar near either edge scrolls it too.
struct WorkloadView: View {
    @EnvironmentObject var model: AppModel

    static let labelWidth: CGFloat = 210
    static let headerHeight: CGFloat = 58
    static let totalHeight: CGFloat = 130
    static let groupHeight: CGFloat = 52
    static let laneHeight: CGFloat = 36

    var body: some View {
        // While searching, only the groups with a match.
        let groups = model.workloadGroups().filter { model.search.isEmpty || !$0.lanes.isEmpty }
        let days = model.workloadDays()
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(Double(proxy.size.width - Self.labelWidth), 1)
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        WorkloadLabels(groups: groups)
                            .frame(width: Self.labelWidth)
                        ScrollView(.horizontal, showsIndicators: false) {
                            WorkloadTimeline(groups: groups, days: days)
                                .frame(minHeight: proxy.size.height, alignment: .top)
                                .background(ScrollHook(scroll: model.workloadScroll, margin: Double(model.workloadPad) * model.zoom.dayWidth))
                        }
                        .frame(width: width, alignment: .leading)
                    }
                    .frame(minHeight: proxy.size.height, alignment: .top)
                }
                .onAppear { model.fitTimeline(width: width, left: Double(Self.labelWidth)) }
                .onChange(of: width) { model.fitTimeline(width: $0, left: Double(Self.labelWidth)) }
                .onChange(of: model.zoom) { _ in model.fitTimeline(width: width, left: Double(Self.labelWidth)) }
            }
            UnscheduledTray()
        }
    }
}

/// Sits inside the timeline's scroll view and hands that NSScrollView to `WorkloadScroll`, with the margin.
struct ScrollHook: NSViewRepresentable {
    let scroll: WorkloadScroll
    let margin: Double

    func makeNSView(context: Context) -> HookView {
        HookView()
    }

    func updateNSView(_ view: HookView, context: Context) {
        view.scroll = scroll
        if scroll.margin != margin {
            scroll.margin = margin
            scroll.place()
        }
    }

    final class HookView: NSView {
        weak var scroll: WorkloadScroll?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let scrollView = enclosingScrollView else { return }
            DispatchQueue.main.async { [weak self] in self?.scroll?.attach(scrollView) }
        }
    }
}

/// ‹ Today › and the zoom menu, shown in the toolbar.
struct WorkloadNavigation: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", help: "Earlier") { model.shiftWorkload(-1) }
            Button("Today") { model.showToday() }.buttonStyle(ToolbarButtonStyle()).fixedSize()
            IconButton(symbol: "chevron.right", help: "Later") { model.shiftWorkload(1) }
            DropMenu(items: {
                [.header("See capacity over time")]
                    + WorkloadZoom.allCases.map { zoom in
                        .action(zoom.rawValue, icon: .symbol(zoom.icon), checked: model.zoom == zoom) { model.state.zoom = zoom.rawValue }
                    }
            }) {
                ToolLabel(title: model.zoom.rawValue, icon: "plus.magnifyingglass")
            }
            .buttonStyle(ToolbarButtonStyle())
            .fixedSize()
            .help("Zoom")
            .padding(.leading, 4)
        }
    }
}

/// The left column: "Total Estimate", then each group's title with its lanes' space.
struct WorkloadLabels: View {
    @EnvironmentObject var model: AppModel
    let groups: [WorkloadGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: WorkloadView.headerHeight)
            HStack(spacing: 8) {
                Image(systemName: "number")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.inkSoft)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.sunken))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total \(model.hoursTitle)").font(.system(size: 13, weight: .semibold))
                    Text("\(Format.number(model.settings.capacityHours)) h capacity").font(.system(size: 11)).foregroundColor(Theme.inkSoft)
                }
            }
            .padding(.leading, 16)
            .frame(height: WorkloadView.totalHeight, alignment: .center)
            Hairline()
            ForEach(groups) { group in
                if model.grouping != .none {
                    Button { model.toggleCollapsed(Self.column(group)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: model.isCollapsed(Self.column(group)) ? "chevron.right" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                            RoundedRectangle(cornerRadius: 3).fill(Theme.chipFill(group.colorIndex)).frame(width: 12, height: 12)
                            Text(group.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer()
                        }
                        .padding(.leading, 12)
                        .frame(height: WorkloadView.groupHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ClickableButtonStyle())
                    .background(Theme.muted)
                }
                Spacer().frame(height: WorkloadLanes.height(group, collapsed: model.isCollapsed(Self.column(group))))
                Hairline()
            }
        }
    }

    /// The section a group came from, for its collapsed state.
    static func column(_ group: WorkloadGroup) -> BoardColumn {
        BoardColumn(id: group.id, title: group.title, value: nil, colorIndex: group.colorIndex, tasks: [])
    }
}

/// Day columns with the header, total chart, each group's chart and lanes; tasks drop onto a day.
struct WorkloadTimeline: View {
    @EnvironmentObject var model: AppModel
    let groups: [WorkloadGroup]
    let days: [WorkloadDay]

    var body: some View {
        let width = model.zoom.dayWidth
        VStack(alignment: .leading, spacing: 0) {
            TimelineHeader(dayWidth: width)
            LoadChart(days: days, dayWidth: width, height: WorkloadView.totalHeight, showsNumbers: width >= 30, hoverable: true)
            Hairline()
            ForEach(groups) { group in
                if model.grouping != .none {
                    LoadStrip(days: group.days, dayWidth: width, height: WorkloadView.groupHeight, capacity: model.settings.capacityHours)
                        .background(Theme.muted)
                }
                WorkloadLanes(group: group, dayWidth: width)
                Hairline()
            }
            Spacer(minLength: 120)
        }
        .frame(width: width * Double(days.count), alignment: .leading)
        .background(DayShading(days: days, dayWidth: width))
        .onDrop(of: [.plainText], delegate: TimelineDrop(model: model, dayWidth: width))
    }
}

/// Finds the day under the pointer for a task dropped from the tray.
struct TimelineDrop: DropDelegate {
    let model: AppModel
    let dayWidth: Double

    /// The change waits until the drag session has ended: removing the dragged chip from the tray while AppKit
    /// is still finishing the drop can freeze the window on macOS 12.
    func performDrop(info: DropInfo) -> Bool {
        guard let day = model.day(at: Int(info.location.x / dayWidth)) else { return false }
        DispatchQueue.main.async { _ = model.dropOnTimeline(day) }
        return true
    }
}

/// Weekend and day-off columns shaded, today marked with an accent line.
struct DayShading: View {
    @EnvironmentObject var model: AppModel
    let days: [WorkloadDay]
    let dayWidth: Double

    /// One drawing for every column: hundreds of small views each made the timeline slow to scroll when zoomed out.
    var body: some View {
        let today = model.today
        let working = days.map { model.settings.isWorking($0.date) }
        let target = model.dropColumn
        Canvas { context, size in
            for (index, day) in days.enumerated() {
                let x = Double(index) * dayWidth
                let column = CGRect(x: x, y: 0, width: dayWidth, height: size.height)
                context.fill(Path(column), with: .color(Theme.dayFill(working: working[index], today: day.date == today)))
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(Theme.grid))
                if index == target {
                    context.fill(Path(column), with: .color(Theme.accentSoft))
                    context.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(Theme.accent.opacity(0.6)))
                }
                if day.date == today {
                    context.fill(Path(CGRect(x: x + dayWidth / 2 - 0.75, y: 0, width: 1.5, height: size.height)),
                                 with: .color(Theme.accent.opacity(0.8)))
                }
            }
        }
    }
}

/// A group's load: the same stepped area as `LoadChart`, drawn in one go (groups show no numbers or hover card).
struct LoadStrip: View {
    let days: [WorkloadDay]
    let dayWidth: Double
    let height: CGFloat
    let capacity: Double

    var body: some View {
        let scale = LoadChart.scale(days, capacity: capacity)
        let chartHeight = Double(height) - 10
        Canvas { context, size in
            for (index, day) in days.enumerated() where day.hours > 0 {
                let load = Theme.load(hours: day.hours, capacity: day.capacity)
                let barHeight = chartHeight * min(day.hours / scale, 1)
                let top = Double(size.height) - barHeight
                let x = Double(index) * dayWidth
                context.fill(Path(CGRect(x: x, y: top, width: dayWidth, height: barHeight)), with: .color(Theme.loadFill(load).opacity(0.85)))
                context.fill(Path(CGRect(x: x, y: top, width: dayWidth, height: 1.5)), with: .color(Theme.loadColor(load)))
            }
        }
        .frame(height: height)
        .overlay(CapacityLine(fraction: capacity / scale).frame(height: chartHeight), alignment: .bottom)
        .allowsHitTesting(false)
    }
}

/// Month names over day numbers; today gets an accent dot.
struct TimelineHeader: View {
    @EnvironmentObject var model: AppModel
    let dayWidth: Double

    var body: some View {
        let dates = model.workloadDates
        VStack(alignment: .leading, spacing: 0) {
            MonthRow(spans: model.monthSpans(), dayWidth: dayWidth, margin: Double(model.workloadPad) * dayWidth, scroll: model.workloadScroll)
            // Shading, lines, numbers and today's dot are one drawing: a view per day made scrolling slow.
            ZStack(alignment: .topLeading) {
                DayShading(days: dates.map { WorkloadDay(date: $0, hours: 0, entries: [], capacity: 0) }, dayWidth: dayWidth)
                DayNumbers(dates: dates, dayWidth: dayWidth)
            }
            .frame(width: dayWidth * Double(dates.count), height: 34, alignment: .topLeading)
            .background(Theme.surface)
        }
        .frame(height: WorkloadView.headerHeight)
        // Opaque, so the day grid behind the timeline does not show through the month row; the day row draws
        // the same lines as the days below it, so each column's edge runs unbroken from the number down.
        .background(Theme.surface)
        .overlay(Hairline(), alignment: .bottom)
    }

    /// The days that show a number.
    static func labelled(_ dates: [String], dayWidth: Double) -> [Int] {
        dates.indices.filter { !label(dates[$0], dayWidth: dayWidth).isEmpty }
    }

    /// Every day number when there is room; only Mondays when zoomed out.
    static func label(_ day: String, dayWidth: Double) -> String {
        dayWidth >= 16 || Day.weekday(day) == 2 ? Format.dayNumber(day) : ""
    }
}

/// The day numbers of the header (Mondays only when zoomed out), today's in bold over an accent dot.
struct DayNumbers: View {
    @EnvironmentObject var model: AppModel
    let dates: [String]
    let dayWidth: Double

    var body: some View {
        let today = model.today
        let labelled = TimelineHeader.labelled(dates, dayWidth: dayWidth)
        let working = labelled.map { model.settings.isWorking(dates[$0]) }
        Canvas { context, _ in
            for (position, index) in labelled.enumerated() {
                let x = (Double(index) + 0.5) * dayWidth
                context.draw(Self.number(dates[index], dayWidth: dayWidth, today: today, working: working[position]), at: CGPoint(x: x, y: 15))
                if dates[index] == today {
                    context.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: 26, width: 5, height: 5)), with: .color(Theme.accent))
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// Larger when there is room, bold for today, greyed on days off.
    static func number(_ day: String, dayWidth: Double, today: String, working: Bool) -> Text {
        Text(TimelineHeader.label(day, dayWidth: dayWidth))
            .font(.system(size: dayWidth >= 30 ? 12.5 : 9.5, weight: day == today ? .bold : .regular))
            .foregroundColor(working ? Theme.ink : Theme.inkSoft)
    }
}

/// Month names over their days. A month that began off screen keeps its name at the visible left edge.
struct MonthRow: View {
    let spans: [MonthSpan]
    let dayWidth: Double
    let margin: Double
    @ObservedObject var scroll: WorkloadScroll

    var body: some View {
        let left = margin + scroll.offset
        HStack(spacing: 0) {
            ForEach(spans, id: \.first) { span in
                Text(span.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.inkSoft)
                    .lineLimit(1)
                    .padding(.leading, Self.inset(start: Double(span.first) * dayWidth, width: Double(span.count) * dayWidth, left: left))
                    .frame(width: dayWidth * Double(span.count), height: 24, alignment: .leading)
                    .overlay(Rectangle().fill(Theme.border).frame(width: 1), alignment: .leading)
            }
        }
    }

    /// 8 points into the month, or 8 points past the visible left edge while the month runs on from there;
    /// it stops 120 points short of the month's end, where the next name takes over.
    static func inset(start: Double, width: Double, left: Double) -> Double {
        min(max(8, left - start + 8), max(8, width - 120))
    }
}

/// A stepped area of hours per day, coloured by load, with a dashed capacity line. The total row shows each day's
/// number and a card with the breakdown on hover.
struct LoadChart: View {
    @EnvironmentObject var model: AppModel
    let days: [WorkloadDay]
    let dayWidth: Double
    let height: CGFloat
    let showsNumbers: Bool
    let hoverable: Bool
    @State private var hovered: String?

    var body: some View {
        let scale = Self.scale(days, capacity: model.settings.capacityHours)
        let chartHeight = Double(height) - (showsNumbers ? 34 : 10)
        // The numbers and steps are one drawing; only days with hours get a hover area, for the card.
        LoadColumns(days: days, dayWidth: dayWidth, chartHeight: chartHeight, scale: scale, showsNumbers: showsNumbers, hovered: hovered)
            .frame(height: height, alignment: .bottom)
            .overlay(HStack(spacing: 0) {
                ForEach(days, id: \.date) { day in
                    if day.hours > 0 && hoverable {
                        Color.clear.frame(width: dayWidth).contentShape(Rectangle())
                            .onHover { hovered = Self.hovered(hovered, day.date, inside: $0, enabled: hoverable) }
                    } else {
                        Color.clear.frame(width: dayWidth)
                    }
                }
            }, alignment: .leading)
        .overlay(CapacityLine(fraction: model.settings.capacityHours / scale).frame(height: chartHeight), alignment: .bottom)
        .overlay(hoverCard, alignment: .topLeading)
        .zIndex(hovered == nil ? 0 : 10)
    }

    @ViewBuilder private var hoverCard: some View {
        if let date = hovered, let index = days.firstIndex(where: { $0.date == date }) {
            DayLoadCard(day: days[index])
                .offset(x: CGFloat(Double(index + 1) * dayWidth + 4), y: height - 20)
        }
    }

    /// The day the hover card is for after the pointer enters or leaves `day`.
    static func hovered(_ current: String?, _ day: String, inside: Bool, enabled: Bool) -> String? {
        guard enabled else { return nil }
        if inside {
            return day
        }
        return current == day ? nil : current
    }

    /// The hours that fill the chart's height: at least 1.25 × capacity, more when a day is busier.
    static func scale(_ days: [WorkloadDay], capacity: Double) -> Double {
        max(days.map(\.hours).max() ?? 0, capacity * 1.25, 1)
    }
}

/// Every day's step and number, drawn in one go.
struct LoadColumns: View {
    let days: [WorkloadDay]
    let dayWidth: Double
    let chartHeight: Double
    let scale: Double
    let showsNumbers: Bool
    let hovered: String?

    var body: some View {
        Canvas { context, size in
            for (index, day) in days.enumerated() where day.hours > 0 {
                let load = Theme.load(hours: day.hours, capacity: day.capacity)
                let barHeight = chartHeight * min(day.hours / scale, 1)
                let x = Double(index) * dayWidth
                let top = Double(size.height) - barHeight
                context.fill(Path(CGRect(x: x, y: top, width: dayWidth, height: barHeight)),
                             with: .color(Theme.loadFill(load).opacity(hovered == day.date ? 1 : 0.85)))
                context.fill(Path(CGRect(x: x, y: top, width: dayWidth, height: 1.5)), with: .color(Theme.loadColor(load)))
                if showsNumbers {
                    let number = Text(LoadColumn.number(day.hours)).font(.system(size: 12, weight: .semibold))
                        .foregroundColor(LoadColumn.numberColor(load))
                    context.draw(number, at: CGPoint(x: x + dayWidth / 2, y: 8), anchor: .top)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// How a day's total is written in the total row.
enum LoadColumn {
    /// The day's hours, blank when there are none.
    static func number(_ hours: Double) -> String {
        hours > 0 ? Format.number(hours) : ""
    }

    static func numberColor(_ load: Theme.Load) -> Color {
        load == .over ? Theme.danger : Theme.ink
    }
}

/// A dashed line at the capacity.
struct CapacityLine: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let y = proxy.size.height * (1 - min(fraction, 1))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: proxy.size.width, y: y))
            }
            .stroke(Theme.inkSoft.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .allowsHitTesting(false)
    }
}

/// The hover card: the day, its estimate by project, capacity and what is left.
struct DayLoadCard: View {
    @EnvironmentObject var model: AppModel
    let day: WorkloadDay

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Format.longDate(day.date)).font(.system(size: 13, weight: .semibold))
            Hairline()
            row(model.hoursTitle, Format.hours(day.hours), bold: true)
            ForEach(day.byProject, id: \.project) { item in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.pastel(model.projectColor(item.project))).frame(width: 9, height: 9)
                    row(item.project.isEmpty ? "No project" : item.project, Format.hours(item.hours), bold: false)
                }
            }
            Hairline()
            row("Capacity", Format.hours(day.capacity), bold: true)
            row("Available capacity", Format.hours(day.available), bold: true)
                .foregroundColor(day.available < 0 ? Theme.danger : Theme.ink)
        }
        .font(.system(size: 12))
        .frame(width: 220)
        .card()
        .allowsHitTesting(false)
    }

    func row(_ label: String, _ value: String, bold: Bool) -> some View {
        HStack {
            Text(label).fontWeight(bold ? .semibold : .regular)
            Spacer()
            Text(value).fontWeight(bold ? .semibold : .regular)
        }
    }
}

/// A group's tasks, one lane per row of non-overlapping bars.
struct WorkloadLanes: View {
    @EnvironmentObject var model: AppModel
    let group: WorkloadGroup
    let dayWidth: Double

    /// Every bar with its lane, flat: one view draws them all, so a bar that changes lane while the timeline
    /// scrolls keeps its drag.
    static func placed(_ group: WorkloadGroup) -> [(bar: WorkloadBar, lane: Int)] {
        group.lanes.enumerated().flatMap { lane, bars in bars.map { ($0, lane) } }
    }

    static func height(_ group: WorkloadGroup, collapsed: Bool) -> CGFloat {
        collapsed ? 0 : CGFloat(group.lanes.count) * WorkloadView.laneHeight + 12
    }

    var body: some View {
        let collapsed = model.grouping != .none && model.isCollapsed(WorkloadLabels.column(group))
        // All the group's bars are one AppKit view (`BarLanesView`), which also handles their drags.
        LanesCanvas(bars: collapsed ? [] : Self.placed(group), model: model, dayWidth: dayWidth)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height(group, collapsed: collapsed))
    }
}

/// Open tasks without dates; drag one onto a day, or a bar here to clear its dates.
struct UnscheduledTray: View {
    @EnvironmentObject var model: AppModel
    @State private var open = true
    @State private var targeted = false

    var body: some View {
        let tasks = model.unscheduledTasks
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                    Text("Unscheduled (\(tasks.count))").font(.system(size: 13, weight: .semibold))
                    Text("Drag a task onto a day to schedule it").font(.system(size: 11)).foregroundColor(Theme.inkSoft)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ClickableButtonStyle())
            if open && !tasks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tasks) { TrayChip(task: $0) }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(targeted ? Theme.accentSoft : Theme.muted)
        .overlay(Hairline(), alignment: .top)
        .onDrop(of: [.plainText], isTargeted: $targeted) { _ in
            DispatchQueue.main.async { _ = model.dropOnUnscheduled() }
            return true
        }
    }
}

struct TrayChip: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        let color = model.colorIndex(of: task)
        HStack(spacing: 6) {
            Text(task.estimateHours.map(Format.hours) ?? "–").font(.system(size: 11, weight: .semibold))
            Text(task.title).font(.system(size: 12)).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundColor(Theme.ink)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.barFill(color, completed: false)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.barBorder(color, completed: false)))
        .onTapGesture { model.selectedID = task.id }
        .onDrag { model.beginDrag(task.id) }
    }
}

/// The workload's Options: how bars are coloured and whether completed tasks count. Capacity is in Settings.
struct WorkloadOptions: View {
    @EnvironmentObject var model: AppModel

    func colorChoices() -> [MenuItem] {
        (["project", "none"] + model.selectFields.map { "field:" + $0.name }).map { key in
            .action(Self.colorByTitle(key), icon: .symbol(Self.colorByIcon(key)), checked: model.state.colorBy == key) { model.state.colorBy = key }
        }
    }

    static func colorByIcon(_ key: String) -> String {
        ["project": "folder", "none": "circle.slash"][key] ?? "paintpalette"
    }

    /// "Project", "None", or the field's name.
    static func colorByTitle(_ key: String) -> String {
        ["project": "Project", "none": "None"][key] ?? String(key.dropFirst("field:".count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Colour by")
                DropMenu(items: colorChoices) {
                    HStack(spacing: 6) {
                        Text(Self.colorByTitle(model.state.colorBy))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundColor(Theme.inkSoft)
                    }
                }
                .buttonStyle(OutlineButtonStyle())
                .fixedSize()
            }
            Toggle("Show completed tasks", isOn: $model.state.countCompleted)
        }
    }
}
