import SwiftUI

/// Everything about one task, edited in place: a top bar, the title, dates, dependencies, project, the fields
/// table and description, then comments or all activity, and a comment box at the bottom.
struct TaskDetailView: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        VStack(spacing: 0) {
            DetailTopBar(task: task)
            Hairline()
            ScrollView {
                // Lazy: a part is made only once scrolled into view (comments and activity usually start below).
                LazyVStack(alignment: .leading, spacing: 18) {
                    DetailTitle(task: task)
                    DetailProperties(task: task).zIndex(1)
                    DescriptionEditor(task: task)
                    ActivityFeed(task: task)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
            CommentComposer(taskID: task.id)
        }
        // Task IDs open that task; web and mail links open as usual.
        .environment(\.openURL, OpenURLAction { url in
            TaskLinks.task(in: url).map { model.selectedID = $0 }.map { .handled } ?? .systemAction
        })
        .background(Theme.surface)
        .overlay(Rectangle().fill(Theme.border).frame(width: 1), alignment: .leading)
    }
}

/// "Mark complete", the task ID, then copy, duplicate, delete and close.
struct DetailTopBar: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        HStack(spacing: 6) {
            Button { model.toggleCompleted(task.id) } label: {
                Label(task.completed ? "Completed" : "Mark complete", systemImage: "checkmark")
            }
            .buttonStyle(OutlineButtonStyle(filled: task.completed))
            Spacer()
            Text(TaskID.format(task.id))
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.inkSoft)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.badge))
            IconButton(symbol: "link", help: "Copy task ID", confirms: true) { model.copyID(task.id) }
            DropMenu(items: {
                [.action("Duplicate task", icon: .symbol("plus.square.on.square")) { model.duplicate(task.id) },
                 .action("Create follow-up", icon: .symbol("arrowshape.turn.up.right")) { model.followUp(task.id) },
                 .action("Copy task ID", icon: .symbol("link")) { model.copyID(task.id) },
                 .divider,
                 .action("Delete task…", icon: .symbol("trash"), danger: true) { model.pendingDeleteID = task.id }]
            }) {
                Image(systemName: "ellipsis")
            }
            .buttonStyle(IconButtonStyle())
            .help("More actions")
            IconButton(symbol: "arrow.right.to.line", help: "Close details (Esc)") { model.selectedID = nil }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// The big title, edited in place and wrapping as it is typed; a new task opens with it focused.
struct DetailTitle: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    @State private var text = ""
    @State private var focused = false

    var body: some View {
        WrappingInput(placeholder: "Task name", text: $text, size: 21, weight: .semibold, autofocus: isNew,
                      focusRequest: model.editRequest(.title), submit: save,
                      focusChanged: { focused = $0; if !$0 { save() } })
            .onChange(of: task.title) { if !focused { text = $0 } }
            .onAppear { text = task.title }
            .onDisappear(perform: save)
    }

    /// A task just made from the UI opens with its title focused, once.
    var isNew: Bool {
        guard model.newTaskID == task.id else { return false }
        DispatchQueue.main.async { model.newTaskID = nil }
        return true
    }

    func save() {
        if text != task.title {
            model.rename(task.id, text)
        }
    }
}

/// Labelled rows: due date, dependencies and project, then the bordered fields table.
struct DetailProperties: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PropertyRow(label: "Due date") {
                HStack(spacing: 6) {
                    DueCell(task: task, openRequest: model.editRequest(.due)).frame(width: 180)
                    if task.dueDate != nil {
                        IconButton(symbol: "xmark", help: "Clear dates") { model.clearDates(task.id) }
                    }
                }
            }
            // Above the rows after it: the task search's results float over them.
            PropertyRow(label: "Dependencies") { DependencyList(task: task) }.zIndex(1)
            PropertyRow(label: "Projects") { ProjectPicker(task: task) }
            PropertyRow(label: "Fields") { FieldsTable(task: task) }
        }
        .font(.system(size: 13))
    }
}

struct PropertyRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundColor(Theme.inkSoft)
                .frame(width: 110, alignment: .leading)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One row per dependency, each editable in place, then "Add dependency". Adding opens in place:
