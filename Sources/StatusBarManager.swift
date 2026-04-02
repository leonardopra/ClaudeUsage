import AppKit
import WebKit
import UserNotifications

class StatusBarManager: NSObject, NSWindowDelegate, WKNavigationDelegate {

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let fetcher    = UsageFetcher()
    private var loginWindow: NSWindow?
    private var refreshTimer: Timer?
    private var lastData: UsageData?

    // Tiene traccia delle soglie già notificate per evitare spam
    // Chiave: "session_80", "session_90", "weekly_80", "weekly_90"
    private var notifiedThresholds = Set<String>()

    // Intervalli disponibili: (etichetta, secondi)
    private let refreshOptions: [(String, TimeInterval)] = [
        ("30 secondi",  30),
        ("1 minuto",    60),
        ("2 minuti",   120),
        ("5 minuti",   300),
        ("10 minuti",  600),
        ("30 minuti", 1800),
    ]
    private var currentInterval: TimeInterval {
        get { UserDefaults.standard.double(forKey: "refreshInterval").nonZero ?? 300 }
        set { UserDefaults.standard.set(newValue, forKey: "refreshInterval") }
    }

    override init() {
        super.init()

        if let btn = statusItem.button {
            btn.title = "Claude…"
        }
        buildMenu()
        refresh()
        scheduleTimer()
    }

    // MARK: - Timer

    private func scheduleTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: currentInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    @objc private func setInterval(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? TimeInterval else { return }
        currentInterval = interval
        scheduleTimer()
        buildMenu(data: lastData)
    }

    // MARK: - Refresh

