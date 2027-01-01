import SwiftUI

/// The whole window: one top row (view tabs, the toolbar, the project switcher and settings), the chosen view beside
/// the detail panel, and any error. On a narrow window the panel slides over the view instead of squeezing it.
struct RootView: View {
    @EnvironmentObject var model: AppModel
    /// The top row's width with every button's words, measured by `FullToolbarMeasure`.
    @State private var fullToolbarWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let over = Self.detailOverlays(width)
                let panel = Self.detailWidth(width)
                VStack(spacing: 0) {
                    ProjectHeader()
                        .environment(\.compactToolbar, Self.compactToolbar(width, needs: fullToolbarWidth))
                        // Pinned to the window: a row that is still too wide is cut at its right end instead of
                        // widening the whole page (which centred it and cut the views' left edges off).
                        .frame(width: width, alignment: .leading)
                        .background(FullToolbarMeasure(width: $fullToolbarWidth))
                    Hairline()
                    ZStack(alignment: .topTrailing) {
                        HStack(spacing: 0) {
                            MainContent().frame(maxWidth: .infinity, maxHeight: .infinity)
                            if !over {
                                DetailPane(selection: model.selection, width: panel)
                            }
                        }
                        if over {
                            DetailPane(selection: model.selection, width: panel).shadow(color: Color.black.opacity(0.12), radius: 12, x: -2, y: 0)
                        }
                    }
                }
            }
            ErrorBanner()
        }
        .background(Theme.surface)
        .foregroundColor(Theme.ink)
        .accentColor(Theme.accent)
        .overlay(ModalLayer())
        .alert("Delete this task?", isPresented: Binding(get: { model.pendingDeleteID != nil }, set: { model.confirmDeletePresented($0) })) {
            Button("Delete", role: .destructive) { model.confirmDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(model.pendingDeleteID.flatMap(model.task)?.title ?? "")” and its comments will be gone. Completing it keeps it.")
        }
    }

    /// Below this width the detail panel covers the view instead of sitting beside it.
    static func detailOverlays(_ width: CGFloat) -> Bool {
        width < 960
    }

    /// 45 % of the window beside the view, never under 380 points nor leaving the view under 520;
    /// over the view, at most 440 points.
    static func detailWidth(_ width: CGFloat) -> CGFloat {
        detailOverlays(width) ? min(width, 440) : min(max(width * 0.45, 380), width - 520)
    }

    /// Toolbar buttons drop their words, keeping their icons, when the top row with words (`needs`, measured) is
    /// wider than the window. Before the first measurement, below 1180 points.
    static func compactToolbar(_ width: CGFloat, needs: CGFloat) -> Bool {
        needs > 0 ? needs > width : width < 1180
    }
}

/// Measures the top row as it would be with every button's words: an invisible copy at its natural width, which
/// can be neither clicked nor focused. It follows the view, the pills in effect and the project's name.
struct FullToolbarMeasure: View {
    @Binding var width: CGFloat

    var body: some View {
        ProjectHeader()
            .environment(\.compactToolbar, false)
            .fixedSize()
            .hidden()
            .disabled(true)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .background(GeometryReader { proxy in Color.clear.preference(key: FullToolbarWidthKey.self, value: proxy.size.width) })
            .onPreferenceChange(FullToolbarWidthKey.self) { width = $0 }
            .frame(width: 0, alignment: .leading)
    }
}

struct FullToolbarWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MainContent: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.mode {
        case .list: TaskListView()
        case .board: BoardView()
        case .workload: WorkloadView()
        }
    }
}

struct DetailPane: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var selection: Selection
    let width: CGFloat

    var body: some View {
        if let task = model.selectedTask {
            TaskDetailView(task: task)
                .id(task.id)
                .frame(width: width)
        }
    }
}

