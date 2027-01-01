import AppKit
import Combine
import SwiftUI

/// A group's bars on the timeline, all drawn and handled by one AppKit view. A bar covers its days (the title
/// inside when it fits, after the bar when not); dragging its middle moves it (to the Unscheduled tray it loses
/// its dates), and on hover grips at both ends drag its start and due dates. As SwiftUI views each bar was a
/// dozen AppKit views with gestures and hover areas, and building them was most of the time of opening the
/// workload.
final class BarLanesView: NSView {
    enum Grip: Equatable {
        case start, end
    }

    /// A press on a bar: which bar, from where (in the window), which grip if any, how far it has gone, and
    /// whether it has gone far enough to be a drag.
    struct Press: Equatable {
        var id: Int64
        var grip: Grip?
        var start: NSPoint
        var translation: CGFloat = 0
        var moving = false
    }

    private(set) var bars: [(bar: WorkloadBar, lane: Int)] = []
    private(set) weak var model: AppModel?
    private(set) var dayWidth = 40.0
    private(set) var selectedID: Int64?
    private(set) var hoveredID: Int64?
    private(set) var press: Press?
    private var watching: AnyCancellable?

    static let top: CGFloat = 6
    static let barHeight: CGFloat = 28

    override var isFlipped: Bool {
        true
    }

    func show(bars: [(bar: WorkloadBar, lane: Int)], model: AppModel, dayWidth: Double) {
        self.bars = bars
        self.dayWidth = dayWidth
        needsDisplay = true
        guard self.model !== model else { return }
        self.model = model
        watching = model.selection.$id.removeDuplicates().sink { [weak self] in self?.select($0) }
    }

    func select(_ id: Int64?) {
        selectedID = id
        needsDisplay = true
    }

    // MARK: Layout

    /// The bar spans its days, plus any end being dragged, and never gets thinner than a stub.
    static func width(_ bar: WorkloadBar, dayWidth: Double, stretch: CGFloat) -> CGFloat {
        max(CGFloat(Double(bar.last - bar.first + 1) * dayWidth - 4) + stretch, 8)
    }

    /// The title goes inside a bar that has room for it; otherwise it follows the bar
    /// (AppModel.pillDays keeps room for it in the lane).
    static func labelInside(_ width: CGFloat) -> Bool {
        width >= 120
    }

    /// "Due 06.01.2027" under a single date.
    static func subtitle(_ task: TaskItem, today: String) -> String? {
        task.startDate == nil ? task.dueDate.map { Format.dueSubtitle($0, today: today) } : nil
    }

    /// How far each end of a bar is being dragged.
    func stretch(_ id: Int64) -> (start: CGFloat, end: CGFloat) {
        guard let press = press, press.id == id, press.moving, let grip = press.grip else { return (0, 0) }
        return grip == .start ? (press.translation, 0) : (0, press.translation)
    }

    /// A moved bar follows the pointer plus however far the timeline has scrolled under it.
    func offset(_ id: Int64) -> CGFloat {
        guard let press = press, press.id == id, press.moving, press.grip == nil else { return 0 }
        return press.translation + CGFloat(model?.dragScroll ?? 0)
    }

    func barRect(_ placed: (bar: WorkloadBar, lane: Int)) -> CGRect {
        let stretch = stretch(placed.bar.id)
        let left = CGFloat(Double(placed.bar.first) * dayWidth + 2) + stretch.start
        return CGRect(x: left + offset(placed.bar.id), y: Self.top + CGFloat(placed.lane) * WorkloadView.laneHeight + 4,
                      width: Self.width(placed.bar, dayWidth: dayWidth, stretch: stretch.end - stretch.start), height: Self.barHeight)
    }

    /// The bar, and its label when that follows the bar: what hovers and clicks.
    func area(_ placed: (bar: WorkloadBar, lane: Int)) -> CGRect {
        let bar = barRect(placed)
        guard !Self.labelInside(bar.width) else { return bar }
        return CGRect(x: bar.minX, y: bar.minY, width: bar.width + 6 + labelWidth(placed.bar.task), height: bar.height)
    }

    func placed(at point: CGPoint) -> (bar: WorkloadBar, lane: Int)? {
        bars.last { area($0).contains(point) }
    }

    /// Grips show on the hovered bar and while an end is being dragged.
    func showsGrips(_ id: Int64) -> Bool {
        hoveredID == id || (press?.id == id && press?.grip != nil)
    }

    /// The grip under a point of a bar whose grips show.
    func grip(at point: CGPoint, of placed: (bar: WorkloadBar, lane: Int)) -> Grip? {
        guard showsGrips(placed.bar.id) else { return nil }
        let bar = barRect(placed)
        if point.x < bar.minX + 10 {
            return .start
        }
        return point.x > bar.maxX - 10 && point.x <= bar.maxX ? .end : nil
    }

    /// Sets the press from outside a mouse event (tests).
    func setPress(_ press: Press?) {
        self.press = press
        needsDisplay = true
    }

    // MARK: Events

