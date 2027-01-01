import AppKit
import Combine
import SwiftUI

// A list row is one AppKit view that draws the whole row itself: the background (plain, hovered, selected), the
// completion circle, the title, the comment count and every cell. SwiftUI made each text, chip, button and hover
// area of a row a view of its own (about 30 a row) and rebuilt its tables of clickable things on every scroll
// step, so scrolling and opening the list were slow. Drawing is cheap; views are not.
// Editing still uses the app's SwiftUI inputs: a click asks the row (`ListRow`) to open a text field over the
// cell or a popover pointing at it.

/// What a list cell holds, and so what a click on it does.
enum CellKind: Equatable {
    /// Edited in place: typed (text and number fields) or picked from a popover.
    case edit(RowEdit.Kind)
    case project
    case stamp(String)
    case refs([Int64])

    /// A field the task's project does not use is an empty cell that only selects the row.
    static func of(_ column: String, _ task: TaskItem, field: CustomField?) -> CellKind {
        if let field = field {
            return field.applies(to: task.project) ? .edit(forField(field)) : .stamp("")
        }
        if let ids = ReadOnlyCell.refs(task, column) {
            return .refs(ids)
        }
        if ReadOnlyCell.stamps.contains(column) {
            return .stamp(Format.stamp(ReadOnlyCell.stamp(task, column)))
        }
        return builtIn[column] ?? .stamp("")
    }

    static let builtIn: [String: CellKind] = ["due": .edit(.due), "project": .project]

    static func forField(_ field: CustomField) -> RowEdit.Kind {
        switch field.type {
        case .select: return .select(field.name)
        case .date: return .date(field.name)
        default: return .text(field.name)
        }
    }
}

/// An editor the row asks for: a text field over `rect` or a popover pointing at it (row coordinates, top left).
struct RowEdit: Equatable {
    enum Kind: Equatable {
        case title, text(String), select(String), due, date(String)
    }

    let kind: Kind
    let rect: CGRect

    /// Typed in place rather than picked from a popover.
    var typed: Bool {
        kind == .title || Self.fieldName(typedText: kind) != nil
    }

    static func fieldName(typedText kind: Kind) -> String? {
        if case .text(let name) = kind {
            return name
        }
        return nil
    }
}

/// What a click on the row does.
enum RowClick: Equatable {
    case select, complete, edit(RowEdit), projectMenu(CGRect), open(Int64)
}

/// Colours of the palette as AppKit colours, made once.
enum RowColors {
    static let surface = NSColor(Theme.surface)
    static let hover = NSColor(Theme.hover)
    static let accentSoft = NSColor(Theme.accentSoft)
    static let accent = NSColor(Theme.accent)
    static let accentInk = NSColor(Theme.accentInk)
    static let border = NSColor(Theme.border)
    static let ink = NSColor(Theme.ink)
    static let inkSoft = NSColor(Theme.inkSoft)
    static let circle = NSColor(Theme.circle)
    static let success = NSColor(Theme.success)
    static let amber = NSColor(Theme.amber)
}

/// A task drawn by AppKit, as a list row or a board card: it follows its task's selection, shows the pointing hand,
/// turns the circle green under the pointer, gives tooltips, and turns clicks into `RowClick`s and presses moved
/// past 3 points into a drag of the task. Subclasses lay out and draw.
class TaskView: NSView, NSDraggingSource, NSViewToolTipOwner {
    private(set) var task = TaskItem(id: 0, title: "")
    private(set) weak var model: AppModel?
    var edit: (RowEdit) -> Void = { _ in }
    private(set) var hovered = false
    private(set) var overCircle = false
    private(set) var selected = false
    private var watching: AnyCancellable?
    private var watchedID: Int64?
    private var downPoint: NSPoint?
    private var dragged = false

    override var isFlipped: Bool {
        true
    }

