import Cocoa
import os
import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let logger = Logger(subsystem: AppConfig.bundleIdentifier, category: "Application")

    private var statusBarController: StatusBarController?

    // Lazy window initialization: backing store and view hierarchy are allocated only on demand,
    // saving ~16MB of resident memory during routine background/status bar operation.
    private var mainWindow: NSWindow?

    /// The task data the window shows; nil when the database could not be opened.
    var model: AppModel?
    private var startupError: String?
    private var keyMonitor: Any?

    // MARK: - Double Cmd+Q to Exit
    private var lastQuitRequestTime: TimeInterval = 0
    private let doubleQuitThreshold: TimeInterval = 2.0
    private var quitNoticeWindow: NSPanel?
    private var quitNoticeTimer: Timer?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        openModel()
        setupMainMenu()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] in self?.handleKey($0) ?? $0 }
        FocusOut.install()

        let sbController = StatusBarController()
        sbController.onOpenWindow = { [weak self] in
            self?.showWindow()
        }
        sbController.onQuitRequested = { [weak self] in
            self?.handleQuitRequested(nil)
        }
        sbController.refreshMenu()
        self.statusBarController = sbController

        showWindow()

        Self.logger.info("\(AppConfig.appName, privacy: .public) started successfully.")
    }

    public func showWindow() {
        let win = getOrCreateWindow()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func getOrCreateWindow() -> NSWindow {
        if let win = mainWindow { return win }
        let win = createWindow()
        mainWindow = win
        return win
    }

    /// Opens the shared database and starts watching it for changes made by the AI or the CLI.
    func openModel(_ open: () throws -> Store = { try Store.open() }) {
        do {
            let loaded = AppModel(store: try open())
            loaded.startWatching()
            model = loaded
        } catch {
            startupError = "Daily Do! could not open its database: \(error)"
            Self.logger.error("Database open failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // Application Menu
        let appMenuItem = NSMenuItem(title: AppConfig.appName, action: nil, keyEquivalent: "")
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: AppConfig.appName)
        let aboutItem = NSMenuItem(title: "About \(AppConfig.appName)", action: #selector(showAboutPanel(_:)), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(Self.menuItem("Settings…", #selector(openSettings(_:)), ",", target: self))
        appMenu.addItem(NSMenuItem.separator())

        let hideItem = NSMenuItem(title: "Hide \(AppConfig.appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(hideItem)

        let hideOthersItem = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)

        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit \(AppConfig.appName)", action: #selector(handleQuitRequested(_:)), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        mainMenu.addItem(Self.submenuItem(Self.makeEditMenu()))
        mainMenu.addItem(Self.submenuItem(makeTaskMenu()))
        mainMenu.addItem(Self.submenuItem(makeViewMenu()))

        // Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)

        let windowMenu = NSMenu(title: "Window")
        let openWindowItem = NSMenuItem(title: "Open Window", action: #selector(openWindowFromMenu), keyEquivalent: "o")
        openWindowItem.target = self
        windowMenu.addItem(openWindowItem)
        windowMenu.addItem(NSMenuItem.separator())

        let closeItem = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(closeItem)
        let minimizeItem = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(minimizeItem)
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    static func menuItem(_ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        item.tag = tag
        return item
    }

    /// Standard editing commands; text fields need these for copy, paste and undo to work.
    static func makeEditMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(menuItem("Undo", Selector(("undo:")), "z"))
        let redo = menuItem("Redo", Selector(("redo:")), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(menuItem("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(menuItem("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(menuItem("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(menuItem("Select All", #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    func makeTaskMenu() -> NSMenu {
        let menu = NSMenu(title: "Task")
        menu.addItem(Self.menuItem("New Task", #selector(newTask(_:)), "n", target: self))
        menu.addItem(Self.menuItem("Reload", #selector(reloadTasks(_:)), "r", target: self))
        return menu
    }

    /// Every view (⌘1–⌘9 for the first nine), then Show Completed Tasks. Rebuilt each time it opens or a key is
    /// looked up in it, so added, renamed and removed views show.
    func makeViewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.delegate = self
        menuNeedsUpdate(menu)
        return menu
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for (index, view) in (model?.views ?? SavedView.defaults).enumerated() {
            menu.addItem(Self.menuItem(view.name, #selector(showView(_:)), index < 9 ? "\(index + 1)" : "", target: self, tag: index))
        }
        menu.addItem(.separator())
        menu.addItem(Self.menuItem("Show Completed Tasks", #selector(toggleCompleted(_:)), "H", target: self))
    }

    /// Not behind a delete question: it waits for an answer first.
    @objc func newTask(_ sender: Any?) {
        guard model?.shownConfirmation == nil else { return }
        model?.startDraft(in: nil, atTop: true)
    }

    /// Arrow keys, ⌥-arrows, ⌘Return, Escape and the single-key shortcuts act on the main window's tasks; other
    /// keys, keys typed into text and the key being recorded in Settings › Shortcuts go on as usual.
    func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let model = model, event.window === mainWindow, !(event.window?.firstResponder is KeyCatcherView) else { return event }
        return model.handle(Self.keyAction(for: event, shortcut: model.shortcutAction)) ? nil : event
    }

    static func keyAction(for event: NSEvent, shortcut: (String) -> ShortcutAction? = { _ in nil }) -> KeyAction? {
        let flags = event.modifierFlags
        let editing = event.window?.firstResponder is NSText
        let fixed = AppModel.keyAction(keyCode: event.keyCode, command: flags.contains(.command), option: flags.contains(.option),
                                       editing: editing)
        guard fixed == nil, !editing else { return fixed }
        let key = AppModel.keyName(keyCode: event.keyCode, characters: event.characters, modifiers: flags)
        return key.flatMap(shortcut).map(KeyAction.shortcut)
    }

    @objc func openSettings(_ sender: Any?) {
        guard model?.shownConfirmation == nil else { return }
        model?.settingsOpen = true
    }

    @objc func reloadTasks(_ sender: Any?) {
        model?.reload()
    }

    @objc func showView(_ sender: NSMenuItem) {
        // Not behind the name prompt: Save as new saves the view on screen when the name is given.
        guard model?.modalOpen == false else { return }
        model?.selectView(at: sender.tag)
    }

    @objc func toggleCompleted(_ sender: Any?) {
        model?.toggleShowCompleted()
    }

    @objc private func openWindowFromMenu() {
        showWindow()
    }

    static func aboutCreditsAttributedString(urlString: String = AppConfig.repositoryURL) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let credits = NSMutableAttributedString(
            string: urlString,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .paragraphStyle: paragraphStyle
            ]
        )
        if let url = URL(string: urlString) {
            credits.addAttribute(.link, value: url, range: NSRange(location: 0, length: credits.length))
        }
        return credits
    }

    @objc private func showAboutPanel(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.aboutCreditsAttributedString()])
    }

    static func isQuitShortcut(modifiers: NSEvent.ModifierFlags, characters: String?, charactersIgnoringModifiers: String?) -> Bool {
        modifiers.contains(.command) && (charactersIgnoringModifiers == "q" || characters == "q")
    }

    static func shouldQuitImmediately(isKeyboardShortcut: Bool, now: TimeInterval, lastRequest: TimeInterval, threshold: TimeInterval) -> Bool {
        !isKeyboardShortcut || (now - lastRequest <= threshold)
    }

    static func centeredOrigin(size: NSSize, in rect: NSRect) -> NSPoint {
        NSPoint(x: round(rect.midX - size.width / 2), y: round(rect.midY - size.height / 2))
    }

    static func isQuitShortcut(event: NSEvent?) -> Bool {
        guard let event = event, event.type == .keyDown else { return false }
        return isQuitShortcut(modifiers: event.modifierFlags, characters: event.characters, charactersIgnoringModifiers: event.charactersIgnoringModifiers)
    }

    @objc public func handleQuitRequested(_ sender: Any?) {
        let now = ProcessInfo.processInfo.systemUptime
        if Self.shouldQuitImmediately(isKeyboardShortcut: Self.isQuitShortcut(event: NSApp.currentEvent), now: now, lastRequest: lastQuitRequestTime, threshold: doubleQuitThreshold) {
            terminateApplication()
        }
        lastQuitRequestTime = now
        showQuitNotice()
    }

    private func terminateApplication() -> Never {
        quitNoticeTimer?.invalidate()
        if let panel = quitNoticeWindow {
            hideQuitNotice(panel)
        }
        statusBarController?.cleanup()
        NSApp.terminate(nil)
        exit(0)
    }

    func hideQuitNotice(_ panel: NSPanel) {
        mainWindow?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    static func makeQuitNoticePanel() -> NSPanel {
        let size = NSSize(width: 210, height: 38)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true

        let container = RoundedHUDView(frame: NSRect(origin: .zero, size: size))
        let label = NSTextField(labelWithString: "Press ⌘Q again to quit")
        label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        panel.contentView = container
        return panel
    }

    /// Attaches the panel to the main window when visible, else to the screen; returns the rect to center in.
    func attachQuitNotice(_ panel: NSPanel) -> NSRect {
        guard let appWin = visibleMainWindow() else {
            panel.orderFrontRegardless()
            return Self.screenRect()
        }
        appWin.addChildWindow(panel, ordered: .above)
        return appWin.frame
    }

    func visibleMainWindow() -> NSWindow? {
        mainWindow.flatMap { $0.isVisible ? $0 : nil }
    }

    static func screenRect() -> NSRect {
        (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
    }

    func fade(_ panel: NSPanel, to alpha: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            panel.animator().alphaValue = alpha
        }, completionHandler: completion)
    }

    func showQuitNotice() {
        quitNoticeTimer?.invalidate()

        let panel = quitNoticeWindow ?? Self.makeQuitNoticePanel()
        quitNoticeWindow = panel

        let centerRect = attachQuitNotice(panel)
        panel.setFrameOrigin(Self.centeredOrigin(size: panel.frame.size, in: centerRect))

        panel.alphaValue = 0.0
        fade(panel, to: 1.0, duration: 0.15)

        quitNoticeTimer = Timer.scheduledTimer(withTimeInterval: doubleQuitThreshold, repeats: false) { [weak self] _ in
            self?.quitNoticeTimerFired()
        }
    }

    func quitNoticeTimerFired() {
        if let panel = quitNoticeWindow {
            dismissQuitNotice(panel)
        }
    }

    func dismissQuitNotice(_ panel: NSPanel) {
        fade(panel, to: 0.0, duration: 0.25) { [weak self] in
            self?.hideQuitNotice(panel)
            self?.lastQuitRequestTime = 0
        }
    }

    func createWindow() -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = AppConfig.appName
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        // The wireframe palette is designed for light mode: the window, its popovers, menus and sheets stay light
        // even when the system is dark.
        NSApp.appearance = NSAppearance(named: .aqua)
        win.appearance = NSAppearance(named: .aqua)
        win.backgroundColor = Theme.toolbarNS
        win.minSize = NSSize(width: 960, height: 600)
        win.contentView = makeContentView()
        win.center()
        win.setFrameAutosaveName("DayDoMainWindow")
        return win
    }

    func makeContentView() -> NSView {
        guard let model = model else {
            return NSHostingView(rootView: StartupErrorView(message: startupError ?? "Daily Do! could not start."))
        }
        return NSHostingView(rootView: RootView().environmentObject(model))
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        return .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.cleanup()
        exit(0)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}

/// Shown instead of the board when the database cannot be opened.
struct StartupErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .foregroundColor(Theme.danger)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundColor(Theme.ink)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

// MARK: - Rounded Pill HUD View
private final class RoundedHUDView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let pillRect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height / 2, yRadius: pillRect.height / 2)
        NSColor(white: 0.12, alpha: 0.94).setFill()
        path.fill()

        NSColor(white: 1.0, alpha: 0.18).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}