/// "⌛ Blocked by ˅" (the default; the menu switches to Blocking) beside a focused "Find a task" input, with
/// the matching tasks in a card floating under it, over what follows. Return takes the first match, Escape or ×
/// cancels.
struct DependencyList: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    @State private var adding = false
    @State private var blockedBy = true
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(AppModel.dependencies(of: task), id: \.other) { dependency in
                DependencyRow(task: task, dependency: dependency)
            }
            if adding {
                let candidates = Array(model.dependencyCandidates(for: task, blockedBy: blockedBy, query: query, replacing: nil).prefix(8))
                HStack(spacing: 6) {
                    DirectionMenu(blockedBy: blockedBy) { blockedBy = $0 }
                    TextInput(placeholder: "Find a task", text: $query, autofocus: true, submit: { candidates.first.map { choose($0.id) } },
                              cancel: close)
                    IconButton(symbol: "xmark", help: "Cancel") { close() }
                }
                .overlay(DependencyResults(candidates: candidates, choose: choose)
                            .fixedSize(horizontal: false, vertical: true)
                            .offset(y: Self.resultsOffset), alignment: .top)
            } else {
                Button { blockedBy = true; adding = true } label: {
                    Label("Add dependency", systemImage: "plus").foregroundColor(Theme.inkSoft)
                }
                .buttonStyle(ToolbarButtonStyle())
                .fixedSize()
            }
        }
    }

    /// Under the search field: its height and a gap.
    static let resultsOffset: CGFloat = 38

    func choose(_ other: Int64) {
        model.addDependency(task.id, other, blockedBy: blockedBy)
        close()
    }

    func close() {
        adding = false
        query = ""
    }
}

/// "⌛ Blocked by ˅" in amber or "⊖ Blocking ˅" in rose, with a menu to switch.
struct DirectionMenu: View {
    let blockedBy: Bool
    let change: (Bool) -> Void

    var body: some View {
        DropMenu(items: {
            [.action("Blocked by", icon: .symbol(Self.icon(blockedBy: true)), checked: blockedBy) { change(true) },
             .action("Blocking", icon: .symbol(Self.icon(blockedBy: false)), checked: !blockedBy) { change(false) }]
        }) {
            HStack(spacing: 4) {
                Image(systemName: Self.icon(blockedBy: blockedBy)).font(.system(size: 11))
                Text(blockedBy ? "Blocked by" : "Blocking")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .foregroundColor(blockedBy ? Theme.amber : Theme.danger)
        }
        .buttonStyle(ToolbarButtonStyle())
        .fixedSize()
        .help("Change the direction")
    }

    static func icon(blockedBy: Bool) -> String {
        blockedBy ? "hourglass" : "minus.circle"
    }
}

/// The tasks a dependency can point to, as a card: a completion circle, the title and the project in grey.
struct DependencyResults: View {
    @EnvironmentObject var model: AppModel
    let candidates: [TaskItem]
    let choose: (Int64) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if candidates.isEmpty {
                Text("No matching tasks").foregroundColor(Theme.inkSoft).padding(10)
            }
            ForEach(candidates) { other in
                Button { choose(other.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: other.completed ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 13))
                            .foregroundColor(other.completed ? Theme.success : Theme.inkSoft)
                        Text(other.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if let project = other.project {
                            Text(project).foregroundColor(Theme.inkSoft).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(TaskID.format(other.id)).font(.system(size: 11)).foregroundColor(Theme.inkSoft)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(ToolbarButtonStyle())
            }
        }
        .font(.system(size: 13))
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
    }
}

/// "Blocked by ˅ → [task] ×". The direction menu flips it, the task chip swaps the other task, × removes it.
struct DependencyRow: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let dependency: Dependency
    @State private var picking = false

    var body: some View {
        let other = model.task(dependency.other)
        HStack(spacing: 6) {
            DirectionMenu(blockedBy: dependency.blockedBy) { change(to: Dependency(other: dependency.other, blockedBy: $0)) }
            Button { picking = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: other?.completed == true ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11))
                        .foregroundColor(other?.completed == true ? Theme.success : Theme.amber)
                    Text(other?.title ?? TaskID.format(dependency.other))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(OutlineButtonStyle())
            .help("Change the task")
            .panelPopover(isPresented: $picking) {
                DependencyPicker(task: task, blockedBy: dependency.blockedBy, replacing: dependency, open: open) { chosen in
                    change(to: Dependency(other: chosen, blockedBy: dependency.blockedBy))
                }
            }
            IconButton(symbol: "xmark", help: "Remove dependency") { change(to: nil) }
        }
    }

    func change(to new: Dependency?) {
        picking = false
        model.changeDependency(task.id, from: dependency, to: new)
    }

    func open() {
        picking = false
        model.selectedID = dependency.other
    }
}

