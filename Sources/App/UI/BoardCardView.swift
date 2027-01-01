import AppKit
import SwiftUI

/// A board card drawn by one AppKit view, as the SwiftUI card looked: the circle and the title (up to three
/// lines), the chosen fields as chips three to a row, then the date, estimate, hourglass and comment count. As
/// SwiftUI views a card was a dozen AppKit views with buttons and gestures; building the board took most of the
/// time of switching to it. Clicks, the drag, hover and selection come from `TaskView`.
final class TaskCardView: TaskView {
    struct Layout: Equatable {
        var circle: CGRect
        var title: CGRect
        /// Chip rows, top to bottom, and which chips each holds.
        var chipRows: [CGRect]
        var rowChips: [Range<Int>] = []
        var footer: CGRect?
        var height: CGFloat
    }

    private(set) var chips: [AppModel.Chip] = []
    /// Where each chip was drawn, with its hover text (icon chips only).
    private(set) var chipTips: [(rect: CGRect, text: String)] = []
    private(set) var footer = Footer(due: nil, dueColor: .clear, estimate: nil)
    private(set) var layout = Layout(circle: .zero, title: .zero, chipRows: [], footer: nil, height: 0)

    /// What the footer shows: the due date (in its colour) and the estimate, each only when its column shows.
    struct Footer {
        var due: String?
        var dueColor: NSColor
        var estimate: String?
    }

    static let padding: CGFloat = 12
    static let titleFont = Drawing.Fonts.title
    static let maxTitleLines: CGFloat = 3

    func show(task: TaskItem, model: AppModel, width: CGFloat) {
        chips = model.chips(for: task)
        footer = Self.footer(task, model)
        layout = Self.layout(task, chips: chips.map(Self.chipWidth), footer: Self.hasFooter(task, model), width: width)
        follow(task, model: model)
    }

    static func footer(_ task: TaskItem, _ model: AppModel) -> Footer {
        Footer(due: model.shows("due") ? Format.dueText(task, today: model.today) : nil, dueColor: NSColor(dueColor(task, today: model.today)),
               estimate: model.showsHours ? model.hoursText(task) : nil)
    }

    static func hasFooter(_ task: TaskItem, _ model: AppModel) -> Bool {
        CardFooter.shows(task, today: model.today, due: model.shows("due"), estimate: model.showsHours)
    }

    // MARK: Layout

