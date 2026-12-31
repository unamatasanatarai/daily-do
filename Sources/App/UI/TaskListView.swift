import SwiftUI

/// The task list: a header row that stays put, collapsible sections, cells edited in place, "Add task" rows and
/// "Add section". Rows drag between sections; column headers drag to reorder. The header sits outside the
/// vertical scroll (it scrolls sideways with the rows): a pinned section header loses track of where clicks land.
struct TaskListView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { proxy in
            let width = max(model.tableWidth, Double(proxy.size.width) - 32)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ListHeaderRow()
                        .frame(width: width)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    ScrollViewReader { scroller in
                        ScrollView(.vertical) {
                            rows
                                .frame(width: width, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 40)
                        }
                        .onChange(of: model.draftPlace) { _ in
                            Self.target(model.draft).map { target in
                                withAnimation(.easeOut(duration: 0.2)) { scroller.scrollTo(target.id, anchor: target.anchor) }
                            }
                        }
                    }
                }
                .frame(minWidth: proxy.size.width, alignment: .topLeading)
                .frame(height: proxy.size.height, alignment: .top)
            }
        }
        .background(Theme.surface)
    }

    /// Where to scroll so the new-task row shows: its section's top for a row at the top, its end otherwise.
    /// Both are lazy rows with ids, so they can be scrolled to even before they are drawn.
    static func target(_ draft: NewTaskDraft?) -> (id: String, anchor: UnitPoint)? {
        draft.map { $0.atTop ? ($0.columnID, .top) : ($0.columnID + ":end", .bottom) }
    }

    /// Every row is its own item of the lazy stack, so only the rows in view are made.
    var rows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(model.shownColumns()) { section in
                ListSection(model: model, column: section, titled: model.grouping != .none).items
            }
            .font(.system(size: 13))
            if model.sectionsEditable {
                Button { model.namePrompt = .newSection } label: { Label("Add section", systemImage: "plus") }
                    .buttonStyle(ToolbarButtonStyle())
                    .padding(.top, 14)
                    .padding(.leading, 10)
            }
        }
    }
}

/// Column titles: Name, then each column with a menu and a resize handle, then "+" to add a field.
struct ListHeaderRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            ColumnTitle(column: ListColumn(id: "name", title: "Name", width: model.nameWidth), leading: 34)
            ForEach(model.listColumns) { column in
                ColumnTitle(column: column)
            }
            Rectangle().fill(Theme.border).frame(width: 1)
            ColumnPicker()
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .foregroundColor(Theme.inkSoft)
        .frame(height: 34)
        .background(Theme.tableHead)
        .overlay(Hairline(), alignment: .bottom)
        .overlay(Hairline(), alignment: .top)
    }
}

/// A column's title: clicking sorts by it (again reverses), right-clicking offers edit, group, sort and hide.
/// Drag it to reorder, drag its right edge to resize.
struct ColumnTitle: View {
    @EnvironmentObject var model: AppModel
    let column: ListColumn
    var leading: CGFloat = 10

    var isName: Bool { column.id == "name" }

