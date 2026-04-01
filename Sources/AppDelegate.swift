import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarManager: StatusBarManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // niente icona nel Dock
        statusBarManager = StatusBarManager()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}
