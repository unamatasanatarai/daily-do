import AppKit
import SwiftUI

// The app's own menus: drawn in the app's look (white card, lavender highlight, an icon on every entry) instead of
// the system's. Drop-down buttons (`DropMenu`), right-clicks (`rightClickMenu`) and the AppKit rows and bars all
// open them through `MenuPanel.present`.

extension FieldType {
    /// The type's icon in menus, the field list and the task panel.
    var icon: String {
        FieldSheet.typeIcons[self] ?? "circle"
    }
}

/// What an entry shows before its title: an SF Symbol, or a dot in a palette colour (`Theme.pastelInk`).
enum MenuIcon: Equatable {
    case symbol(String)
    case color(Int)
}

/// One entry of a menu. Every action has an icon.
enum MenuItem {
    case action(String, icon: MenuIcon, checked: Bool = false, enabled: Bool = true, danger: Bool = false, run: () -> Void)
    /// A small grey title over the entries below it.
    case header(String)
    case divider

    static let colorNames = ["Lavender", "Mint", "Peach", "Sky", "Butter", "Rose", "Sage"]

    /// The project palette's 15 warm pastels, by name; distinct from `colorNames` so each swatch finds its colour.
    static let projectColorNames = ["Apricot", "Melon", "Coral", "Blush", "Petal", "Orchid", "Wisteria", "Cream",
                                    "Honey", "Marigold", "Terracotta", "Sand", "Pistachio", "Fern", "Seafoam"]

    static func projectColorItems(_ choose: @escaping (Int) -> Void) -> [MenuItem] {
        projectColorNames.indices.map { index in .action(projectColorNames[index], icon: .color(Theme.project(index))) { choose(index) } }
    }

    /// One entry per palette colour, each with its swatch.
    static func colorItems(_ choose: @escaping (Int) -> Void) -> [MenuItem] {
        colorNames.indices.map { index in .action(colorNames[index], icon: .color(index)) { choose(index) } }
    }

    /// True for an action that can be chosen: not a header, divider or greyed-out entry.
    var choosable: Bool {
        if case let .action(_, _, _, enabled, _, _) = self {
            return enabled
        }
        return false
    }
}

/// An open menu's entries and which one is highlighted (by the pointer or the arrow keys).
final class MenuState: ObservableObject {
    let items: [MenuItem]
    @Published var highlighted: Int?
    /// The entry the arrow keys moved to, which a scrolling menu brings into view (the pointer's does not, or the
    /// menu would creep under it).
    @Published var followed: Int?
    /// Closes the menu; set by the panel showing it.
    var close: () -> Void = {}

    init(_ items: [MenuItem]) {
        self.items = items
    }

    /// Moves the highlight to the next (1) or previous (-1) entry that can be chosen, round the ends.
    func move(_ step: Int) {
        highlighted = Self.next(from: highlighted, by: step, in: items.map(\.choosable))
        followed = highlighted
    }

    static func next(from start: Int?, by step: Int, in choosable: [Bool]) -> Int? {
        guard choosable.contains(true) else { return nil }
        let count = choosable.count
        var index = start ?? (step > 0 ? -1 : count)
        repeat {
            index = (index + step + count) % count
        } while !choosable[index]
        return index
    }

    /// The pointer over an entry highlights it, when it can be chosen.
    func hover(_ index: Int, _ inside: Bool) {
        if inside, items[index].choosable {
            highlighted = index
        }
    }

    /// Closes the menu, then runs the entry (which may open a prompt or another menu).
    func choose(_ index: Int) {
        guard items[index].choosable, case let .action(_, _, _, _, _, run) = items[index] else { return }
        close()
        run()
    }

    /// ↓ and ↑ move, Return chooses, Esc closes; other keys are not the menu's.
    func handle(keyCode: UInt16) -> Bool {
        switch keyCode {
        case 125: move(1)
        case 126: move(-1)
        case 36, 76: highlighted.map(choose)
        case 53: close()
        default: return false
        }
        return true
    }
}