/// Search for the other task of a dependency; tasks that would make a loop are left out.
struct DependencyPicker: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    let blockedBy: Bool
    let replacing: Dependency?
    var open: (() -> Void)?
    let choose: (Int64) -> Void
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let open = open {
                Button(action: open) { Label("Open this task", systemImage: "arrow.up.forward.square") }
                    .buttonStyle(ToolbarButtonStyle())
                Hairline().padding(.vertical, 2)
            }
            let candidates = Array(model.dependencyCandidates(for: task, blockedBy: blockedBy, query: query, replacing: replacing).prefix(8))
            TextInput(placeholder: "Find a task", text: $query, autofocus: true, submit: { candidates.first.map { choose($0.id) } })
            DependencyResults(candidates: candidates, choose: choose)
        }
        .font(.system(size: 12.5))
        .foregroundColor(Theme.ink)
        .padding(12)
        .frame(width: 340)
    }
}

/// The task's project as a coloured chip with a menu of every project.
struct ProjectPicker: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        DropMenu(items: {
            ProjectCell.items(task, model)
        }, openRequest: model.editRequest(.project)) {
            if let project = task.project {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.pastelInk(model.projectColor(project))).frame(width: 10, height: 10)
                    Text(project)
                }
            } else {
                Label("Add to projects", systemImage: "plus").foregroundColor(Theme.inkSoft)
            }
        }
        .buttonStyle(ToolbarButtonStyle())
        .fixedSize()
    }
}

/// A bordered two-column table: every custom field the task's project uses.
struct FieldsTable: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem

    var body: some View {
        VStack(spacing: 0) {
            ForEach(model.fields.filter { $0.applies(to: task.project) }, id: \.name) { field in
                FieldsTableRow(icon: field.type.icon, name: field.name) {
                    FieldCell(task: task, field: field)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
    }
}

struct FieldsTableRow<Content: View>: View {
    let icon: String
    let name: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            Label(name, systemImage: icon)
                .lineLimit(1)
                .foregroundColor(Theme.inkSoft)
                .padding(.horizontal, 10)
                .frame(width: 140, alignment: .leading)
            Rectangle().fill(Theme.border).frame(width: 1)
            content.padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12.5))
        .frame(height: 34)
        .overlay(Hairline(), alignment: .bottom)
    }
}

/// The description, saved when you leave it or pick another task.
struct DescriptionEditor: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    @State private var text = ""
    @State private var focused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Description").font(.system(size: 13, weight: .semibold))
            TextArea(placeholder: "What is this task about?", text: $text, height: 90) { focused = $0; if !$0 { save() } }
        }
        .onAppear { text = task.description }
        .onChange(of: task.description) { if !focused { text = $0 } }
        .onDisappear(perform: save)
    }

    func save() {
        if text != task.description {
            model.setDescription(task.id, text)
        }
    }
}

/// One entry of the feed: a comment or a line of history.
enum FeedItem: Identifiable, Equatable {
    case comment(TaskComment)
    case activity(ActivityEntry)

    var id: String {
        switch self {
        case .comment(let comment): return "c\(comment.id)"
        case .activity(let entry): return "a\(entry.id)"
        }
    }

    var createdAt: String {
        switch self {
        case .comment(let comment): return comment.createdAt
        case .activity(let entry): return entry.createdAt
        }
    }

    /// Comments, plus history when `all`, oldest or newest first.
    static func feed(comments: [TaskComment], activity: [ActivityEntry], all: Bool, newestFirst: Bool) -> [FeedItem] {
        let items = comments.map(FeedItem.comment) + (all ? activity.map(FeedItem.activity) : [])
        let sorted = items.sorted { $0.createdAt < $1.createdAt }
        return newestFirst ? sorted.reversed() : sorted
    }
}

/// "Comments | All activity" tabs with a Newest/Oldest toggle, then the feed.
struct ActivityFeed: View {
    @EnvironmentObject var model: AppModel
    let task: TaskItem
    @State private var all = false
    @State private var newestFirst = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                SegmentedChoice(options: [(false, "Comments"), (true, "All activity")], selection: $all)
                Spacer()
                Button { newestFirst.toggle() } label: {
                    Label(newestFirst ? "Newest" : "Oldest", systemImage: "arrow.up.arrow.down")
                }
                .buttonStyle(ToolbarButtonStyle())
            }
            Hairline()
            let items = FeedItem.feed(comments: task.comments, activity: all ? model.activity(for: task.id) : [], all: all, newestFirst: newestFirst)
            if items.isEmpty {
                Text(all ? "No activity yet." : "No comments yet.").font(.system(size: 12.5)).foregroundColor(Theme.inkSoft)
            }
            ForEach(items) { item in
                switch item {
                case .comment(let comment): CommentView(comment: comment)
                case .activity(let entry): ActivityLine(entry: entry)
                }
            }
        }
    }
}