    /// Takes the task and listens for its selection (views are reused as lists scroll).
    func follow(_ task: TaskItem, model: AppModel) {
        self.task = task
        self.model = model
        needsDisplay = true
        guard watchedID != task.id else { return }
        watchedID = task.id
        watching = model.selection.isSelected(task.id).sink { [weak self] in self?.setSelected($0) }
    }

    func setSelected(_ value: Bool) {
        selected = value
        needsDisplay = true
    }

    /// The completion circle, in the view.
    var circle: CGRect {
        .zero
    }

    /// The circle, with a little room around it.
    func overCircle(_ point: CGPoint) -> Bool {
        circle.insetBy(dx: -4, dy: -4).contains(point)
    }

    /// The circle completes; anything else opens the task.
    func click(at point: CGPoint, count: Int) -> RowClick {
        overCircle(point) ? .complete : .select
    }

    func perform(_ click: RowClick) {
        guard let model = model else { return }
        switch click {
        case .complete: model.toggleCompleted(task.id)
        case .select, .open: model.selectedID = Self.opened(click, row: task.id)
        case .edit(let request): edit(request)
        case .projectMenu(let rect): Self.popUp(ProjectCell.items(task, model), NSPoint(x: rect.minX, y: rect.maxY - 6), self)
        }
    }

    /// The task a click opens: a dependency's own, or the row's.
    static func opened(_ click: RowClick, row: Int64) -> Int64 {
        if case .open(let id) = click {
            return id
        }
        return row
    }

    /// Shows a menu with its top-left corner at a point of the row; tests swap it so no menu opens.
    static var popUp: ([MenuItem], NSPoint, NSView) -> Void = { items, point, view in
        MenuPanel.present(items, view.window?.convertPoint(toScreen: view.convert(point, to: nil)) ?? NSEvent.mouseLocation, view.window)
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = convert(event.locationInWindow, from: nil)
        dragged = false
    }

    /// Past 3 points a press becomes a drag of the task, dropped on the list's own drop targets.
    override func mouseDragged(with event: NSEvent) {
        guard startsDrag(at: convert(event.locationInWindow, from: nil)) else { return }
        _ = model?.beginDrag(task.id)
        let item = NSDraggingItem(pasteboardWriter: "daydo" as NSString)
        item.setDraggingFrame(bounds, contents: snapshot())
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /// True once, when the pointer has moved more than 3 points from where it was pressed.
    func startsDrag(at point: CGPoint) -> Bool {
        guard !dragged, let start = downPoint, hypot(point.x - start.x, point.y - start.y) > 3 else { return false }
        dragged = true
        return true
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragged else { return }
        perform(click(at: convert(event.locationInWindow, from: nil), count: event.clickCount))
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move]
    }

    func snapshot() -> NSImage {
        let image = NSImage(size: bounds.size)
        if let bitmap = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: bitmap)
            image.addRepresentation(bitmap)
        }
        return image
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }

    /// The whole row shows the pointing hand: a click anywhere on it does something.
    override func cursorUpdate(with event: NSEvent) {
        if isTopmost(at: event) {
            NSCursor.pointingHand.set()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hover(isTopmost(at: event))
    }

    override func mouseExited(with event: NSEvent) {
        hover(false)
        point(at: nil)
        NSCursor.arrow.set()
    }

    /// Under the task panel (the row runs on behind it) the row is not pointed at.
    override func mouseMoved(with event: NSEvent) {
        let topmost = isTopmost(at: event)
        if topmost != hovered {
            hover(topmost)
        }
        point(at: topmost ? convert(event.locationInWindow, from: nil) : nil)
    }

    func hover(_ value: Bool) {
        hovered = value
        needsDisplay = true
        if value {
            NSCursor.pointingHand.set()
        }
    }

    /// The circle turns green under the pointer.
    func point(at point: CGPoint?) {
        let over = point.map(overCircle) ?? false
        if over != overCircle {
            overCircle = over
            needsDisplay = true
        }
    }

    /// None under the task panel: the row runs on behind it.
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        isTopmost(inWindow: convert(point, to: nil)) ? tooltip(at: point) ?? "" : ""
    }

    /// The circle's action.
    func tooltip(at point: CGPoint) -> String? {
        guard circle.contains(point) else { return nil }
        return task.completed ? "Mark task incomplete" : "Mark task complete"
    }
}

