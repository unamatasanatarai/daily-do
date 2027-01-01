import SwiftUI

/// A custom field's value, editable in place: a dropdown for select fields, a date picker for dates, text otherwise.
struct FieldCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let field: CustomField
    /// Each change above 0 opens the value's editor (a keyboard shortcut).
    var openRequest = 0

    var body: some View {
        switch field.type {
        case .select: SelectCell(task: task, field: field, openRequest: openRequest)
        case .date: DateValueCell(task: task, field: field, openRequest: openRequest)
        default: TextValueCell(task: task, field: field, openRequest: openRequest)
        }
    }
}

/// A text or number field typed in place. Numbers start on the left like every other value in the app.
struct TextValueCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let field: CustomField
    var openRequest = 0

    var body: some View {
        InlineText(value: task.fields[field.name] ?? "", focusRequest: openRequest) {
            model.setField(task.id, field.name, nonEmpty($0))
        }
    }
}

struct SelectCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let field: CustomField
    var openRequest = 0
    @State private var open = false

    var body: some View {
        let value = task.fields[field.name]
        Button { open = true } label: {
            HStack {
                if let value = value {
                    Chip(text: value, color: field.color(of: value), faded: task.completed).drawingGroup()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SelectFieldPopover(task: task, field: field) { open = false }
        }
        .onChange(of: openRequest) { if $0 > 0 { open = true } }
    }
}

/// A select field's options for one task; picking one saves it and closes.
struct SelectFieldPopover: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let field: CustomField
    let close: () -> Void

    var body: some View {
        SelectPopover(options: field.options.map { ($0, field.color(of: $0)) }, selected: task.fields[field.name]) { choice in
            close()
            model.setField(task.id, field.name, choice)
        }
    }
}

/// The priorities; picking one saves it and closes.
struct PriorityPopover: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let close: () -> Void

    var body: some View {
        SelectPopover(options: PriorityCell.options, selected: task.priority == .none ? nil : task.priority.name.capitalized) { choice in
            close()
            model.setPriority(task.id, choice.flatMap(Priority.parse) ?? .none)
        }
    }
}

struct PriorityCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    var openRequest = 0
    @State private var open = false

    static var options: [(String, Int)] {
        Priority.allCases.compactMap { priority in Theme.priorityIndex(priority).map { (priority.name.capitalized, $0) } }
    }

    var body: some View {
        Button { open = true } label: {
            HStack {
                if let color = Theme.priorityIndex(task.priority) {
                    Chip(text: task.priority.name.capitalized, color: color, faded: task.completed).drawingGroup()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
        .popover(isPresented: $open, arrowEdge: .bottom) {
            PriorityPopover(task: task) { open = false }
        }
        .onChange(of: openRequest) { if $0 > 0 { open = true } }
    }
}

/// The task's project as a colour square and name; the menu lists every project and "No project".
struct ProjectCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        DropMenu(items: { Self.items(task, model) }) {
            HStack(spacing: 6) {
                if let project = task.project {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.pastelInk(model.projectColor(project))).frame(width: 10, height: 10)
                    Text(project).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12.5))
            .foregroundColor(task.completed ? Theme.inkSoft : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
    }

    /// "No project", then every project; the task's own is ticked.
    static func items(_ task: TaskItem, _ model: AppModel) -> [MenuItem] {
        [.action("No project", checked: task.project == nil) { model.setProject(task.id, nil) }, .divider]
            + model.projects.map { project in
                .action(project.name, checked: task.project == project.name) { model.setProject(task.id, project.name) }
            }
    }
}

/// The option list of a select dropdown: "—" clears, a tick marks the current one, typing filters.
struct SelectPopover: View {
    let options: [(name: String, color: Int)]
    let selected: String?
    let choose: (String?) -> Void
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextInput(placeholder: "Find an option", text: $query, autofocus: true)
                .padding(.bottom, 6)
            row(nil, Text("—").foregroundColor(Theme.inkSoft))
            ForEach(options.filter { Store.matchesText(TaskItem(id: 0, title: $0.name), query) }, id: \.name) { option in
                row(option.name, Chip(text: option.name, color: option.color))
            }
        }
        .foregroundColor(Theme.ink)
        .padding(10)
        .frame(width: 230)
    }

    func row<Content: View>(_ value: String?, _ content: Content) -> some View {
        Button { choose(value) } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(value == selected ? 1 : 0)
                content
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ToolbarButtonStyle())
    }
}

/// A due date or range as text, overdue dates in rose; an empty one shows a dashed calendar.
struct DueCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    var openRequest = 0
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack {
                if let text = Format.dueText(task, today: model.today) {
                    Text(text)
                        .font(.system(size: 12.5))
                        .foregroundColor(dueColor(task, today: model.today))
                        .lineLimit(1)
                        .help(text)
                } else {
                    DashedIcon(symbol: "calendar").opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
        .popover(isPresented: $open, arrowEdge: .bottom) {
            DatePopover(task: task)
        }
        .onChange(of: openRequest) { if $0 > 0 { open = true } }
    }
}