/// The one top row: the view tabs, the toolbar, then the project being shown and the settings cog.
struct ProjectHeader: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            ViewTabs()
            Rectangle().fill(Theme.border).frame(width: 1, height: 20).padding(.horizontal, 4)
            Toolbar()
            Rectangle().fill(Theme.border).frame(width: 1, height: 20).padding(.horizontal, 4)
            DropMenu(items: projectMenu) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(model.projectFilter == nil ? Theme.circle : Theme.pastelInk(model.projectColor(model.projectFilter)))
                        .frame(width: 10, height: 10)
                    Text(model.projectFilter ?? "All projects").lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundColor(Theme.inkSoft)
                }
            }
            .buttonStyle(ToolbarButtonStyle())
            .fixedSize()
            .help("Show one project")
            IconButton(symbol: "gearshape", help: "Settings (⌘,)") { model.settingsOpen = true }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// "All projects", then every project with its open tasks.
    func projectMenu() -> [MenuItem] {
        [.action("All projects", checked: model.projectFilter == nil) { model.projectFilter = nil }, .divider]
            + model.projects.map { project in
                .action("\(project.name)  ·  \(project.openTasks)", checked: model.projectFilter == project.name) { model.projectFilter = project.name }
            }
    }
}

/// Add task, the workload's dates, then Filter, Sort, Groups and Options.
struct Toolbar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            AddTaskButton()
            if model.mode == .workload {
                WorkloadNavigation().padding(.leading, 6)
            }
            Spacer(minLength: 6)
            SearchField()
            FilterButton()
            SortButton()
            GroupsButton()
            // The list's columns are picked with its "+" header; Options is for the board's cards and the workload.
            if model.mode != .list {
                OptionsButton()
            }
            if model.hasUnsavedChanges {
                SaveViewButton()
            }
        }
    }
}

/// Every view as a tab with its kind's icon, as many as fit in `budget`; the rest are in "N more ˅". The view on
/// screen always has a tab. Then "+" for a new view. A tab with unsaved changes has a dot; right-click renames,
/// resets or removes it.
struct ViewTabs: View {
    @EnvironmentObject var model: AppModel
    /// Each tab's width, measured from hidden copies of every tab.
    @State private var widths: [String: CGFloat] = [:]
    static let budget = 480.0
    /// Room kept for "N more ˅".
    static let moreWidth = 84.0

    var body: some View {
        let current = model.views.firstIndex { $0.id == model.viewID } ?? 0
        let shown = Self.shown(model.views.map { Double(widths[$0.id] ?? 90) }, current: current)
        let hidden = model.views.indices.filter { !shown.contains($0) }.map { model.views[$0] }
        HStack(spacing: 4) {
            ForEach(shown.map { model.views[$0] }) { ViewTab(view: $0) }
            if !hidden.isEmpty {
                DropMenu(items: { hidden.map { view in .action(view.name) { model.viewID = view.id } } }) {
                    HStack(spacing: 4) {
                        Text("\(hidden.count) more")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(ToolbarButtonStyle())
                .help(hidden.map(\.name).joined(separator: ", "))
            }
            DropMenu(items: newViewItems) { Image(systemName: "plus") }
                .buttonStyle(IconButtonStyle())
                .help("New view")
        }
        .background(measure)
        .fixedSize()
    }

    /// Hidden copies of every tab, for their widths.
    var measure: some View {
        HStack(spacing: 4) {
            ForEach(model.views) { view in
                Button(action: {}) { ViewTabLabel(view: view, edited: model.isEdited(view)) }
                    .buttonStyle(ToolbarButtonStyle())
                    .fixedSize()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ViewTabWidthsKey.self, value: [view.id: proxy.size.width])
                    })
            }
        }
        .fixedSize()
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onPreferenceChange(ViewTabWidthsKey.self) { widths = $0 }
    }

    /// The tabs that fit, in order: the one on screen first, then the others from the left while they fit. All of
    /// them when they fit without "N more".
    static func shown(_ widths: [Double], current: Int, budget: Double = budget, more: Double = moreWidth, spacing: Double = 4) -> [Int] {
        guard widths.reduce(0, { $0 + $1 + spacing }) > budget else { return Array(widths.indices) }
        var room = budget - more - widths[current] - spacing
        var picked = [current]
        for index in widths.indices where index != current {
            room -= widths[index] + spacing
            guard room >= 0 else { break }
            picked.append(index)
        }
        return picked.sorted()
    }

    func newViewItems() -> [MenuItem] {
        ViewMode.allCases.map { kind in .action("New \(kind.rawValue)…") { model.namePrompt = .newView(kind) } }
    }
}