    @objc func refresh() {
        fetcher.fetch { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    self?.lastData = data
                    self?.applyData(data)
                    self?.checkAndNotify(data)
                    self?.loginWindow?.close()
                case .failure(let err):
                    self?.applyError(err)
                }
            }
        }
    }

    private func applyData(_ data: UsageData) {
        let dominant = max(data.sessionPct, data.weeklyPct)
        let icon:  String  = dominant >= 90 ? "🔴" : dominant >= 70 ? "🟡" : "🟢"
        let color: NSColor = dominant >= 90 ? .systemRed : dominant >= 70 ? .systemOrange : .labelColor

        if let btn = statusItem.button {
            btn.attributedTitle = NSAttributedString(
                string: "\(icon) \(Int(data.sessionPct))%  ·  \(Int(data.weeklyPct))%",
                attributes: [.foregroundColor: color]
            )
        }
        buildMenu(data: data)
    }

    private func applyError(_ error: Error) {
        if case FetchError.notLoggedIn = error {
            setBarText("🔑 Login", color: .systemOrange)
            buildMenu(notice: "Non loggato — clicca Login")
            showLoginWindow()
            return
        }
        if lastData == nil {
            setBarText("⚠️ Claude", color: .secondaryLabelColor)
        }
        buildMenu(notice: error.localizedDescription)
    }

    private func setBarText(_ text: String, color: NSColor) {
        statusItem.button?.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.foregroundColor: color]
        )
    }

    // MARK: - Notifiche

    private func checkAndNotify(_ data: UsageData) {
        notify(pct: data.sessionPct, label: "Sessione", prefix: "session")
        notify(pct: data.weeklyPct,  label: "Settimanale", prefix: "weekly")

        // Resetta i flag quando la % scende sotto la soglia (es. dopo un reset)
        if data.sessionPct < 80 { notifiedThresholds.remove("session_80") }
        if data.sessionPct < 90 { notifiedThresholds.remove("session_90") }
        if data.weeklyPct  < 80 { notifiedThresholds.remove("weekly_80")  }
        if data.weeklyPct  < 90 { notifiedThresholds.remove("weekly_90")  }
    }

    private func notify(pct: Double, label: String, prefix: String) {
        let thresholds: [(Double, String)] = [(90, "🔴 Critico"), (80, "🟡 Attenzione")]
        for (threshold, level) in thresholds {
            let key = "\(prefix)_\(Int(threshold))"
            if pct >= threshold && !notifiedThresholds.contains(key) {
                notifiedThresholds.insert(key)
                sendNotification(
                    title: "\(level) — Claude \(label)",
                    body: "Utilizzo al \(Int(pct))% — reset \(timeUntilFromData(prefix: prefix))"
                )
                break // una sola notifica per ciclo (la più grave)
            }
        }
    }

    private func timeUntilFromData(prefix: String) -> String {
        guard let data = lastData else { return "a breve" }
        let date = prefix == "session" ? data.sessionReset : data.weeklyReset
        guard let date = date else { return "a breve" }
        return timeUntil(date)
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body  = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // immediata
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: - Menu

    private func buildMenu(data: UsageData? = nil, notice: String? = nil) {
        let menu = NSMenu()

        if let data = data {
            addRow(menu, title: "⏱  Sessione (5h)",      pct: data.sessionPct, reset: data.sessionReset)
            menu.addItem(.separator())
            addRow(menu, title: "📅  Settimanale (7gg)",  pct: data.weeklyPct,  reset: data.weeklyReset)

            if data.extraEnabled {
                menu.addItem(.separator())
                addExtraRow(menu, data: data)
            }
        } else {
            let item = NSMenuItem(title: notice ?? "Caricamento…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        addAction(menu, title: "🔄  Aggiorna",        sel: #selector(refresh))
        addAction(menu, title: "🔑  Login / Rilogin", sel: #selector(showLoginWindow))

        // Sottomenu intervallo aggiornamento
        menu.addItem(.separator())
        let intervalItem = NSMenuItem(title: "⏰  Aggiorna ogni…", action: nil, keyEquivalent: "")
        let intervalSub  = NSMenu()
        for (label, seconds) in refreshOptions {
            let item = NSMenuItem(title: label, action: #selector(setInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = (seconds == currentInterval) ? .on : .off
            intervalSub.addItem(item)
        }
        intervalItem.submenu = intervalSub
        menu.addItem(intervalItem)

        menu.addItem(.separator())
        addAction(menu, title: "🌐  Apri usage page", sel: #selector(openUsagePage))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Esci", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func addRow(_ menu: NSMenu, title: String, pct: Double, reset: Date?) {
        menu.addItem(disabled(title))

        let bar   = progressBar(pct)
        let color: NSColor = pct >= 90 ? .systemRed : pct >= 70 ? .systemOrange : .secondaryLabelColor
        let barItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        barItem.isEnabled = false
        barItem.attributedTitle = NSAttributedString(
            string: "\(bar)  \(Int(pct))%",
            attributes: [
                .font:            NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: color
            ]
        )
        menu.addItem(barItem)

        if let reset = reset {
            menu.addItem(disabled("   ↩  Reset \(timeUntil(reset))", size: 11, color: .tertiaryLabelColor))
        }
    }

    private func addExtraRow(_ menu: NSMenu, data: UsageData) {
        menu.addItem(disabled("💳  Extra mensile"))

        let bar   = progressBar(data.extraPct)
        let color: NSColor = data.extraPct >= 90 ? .systemRed : data.extraPct >= 70 ? .systemOrange : .secondaryLabelColor
        let barItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        barItem.isEnabled = false
        barItem.attributedTitle = NSAttributedString(
            string: "\(bar)  \(Int(data.extraPct))%",
            attributes: [
                .font:            NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: color
            ]
        )
        menu.addItem(barItem)
        menu.addItem(disabled("   $\(Int(data.extraUsed)) / $\(Int(data.extraLimit))", size: 11, color: .tertiaryLabelColor))
    }

    private func addAction(_ menu: NSMenu, title: String, sel: Selector) {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private func disabled(_ title: String, size: CGFloat = 13, color: NSColor = .labelColor) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color]
        )
        return item
    }

    // MARK: - Login Window

    @objc func showLoginWindow() {
        if loginWindow == nil {
            let wv = fetcher.loginWebView
            wv.frame = NSRect(x: 0, y: 0, width: 960, height: 680)

            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Claude — Login"
            win.contentView = wv
            win.isReleasedWhenClosed = false
            win.delegate = self
            loginWindow = win
        }

        fetcher.loginWebView.navigationDelegate = self

        if fetcher.loginWebView.url == nil {
            fetcher.loginWebView.load(URLRequest(url: URL(string: "https://claude.ai")!))
        }

        loginWindow?.center()
        loginWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.refresh()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === fetcher.loginWebView,
              let url = webView.url,
              url.host == "claude.ai",
              !url.path.hasPrefix("/login"),
              !url.path.hasPrefix("/auth")
        else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.loginWindow?.close()
            }
        }
    }

    // MARK: - Helpers

    @objc func openUsagePage() {
        NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
    }

    private func progressBar(_ pct: Double, width: Int = 14) -> String {
        let filled = Int(min(pct, 100) / 100 * Double(width))
        return String(repeating: "█", count: filled) + String(repeating: "░", count: max(0, width - filled))
    }

    private func timeUntil(_ date: Date) -> String {
        let diff = date.timeIntervalSinceNow
        guard diff > 0 else { return "a breve" }
        let h = Int(diff / 3600)
        let m = Int(diff.truncatingRemainder(dividingBy: 3600) / 60)
        if h >= 24 { return "tra \(h / 24)g \(h % 24)h" }
        if h  > 0  { return "tra \(h)h \(m)m" }
        return "tra \(m)m"
    }
}

// MARK: - Helpers

private extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
