import Foundation
import WebKit

// MARK: - Models

struct UsageData {
    let sessionPct:   Double
    let sessionReset: Date?
    let weeklyPct:    Double
    let weeklyReset:  Date?
    let extraEnabled: Bool
    let extraPct:     Double
    let extraUsed:    Double
    let extraLimit:   Double
}

enum FetchError: Error, LocalizedError {
    case notLoggedIn
    case parse
    case api(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "Non loggato"
        case .parse:       return "Errore nel parsing della risposta"
        case .api(let s):  return "Errore API: \(s)"
        case .timeout:     return "Timeout — riprova"
        }
    }
}

// MARK: - UsageFetcher

/// Due WKWebView che condividono lo stesso dataStore persistente:
///  - apiWebView  → nascosto, fa le chiamate API via JS
///  - loginWebView → mostrato nella finestra di login
class UsageFetcher: NSObject {

    let apiWebView:   WKWebView
    let loginWebView: WKWebView

    private var pendingCompletion: ((Result<UsageData, Error>) -> Void)?
    private var timeoutTimer: Timer?

    private static let JS = """
    (function() {
        const orgId = document.cookie.match(/lastActiveOrg=([^;]+)/)?.[1];
        if (!orgId) {
            window.webkit.messageHandlers.usage.postMessage(JSON.stringify({error:"NO_ORG"}));
            return;
        }
        fetch('/api/organizations/' + orgId + '/usage')
            .then(function(r) {
                if (!r.ok) throw new Error('HTTP_' + r.status);
                return r.json();
            })
            .then(function(d) {
                d._orgId = orgId;
                window.webkit.messageHandlers.usage.postMessage(JSON.stringify(d));
            })
            .catch(function(e) {
                window.webkit.messageHandlers.usage.postMessage(JSON.stringify({error: e.message}));
            });
    })();
    """

    override init() {
        let store = WKWebsiteDataStore.default() // persistente tra riavvii

        let apiCfg = WKWebViewConfiguration()
        apiCfg.websiteDataStore = store
        let ucc = WKUserContentController()
        apiCfg.userContentController = ucc
        // Piccola dimensione: è nascosto, non occupa risorse visive
        apiWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: apiCfg)

        let loginCfg = WKWebViewConfiguration()
        loginCfg.websiteDataStore = store // stesso store → stessi cookie
        loginWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 680), configuration: loginCfg)

        super.init()

        ucc.add(self, name: "usage")
        apiWebView.navigationDelegate = self
    }

    // MARK: - Public

    func fetch(completion: @escaping (Result<UsageData, Error>) -> Void) {
        pendingCompletion = completion
        armTimeout()

        if apiWebView.url?.host == "claude.ai" {
            apiWebView.evaluateJavaScript(Self.JS, completionHandler: nil)
        } else {
            apiWebView.load(URLRequest(url: URL(string: "https://claude.ai")!))
        }
    }

    // MARK: - Private

    private func armTimeout() {
        timeoutTimer?.invalidate()
        timeoutTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in
            self?.complete(with: .failure(FetchError.timeout))
        }
    }

    private func complete(with result: Result<UsageData, Error>) {
        timeoutTimer?.invalidate()
        let c = pendingCompletion
        pendingCompletion = nil
        c?(result)
    }
}

// MARK: - WKNavigationDelegate

extension UsageFetcher: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === apiWebView, pendingCompletion != nil else { return }
        apiWebView.evaluateJavaScript(Self.JS, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === apiWebView else { return }
        complete(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error) {
        guard webView === apiWebView else { return }
        complete(with: .failure(error))
    }
}

// MARK: - WKScriptMessageHandler

extension UsageFetcher: WKScriptMessageHandler {
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "usage",
              let body = message.body as? String,
              let raw  = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any]
        else {
            complete(with: .failure(FetchError.parse))
            return
        }

        if let errStr = json["error"] as? String {
            if errStr == "NO_ORG" || errStr.contains("401") || errStr.contains("403") {
                complete(with: .failure(FetchError.notLoggedIn))
            } else {
                complete(with: .failure(FetchError.api(errStr)))
            }
            return
        }

        let fiveH  = json["five_hour"]    as? [String: Any] ?? [:]
        let sevenD = json["seven_day"]    as? [String: Any] ?? [:]
        let extra  = json["extra_usage"]  as? [String: Any]

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        func date(_ dict: [String: Any]) -> Date? {
            guard let s = dict["resets_at"] as? String else { return nil }
            return iso.date(from: s)
        }

        let usage = UsageData(
            sessionPct:   fiveH["utilization"]        as? Double ?? 0,
            sessionReset: date(fiveH),
            weeklyPct:    sevenD["utilization"]        as? Double ?? 0,
            weeklyReset:  date(sevenD),
            extraEnabled: extra?["is_enabled"]         as? Bool   ?? false,
            extraPct:     extra?["utilization"]        as? Double ?? 0,
            extraUsed:    extra?["used_credits"]       as? Double ?? 0,
            extraLimit:   extra?["monthly_limit"]      as? Double ?? 0
        )

        complete(with: .success(usage))
    }
}