/// The menu as drawn: a white card with a hairline border, rows of icon, title and tick, headers and dividers.
struct MenuList: View {
    @ObservedObject var state: MenuState
    /// Set when the menu is taller than the room on screen: the entries scroll in this size, and the arrow keys
    /// bring the highlighted one into view.
    var scrollSize: CGSize?

    var body: some View {
        Group {
            if let size = scrollSize {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) { entries }
                        .frame(width: size.width, height: size.height)
                        .onChange(of: state.followed) { index in index.map { proxy.scrollTo($0) } }
                }
            } else {
                entries.fixedSize()
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .font(.system(size: 13))
    }

    var entries: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(state.items.indices, id: \.self) { entry($0).id($0) }
        }
        .padding(5)
        .frame(minWidth: 180, alignment: .leading)
    }

    @ViewBuilder
    func entry(_ index: Int) -> some View {
        switch state.items[index] {
        case let .action(title, icon, checked, enabled, danger, _):
            MenuRow(title: title, icon: icon, checked: checked, enabled: enabled, danger: danger,
                    highlighted: state.highlighted == index)
                .onHover { state.hover(index, $0) }
                .onTapGesture { state.choose(index) }
        case let .header(title):
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Theme.inkFaint)
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 3)
        case .divider:
            Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 4)
        }
    }
}

struct MenuRow: View {
    let title: String
    let icon: MenuIcon
    let checked: Bool
    let enabled: Bool
    let danger: Bool
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 8) {
            MenuIconView(icon: icon, tint: enabled ? (danger ? Theme.danger : Theme.inkSoft) : Theme.inkFaint)
                .opacity(enabled ? 1 : 0.6)
                .frame(width: 16)
            Text(title).lineLimit(1)
            Spacer(minLength: 16)
            Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundColor(Theme.accentInk)
                .opacity(checked ? 1 : 0)
        }
        .foregroundColor(Self.ink(enabled: enabled, danger: danger))
        .padding(.horizontal, 8)
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Theme.accentSoft : Color.clear))
        .contentShape(Rectangle())
    }

    static func ink(enabled: Bool, danger: Bool) -> Color {
        enabled ? (danger ? Theme.danger : Theme.ink) : Theme.inkFaint
    }
}

struct MenuIconView: View {
    let icon: MenuIcon
    let tint: Color

    var body: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 12)).foregroundColor(tint)
        case .color(let index):
            Circle().fill(Theme.pastelInk(index)).frame(width: 10, height: 10)
        }
    }
}

/// A borderless floating panel of the app's own: menus and popovers. It takes the keys while open and closes on
/// Esc, a click anywhere else, another app, or the window it belongs to moving, resizing or scrolling. A menu
/// opened from inside it (a popover's drop-down) keeps it open.
class FloatingPanel: NSPanel {
    /// The window it was opened from; it gets the keys back when the panel closes.
    weak var owner: NSWindow?
    /// Where it was opened (screen): a second click on the same button closes it instead of opening it again.
    var anchor = NSPoint.zero
    /// Told when the panel closes, however that happens.
    var onClose: () -> Void = {}
    private var closed = false
    private var watchers: [Any] = []
    /// The panel on screen (a menu opened from a popover is shown while the popover stays).
    static var shown: FloatingPanel?
    /// Where and when the last panel closed.
    static var lastClose: (point: NSPoint, time: TimeInterval)?

    init(_ content: NSView) {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        appearance = NSAppearance(named: .aqua)
        content.setFrameSize(content.fittingSize)
        contentView = content
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if Self.plainKey(event), event.keyCode == 53 { return dismiss() }
        super.sendEvent(event)
    }

    /// A key press without ⌘, ⌥ or ⌃: those go on as shortcuts.
    static func plainKey(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
    }

