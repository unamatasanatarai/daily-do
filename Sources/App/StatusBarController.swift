import Cocoa

public final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var menu: NSMenu!

    /// Callback invoked when user selects "Open Window"
    public var onOpenWindow: (() -> Void)?

    /// Callback invoked when user selects "Quit"
    public var onQuitRequested: (() -> Void)?

    /// The status bar icon: the mark's two "D" shapes in black, as a template image, so macOS draws it black on
    /// a light menu bar and white on a dark one. Where the shapes overlap, a thin cut keeps them apart.
    private static let badgeIcon: NSImage = {
        let size: CGFloat = 18
        // The mark (Resources/daydo-znak.svg) spans x 118...394 and y 104...408; it is fitted 16 pt high.
        let scale: CGFloat = 16 / 304
        let icon = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let transform = AffineTransform(m11: scale, m12: 0, m21: 0, m22: scale,
                                            tX: (size - 276 * scale) / 2 - 118 * scale, tY: 1 - 104 * scale)
            let back = markShape(x: 118, y: 104), front = markShape(x: 194, y: 164)
            back.transform(using: transform)
            front.transform(using: transform)
            NSColor.black.setFill()
            back.fill()
            NSGraphicsContext.current?.compositingOperation = .clear
            front.lineWidth = 1.4
            front.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            front.fill()
            return true
        }
        icon.isTemplate = true
        return icon
    }()

    /// One "D" of the mark, in the SVG's units (y down): rounded 48 on the left, a half circle of 122 on the right.
    static func markShape(x: CGFloat, y: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x + 48, y: y))
        path.line(to: NSPoint(x: x + 78, y: y))
        path.appendArc(withCenter: NSPoint(x: x + 78, y: y + 122), radius: 122, startAngle: -90, endAngle: 90, clockwise: false)
        path.line(to: NSPoint(x: x + 48, y: y + 244))
        path.appendArc(withCenter: NSPoint(x: x + 48, y: y + 196), radius: 48, startAngle: 90, endAngle: 180, clockwise: false)
        path.line(to: NSPoint(x: x, y: y + 48))
        path.appendArc(withCenter: NSPoint(x: x + 48, y: y + 48), radius: 48, startAngle: 180, endAngle: 270, clockwise: false)
        path.close()
        return path
    }

    public override init() {
        super.init()
        setupStatusItem()
        setupMenu()
    }

    public var currentMenu: NSMenu {
        return menu
    }

    public var currentStatusItem: NSStatusItem? {
        return statusItem
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.toolTip = "\(AppConfig.appName) — Running"
            button.image = Self.badgeIcon
            // A left click opens the window; a right click (or Control-click) shows the menu.
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item
    }

    public func updateIcon() {
        // A template image: the menu bar tints it for light and dark, so it never needs drawing again.
        statusItem?.button?.image = Self.badgeIcon
    }

    public static func renderBadgeIcon(isDark: Bool) -> NSImage {
        // Maintained for backward compatibility
        return badgeIcon
    }

    public func setupMenu() {
        menu = NSMenu()

        let appItem = NSMenuItem(
            title: "\(AppConfig.appName) v\(AppConfig.version)",
            action: nil,
            keyEquivalent: ""
        )
        appItem.isEnabled = false
        menu.addItem(appItem)

        menu.addItem(NSMenuItem.separator())

        if onOpenWindow != nil {
            let openWindowItem = NSMenuItem(
                title: "Open Window",
                action: #selector(openWindowAction),
                keyEquivalent: "o"
            )
            openWindowItem.target = self
            menu.addItem(openWindowItem)
            menu.addItem(NSMenuItem.separator())
        }

        let quitItem = NSMenuItem(
            title: "Quit \(AppConfig.appName)",
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)

    }

    /// True for the clicks that show the menu: the right button, or the left one with Control held.
    static func showsMenu(_ event: NSEvent?) -> Bool {
        guard let event = event else { return false }
        return event.type == .rightMouseUp || event.modifierFlags.contains(.control)
    }

    @objc func clicked() {
        guard Self.showsMenu(NSApp.currentEvent), let item = statusItem else {
            onOpenWindow?()
            return
        }
        // The menu is attached only while it opens, so a left click stays a plain click.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    public func refreshMenu() {
        setupMenu()
    }

    public func cleanup() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func openWindowAction() {
        onOpenWindow?()
    }

    @objc private func quitAction() {
        if let onQuit = onQuitRequested {
            onQuit()
        } else {
            cleanup()
            NSApp.terminate(nil)
            exit(0)
        }
    }
}
