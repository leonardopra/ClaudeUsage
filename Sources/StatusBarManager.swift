import AppKit
import WebKit

class StatusBarManager: NSObject, NSWindowDelegate, WKNavigationDelegate {

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let fetcher    = UsageFetcher()
    private var loginWindow: NSWindow?
    private var refreshTimer: Timer?
    private var lastData: UsageData?

    override init() {
        super.init()

        if let btn = statusItem.button {
            btn.title = "Claude…"
        }
        buildMenu()

        // Primo fetch subito
        refresh()

        // Poi ogni 5 minuti
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    // MARK: - Refresh

    @objc func refresh() {
        fetcher.fetch { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    self?.lastData = data
                    self?.applyData(data)
                    // Se la login window è aperta e abbiamo i dati, chiudila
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
        // Errori non critici: mostra ultimo dato (se c'è) e log nell'header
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

    // MARK: - Menu

    private func buildMenu(data: UsageData? = nil, notice: String? = nil) {
        let menu = NSMenu()

        if let data = data {
            addRow(menu, title: "⏱  Sessione (5h)",   pct: data.sessionPct, reset: data.sessionReset)
            menu.addItem(.separator())
            addRow(menu, title: "📅  Settimanale (7gg)", pct: data.weeklyPct, reset: data.weeklyReset)

            if data.extraEnabled {
                menu.addItem(.separator())
                addExtraRow(menu, data: data)
            }
        } else {
            let n = notice ?? "Caricamento…"
            let item = NSMenuItem(title: n, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        addAction(menu, title: "🔄  Aggiorna",           sel: #selector(refresh))
        addAction(menu, title: "🔑  Login / Rilogin",    sel: #selector(showLoginWindow))

        menu.addItem(.separator())

        addAction(menu, title: "🌐  Apri usage page",    sel: #selector(openUsagePage))

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Esci", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func addRow(_ menu: NSMenu, title: String, pct: Double, reset: Date?) {
        // Titolo sezione
        let titleItem = disabled(title)
        menu.addItem(titleItem)

        // Barra + %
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

        // Tempo al reset
        if let reset = reset {
            let resetItem = disabled("   ↩  Reset \(timeUntil(reset))", size: 11, color: .tertiaryLabelColor)
            menu.addItem(resetItem)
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
            attributes: [
                .font:            NSFont.systemFont(ofSize: size),
                .foregroundColor: color
            ]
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

        // Osserva la navigazione per chiudere la finestra dopo il login
        fetcher.loginWebView.navigationDelegate = self

        // Carica claude.ai se la finestra è vuota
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

    // Chiude la login window automaticamente dopo il login riuscito
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === fetcher.loginWebView,
              let url = webView.url,
              url.host == "claude.ai",
              !url.path.hasPrefix("/login"),
              !url.path.hasPrefix("/auth")
        else { return }

        // Siamo su una pagina autenticata di claude.ai → fetch e chiudi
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
