import AppKit
import UserNotifications

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarManager: StatusBarManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Richiedi permesso notifiche
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        statusBarManager = StatusBarManager()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}