/// Task IDs ("DD-2") in activity and comments become links that open that task.
enum TaskLinks {
    static let scheme = "daydo-task"

    static let pattern = try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: TaskID.prefix) + "-\\d+\\b")

    static func linked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for (range, id) in mentions(in: text) {
            let lower = AttributedString.Index(range.lowerBound, within: result)!
            let upper = AttributedString.Index(range.upperBound, within: result)!
            result[lower..<upper].link = URL(string: "\(scheme)://\(id)")
            result[lower..<upper].foregroundColor = Theme.accentInk
        }
        return result
    }

    /// Where each "DD-<n>" is in the text, with its task number.
    static func mentions(in text: String) -> [(Range<String.Index>, Int64)] {
        let matches = pattern?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return matches.compactMap { match in
            Range(match.range, in: text).flatMap { range in TaskID.parse(String(text[range])).map { (range, $0) } }
        }
    }

    static func task(in url: URL) -> Int64? {
        url.scheme == scheme ? url.host.flatMap { Int64($0) } : nil
    }
}

/// "AI" or "CLI" on a comment an agent wrote; nothing on your own (there is only one person).
struct AuthorTag: View {
    let author: String

    var body: some View {
        if author != "me" {
            let index = author == "ai" ? 1 : 3
            Text(Format.author(author))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Theme.pastelInk(index))
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Theme.pastel(index)))
        }
    }
}

struct CommentView: View {
    @EnvironmentObject var model: AppModel
    let comment: TaskComment
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AuthorTag(author: comment.author)
                Text(Format.relative(comment.createdAt) + (comment.editedAt == nil ? "" : " · edited"))
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.inkSoft)
            }
            if editing {
                TextArea(placeholder: "Comment", text: $text, height: 50, autofocus: true) { if !$0 { finish() } }
                Text("Click away to save · Esc to cancel").font(.system(size: 11)).foregroundColor(Theme.inkSoft)
            } else {
                MarkdownText(text: comment.body) { line in model.editComment(comment.id, Markdown.toggleCheck(comment.body, line: line)) }
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.column))
        // While it is edited the text area's own menu (Cut, Copy, Paste) is the one a right-click opens.
        .rightClickMenu {
            editing ? [] : [.action("Edit comment", icon: .symbol("pencil")) { text = comment.body; editing = true },
             .action("Delete comment", icon: .symbol("trash"), danger: true) { model.deleteComment(comment.id) }]
        }
    }

    /// Leaving the input saves a changed comment; Escape has already put the old text back, so it saves nothing.
    func finish() {
        editing = false
        Self.edited(text, over: comment.body).map { model.editComment(comment.id, $0) }
    }

    /// The new text to save, or nil when it is empty or unchanged.
    static func edited(_ text: String, over body: String) -> String? {
        nonEmpty(text).flatMap { $0 == body ? nil : $0 }
    }
}

struct ActivityLine: View {
    let entry: ActivityEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(Theme.inkSoft.opacity(0.5)).frame(width: 5, height: 5).padding(.horizontal, 4)
            (Text(Format.author(entry.author)).fontWeight(.semibold) + Text(TaskLinks.linked(" " + Format.displayDates(entry.summary))))
                .font(.system(size: 12))
                .foregroundColor(Theme.inkSoft)
            Text("· " + Format.relative(entry.createdAt)).font(.system(size: 11)).foregroundColor(Theme.inkSoft.opacity(0.8))
            Spacer(minLength: 0)
        }
    }
}

/// "Add a comment"; ⌘Return or Comment posts it.
struct CommentComposer: View {
    @EnvironmentObject var model: AppModel
    let taskID: Int64
    @State private var text = ""
    @State private var focused = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextArea(placeholder: "Add a comment", text: $text, height: focused || !text.isEmpty ? 64 : 18,
                     focusRequest: model.editRequest(.comment)) { focused = $0 }
            if focused || !text.isEmpty {
                Button("Comment", action: post)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(nonEmpty(text) == nil)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        // The divider is drawn under the content, so the editing toolbar, which rises over it, covers it.
        .background(Theme.surface.overlay(Hairline(), alignment: .top))
    }

    func post() {
        guard let body = nonEmpty(text) else { return }
        model.addComment(taskID, body)
        text = ""
    }
}