struct ViewTabWidthsKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]

    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// A tab's kind icon, its name (long ones cut with "…") and the unsaved-changes dot.
struct ViewTabLabel: View {
    let view: SavedView
    let edited: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: view.kind.icon).font(.system(size: 10.5)).foregroundColor(Theme.inkSoft)
            Text(SavedView.short(view.name)).lineLimit(1)
            if edited {
                Circle().fill(Theme.accent).frame(width: 6, height: 6)
            }
        }
    }
}

struct ViewTab: View {
    @EnvironmentObject var model: AppModel
    let view: SavedView
    @State private var confirmRemove = false

    var body: some View {
        Button { model.viewID = view.id } label: { ViewTabLabel(view: view, edited: model.isEdited(view)) }
        .buttonStyle(ToolbarButtonStyle(active: model.viewID == view.id))
        .help("\(view.name) · \(view.kind.rawValue)" + (model.isEdited(view) ? " · unsaved changes" : ""))
        .contextMenu {
            Button("Rename…") { model.namePrompt = .renameView(view) }
            Button("Reset to defaults") { model.resetView(view.id) }
            Divider()
            Button("Move left") { model.moveView(view.id, by: -1) }
                .disabled(model.views.first?.id == view.id)
            Button("Move right") { model.moveView(view.id, by: 1) }
                .disabled(model.views.last?.id == view.id)
            Divider()
            Button("Remove…") { confirmRemove = true }
                .disabled(!model.canRemove(view))
        }
        .alert("Remove \(view.name)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { model.removeView(view.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The view and its saved layouts will be gone. Tasks are not affected.")
        }
    }
}

/// Shown while the view on screen has changes: Save keeps them in this view; ˅ offers Save as new view… and
/// Reset to defaults.
struct SaveViewButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Button(action: model.saveView) { Text("Save").padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 5).contentShape(Rectangle()) }
                .buttonStyle(ClickableButtonStyle())
                .help("Save these changes in \(model.currentView.name)")
            Rectangle().fill(Theme.accent.opacity(0.35)).frame(width: 1, height: 14)
            DropMenu(items: items) {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .padding(.leading, 6).padding(.trailing, 8).padding(.vertical, 5)
                    // The whole half takes the click, not only the chevron's strokes.
                    .contentShape(Rectangle())
            }
            .buttonStyle(ClickableButtonStyle())
            .help("More ways to save")
        }
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundColor(Theme.accentInk)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.accentSoft))
        .fixedSize()
    }

    func items() -> [MenuItem] {
        [.action("Save as new view…") { model.namePrompt = .saveViewAs(model.currentView) },
         .divider,
         .action("Reset to defaults") { model.resetView() }]
    }
}

/// The toolbar's search: as it is typed, every view shows only the tasks whose title contains it. "/" focuses it,
/// Return keeps the search and leaves the field (the arrow keys then walk the matches), Escape or × clears it.
struct SearchField: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TextInput(placeholder: "Search", text: $model.search, submit: Self.leave, cancel: clear, icon: "magnifyingglass",
                  focusRequest: model.searchFocus)
            .font(.system(size: 12.5))
            .foregroundColor(Theme.ink)
            .overlay(alignment: .trailing) {
                if !model.search.isEmpty {
                    Button(action: clear) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(IconButtonStyle())
                        .help("Clear search")
                }
            }
            // Up to 220 points, less when the top row is short of room (down to the magnifier alone), so the
            // row never grows wider than the window; it gets the spare room before the spacer does.
            .frame(minWidth: 34, idealWidth: 220, maxWidth: 220)
            .layoutPriority(1)
            .help("Search task titles (/)")
    }

    func clear() {
        model.search = ""
        Self.leave()
    }

    static func leave() {
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
}

struct AddTaskButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Button { model.startDraft(in: nil, atTop: true) } label: {
                ToolLabel(title: "Add task", icon: "plus").padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(ClickableButtonStyle())
            .help("Add task (⌘N)")
        }
        .font(.system(size: 12.5, weight: .medium))
        .foregroundColor(Theme.ink)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
        .fixedSize()
    }
}