    /// Checked once the new key window is known: a panel opened from this one keeps it open.
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in self?.closeUnlessChildIsKey() }
    }

    /// Lost the keys to a click elsewhere: closes, unless the new key window is this one or a panel opened from
    /// it, and the popover it was opened from closes too unless the click went back to it. The clicked window
    /// keeps the keys; the close is remembered, so a click on this panel's own button does not reopen it.
    func closeUnlessChildIsKey() {
        let key = NSApp.keyWindow
        guard !closed, key !== self, (key as? FloatingPanel)?.owner !== self else { return }
        Self.lastClose = (anchor, ProcessInfo.processInfo.systemUptime)
        dismiss(returnKeys: false)
        (owner as? FloatingPanel)?.closeUnlessChildIsKey()
    }

    /// `returnKeys`: the window it came from takes the keys back (after a choice, Esc or the window moving).
    func dismiss(returnKeys: Bool = true) {
        guard !closed else { return }
        closed = true
        if Self.shown === self { Self.shown = nil }
        watchers.forEach { watcher in
            if let monitor = watcher as? EventMonitor {
                NSEvent.removeMonitor(monitor.token)
            } else {
                NotificationCenter.default.removeObserver(watcher)
            }
        }
        watchers = []
        orderOut(nil)
        if returnKeys {
            // A popover the panel came from may have closed meanwhile; then the main window takes the keys.
            Self.keyWindowAfter(owner)?.makeKey()
        }
        let closing = onClose
        onClose = {}
        closing()
    }

    static func keyWindowAfter(_ owner: NSWindow?) -> NSWindow? {
        owner?.isVisible == true ? owner : NSApp.mainWindow
    }

    /// True when a panel opened at `point` closed just now: the click that closed it was on its own button.
    static func justClosed(at point: NSPoint, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard let last = lastClose else { return false }
        return last.point == point && now - last.time < 0.4
    }

    /// Below the point, inside the screen's visible area; above the point when there is no room below.
    static func frame(_ size: NSSize, at point: NSPoint, in screen: NSRect?) -> NSRect {
        guard let screen = screen else { return NSRect(x: point.x, y: point.y - size.height, width: size.width, height: size.height) }
        let x = max(screen.minX, min(point.x, screen.maxX - size.width))
        let below = point.y - size.height
        let y = below >= screen.minY ? below : max(screen.minY, min(point.y, screen.maxY - size.height))
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The tallest a panel at `point` can be: the larger room below or above it on the screen, less a margin.
    static func maxHeight(at point: NSPoint, in screen: NSRect?) -> CGFloat {
        screen.map { max(point.y - $0.minY, $0.maxY - point.y) - 8 } ?? .greatestFiniteMagnitude
    }

    /// Puts the panel at `point` for the owner's screen.
    func place(at point: NSPoint, owner: NSWindow?, screen: NSRect?) {
        self.owner = owner
        anchor = point
        setFrame(Self.frame(contentView?.frame.size ?? .zero, at: point, in: screen), display: false)
    }

    /// A new size from the content (a popover that grew), keeping the top edge.
    func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    /// Brings the app forward first (a right-click can reach it in the background), so the panel gets the keys
    /// and closes on a click in another app.
    func show() {
        if Self.shown !== owner { Self.shown?.dismiss(returnKeys: false) }
        Self.shown = self
        watch()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    /// Closes when the owner moves or resizes, or anything but the panel scrolls: it would be left behind.
    func watch() {
        let names = owner == nil ? [] : [NSWindow.didMoveNotification, NSWindow.didResizeNotification]
        watchers = names.map { NotificationCenter.default.addObserver(forName: $0, object: owner, queue: .main) { [weak self] _ in self?.dismiss() } }
        let token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.scrolled(in: event.window)
            return event
        }
        watchers += token.map { [EventMonitor(token: $0)] } ?? []
    }

    /// A scroll outside this panel and its own drop-downs would leave it behind: it closes.
    func scrolled(in window: NSWindow?) {
        if !isOwn(window) { dismiss() }
    }

    /// This panel, or a panel opened from it (a popover's drop-down).
    func isOwn(_ window: NSWindow?) -> Bool {
        window === self || (window as? FloatingPanel)?.owner === self
    }

    static var screenFrame: (NSWindow?) -> NSRect? = { ($0?.screen ?? NSScreen.main)?.visibleFrame }
}

