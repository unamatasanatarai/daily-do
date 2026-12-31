import AppKit

@main
struct AppMain {
    // Retain strong reference to delegate for the lifetime of NSApp.run()
    private static var appDelegate: AppDelegate?

    static func main() {
        // `DayDo mcp`, `DayDo list` etc. run without the GUI and exit.
        if let code = CLI.run(CommandLine.arguments) {
            exit(code)
        }
        ProcessInfo.processInfo.processName = AppConfig.appName
        let app = NSApplication.shared
        autoreleasepool {
            let delegate = AppDelegate()
            appDelegate = delegate
            app.delegate = delegate
        }
        app.run()
    }
}