    var body: some View {
        let arrow = model.sortArrow(forColumn: column.id)
        Button { model.setSort(column.id) } label: {
            HStack(spacing: 4) {
                Text(column.title).lineLimit(1)
                Text(arrow ?? "").foregroundColor(Theme.accentInk)
                Spacer(minLength: 0)
            }
            .foregroundColor(arrow == nil ? Theme.inkSoft : Theme.ink)
            .padding(.leading, leading)
            .padding(.trailing, 10)
            .frame(width: column.width, height: 34, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
        .help("Sort by \(column.title); right-click for more")
        .contextMenu {
            if let grouping = Grouping.forColumn(column.id) {
                Button("Group by \(column.title)") { model.setGrouping(grouping) }
            }
            Button("Sort by \(column.title)") { model.setSort(column.id) }
            if !isName {
                Button("Hide column") { model.toggleColumn(column.id) }
            }
        }
        .overlay(Rectangle().fill(Theme.border).frame(width: isName ? 0 : 1), alignment: .leading)
        .overlay(ResizeHandle(id: column.id, width: column.width), alignment: .trailing)
        .onDrag { model.beginDrag(.column(column.id)) }
        .onDrop(of: [.plainText], isTargeted: nil) { _ in model.dropColumn(before: column.id) }
    }
}

/// "+" after the last column: tick boxes for every column. Name always shows. A popover, not a menu, so it
/// stays open while columns are ticked on and off, and closes on a click outside it.
struct ColumnPicker: View {
    @EnvironmentObject var model: AppModel
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(IconButtonStyle())
        .help("Show or hide columns")
        .frame(width: AppModel.addColumnWidth - 1)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ColumnToggles(title: "Show columns").environmentObject(model).padding(14).frame(width: 240, alignment: .leading)
        }
    }
}

/// A tick box per column, shared by the list's "+" and the board's Options.
struct ColumnToggles: View {
    @EnvironmentObject var model: AppModel
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold))
            ForEach(model.allListColumns) { column in
                Toggle(column.title, isOn: Binding(get: { model.shows(column.id) }, set: { _ in model.toggleColumn(column.id) }))
            }
        }
        .toggleStyle(CheckToggleStyle())
        .font(.system(size: 12.5))
        .foregroundColor(Theme.ink)
    }
}

/// A strip on a column's right edge; dragging it sets the width.
struct ResizeHandle: View {
    @EnvironmentObject var model: AppModel
    let id: String
    let width: Double
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 6)
            .contentShape(Rectangle())
            .onHover(perform: Theme.resizeCursor)
            // In window coordinates: the handle moves with the column's edge, so a distance measured from the
            // handle itself would change with every layout and never settle.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                let base = startWidth ?? width
                startWidth = base
                model.resizeColumn(id, to: base + drag.translation.width)
            }.onEnded { _ in startWidth = nil })
    }
}

/// A section: its title row (when grouped), its rows, a row being typed, and "Add task".
/// Not a view of its own: its rows go straight into the list's lazy stack (see `TaskListView.rows`), so each
/// row is made only when it scrolls into view. Nothing but the title while collapsed.
struct ListSection {
    let model: AppModel
    let column: BoardColumn
    let titled: Bool

    @ViewBuilder var items: some View {
        Color.clear.frame(height: 0).id(column.id)
        if titled {
            ListSectionTitle(column: column)
        }
        if !model.isCollapsed(column) {
            if model.showsDraft(in: column, atTop: true) {
                DraftRow()
            }
            ForEach(column.tasks) { task in
                DropSlot(column: column, before: task.id) { ListRow(task: task) }
            }
            if model.showsDraft(in: column, atTop: false) {
                DraftRow().id(column.id + ":end")
            } else {
                AddTaskRow(column: column).id(column.id + ":end")
            }
        }
    }
}

/// "Add task" at the end of a section; a task dropped on it goes last.
struct AddTaskRow: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn

    var body: some View {
        DropSlot(column: column, before: nil) {
            Button { model.startDraft(in: column) } label: {
                Text("Add task").foregroundColor(Theme.inkSoft).frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(ClickableButtonStyle())
            .padding(.leading, 60)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .font(.system(size: 13))
    }
}

struct ListSectionTitle: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn

    var body: some View {
        HStack(spacing: 8) {
            Button { model.toggleCollapsed(column) } label: {
                Image(systemName: model.isCollapsed(column) ? "arrowtriangle.right.fill" : "arrowtriangle.down.fill")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.inkSoft)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(ClickableButtonStyle())
            Text(column.title)
                .font(.system(size: 16, weight: .semibold))
                .onTapGesture(count: 2) { model.namePrompt = model.canEdit(column) ? .renameSection(column) : nil }
            Text("\(column.tasks.count)").font(.system(size: 12)).foregroundColor(Theme.inkSoft)
            SectionMenu(column: column)
            Spacer()
        }
        .padding(.top, 22)
        .padding(.bottom, 8)
        .padding(.leading, 4)
        .contentShape(Rectangle())
        .onDrag { model.beginDrag(.section(column.value ?? "")) }
        .onDrop(of: [.plainText], isTargeted: nil) { _ in model.drop(on: column, before: nil) }
    }
}