struct FilterButton: View {
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        let count = model.activeFilterCount
        ClearablePill(active: count > 0, clearHelp: "Clear filters", clear: model.clearFilters) {
            Button { open = true } label: {
                ToolLabel(title: count > 0 ? "Filter: \(count)" : "Filter", icon: "line.3.horizontal.decrease")
            }
            .help("Filter")
            .popover(isPresented: $open, arrowEdge: .bottom) { FilterPopover().environmentObject(model) }
        }
    }
}

struct FilterPopover: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Completed tasks").font(.system(size: 12, weight: .semibold))
            SegmentedChoice(options: [("hide", "Hide"), ("recent", "Last 7 days"), ("all", "All")], selection: $model.state.completed)
            Text("Due date").font(.system(size: 12, weight: .semibold))
            ForEach(DueFilter.allCases, id: \.self) { filter in
                Toggle(filter.rawValue, isOn: Binding(get: { model.state.due.contains(filter.rawValue) }, set: { _ in model.toggleDueFilter(filter) }))
            }
            Toggle("Blocked tasks only", isOn: $model.state.blockedOnly)
            ForEach(model.selectFields, id: \.name) { field in
                Text(field.name).font(.system(size: 12, weight: .semibold))
                OptionToggles(field: field)
            }
            HStack {
                Spacer()
                Button("Clear all") { model.clearFilters() }.buttonStyle(ToolbarButtonStyle())
            }
        }
        .toggleStyle(CheckToggleStyle())
        .font(.system(size: 12.5))
        .foregroundColor(Theme.ink)
        .padding(14)
        .frame(width: 280, alignment: .leading)
    }
}

/// A field's options as toggles in the filter popover.
struct OptionToggles: View {
    @EnvironmentObject var model: AppModel
    let field: CustomField

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(field.options, id: \.self) { option in
                Toggle(isOn: Binding(get: { model.state.fieldFilters[field.name]?.contains(option) == true },
                                     set: { _ in model.toggleFieldFilter(field.name, option) })) {
                    Chip(text: option, color: field.color(of: option))
                }
            }
        }
    }
}

struct SortButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ClearablePill(active: !model.isManualSort, clearHelp: "Stop sorting", clear: model.clearSort) {
            DropMenu(items: {
                [.action("Manual") { model.setSort("manual") }, .divider]
                    + AppModel.sortKeys.map { key in .action(AppModel.sortNames[key] ?? key) { model.setSort(key) } }
                    + [.divider] + model.fields.map { field in .action(field.name) { model.setSort("field:" + field.name) } }
            }) {
                ToolLabel(title: model.sortLabel, icon: "arrow.up.arrow.down")
            }
            .help("Sort")
        }
    }
}

/// "Groups: Status ×" while grouping, else "Group".
struct GroupsButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let grouped = model.grouping != .none
        ClearablePill(active: grouped, clearHelp: "Stop grouping", clear: model.canClearGrouping ? { model.setGrouping(.none) } : nil) {
                DropMenu(items: { model.groupingItems }) {
                    ToolLabel(title: grouped ? "Groups: \(model.groupingTitle)" : "Group", icon: "rectangle.grid.1x2")
                }
                .help("Group")
        }
    }
}

struct OptionsButton: View {
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: { ToolLabel(title: "Options", icon: "slider.horizontal.3") }
            .buttonStyle(ToolbarButtonStyle())
            .fixedSize()
            .help("Options")
            .popover(isPresented: $open, arrowEdge: .bottom) { OptionsPopover().environmentObject(model) }
    }
}

/// Board: which fields the cards show. Workload: colour and completed tasks.
struct OptionsPopover: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.mode == .workload {
                WorkloadOptions()
            } else {
                ColumnToggles(title: "Show on cards")
            }
        }
        .toggleStyle(CheckToggleStyle())
        .font(.system(size: 12.5))
        .foregroundColor(Theme.ink)
        .padding(14)
        .frame(width: 280, alignment: .leading)
    }
}

struct ErrorBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let message = model.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(message).lineLimit(2)
                Spacer()
                Button("Dismiss") { model.errorMessage = nil }
                    .buttonStyle(OutlineButtonStyle())
            }
            .font(.system(size: 12))
            .foregroundColor(Theme.danger)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.dangerSoft)
        }
    }
}