/// Grey when done, rose when due today or overdue, ink otherwise.
func dueColor(_ task: TaskItem, today: String) -> Color {
    if task.completed {
        return Theme.inkSoft
    }
    return (task.dueDate ?? "9999") <= today ? Theme.danger : Theme.ink
}

/// The date picker: start and due fields, a month grid and Clear. A click on a day sets the active field
/// (Due unless Start was clicked; after Start it moves on to Due); dragging across days sets the whole range.
struct DatePopover: View {
    @EnvironmentObject var model: AppModel
    let snapshot: TaskItem
    @State var editingStart = false
    @State var month: String

    init(task: TaskItem) {
        snapshot = task
        _month = State(initialValue: String((task.startDate ?? task.dueDate ?? Day.today()).prefix(7)) + "-01")
    }

    /// The task as it is now: the popover outlives the row that opened it, so it must not work from a copy.
    var task: TaskItem {
        model.task(snapshot.id) ?? snapshot
    }

    var body: some View {
        let task = self.task
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                DateBox(label: "Start date", value: task.startDate, active: editingStart) { editingStart = true } clear: {
                    model.setDates(task.id, start: nil, due: task.dueDate)
                }
                DateBox(label: "Due date", value: task.dueDate, active: !editingStart) { editingStart = false } clear: {
                    model.setDates(task.id, start: nil, due: task.startDate)
                }
            }
            MonthGrid(month: $month, start: task.startDate, due: task.dueDate, today: model.today, pick: { day in
                let picked = AppModel.pick(day, start: task.startDate, due: task.dueDate, editingStart: editingStart)
                model.setDates(task.id, start: picked.start, due: picked.due)
                editingStart = false
            }, range: { first, last in
                model.setDates(task.id, start: first, due: last)
                editingStart = false
            })
            Hairline()
            HStack {
                Spacer()
                Button("Clear") { model.clearDates(task.id) }
                    .buttonStyle(ToolbarButtonStyle())
            }
        }
        .padding(14)
        .frame(width: 290)
    }
}

/// One end of the range: its date (picked on the grid while it is active) and a clear button.
struct DateBox: View {
    let label: String
    let value: String?
    let active: Bool
    let activate: () -> Void
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(value.map(Format.shortDate) ?? label)
                .font(.system(size: 12.5))
                .foregroundColor(value == nil ? Theme.inkSoft : Theme.ink)
            Spacer(minLength: 0)
            if value != nil {
                Button(action: clear) { Image(systemName: "xmark").font(.system(size: 9)) }
                    .buttonStyle(ClickableButtonStyle())
                    .foregroundColor(Theme.inkSoft)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).stroke(active ? Theme.accent : Theme.border, lineWidth: active ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: activate)
        .pointingHand()
    }
}

/// A Monday-first month: today circled, the range's ends filled and the days between banded. A click picks a
/// day; a drag from one day to another picks the range between them, shown as it is dragged.
struct MonthGrid: View {
    @Binding var month: String
    let start: String?
    let due: String?
    let today: String
    let pick: (String) -> Void
    var range: (String, String) -> Void = { _, _ in }
    @State private var dragged: (from: String, to: String)?