final class TaskRowView: TaskView {
    private(set) var columns: [ListColumn] = []
    private(set) var nameWidth = 340.0
    /// The cell under an open text field, left blank.
    private(set) var editing: CGRect?

    /// Takes the row's task and columns, and follows that task's selection (rows are reused as the list scrolls).
    func show(task: TaskItem, model: AppModel, columns: [ListColumn], nameWidth: Double, editing: CGRect?) {
        self.columns = columns
        self.nameWidth = nameWidth
        self.editing = editing
        follow(task, model: model)
    }

    override var circle: CGRect {
        Self.nameLayout(task, nameWidth: nameWidth, height: bounds.height).circle
    }

    // MARK: Layout

    struct NameLayout: Equatable {
        var circle: CGRect
        var blocked: CGRect?
        var title: CGRect
        var comments: CGRect?
        var chevron: CGRect
    }

    /// The name column: the drag handle (x 6–18), the circle, the hourglass when blocked, the title, the comment
    /// count and the ›, as the SwiftUI row laid them out.
    static func nameLayout(_ task: TaskItem, nameWidth: Double, height: Double = 36) -> NameLayout {
        let mid = height / 2
        let blocked = task.isBlocked ? CGRect(x: 46, y: mid - 7, width: 10, height: 14) : nil
        let chevron = CGRect(x: nameWidth - 28, y: mid - 12, width: 24, height: 24)
        let commentsWidth = task.comments.isEmpty ? 0 : Drawing.width("\(task.comments.count)", Drawing.Fonts.small) + 2 + 13
        let comments = task.comments.isEmpty ? nil : CGRect(x: chevron.minX - 6 - commentsWidth, y: 0, width: commentsWidth, height: height)
        let left = (blocked?.maxX ?? 40) + 6
        let right = (comments?.minX ?? chevron.minX) - 6
        return NameLayout(circle: CGRect(x: 24, y: mid - 8, width: 16, height: 16), blocked: blocked,
                          title: CGRect(x: left, y: 0, width: max(right - left, 0), height: height), comments: comments, chevron: chevron)
    }

    /// Each column's whole cell, from the end of the name column.
    func cells() -> [CGRect] {
        var x = nameWidth
        return columns.map { column in
            defer { x += column.width }
            return CGRect(x: x, y: 0, width: column.width, height: bounds.height)
        }
    }

    /// Where a cell's content goes: 10 points in from each side.
    static func content(_ cell: CGRect) -> CGRect {
        cell.insetBy(dx: 10, dy: 0)
    }

    func kind(_ index: Int) -> CellKind {
        CellKind.of(columns[index].id, task, field: model?.customField(columns[index].id))
    }

    /// The task IDs of a dependency cell, each in its own little box.
    static func refRects(_ ids: [Int64], in rect: CGRect) -> [(id: Int64, rect: CGRect)] {
        var x = rect.minX
        return ids.map { id in
            let width = Drawing.width(TaskID.format(id), Drawing.Fonts.mono) + 10
            defer { x += width + 4 }
            return (id, CGRect(x: x, y: rect.midY - 9, width: width, height: 18))
        }
    }

    // MARK: Clicks

    override func click(at point: CGPoint, count: Int) -> RowClick {
        guard point.x >= nameWidth else { return nameClick(point, count: count) }
        guard let index = cells().firstIndex(where: { $0.contains(point) }) else { return .select }
        return cellClick(kind(index), in: Self.content(cells()[index]), at: point)
    }