/// An event monitor kept among a panel's watchers, so it is removed with them.
struct EventMonitor {
    let token: Any
}

/// A panel holding one menu: ↑ ↓ Return Esc go to the menu.
final class MenuPanel: FloatingPanel {
    let entries: MenuState

    /// `maxHeight`: past it the entries scroll.
    init(_ items: [MenuItem], maxHeight: CGFloat = .greatestFiniteMagnitude) {
        entries = MenuState(items)
        let host = NSHostingView(rootView: MenuList(state: entries))
        let natural = host.fittingSize
        if natural.height > maxHeight {
            host.rootView = MenuList(state: entries, scrollSize: CGSize(width: natural.width, height: maxHeight))
        }
        super.init(host)
        entries.close = { [weak self] in self?.dismiss() }
    }

    override func sendEvent(_ event: NSEvent) {
        if Self.plainKey(event), entries.handle(keyCode: event.keyCode) { return }
        super.sendEvent(event)
    }

    /// A panel for the items with its top-left corner at `point` (screen), moved to stay on `screen`, scrolling
    /// when it is taller than the room there.
    static func make(_ items: [MenuItem], at point: NSPoint, owner: NSWindow?, screen: NSRect?) -> MenuPanel {
        let panel = MenuPanel(items, maxHeight: maxHeight(at: point, in: screen))
        panel.place(at: point, owner: owner, screen: screen)
        return panel
    }

    /// Opens a menu with its top-left corner at `point` (screen). Tests swap it, so no menu opens.
    static var present: ([MenuItem], NSPoint, NSWindow?) -> Void = { items, point, window in
        make(items, at: point, owner: window, screen: screenFrame(window)).show()
    }
}

/// A button that opens a menu under itself. Style it like any button: `.buttonStyle(ToolbarButtonStyle())`.
/// The items are built when it opens, so they always show the current state.
/// `openRequest`: each change above 0 opens it from the keyboard.
struct DropMenu<Label: View>: View {
    let items: () -> [MenuItem]
    var openRequest = 0
    @ViewBuilder let label: Label
    @State private var frame = CGRect.zero

    var body: some View {
        Button(action: open) { label }
            .background(GeometryReader { proxy in Color.clear.onAppear { frame = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { frame = $0 } })
            .onChange(of: openRequest) { if $0 > 0 { open() } }
    }

    /// Opens the menu, unless the click is the one that just closed it (a second click on the button closes it).
    func open() {
        let window = NSApp.keyWindow
        let point = Self.screenPoint(under: frame, in: window)
        guard !FloatingPanel.justClosed(at: point) else { return }
        MenuPanel.present(items(), point, window)
    }

    /// The screen point 4 points under a button's bottom-left corner, from its frame in the window's content
    /// (top-left origin; the title bar is not part of it); the pointer when there is no window.
    static func screenPoint(under frame: CGRect, in window: NSWindow?) -> NSPoint {
        guard let window = window else { return NSEvent.mouseLocation }
        let content = window.contentView?.frame ?? NSRect(origin: .zero, size: window.frame.size)
        return window.convertPoint(toScreen: NSPoint(x: content.minX + frame.minX, y: content.maxY - frame.maxY - 4))
    }
}

extension View {
    /// Opens the app's menu on a right-click or control-click; other clicks go through to the view.
    func rightClickMenu(_ items: @escaping () -> [MenuItem]) -> some View {
        overlay(RightClickArea(items: items))
    }
}

struct RightClickArea: NSViewRepresentable {
    let items: () -> [MenuItem]

    func makeNSView(context: Context) -> RightClickView {
        RightClickView()
    }

    func updateNSView(_ view: RightClickView, context: Context) {
        view.items = items
    }
}

/// Takes only right-clicks and control-clicks (everything else passes through it) and opens the menu there.
final class RightClickView: NSView {
    var items: () -> [MenuItem] = { [] }