    /// The title's height: as many lines as it wraps to, at most three.
    static func titleHeight(_ title: String, width: CGFloat) -> CGFloat {
        let line = ceil(titleFont.ascender - titleFont.descender + titleFont.leading)
        let wrapped = (title as NSString).boundingRect(with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude),
                                                       options: .usesLineFragmentOrigin, attributes: [.font: titleFont]).height
        return min(ceil(wrapped), line * maxTitleLines)
    }

    /// A chip's natural width: its text, 7 each side, and the icon when it has one.
    static func chipWidth(_ chip: AppModel.Chip) -> CGFloat {
        Drawing.width(chip.text, Drawing.Fonts.chip) + 14 + (chip.icon == nil ? 0 : 15)
    }

    /// Chips in order, as many to a row as fit at their natural width (5 apart); one wider than the row has it
    /// to itself and is cut with "…".
    static func flow(_ widths: [CGFloat], in width: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (index, chip) in widths.enumerated() {
            if index > start && used + 5 + chip > width {
                rows.append(start..<index)
                start = index
                used = chip
            } else {
                used += (index > start ? 5 : 0) + chip
            }
        }
        return widths.isEmpty ? rows : rows + [start..<widths.count]
    }

    /// Padding 12; the title row; 9 below it the chip rows (5 apart); 9 below those the footer; padding 12.
    static func layout(_ task: TaskItem, chips: [CGFloat], footer: Bool, width: CGFloat) -> Layout {
        let inner = width - padding * 2
        let titleHeight = titleHeight(task.title, width: inner - 24)
        var y = padding + max(16, titleHeight)
        let groups = flow(chips, in: inner - 24)
        let rows: [CGRect] = groups.map { _ in
            defer { y += Drawing.chipHeight + 5 }
            return CGRect(x: padding + 24, y: y + 9, width: inner - 24, height: Drawing.chipHeight)
        }
        y += rows.isEmpty ? 0 : 9 - 5
        let footerRect = footer ? CGRect(x: padding + 24, y: y + 9, width: inner - 24, height: 18) : nil
        y += footer ? 9 + 18 : 0
        return Layout(circle: CGRect(x: padding, y: padding, width: 16, height: 16),
                      title: CGRect(x: padding + 24, y: padding, width: inner - 24, height: titleHeight),
                      chipRows: rows, rowChips: groups, footer: footerRect, height: y + padding)
    }

    /// The height a card needs at a width, for SwiftUI to give it.
    static func height(_ task: TaskItem, model: AppModel, width: CGFloat) -> CGFloat {
        layout(task, chips: model.chips(for: task).map(chipWidth), footer: hasFooter(task, model), width: width).height
    }

    override var circle: CGRect {
        layout.circle
    }

    /// The hourglass in the footer, when blocked.
    var hourglass: CGRect? {
        guard task.isBlocked, let footer = layout.footer else { return nil }
        return CGRect(x: footer.maxX - commentsWidth - 14 - (task.comments.isEmpty ? 0 : 8), y: footer.minY, width: 14, height: footer.height)
    }

    var commentsWidth: CGFloat {
        task.comments.isEmpty ? 0 : Drawing.width("\(task.comments.count)", Drawing.Fonts.small) + 2 + 13
    }

    override func tooltip(at point: CGPoint) -> String? {
        if let tip = super.tooltip(at: point) {
            return tip
        }
        if hourglass?.contains(point) == true {
            return "Blocked"
        }
        return chipTips.first { $0.rect.contains(point) }?.text
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // A completed card is drawn at 75 %, as one layer so overlaps don't darken.
        context.setAlpha(task.completed ? 0.75 : 1)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        drawCard()
        drawTitle()
        drawChips()
        drawFooter()
        context.endTransparencyLayer()
    }

    /// White, or lavender-tinted with an accent outline when open.
    func drawCard() {
        let width: CGFloat = selected ? 1.5 : 1
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: 8, yRadius: 8)
        (selected ? RowColors.hover : RowColors.surface).setFill()
        shape.fill()
        (selected ? RowColors.accent : RowColors.border).setStroke()
        shape.lineWidth = width
        shape.stroke()
    }

    func drawTitle() {
        Symbols.draw(task.completed ? "checkmark.circle.fill" : "checkmark.circle", size: 16, weight: .light,
                     color: task.completed || overCircle ? RowColors.success : RowColors.circle, in: layout.circle)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        (task.title as NSString).draw(with: layout.title, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                      attributes: [.font: Self.titleFont, .foregroundColor: NSColor(Theme.titleColor(completed: task.completed)),
                                                   .paragraphStyle: style])
    }

    /// Each row's chips at their natural width (`flow`), left to right.
    func drawChips() {
        chipTips = []
        for (rect, range) in zip(layout.chipRows, layout.rowChips) where range.upperBound <= chips.count {
            var x = rect.minX
            for item in chips[range] {
                let available = CGRect(x: x, y: rect.minY, width: max(rect.maxX - x, 0), height: rect.height)
                let width = Drawing.chip(item.text, color: item.color, faded: task.completed, icon: item.icon, in: available)
                if let label = item.icon.flatMap(AppModel.chipLabel(icon:)) {
                    chipTips.append((CGRect(x: x, y: rect.minY, width: width, height: rect.height), label + " " + item.text))
                }
                x += width + 5
            }
        }
    }

    /// The calendar icon and the date on the left; the estimate badge, the hourglass and the comment count on the right.
    func drawFooter() {
        guard let rect = layout.footer else { return }
        if let due = footer.due {
            Symbols.draw("calendar", size: 11, color: footer.dueColor, in: CGRect(x: rect.minX, y: rect.minY, width: 13, height: rect.height))
            Drawing.text(due, font: Drawing.Fonts.chipText, color: footer.dueColor,
                         in: CGRect(x: rect.minX + 18, y: rect.minY, width: max(rect.width - 18, 0), height: rect.height))
        }
        var right = rect.maxX
        if !task.comments.isEmpty {
            right -= commentsWidth
            let width = Drawing.text("\(task.comments.count)", font: Drawing.Fonts.small, color: RowColors.inkSoft,
                                     in: CGRect(x: right, y: rect.minY, width: commentsWidth, height: rect.height))
            Symbols.draw("bubble.left", size: 11, color: RowColors.inkSoft, in: CGRect(x: right + width + 2, y: rect.minY, width: 13, height: rect.height))
            right -= 8
        }
        if let hourglass = hourglass {
            Symbols.draw("hourglass", size: 11, color: RowColors.amber, in: hourglass)
            right = hourglass.minX - 8
        }
        footer.estimate.map { drawBadge($0, right: right, in: rect) }
    }

    /// The estimate in a grey capsule, ending at `right`.
    func drawBadge(_ text: String, right: CGFloat, in rect: CGRect) {
        let width = Drawing.width(text, Drawing.Fonts.badge) + 12
        let box = CGRect(x: right - width, y: rect.midY - 9, width: width, height: 18)
        NSColor(Theme.badge).setFill()
        NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
        Drawing.text(text, font: Drawing.Fonts.badge, color: NSColor(Theme.badgeInk), in: box.insetBy(dx: 6, dy: 0))
    }
}

/// Puts a `TaskCardView` on the board, as tall as its content needs.
struct CardCanvas: NSViewRepresentable {
    let task: TaskItem
    let model: AppModel
    let width: CGFloat
    /// What the chips and footer are made from besides the task. SwiftUI only updates the card when one of its
    /// values changes, and the model is the same object throughout; without these, ticking "Created on" in
    /// Options left the cards already on screen as they were.
    let state: ViewState
    let fields: [CustomField]
    let settings: WorkSettings
    let projects: [ProjectSummary]

    init(task: TaskItem, model: AppModel, width: CGFloat) {
        self.task = task
        self.model = model
        self.width = width
        state = model.state
        fields = model.fields
        settings = model.settings
        projects = model.projects
    }

    func makeNSView(context: Context) -> TaskCardView {
        TaskCardView()
    }

    func updateNSView(_ view: TaskCardView, context: Context) {
        view.show(task: task, model: model, width: width)
    }
}