    static let rowHeight: CGFloat = 30

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                IconButton(symbol: "chevron.left", help: "Previous month") { month = Self.shift(month, by: -1) }
                Spacer()
                Text(Format.month(month)).font(.system(size: 13, weight: .semibold))
                Spacer()
                IconButton(symbol: "chevron.right", help: "Next month") { month = Self.shift(month, by: 1) }
            }
            HStack(spacing: 0) {
                ForEach(["M", "T", "W", "T", "F", "S", "S"].indices, id: \.self) { index in
                    Text(["M", "T", "W", "T", "F", "S", "S"][index])
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.inkSoft)
                        .frame(maxWidth: .infinity)
                }
            }
            let shown = dragged.map { Self.ordered($0.from, $0.to) } ?? (start, due)
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    ForEach(Self.weeks(month), id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(week, id: \.self) { day in
                                DayCell(day: day, inMonth: day.prefix(7) == month.prefix(7), today: day == today,
                                        role: Self.role(day, start: shown.0, due: shown.1))
                            }
                        }
                        .frame(height: Self.rowHeight)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, width: proxy.size.width) }
                    .onEnded { end($0, width: proxy.size.width) })
            }
            .frame(height: Self.rowHeight * 6)
        }
    }

    func drag(_ value: DragGesture.Value, width: CGFloat) {
        dragged = Self.days(from: value.startLocation, to: value.location, width: width, month: month) ?? dragged
    }

    func end(_ value: DragGesture.Value, width: CGFloat) {
        dragged = nil
        Self.release(Self.days(from: value.startLocation, to: value.location, width: width, month: month), pick: pick, range: range)
    }

    /// The days under where a drag started and where it is now; nil when either is off the grid.
    static func days(from start: CGPoint, to end: CGPoint, width: CGFloat, month: String) -> (from: String, to: String)? {
        guard let from = day(at: start, width: width, month: month), let to = day(at: end, width: width, month: month) else { return nil }
        return (from, to)
    }

    /// Released on the day it started from: a click. On another day: the range between them, in order.
    static func release(_ days: (from: String, to: String)?, pick: (String) -> Void, range: (String, String) -> Void) {
        guard let days = days else { return }
        let ends = ordered(days.from, days.to)
        days.from == days.to ? pick(days.from) : range(ends.0, ends.1)
    }

    /// The day under a point of the six-week grid, or nil outside it.
    static func day(at point: CGPoint, width: CGFloat, month: String) -> String? {
        let column = Int(point.x / (width / 7)), row = Int(point.y / rowHeight)
        guard width > 0, point.x >= 0, point.y >= 0, column < 7, row < 6 else { return nil }
        return weeks(month)[row][column]
    }

    static func ordered(_ first: String, _ second: String) -> (String, String) {
        (min(first, second), max(first, second))
    }

    /// Six Monday-first weeks covering the month.
    static func weeks(_ month: String) -> [[String]] {
        let first = Day.mondayOfWeek(month) ?? month
        return (0..<6).map { week in (0..<7).compactMap { Day.adding(week * 7 + $0, to: first) } }
    }

    /// The first day of the month `months` away.
    static func shift(_ month: String, by months: Int) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return month }
        let index = parts[0] * 12 + parts[1] - 1 + months
        return String(format: "%04d-%02d-01", index / 12, index % 12 + 1)
    }

    enum Role {
        case none, end, between
    }

    static func role(_ day: String, start: String?, due: String?) -> Role {
        if day == start || day == due {
            return .end
        }
        return isBetween(day, start, due) ? .between : .none
    }

    static func isBetween(_ day: String, _ start: String?, _ due: String?) -> Bool {
        guard let start = start, let due = due else { return false }
        return day > start && day < due
    }
}

struct DayCell: View {
    let day: String
    let inMonth: Bool
    let today: Bool
    let role: MonthGrid.Role

    /// White on a picked end, grey outside the month.
    var ink: Color {
        role == .end ? .white : (inMonth ? Theme.ink : Theme.inkSoft.opacity(0.6))
    }

    /// Today is ringed unless it is a picked end.
    var ringWidth: CGFloat {
        today && role != .end ? 1.2 : 0
    }

    var body: some View {
        Text(Format.dayNumber(day))
            .font(.system(size: 12, weight: today ? .bold : .regular))
            .foregroundColor(ink)
            .frame(width: 28, height: 26)
            .background(Circle().fill(role == .end ? Theme.accent : Color.clear))
            .overlay(Circle().stroke(Theme.accent, lineWidth: ringWidth))
            .frame(maxWidth: .infinity)
            .background(Rectangle().fill(role == .between ? Theme.accentSoft : Color.clear))
    }
}

/// A custom date field: its date, or a dashed calendar, with a month grid to pick from.
struct DateValueCell: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let field: CustomField
    var openRequest = 0
    @State private var open = false

    var body: some View {
        let value = task.fields[field.name]
        Button { open = true } label: {
            HStack {
                if let value = value {
                    Text(Format.dueLabel(value, today: model.today)).font(.system(size: 12.5))
                } else {
                    DashedIcon(symbol: "calendar").opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
        .popover(isPresented: $open, arrowEdge: .bottom) {
            DateFieldPopover(task: task, field: field) { open = false }
        }
        .onChange(of: openRequest) { if $0 > 0 { open = true } }
    }
}

/// A month grid for a date field; a day saves it, Clear empties it; either closes.
struct DateFieldPopover: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let field: CustomField
    let close: () -> Void
    @State private var month = ""

    var body: some View {
        let value = task.fields[field.name]
        VStack(spacing: 8) {
            MonthGrid(month: $month, start: nil, due: value, today: model.today) { day in
                close()
                model.setField(task.id, field.name, day)
            }
            Button("Clear") { close(); model.setField(task.id, field.name, nil) }
                .buttonStyle(ToolbarButtonStyle())
        }
        .padding(14)
        .frame(width: 270)
        .onAppear { month = String((value ?? model.today).prefix(7)) + "-01" }
    }
}