/// Rename, recolour or delete a section (not the "No <field>" one).
struct SectionMenu: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn
    @State private var confirmDelete = false

    var body: some View {
        if model.canEdit(column) {
            DropMenu(items: {
                [.action("Rename…") { model.namePrompt = .renameSection(column) },
                 .action("Delete section…") { confirmDelete = true }]
            }) {
                Image(systemName: "ellipsis")
            }
            .buttonStyle(IconButtonStyle())
            .help("Section actions")
            .alert("Delete \(column.title)?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { model.deleteSection(column) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(model.groupField == nil ? "Its tasks stay, without a project." : "Its tasks stay, without a value.")
            }
        }
    }
}

/// One task: drag handle, completion tick, title edited in place, comment count, then its cells.
/// A drop target in the list: while a task is dragged over it and would land right here, an accent line marks
/// the spot along its top edge.
struct DropSlot<Content: View>: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn
    let before: Int64?
    @ViewBuilder let content: Content
    @State private var targeted = false

    var body: some View {
        content
            .overlay(Group { if targeted && model.showsDropLine(in: column, before: before) { DropLine(shown: true) } }, alignment: .top)
            .onDrop(of: [.plainText], isTargeted: $targeted) { _ in model.drop(on: column, before: before) }
    }
}

/// The insertion line: a 2-point accent bar with a dot at its start.
struct DropLine: View {
    let shown: Bool

    var body: some View {
        HStack(spacing: 0) {
            Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 7, height: 7)
            Rectangle().fill(Theme.accent).frame(height: 2)
        }
        .frame(height: 7)
        .offset(y: -3.5)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(false)
    }
}

/// A task's row: drawn and clicked by AppKit (`TaskRowView`); this adds the editors a click asks for, a text
/// field over the cell or a popover pointing at it, built from the app's usual inputs.
struct ListRow: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    @State private var editing: RowEdit?

    init(task: TaskItem, editing: RowEdit? = nil) {
        self.task = task
        _editing = State(initialValue: editing)
    }

    var body: some View {
        RowCanvas(task: task, model: model, columns: model.listColumns, nameWidth: model.nameWidth,
                  editing: editing.flatMap { $0.typed ? $0.rect : nil }) { editing = $0 }
            .frame(height: 36)
            .overlay(textEditor, alignment: .topLeading)
            .popover(isPresented: Binding(get: { editing.map { !$0.typed } ?? false }, set: { if !$0 { editing = nil } }),
                     attachmentAnchor: .rect(.rect(editing?.rect ?? .zero)), arrowEdge: .bottom) {
                editing.map { RowPopover(task: task, kind: $0.kind) { editing = nil } }
            }
    }

    @ViewBuilder var textEditor: some View {
        if let edit = editing, edit.typed {
            RowTextEditor(value: TaskRowView.typedValue(edit.kind, task), font: Font(TaskRowView.font(edit.kind)),
                          commit: { Self.commit(edit.kind, $0, task: task, model: model) }, close: { editing = nil })
                .frame(width: edit.rect.width, height: edit.rect.height)
                .padding(.leading, edit.rect.minX)
        }
    }

    static func commit(_ kind: RowEdit.Kind, _ text: String, task: TaskItem, model: AppModel) {
        switch kind {
        case .title: model.rename(task.id, text)
        case .estimate: model.setEstimate(task.id, text)
        default: RowEdit.fieldName(typedText: kind).map { model.setField(task.id, $0, nonEmpty(text)) }
        }
    }
}