    /// The circle completes; a double click on the title edits it; anything else opens the task.
    func nameClick(_ point: CGPoint, count: Int) -> RowClick {
        let layout = Self.nameLayout(task, nameWidth: nameWidth, height: bounds.height)
        if overCircle(point) {
            return .complete
        }
        return count == 2 && layout.title.contains(point) ? .edit(RowEdit(kind: .title, rect: layout.title)) : .select
    }

    func cellClick(_ kind: CellKind, in rect: CGRect, at point: CGPoint) -> RowClick {
        switch kind {
        case .edit(let edit): return .edit(RowEdit(kind: edit, rect: rect))
        case .project: return .projectMenu(rect)
        case .refs(let ids): return Self.refRects(ids, in: rect).first { $0.rect.contains(point) }.map { .open($0.id) } ?? .select
        case .stamp: return .select
        }
    }

    /// The circle's action, "Blocked", a dependency's title, or a due date too long for its cell.
    override func tooltip(at point: CGPoint) -> String? {
        if let tip = super.tooltip(at: point) {
            return tip
        }
        if Self.nameLayout(task, nameWidth: nameWidth, height: bounds.height).blocked?.contains(point) == true {
            return "Blocked"
        }
        return cells().firstIndex { $0.contains(point) }.flatMap { cellTooltip(kind($0), in: Self.content(cells()[$0]), at: point) }
    }

    func cellTooltip(_ kind: CellKind, in rect: CGRect, at point: CGPoint) -> String? {
        switch kind {
        case .refs(let ids): return Self.refRects(ids, in: rect).first { $0.rect.contains(point) }.flatMap { model?.task($0.id)?.title }
        case .edit(.due): return model.flatMap { Format.dueText(task, today: $0.today) }
        default: return nil
        }
    }

    // MARK: Drawing