    override func hitTest(_ point: NSPoint) -> NSView? {
        Self.takes(NSApp.currentEvent) && !items().isEmpty ? super.hitTest(point) : nil
    }

    static func takes(_ event: NSEvent?) -> Bool {
        event?.type == .rightMouseDown || (event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true)
    }

    override func rightMouseDown(with event: NSEvent) {
        MenuPanel.present(items(), NSEvent.mouseLocation, window)
    }

    /// Reached only by a control-click (see `hitTest`).
    override func mouseDown(with event: NSEvent) {
        rightMouseDown(with: event)
    }
}

// MARK: - Popovers

extension View {
    /// The app's own popover: a white card under the view (or under `anchor`, a rect in the view's own
    /// coordinates), with no system arrow or border. Esc, a click elsewhere or `isPresented = false` closes it; a
    /// second click on what opened it closes it too.
    func panelPopover<Content: View>(isPresented: Binding<Bool>, anchor: CGRect? = nil,
                                     @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(PanelPopover(isPresented: isPresented, anchor: anchor, content: content))
    }
}

struct PanelPopover<Body: View>: ViewModifier {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool
    let anchor: CGRect?
    let content: () -> Body
    @State private var frame = CGRect.zero
    @State private var panel: FloatingPanel?

    func body(content view: Content) -> some View {
        view
            .background(GeometryReader { proxy in Color.clear.onAppear { frame = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { frame = $0 } })
            .onChange(of: isPresented) { $0 ? open() : close() }
            // Its button went away (the row moved): the popover goes with it.
            .onDisappear(perform: close)
    }

    /// The rect it hangs under, in the window: the view, or the anchor inside it.
    static func target(_ frame: CGRect, anchor: CGRect?) -> CGRect {
        anchor.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? frame
    }

    func open() {
        let window = NSApp.keyWindow
        let point = DropMenu<EmptyView>.screenPoint(under: Self.target(frame, anchor: anchor), in: window)
        guard !FloatingPanel.justClosed(at: point) else { return isPresented = false }
        panel = FloatingPanel.presentCard(AnyView(content().environmentObject(model)), point, window) { isPresented = false }
    }

    func close() {
        panel?.dismiss()
        panel = nil
    }
}

/// A popover's white card: 10 pt corners and a hairline border (the panel draws the shadow). It reports its
/// size, so the panel follows content that grows or shrinks.
struct PopoverCard<Content: View>: View {
    let content: Content
    var resized: (CGSize) -> Void = { _ in }

    var body: some View {
        content
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
            .fixedSize()
            .background(GeometryReader { proxy in Color.clear.preference(key: PopoverSizeKey.self, value: proxy.size) })
            .onPreferenceChange(PopoverSizeKey.self, perform: resized)
    }
}

struct PopoverSizeKey: PreferenceKey {
    static var defaultValue = CGSize.zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

extension FloatingPanel {
    /// A panel holding the content in a popover card at `point`; `closed` is told when it closes.
    static func makeCard(_ card: AnyView, at point: NSPoint, owner: NSWindow?, screen: NSRect?, closed: @escaping () -> Void) -> FloatingPanel {
        let host = NSHostingView(rootView: card)
        let natural = host.fittingSize
        let room = maxHeight(at: point, in: screen)
        // Taller than the room on screen (a Filter with many fields): the content scrolls.
        let content = natural.height > room ? AnyView(ScrollView(.vertical) { card }.frame(width: natural.width, height: room)) : card
        host.rootView = content
        let panel = FloatingPanel(host)
        host.rootView = AnyView(PopoverCard(content: content) { [weak panel] in panel?.fit($0) })
        panel.place(at: point, owner: owner, screen: screen)
        panel.onClose = closed
        return panel
    }

    /// Opens a popover card at `point` (screen). Tests swap it, so no panel opens.
    static var presentCard: (AnyView, NSPoint, NSWindow?, @escaping () -> Void) -> FloatingPanel? = { card, point, window, closed in
        let panel = makeCard(card, at: point, owner: window, screen: screenFrame(window), closed: closed)
        panel.show()
        return panel
    }
}
