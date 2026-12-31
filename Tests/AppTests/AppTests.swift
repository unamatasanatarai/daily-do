import Cocoa
import SwiftUI

public enum AppTests {
    public static func run(testRunner: (String, () throws -> Void) -> Void) {
        testRunner("AppConfig returns valid non-empty application name") {
            assert(!AppConfig.appName.isEmpty, "App name should not be empty")
        }

        testRunner("AppConfig returns valid bundle identifier") {
            assert(!AppConfig.bundleIdentifier.isEmpty, "Bundle identifier should not be empty")
            assert(AppConfig.bundleIdentifier.contains("."), "Bundle identifier should be reverse-DNS style")
        }

        testRunner("AppConfig provides version string") {
            assert(!AppConfig.version.isEmpty, "Version should not be empty")
        }

        testRunner("AppConfig provides build number") {
            assert(!AppConfig.buildNumber.isEmpty, "Build number should not be empty")
        }

        testRunner("StatusBarController initializes menu correctly") {
            let controller = StatusBarController()
            assert(controller.currentMenu.items.count >= 2, "Menu should have items")
            assert(controller.currentMenu.items.contains { $0.title.contains("Quit") }, "Menu should contain quit item")
        }

        testRunner("The status bar icon is a black template mark; a left click opens the window, a right click the menu") {
            let icon = StatusBarController.renderBadgeIcon(isDark: false)
            assert(icon.isTemplate && icon.size == NSSize(width: 18, height: 18), "Template icon, 18 pt")
            let bitmap = NSBitmapImageRep(data: icon.tiffRepresentation ?? Data())
            assert(bitmap?.colorAt(x: 9, y: 9)?.alphaComponent ?? 0 > 0.5, "The mark fills the middle")
            assert(bitmap?.colorAt(x: 0, y: 0)?.alphaComponent ?? 1 < 0.1, "Corners stay clear")
            func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
            }
            assert(StatusBarController.showsMenu(event(.rightMouseUp)), "Right click shows the menu")
            assert(StatusBarController.showsMenu(event(.leftMouseUp, .control)), "Control-click shows the menu")
            assert(!StatusBarController.showsMenu(event(.leftMouseUp)) && !StatusBarController.showsMenu(nil), "Left click does not")
            let controller = StatusBarController()
            var opened = false
            controller.onOpenWindow = { opened = true }
            controller.clicked()
            assert(opened, "A left click opens the window")
            assert(controller.currentStatusItem?.menu == nil, "No menu stays attached")
            controller.cleanup()
        }

        testRunner("AppConfig.firstNonEmpty skips nil and empty values") {
            assert(AppConfig.firstNonEmpty([nil, "", "a", "b"]) == "a")
            assert(AppConfig.firstNonEmpty([nil, ""]) == nil)
        }

        testRunner("AppConfig.trimmedContents handles missing resources") {
            assert(AppConfig.trimmedContents(ofResource: "DOES_NOT_EXIST_\(UUID().uuidString)") == nil)
        }

        testRunner("AppConfig.trimmedContents trims file contents") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            try "  1.2.3\n".write(to: dir.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
            let bundle = Bundle(path: dir.path)
            assert(bundle != nil, "temp dir should load as a bundle")
            assert(AppConfig.trimmedContents(ofResource: "VERSION", in: bundle!) == "1.2.3")
        }

        testRunner("Quit shortcut detection") {
            assert(AppDelegate.isQuitShortcut(modifiers: .command, characters: "q", charactersIgnoringModifiers: "q"))
            assert(AppDelegate.isQuitShortcut(modifiers: .command, characters: "q", charactersIgnoringModifiers: nil))
            assert(AppDelegate.isQuitShortcut(modifiers: .command, characters: nil, charactersIgnoringModifiers: "q"))
            assert(!AppDelegate.isQuitShortcut(modifiers: [], characters: "q", charactersIgnoringModifiers: "q"))
            assert(!AppDelegate.isQuitShortcut(modifiers: .command, characters: "w", charactersIgnoringModifiers: "w"))
        }

        testRunner("Double-quit decision") {
            assert(AppDelegate.shouldQuitImmediately(isKeyboardShortcut: false, now: 100, lastRequest: 0, threshold: 2))
            assert(AppDelegate.shouldQuitImmediately(isKeyboardShortcut: true, now: 11, lastRequest: 10, threshold: 2))
            assert(!AppDelegate.shouldQuitImmediately(isKeyboardShortcut: true, now: 100, lastRequest: 10, threshold: 2))
        }

        testRunner("Quit notice is centered in a rect") {
            let origin = AppDelegate.centeredOrigin(size: NSSize(width: 100, height: 40), in: NSRect(x: 0, y: 0, width: 400, height: 200))
            assert(origin == NSPoint(x: 150, y: 80))
        }

        testRunner("Quit notice panel is a floating click-through HUD") {
            let panel = AppDelegate.makeQuitNoticePanel()
            assert(panel.level == .floating)
            assert(panel.ignoresMouseEvents)
            assert(panel.contentView?.subviews.count == 1)
        }

        testRunner("Main window hosts the DayDo UI, or a startup error without a database (off-screen)") {
            let delegate = AppDelegate()
            let broken = delegate.createWindow()
            assert(broken.title == AppConfig.appName)
            assert(!broken.isReleasedWhenClosed, "Main window must not be released when closed so it can be reopened from the Dock")
            assert(broken.contentView is NSHostingView<StartupErrorView>)
            assert(!broken.isVisible)
        }

        testRunner("Quit shortcut detection from events") {
            assert(!AppDelegate.isQuitShortcut(event: nil))
            func key(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
                NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                 context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12)
            }
            assert(AppDelegate.isQuitShortcut(event: key(.keyDown, .command)))
            assert(!AppDelegate.isQuitShortcut(event: key(.keyUp, .command)))
            assert(!AppDelegate.isQuitShortcut(event: key(.keyDown, [])))
        }

        testRunner("Quit notice timer without a panel is a no-op") {
            AppDelegate().quitNoticeTimerFired()
        }

        testRunner("Quit notice falls back to the screen when no window is visible (off-screen check)") {
            assert(AppDelegate().visibleMainWindow() == nil)
            let rect = AppDelegate.screenRect()
            assert(rect.width > 0 && rect.height > 0)
        }

        testRunner("About credits include clickable repository URL") {
            let credits = AppDelegate.aboutCreditsAttributedString()
            assert(credits.string == AppConfig.repositoryURL)
            let link = credits.attribute(.link, at: 0, effectiveRange: nil) as? URL
            assert(link?.absoluteString == AppConfig.repositoryURL)
        }
    }
}