/// The popover a cell opens: a select field's options, a date field's month, the due dates or the priorities.
struct RowPopover: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let kind: RowEdit.Kind
    let close: () -> Void

    var body: some View {
        switch kind {
        case .select(let name): model.field(name).map { field in SelectFieldPopover(task: task, field: field, close: close) }
        case .date(let name): model.field(name).map { field in DateFieldPopover(task: task, field: field, close: close) }
        case .due: DatePopover(task: task)
        default: PriorityPopover(task: task, close: close)
        }
    }
}

/// The text field over a cell being typed in: Return or leaving saves, Escape cancels.
struct RowTextEditor: View {
    let value: String
    let font: Font
    let commit: (String) -> Void
    let close: () -> Void
    @State private var text: String
    @State private var open = true

    init(value: String, font: Font, commit: @escaping (String) -> Void, close: @escaping () -> Void) {
        self.value = value
        self.font = font
        self.commit = commit
        self.close = close
        _text = State(initialValue: value)
    }

    var body: some View {
        TextInput(placeholder: "", text: $text, boxed: false, autofocus: true, submit: finish, cancel: cancel,
                  focusChanged: { if !$0 { finish() } })
            .font(font)
            .background(Theme.surface)
    }

    func finish() {
        let result = InlineText.committed(text, over: value, editing: open)
        cancel()
        result.map(commit)
    }

    func cancel() {
        open = false
        close()
    }
}

/// Where the lines between a row's cells go.
enum ColumnLines {
    /// Where each column starts, and where the last one ends.
    static func edges(_ nameWidth: Double, _ widths: [Double]) -> [Double] {
        widths.reduce(into: [nameWidth]) { $0.append($0.last! + $1) }
    }
}

/// "2 💬" when a task has comments.
struct CommentCount: View {
    let count: Int

    var body: some View {
        if count > 0 {
            HStack(spacing: 2) {
                Text("\(count)")
                Image(systemName: "bubble.left")
            }
            .font(.system(size: 11))
            .foregroundColor(Theme.inkSoft)
        }
    }
}

/// The columns the app fills in: dependencies as task IDs, dates as the day they happened.
enum ReadOnlyCell {
    static let stamps = ["created", "updated", "completed"]

    static func refs(_ task: TaskItem, _ id: String) -> [Int64]? {
        ["blockedBy": task.blockedBy, "blocking": task.blocks][id]
    }

    static func stamp(_ task: TaskItem, _ id: String) -> String? {
        ["created": task.createdAt, "updated": task.updatedAt, "completed": task.completedAt][id] ?? nil
    }
}

/// A new task's title being typed: Return saves it and opens another, Escape or leaving cancels an empty one.
struct DraftRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle").font(.system(size: 16, weight: .light)).foregroundColor(Theme.circle)
                DraftInput()
            }
            .padding(.leading, 24)
            .frame(width: model.nameWidth, alignment: .leading)
            ForEach(model.listColumns) { column in
                Rectangle().fill(Theme.border).frame(width: 1)
                Spacer().frame(width: column.width - 1)
            }
            Rectangle().fill(Theme.border).frame(width: 1)
            Spacer(minLength: AppModel.addColumnWidth - 1)
        }
        .font(.system(size: 13))
        .frame(height: 36)
        .background(Theme.accentSoft.opacity(0.4))
        .overlay(Rectangle().stroke(Theme.accent.opacity(0.8)))
        .overlay(Hairline(), alignment: .bottom)
    }
}

/// The title of a task being added, in a list row or a board card: Return saves it and opens another,
/// Escape cancels, leaving saves a typed one.
struct DraftInput: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TextInput(placeholder: "Write a task name", text: Binding(get: { model.draft?.title ?? "" }, set: { model.typeDraft($0) }),
                  boxed: false, autofocus: true, submit: { model.commitDraft(keepOpen: true) }, cancel: model.cancelDraft,
                  focusChanged: { if !$0 { model.commitDraft(keepOpen: false) } })
    }
}
