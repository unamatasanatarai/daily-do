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
    /// Closes the menu; set by the panel showing it.
    var close: () -> Void = {}

    init(_ items: [MenuItem]) {
        self.items = items
    }

    /// Moves the highlight to the next (1) or previous (-1) entry that can be chosen, round the ends.
    func move(_ step: Int) {
        highlighted = Self.next(from: highlighted, by: step, in: items.map(\.choosable))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(state.items.indices, id: \.self, content: entry)
        }
        .padding(5)
        .frame(minWidth: 180, alignment: .leading)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .font(.system(size: 13))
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

/// A borderless floating panel holding one menu. It takes the keys while open (so the arrows, Return and Esc
/// work) and closes when it loses them: a click anywhere else, another app, or a choice.
final class MenuPanel: NSPanel {
    let entries: MenuState
    /// The window the menu was opened from; it gets the keys back when the menu closes.
    weak var owner: NSWindow?
    private var closed = false
    /// The menu on screen; opening another closes it.
    static var shown: MenuPanel?

    init(_ items: [MenuItem]) {
        entries = MenuState(items)
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: MenuList(state: entries))
        host.setFrameSize(host.fittingSize)
        contentView = host
        entries.close = { [weak self] in self?.dismiss() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if Self.plainKey(event), entries.handle(keyCode: event.keyCode) { return }
        super.sendEvent(event)
    }

    /// A key press without ⌘, ⌥ or ⌃: those go on as shortcuts.
    static func plainKey(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    func dismiss() {
        guard !closed else { return }
        closed = true
        if Self.shown === self { Self.shown = nil }
        orderOut(nil)
        // A popover the menu came from may have closed with the click; then the main window takes the keys.
        Self.keyWindowAfter(owner)?.makeKey()
    }

    static func keyWindowAfter(_ owner: NSWindow?) -> NSWindow? {
        owner?.isVisible == true ? owner : NSApp.mainWindow
    }

    /// A panel for the items with its top-left corner at `point` (screen), moved to stay on `screen`.
    static func make(_ items: [MenuItem], at point: NSPoint, owner: NSWindow?, screen: NSRect?) -> MenuPanel {
        let panel = MenuPanel(items)
        panel.owner = owner
        panel.setFrame(frame(panel.contentView?.frame.size ?? .zero, at: point, in: screen), display: false)
        return panel
    }

    /// Below the point, inside the screen's visible area; above the point when there is no room below.
    static func frame(_ size: NSSize, at point: NSPoint, in screen: NSRect?) -> NSRect {
        guard let screen = screen else { return NSRect(x: point.x, y: point.y - size.height, width: size.width, height: size.height) }
        let x = max(screen.minX, min(point.x, screen.maxX - size.width))
        let below = point.y - size.height
        let y = below >= screen.minY ? below : max(screen.minY, min(point.y, screen.maxY - size.height))
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Brings the app forward first (a right-click can reach it in the background), so the menu gets the keys
    /// and closes on a click in another app.
    func show() {
        Self.shown?.dismiss()
        Self.shown = self
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    /// Opens a menu with its top-left corner at `point` (screen). Tests swap it, so no menu opens.
    static var present: ([MenuItem], NSPoint, NSWindow?) -> Void = { items, point, window in
        make(items, at: point, owner: window, screen: (window?.screen ?? NSScreen.main)?.visibleFrame).show()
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

    func open() {
        let window = NSApp.keyWindow
        MenuPanel.present(items(), Self.screenPoint(under: frame, in: window), window)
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