    var fill: NSColor {
        selected ? RowColors.accentSoft : (hovered ? RowColors.hover : RowColors.surface)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground()
        drawName()
        drawNameText()
        for (index, cell) in cells().enumerated() where cell.intersects(dirtyRect) && Self.content(cell) != editing {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: cell).addClip()
            drawCell(kind(index), in: Self.content(cell))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// The fill, the selected outline, the lines between cells and the bottom hairline.
    func drawBackground() {
        fill.setFill()
        bounds.fill()
        if selected {
            RowColors.accent.withAlphaComponent(0.8).setStroke()
            NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
        RowColors.border.setFill()
        for x in ColumnLines.edges(nameWidth, columns.map(\.width)) {
            NSRect(x: x, y: 0, width: 1, height: bounds.height).fill()
        }
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    /// The handle on hover, the circle (green when done or pointed at) and the hourglass.
    func drawName() {
        let layout = Self.nameLayout(task, nameWidth: nameWidth, height: bounds.height)
        if hovered {
            Symbols.draw("line.3.horizontal", size: 10, color: RowColors.inkSoft, in: CGRect(x: 6, y: 0, width: 12, height: bounds.height))
        }
        Symbols.draw(task.completed ? "checkmark.circle.fill" : "checkmark.circle", size: 16, weight: .light,
                     color: task.completed || overCircle ? RowColors.success : RowColors.circle, in: layout.circle)
        if let blocked = layout.blocked {
            Symbols.draw("hourglass", size: 11, color: RowColors.amber, in: blocked)
        }
    }

    /// The title (struck through when done), the comment count and the › on hover or when open.
    func drawNameText() {
        let layout = Self.nameLayout(task, nameWidth: nameWidth, height: bounds.height)
        if layout.title != editing {
            Drawing.text(task.title, font: Drawing.Fonts.title, color: NSColor(Theme.titleColor(completed: task.completed)), in: layout.title,
                          struck: task.completed)
        }
        if let comments = layout.comments {
            let width = Drawing.text("\(task.comments.count)", font: Drawing.Fonts.small, color: RowColors.inkSoft, in: comments)
            Symbols.draw("bubble.left", size: 11, color: RowColors.inkSoft,
                         in: CGRect(x: comments.minX + width + 2, y: 0, width: 13, height: comments.height))
        }
        if hovered || selected {
            Symbols.draw("chevron.right", size: 13, color: RowColors.inkSoft, in: layout.chevron)
        }
    }

    func drawCell(_ kind: CellKind, in rect: CGRect) {
        switch kind {
        case .edit(let edit): drawEditable(edit, in: rect)
        case .project: drawProject(in: rect)
        case .stamp(let text): Drawing.text(text, font: Drawing.Fonts.cell, color: RowColors.inkSoft, in: rect)
        case .refs(let ids): drawRefs(ids, in: rect)
        }
    }

    func drawEditable(_ kind: RowEdit.Kind, in rect: CGRect) {
        switch kind {
        case .due: drawDate(model.flatMap { Format.dueText(task, today: $0.today) }, color: NSColor(dueColor(task, today: model?.today ?? "")), in: rect)
        case .date(let name): drawDate(task.fields[name].map { Format.dueLabel($0, today: model?.today ?? "") }, color: RowColors.ink, in: rect)
        case .select(let name): drawSelect(name, in: rect)
        default: Drawing.text(shownValue(kind), font: Drawing.Fonts.title, color: RowColors.ink, in: rect)
        }
    }

    /// The typed value as shown: a number field's value with its prefix and suffix.
    func shownValue(_ kind: RowEdit.Kind) -> String {
        let raw = Self.typedValue(kind, task)
        guard !raw.isEmpty, let name = RowEdit.fieldName(typedText: kind), let field = model?.field(name) else { return raw }
        return field.shown(raw)
    }

    func drawSelect(_ name: String, in rect: CGRect) {
        guard let value = task.fields[name], let field = model?.field(name) else { return }
        Drawing.chip(value, color: field.color(of: value), faded: task.completed, in: rect)
    }

    /// The date, or a dashed calendar when there is none.
    func drawDate(_ text: String?, color: NSColor, in rect: CGRect) {
        guard let text = text else {
            Drawing.dashed(in: rect)
            return
        }
        Drawing.text(text, font: Drawing.Fonts.cell, color: color, in: rect)
    }

    func drawProject(in rect: CGRect) {
        guard let project = task.project, let model = model else { return }
        NSColor(Theme.pastelInk(model.projectColor(project))).setFill()
        NSBezierPath(roundedRect: CGRect(x: rect.minX, y: rect.midY - 5, width: 10, height: 10), xRadius: 3, yRadius: 3).fill()
        Drawing.text(project, font: Drawing.Fonts.cell, color: task.completed ? RowColors.inkSoft : RowColors.ink,
                      in: CGRect(x: rect.minX + 16, y: rect.minY, width: max(rect.width - 16, 0), height: rect.height))
    }

    func drawRefs(_ ids: [Int64], in rect: CGRect) {
        for ref in Self.refRects(ids, in: rect) {
            RowColors.accentSoft.setFill()
            NSBezierPath(roundedRect: ref.rect, xRadius: 4, yRadius: 4).fill()
            Drawing.text(TaskID.format(ref.id), font: Drawing.Fonts.mono, color: RowColors.accentInk, in: ref.rect.insetBy(dx: 5, dy: 0))
        }
    }

    // MARK: Drawing helpers

    /// The text of a cell typed in place: the title, or a text or number field's value as stored.
    static func typedValue(_ kind: RowEdit.Kind, _ task: TaskItem) -> String {
        kind == .title ? task.title : RowEdit.fieldName(typedText: kind).flatMap { task.fields[$0] } ?? ""
    }

}

/// Text, chips and the empty-date mark drawn with AppKit, as the SwiftUI versions looked; for list rows and cards.
enum Drawing {
    enum Fonts {
        static let title = NSFont.systemFont(ofSize: 13)
        static let cell = NSFont.systemFont(ofSize: 12.5)
        static let chip = NSFont.systemFont(ofSize: 12, weight: .medium)
        static let small = NSFont.systemFont(ofSize: 11)
        static let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
        static let chipText = NSFont.systemFont(ofSize: 12)
        static let badge = NSFont.systemFont(ofSize: 11, weight: .medium)
    }

    static func attributes(_ font: NSFont, _ color: NSColor, struck: Bool = false) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        if struck {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// One line, centred vertically in `rect`, cut with … when too long; returns the width used.
    @discardableResult
    static func text(_ text: String, font: NSFont, color: NSColor, in rect: CGRect, struck: Bool = false) -> CGFloat {
        let attributes = attributes(font, color, struck: struck)
        let size = (text as NSString).size(withAttributes: attributes)
        let box = CGRect(x: rect.minX, y: rect.midY - size.height / 2, width: min(ceil(size.width) + 1, rect.width), height: ceil(size.height))
        (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        return box.width
    }

    /// A coloured value in its pastel box, faded on a completed task; returns the box's width.
    @discardableResult
    /// A chip; with an icon (an SF Symbol in the chip's ink) before the text, such as the calendar of "Created on".
    static func chip(_ text: String, color: Int, faded: Bool, icon: String? = nil, in rect: CGRect) -> CGFloat {
        let alpha: CGFloat = faded ? 0.55 : 1
        let height = chipHeight
        let lead: CGFloat = icon == nil ? 0 : 15
        let box = CGRect(x: rect.minX, y: rect.midY - height / 2, width: min(width(text, Fonts.chip) + 14 + lead, rect.width), height: height)
        let ink = NSColor(Theme.chipInk(color)).withAlphaComponent(alpha)
        NSColor(Theme.chipFill(color)).withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        icon.map { Symbols.draw($0, size: 10, color: ink, in: CGRect(x: box.minX + 6, y: box.minY, width: 12, height: box.height)) }
        Self.text(text, font: Fonts.chip, color: ink, in: CGRect(x: box.minX + 7 + lead, y: box.minY, width: max(box.width - 14 - lead, 0),
                                                                height: box.height))
        return box.width
    }

    /// The height of a chip's box.
    static let chipHeight = ceil(("Ag" as NSString).size(withAttributes: [.font: Fonts.chip]).height) + 4

    /// The dashed circle with a calendar that stands in for an empty date.
    static func dashed(in rect: CGRect) {
        let circle = CGRect(x: rect.minX, y: rect.midY - 12, width: 24, height: 24)
        let path = NSBezierPath(ovalIn: circle.insetBy(dx: 0.5, dy: 0.5))
        path.setLineDash([2.5, 2], count: 2, phase: 0)
        RowColors.inkSoft.withAlphaComponent(0.42).setStroke()
        path.stroke()
        Symbols.draw("calendar", size: 11, color: RowColors.inkSoft.withAlphaComponent(0.6), in: circle)
    }
}

/// SF Symbols tinted in a colour, made once each.
enum Symbols {
    private static var cache: [String: NSImage] = [:]

    static func image(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImage {
        let key = "\(name)|\(size)|\(weight.rawValue)|\(color.description)"
        if let image = cache[key] {
            return image
        }
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight)) ?? NSImage()
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        cache[key] = image
        return image
    }

    /// Centred in `rect`.
    static func draw(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, in rect: CGRect) {
        let image = image(name, size: size, weight: weight, color: color)
        let origin = CGPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2)
        image.draw(in: CGRect(origin: origin, size: image.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// Puts a `TaskRowView` in the SwiftUI list.
struct RowCanvas: NSViewRepresentable {
    let task: TaskItem
    let model: AppModel
    let columns: [ListColumn]
    let nameWidth: Double
    let editing: CGRect?
    let edit: (RowEdit) -> Void

    func makeNSView(context: Context) -> TaskRowView {
        TaskRowView()
    }

    func updateNSView(_ view: TaskRowView, context: Context) {
        view.edit = edit
        view.show(task: task, model: model, columns: columns, nameWidth: nameWidth, editing: editing)
    }
}