    /// Only bars take the mouse; the timeline's empty space stays with what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        catches(convert(point, from: superview)) ? self : nil
    }

    func catches(_ point: CGPoint) -> Bool {
        press != nil || placed(at: point) != nil
    }

    override func mouseDown(with event: NSEvent) {
        // Control-click is a right-click, as everywhere on the Mac.
        guard !event.modifierFlags.contains(.control) else { return rightMouseDown(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        guard let placed = placed(at: point) else { return }
        press = Press(id: placed.bar.id, grip: grip(at: point, of: placed), start: event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        moved(to: event.locationInWindow)
    }

    /// The pointer moved with the button down (in the window): past 3 points (2 on a grip) the press becomes a
    /// drag, and a moved bar drags.
    func moved(to point: NSPoint) {
        guard var press = press else { return }
        press.translation = point.x - press.start.x
        press.moving = press.moving || hypot(press.translation, point.y - press.start.y) > (press.grip == nil ? 3 : 2)
        setPress(press)
        if press.moving && press.grip == nil {
            drag(press, x: timelineX(point))
        }
    }

    /// A moved bar: the drop column follows its left end, and near an edge the timeline scrolls on its own.
    func drag(_ press: Press, x: Double) {
        guard let model = model, let bar = bars.first(where: { $0.bar.id == press.id })?.bar else { return }
        if model.draggingBar != press.id {
            model.beginBarDrag(press.id)
        }
        model.hoverColumn(first: bar.first, offset: Double(offset(press.id)))
        model.scrollAtEdge(AppModel.edgeSpeed(at: x, edges: model.timelineEdges))
    }

    override func mouseUp(with event: NSEvent) {
        guard let press = press else { return }
        self.press = nil
        needsDisplay = true
        finish(press, toTray: belowTimeline(event.locationInWindow), snap: !event.modifierFlags.contains(.option))
    }

    /// A click opens the task; a moved bar moves by whole days (or loses its dates on the tray); a dragged end
    /// changes that date. The change waits until the mouse is up, so the bar is redrawn after the drag.
    func finish(_ press: Press, toTray: Bool, snap: Bool) {
        guard let model = model else { return }
        let id = press.id
        guard press.moving else {
            model.selectedID = id
            return
        }
        if let grip = press.grip {
            let days = Int((Double(press.translation) / dayWidth).rounded())
            DispatchQueue.main.async { model.resizeBar(id, startEdge: grip == .start, by: days) }
            return
        }
        let days = model.endBarDrag(Double(press.translation))
        DispatchQueue.main.async { model.finishMove(id, by: days, toTray: toTray, snap: snap) }
    }

    /// The pointer's x in the workload (the label column, then the timeline's visible part).
    func timelineX(_ point: NSPoint) -> Double {
        Double((enclosingScrollView?.convert(point, from: nil).x ?? 0) + WorkloadView.labelWidth)
    }

    /// Below the timeline's scrolling area is the Unscheduled tray.
    func belowTimeline(_ point: NSPoint) -> Bool {
        guard let outer = enclosingScrollView?.enclosingScrollView else { return false }
        return point.y < outer.convert(outer.bounds, to: nil).minY
    }

    /// A right-click on a bar opens its menu at the pointer.
    override func rightMouseDown(with event: NSEvent) {
        guard let items = placed(at: convert(event.locationInWindow, from: nil)).flatMap({ menu($0.bar.id) }) else { return }
        MenuPanel.present(items, NSEvent.mouseLocation, window)
    }

    func menu(_ id: Int64) -> [MenuItem]? {
        guard let model = model else { return nil }
        return [.action("Open details", icon: .symbol("sidebar.right")) { model.selectedID = id },
                .action("Clear dates", icon: .symbol("calendar.badge.minus")) { model.clearDates(id) }]
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        point(at: isTopmost(at: event) ? convert(event.locationInWindow, from: nil) : nil)
    }

    override func mouseExited(with event: NSEvent) {
        point(at: nil)
    }

    /// The bar under the pointer shows its grips; over a grip the pointer is the resize arrows.
    func point(at point: CGPoint?) {
        let placed = point.flatMap(placed(at:))
        if placed?.bar.id != hoveredID {
            hoveredID = placed?.bar.id
            needsDisplay = true
        }
        Theme.resizeCursor(placed.flatMap { grip(at: point ?? .zero, of: $0) } != nil)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        // The dragged bar is drawn last, over the others.
        for placed in bars.sorted(by: { $0.bar.id != press?.id && $1.bar.id == press?.id }) where area(placed).intersects(dirtyRect) {
            drawBar(placed)
        }
    }

    /// A completed bar is drawn at 45 %, as one layer.
    func drawBar(_ placed: (bar: WorkloadBar, lane: Int)) {
        let task = placed.bar.task
        let context = NSGraphicsContext.current?.cgContext
        context?.setAlpha(task.completed ? 0.45 : 1)
        context?.beginTransparencyLayer(auxiliaryInfo: nil)
        let rect = barRect(placed)
        let color = model?.colorIndex(of: task)
        drawShape(task, color: color, in: rect)
        let grips = showsGrips(task.id)
        drawBarLabel(task, in: rect, grips: grips)
        if grips {
            drawGrips(rect, color: color)
        }
        context?.endTransparencyLayer()
        context?.setAlpha(1)
    }

    /// The pastel bar, outlined in the accent colour when open.
    func drawShape(_ task: TaskItem, color: Int?, in rect: CGRect) {
        let selected = selectedID == task.id
        let line: CGFloat = selected ? 1.5 : 1
        let shape = NSBezierPath(roundedRect: rect.insetBy(dx: line / 2, dy: line / 2), xRadius: 6, yRadius: 6)
        NSColor(Theme.barFill(color, completed: task.completed)).setFill()
        shape.fill()
        (selected ? RowColors.accent : NSColor(Theme.barBorder(color, completed: task.completed))).setStroke()
        shape.lineWidth = line
        shape.stroke()
    }

    /// Inside the bar (clear of the grips) when it fits, after it when not.
    func drawBarLabel(_ task: TaskItem, in rect: CGRect, grips: Bool) {
        guard Self.labelInside(rect.width) else {
            drawLabel(task, in: CGRect(x: rect.maxX + 6, y: rect.minY, width: labelWidth(task), height: rect.height))
            return
        }
        let inset: CGFloat = grips ? 14 : 6
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        drawLabel(task, in: CGRect(x: rect.minX + inset, y: rect.minY, width: rect.width - inset - 6, height: rect.height))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The darker strips with two lines at both ends.
    func drawGrips(_ rect: CGRect, color: Int?) {
        for x in [rect.minX + 1, rect.maxX - 9] {
            let grip = CGRect(x: x, y: rect.minY + 1, width: 8, height: rect.height - 2)
            NSColor(Theme.barBorder(color, completed: false)).setFill()
            NSBezierPath(roundedRect: grip, xRadius: 3, yRadius: 3).fill()
            RowColors.ink.withAlphaComponent(0.55).setFill()
            for line in [grip.midX - 1.5, grip.midX + 1.5] {
                NSBezierPath(rect: CGRect(x: line - 0.5, y: grip.midY - 5, width: 1, height: 10)).fill()
            }
        }
    }

    enum Fonts {
        static let badge = NSFont.systemFont(ofSize: 11, weight: .semibold)
        static let title = NSFont.systemFont(ofSize: 12, weight: .medium)
        static let subtitle = NSFont.systemFont(ofSize: 10)
    }

    static func badgeText(_ task: TaskItem) -> String {
        task.estimateHours.map(Format.hours) ?? "–"
    }

    /// Badge, tick, then the wider of the title and the subtitle.
    func labelWidth(_ task: TaskItem) -> CGFloat {
        let subtitle = model.flatMap { Self.subtitle(task, today: $0.today) } ?? ""
        let text = max(Drawing.width(task.title, Fonts.title), Drawing.width(subtitle, Fonts.subtitle))
        return Drawing.width(Self.badgeText(task), Fonts.badge) + 10 + 6 + (task.completed ? 16 : 0) + text + 2
    }

    /// The estimate in a light box, a tick when done, and the title over "Due …" for a single date.
    func drawLabel(_ task: TaskItem, in rect: CGRect) {
        let ink = NSColor(Theme.titleColor(completed: task.completed))
        let badge = Self.badgeText(task)
        let box = CGRect(x: rect.minX, y: rect.midY - 8, width: Drawing.width(badge, Fonts.badge) + 10, height: 16)
        RowColors.surface.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        Drawing.text(badge, font: Fonts.badge, color: ink, in: box.insetBy(dx: 5, dy: 0))
        var x = box.maxX + 6
        if task.completed {
            Symbols.draw("checkmark", size: 10, weight: .bold, color: ink, in: CGRect(x: x, y: rect.minY, width: 10, height: rect.height))
            x += 16
        }
        let text = CGRect(x: x, y: rect.minY, width: max(rect.maxX - x, 0), height: rect.height)
        guard let subtitle = model.flatMap({ Self.subtitle(task, today: $0.today) }) else {
            Drawing.text(task.title, font: Fonts.title, color: ink, in: text, struck: task.completed)
            return
        }
        Drawing.text(task.title, font: Fonts.title, color: ink, in: CGRect(x: text.minX, y: text.minY, width: text.width, height: 16), struck: task.completed)
        Drawing.text(subtitle, font: Fonts.subtitle, color: RowColors.inkSoft, in: CGRect(x: text.minX, y: text.minY + 15, width: text.width, height: 12))
    }
}

/// Puts a group's `BarLanesView` on the timeline.
struct LanesCanvas: NSViewRepresentable {
    let bars: [(bar: WorkloadBar, lane: Int)]
    let model: AppModel
    let dayWidth: Double

    func makeNSView(context: Context) -> BarLanesView {
        BarLanesView()
    }

    func updateNSView(_ view: BarLanesView, context: Context) {
        view.show(bars: bars, model: model, dayWidth: dayWidth)
    }
}
