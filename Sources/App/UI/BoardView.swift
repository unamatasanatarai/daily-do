import SwiftUI

/// Columns from the grouping. Drag a card onto another card to put it before that card, or onto a column's empty
/// space to put it at the end; moving between columns changes the value. Column headers drag to reorder.
struct BoardView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // Lazy both ways: only the columns, and in them the cards, that are in view are made.
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(model.shownColumns()) { BoardColumnView(column: $0) }
                if model.sectionsEditable {
                    Button { model.namePrompt = .newSection } label: { Label("Add section", systemImage: "plus") }
                        .buttonStyle(ToolbarButtonStyle())
                        .padding(.top, 10)
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.surface)
    }
}

struct BoardColumnView: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ColumnHeader(column: column)
            ScrollViewReader { scroller in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        if model.showsDraft(in: column, atTop: true) {
                            DraftCard().id("draft")
                        }
                        ForEach(column.tasks) { task in
                            CardSlot(column: column, task: task)
                        }
                        if model.showsDraft(in: column, atTop: false) {
                            DraftCard().id("draft")
                        }
                        Button { model.startDraft(in: column) } label: {
                            Label("Add task", systemImage: "plus")
                                .font(.system(size: 12.5))
                                .foregroundColor(Theme.inkSoft)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ClickableButtonStyle())
                    }
                    .padding(.bottom, 6)
                }
                // The toolbar's Add task opens the row at the top of the first column, which may be scrolled away.
                .onChange(of: model.draftPlace) { _ in
                    guard model.draft?.columnID == column.id else { return }
                    withAnimation(.easeOut(duration: 0.2)) { scroller.scrollTo("draft", anchor: .center) }
                }
            }
        }
        .padding(10)
        .frame(width: 290)
        .frame(maxHeight: .infinity, alignment: .top)
        .panel(targeted ? Theme.accentSoft.opacity(0.6) : Theme.column)
        .onDrop(of: [.plainText], isTargeted: $targeted) { _ in model.drop(on: column, before: nil) }
    }
}

/// A card with an insertion line above it while something is dragged over it.
struct CardSlot: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn
    let task: TaskItem
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 4) {
            // Drawn only while shown: an invisible line still costs a view on every card.
            Group {
                if targeted && model.showsDropLine(in: column, before: task.id) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent)
                } else {
                    Color.clear
                }
            }
            .frame(height: 3)
            CardCanvas(task: task, model: model, width: Self.cardWidth)
                .frame(height: TaskCardView.height(task, model: model, width: Self.cardWidth))
        }
        .onDrop(of: [.plainText], isTargeted: $targeted) { _ in model.drop(on: column, before: task.id) }
    }

    /// A column is 290 wide with 10 of padding each side.
    static let cardWidth: CGFloat = 270
}

/// "To do 2 · 6 h" with the section menu; double-click renames, dragging moves the column.
struct ColumnHeader: View {
    @EnvironmentObject var model: AppModel
    let column: BoardColumn

    var body: some View {
        HStack(spacing: 6) {
            Text(column.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .onTapGesture(count: 2) { model.namePrompt = model.canEdit(column) ? .renameSection(column) : nil }
            Text(column.hours > 0 ? "\(column.tasks.count) · \(Format.hours(column.hours))" : "\(column.tasks.count)")
                .font(.system(size: 12.5))
                .foregroundColor(Theme.inkSoft)
            Spacer()
            SectionMenu(column: column)
        }
        .frame(height: 28)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onDrag { model.beginDrag(.section(column.value ?? "")) }
    }
}

enum CardFooter {
    /// A card with no date, estimate, blocker or comment has no footer row, so it is not taller than its title.
    static func shows(_ task: TaskItem, today: String, due: Bool = true, estimate: Bool = true) -> Bool {
        (due && Format.dueText(task, today: today) != nil) || (estimate && task.estimateHours != nil) || task.isBlocked || !task.comments.isEmpty
    }
}

/// A new card's title being typed.
struct DraftCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        DraftInput()
            .font(.system(size: 13))
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: 1.5))
    }
}
