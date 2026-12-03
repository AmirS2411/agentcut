import Foundation
import AppKit
import ApplicationServices

/// Closes the clutter that ruins a browser take: cookie / consent banners, promo modals (newsletter,
/// discount, "get the app") and browser nag bubbles ("Restore pages?", "Chrome is being controlled by
/// automated test software", save-password and notification prompts).
///
/// Works through Accessibility, so it reaches cross-origin consent iframes and native browser UI that page
/// scripts cannot touch. It only presses buttons; it never types, never reads field values and never
/// prompts for a permission (without Accessibility it does nothing). Consent banners get the most
/// privacy-preserving answer by default (reject / necessary only). It never touches a bar that mentions
/// debugging or Claude, so an agent's own browser connection is left alone.
enum PopupCleaner {
    struct Action: Codable, Sendable {
        var kind: String     // consent | promo | browser
        var button: String
        var context: String
    }

    enum CookieChoice: String, Codable, Sendable { case reject, accept }

    static let chromium: Set<String> = ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
                                        "com.google.chrome.for.testing", "org.chromium.Chromium",
                                        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
                                        "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]

    static var enabled: Bool { UserDefaults.standard.object(forKey: "dismissPopups") as? Bool ?? true }

    // MARK: Vocabulary

    private static let consentHints = ["cookie", "consent", "gdpr", "onetrust", "didomi", "cookiebot", "usercentrics",
                                       "truste", "quantcast", "qc-cmp", "sp_message", "fc-consent", "cmp-", "-cmp",
                                       "cc-banner", "cc-window", "privacy-banner", "iubenda", "osano", "termly"]
    private static let consentText = ["cookie", "consent", "gdpr", "your privacy", "privacy choices",
                                      "privacy preferences", "personal data", "we value your privacy"]
    private static let promoText = ["newsletter", "subscribe", "sign up for", "% off", "discount", "coupon",
                                    "download our app", "download the app", "get the app", "open in app",
                                    "turn on notifications", "enable notifications", "don't miss", "join our"]
    private static let dialogHints = ["modal", "popup", "pop-up", "overlay", "newsletter", "interstitial", "lightbox"]
    private static let browserText = ["restore pages", "didn't shut down correctly", "did not shut down correctly",
                                      "controlled by automated test software", "translate this page",
                                      "save password", "update password", "wants to show notifications",
                                      "wants to know your location", "wants to use your", "default browser",
                                      "sign in to chrome", "turn on sync", "unsupported command-line flag"]
    /// Bars that belong to the agent driving the browser. Closing them would cut the agent off.
    private static let protectedText = ["debugging this browser", "started debugging", "claude"]

    private static let rejectStrong = ["reject all", "reject all cookies", "decline all", "decline all cookies",
                                       "refuse all", "deny all", "reject cookies", "decline cookies",
                                       "only necessary", "only necessary cookies", "necessary only",
                                       "necessary cookies only", "use necessary cookies only", "only essential",
                                       "essential only", "essential cookies only", "only essential cookies",
                                       "allow necessary only", "allow essential only", "reject non-essential",
                                       "reject non-essential cookies", "reject optional cookies",
                                       "reject additional cookies", "continue without accepting",
                                       "continue without agreeing", "do not accept", "i do not accept"]
    private static let rejectWeak = ["reject", "decline", "refuse", "deny", "no", "disagree"]
    private static let acceptLabels = ["accept all", "accept all cookies", "allow all", "allow all cookies",
                                       "accept cookies", "accept", "agree", "i agree", "agree and close",
                                       "accept and close", "allow cookies", "yes, i agree", "i accept"]
    private static let neutral = ["ok", "okay", "got it", "i understand", "understood", "dismiss", "close",
                                  "close banner", "close dialog", "close modal", "close popup", "close window",
                                  "no thanks", "no, thanks", "no thank you", "not now", "maybe later", "skip",
                                  "continue to site", "continue to website", "stay on web", "continue in browser"]
    private static let browserButtons = ["block", "never", "never allow", "don't allow", "not now", "no thanks",
                                         "no, thanks", "dismiss", "close", "cancel"]

    // MARK: Entry points

    /// Runs up to `passes` cleaning passes over one app (stops early when a pass finds nothing).
    /// `windowFrame` (global points, top-left) narrows the search to that window and bubbles around it.
    static func sweep(pid: pid_t, windowFrame: CGRect? = nil, cookies: CookieChoice = .reject,
                      passes: Int = 3) -> [Action] {
        guard AXIsProcessTrusted() else { return [] }
        var all: [Action] = []
        for i in 0..<max(1, passes) {
            let done = pass(pid: pid, windowFrame: windowFrame, cookies: cookies)
            all += done
            if done.isEmpty { break }
            if i < passes - 1 { Thread.sleep(forTimeInterval: 0.4) }   // let the page remove the banner
        }
        return all
    }

    /// The browser to clean when the caller names none: the frontmost app if it is a browser, else the first
    /// running browser.
    static func defaultBrowser() -> NSRunningApplication? {
        let known = BrowserContent.browsers
        if let f = NSWorkspace.shared.frontmostApplication, known.contains(f.bundleIdentifier ?? "") { return f }
        return NSWorkspace.shared.runningApplications.first { known.contains($0.bundleIdentifier ?? "") && !$0.isHidden }
    }

    /// Finds a running app by bundle id or (part of) its name.
    static func app(named q: String) -> NSRunningApplication? {
        let s = q.lowercased()
        let apps = NSWorkspace.shared.runningApplications
        return apps.first { ($0.bundleIdentifier ?? "").lowercased() == s }
            ?? apps.first { ($0.localizedName ?? "").lowercased() == s }
            ?? apps.first { ($0.localizedName ?? "").lowercased().contains(s) && $0.activationPolicy == .regular }
    }

    /// Chromium only builds its web accessibility tree for assistive apps; this flag asks for it.
    static func enableWebAccessibility(_ app: AXUIElement, pid: pid_t) {
        guard let b = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, chromium.contains(b) else { return }
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    // MARK: Tree scan

    private struct Node {
        var el: AXUIElement
        var parent: Int
        var role: String
        var subrole: String
        var label: String       // normalized
        var hint: String        // id + classes + description, lowercased
        var inWeb: Bool
        var text = ""           // aggregated visible text of the subtree (capped)
        var textLen = 0         // real length of that text
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func str(_ e: AXUIElement, _ name: String) -> String {
        guard let v = attr(e, name) else { return "" }
        if let s = v as? String { return s }
        if let a = v as? [String] { return a.joined(separator: " ") }
        return ""
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        guard let v = attr(e, "AXChildren"), CFGetTypeID(v) == CFArrayGetTypeID() else { return [] }
        return (v as! [AnyObject]).compactMap { o in
            CFGetTypeID(o) == AXUIElementGetTypeID() ? unsafeBitCast(o, to: AXUIElement.self) : nil
        }
    }

    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        while let last = t.last, ".!:…".contains(last) { t.removeLast() }
        if ["x", "×", "✕", "✖", "╳", "close icon"].contains(t) { t = "close" }
        return t
    }

    private static func scan(pid: pid_t, windowFrame: CGRect?) -> [Node] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        enableWebAccessibility(app, pid: pid)
        var windows: [AXUIElement] = []
        if let v = attr(app, "AXWindows"), CFGetTypeID(v) == CFArrayGetTypeID() {
            windows = (v as! [AnyObject]).compactMap { o in
                CFGetTypeID(o) == AXUIElementGetTypeID() ? unsafeBitCast(o, to: AXUIElement.self) : nil
            }
        }
        if let wf = windowFrame {
            let near = wf.insetBy(dx: -60, dy: -60)
            windows = windows.filter { w in BrowserContent.frame(w).map { near.intersects($0) } ?? true }
        }

        var nodes: [Node] = []
        var queue: [(AXUIElement, Int, Int, Bool)] = windows.map { ($0, -1, 0, false) }
        var head = 0
        while head < queue.count && nodes.count < 4000 {
            let (e, parent, depth, parentInWeb) = queue[head]
            head += 1
            let role = str(e, "AXRole")
            let subrole = str(e, "AXSubrole")
            let inWeb = parentInWeb || role == "AXWebArea"
            var label = str(e, "AXTitle")
            if label.isEmpty { label = str(e, "AXDescription") }
            if label.isEmpty, role == "AXStaticText" || role == "AXButton" || role == "AXLink" { label = str(e, "AXValue") }
            let hint = (str(e, "AXDOMIdentifier") + " " + str(e, "AXDOMClassList") + " "
                        + (role == "AXButton" || role == "AXLink" ? "" : str(e, "AXDescription"))).lowercased()
            let idx = nodes.count
            nodes.append(Node(el: e, parent: parent, role: role, subrole: subrole,
                              label: normalize(label), hint: hint, inWeb: inWeb))
            if depth < 45 {
                for c in children(e) { queue.append((c, idx, depth + 1, inWeb)) }
            }
        }
        // Buttons without a title: borrow the text of their static-text children.
        for i in nodes.indices.reversed() where nodes[i].role == "AXStaticText" {
            let p = nodes[i].parent
            if p >= 0, (nodes[p].role == "AXButton" || nodes[p].role == "AXLink"), nodes[p].label.isEmpty {
                nodes[p].label = nodes[i].label
            }
        }
        // Aggregate subtree text bottom-up (children always come after their parent).
        for i in nodes.indices.reversed() {
            if nodes[i].role == "AXStaticText" || nodes[i].role == "AXHeading" {
                nodes[i].text = nodes[i].label + " " + nodes[i].text
                nodes[i].textLen += nodes[i].label.count
            }
            let p = nodes[i].parent
            guard p >= 0 else { continue }
            nodes[p].textLen += nodes[i].textLen + 1
            if nodes[p].text.count < 1200 { nodes[p].text += " " + nodes[i].text }
        }
        return nodes
    }

    // MARK: One pass

    private enum Kind: String { case consent, promo, browser }

    private static func pass(pid: pid_t, windowFrame: CGRect?, cookies: CookieChoice) -> [Action] {
        let nodes = scan(pid: pid, windowFrame: windowFrame)
        guard !nodes.isEmpty else { return [] }

        func has(_ s: String, _ words: [String]) -> Bool { words.contains { s.contains($0) } }
        func isProtected(_ i: Int) -> Bool { has(nodes[i].text, protectedText) }

        /// The nearest ancestor that marks button `i` as part of a popup, and what kind of popup.
        func container(of i: Int) -> (Int, Kind)? {
            var a = nodes[i].parent
            var steps = 0
            while a >= 0 && steps < 14 {
                let n = nodes[a]
                if n.role == "AXWebArea" { break }
                let small = n.textLen < 1800
                if nodes[i].inWeb {
                    if has(n.hint, consentHints) || (small && has(n.text, consentText)) { return (a, .consent) }
                    let dialog = n.subrole == "AXApplicationDialog" || n.subrole == "AXApplicationAlertDialog"
                        || n.role == "AXSheet" || has(n.hint, dialogHints)
                    if dialog && small && has(n.text, promoText) { return (a, .promo) }
                } else if small && has(n.text, browserText) {
                    return (a, .browser)
                }
                a = n.parent
                steps += 1
            }
            return nil
        }

        // Group candidate buttons by popup.
        var groups: [Int: (Kind, [Int])] = [:]
        for i in nodes.indices where nodes[i].role == "AXButton" || (nodes[i].role == "AXLink" && nodes[i].inWeb) {
            guard !nodes[i].label.isEmpty, nodes[i].label.count < 60 else { continue }
            guard let found = container(of: i), !isProtected(found.0) else { continue }
            groups[found.0, default: (found.1, [])].1.append(i)
        }
        // Keep only the innermost container when popups nest.
        let ids = Set(groups.keys)
        for c in ids {
            let inner = Set(groups[c]?.1 ?? [])
            var a = nodes[c].parent
            while a >= 0 {
                if ids.contains(a) { groups[a]?.1.removeAll { inner.contains($0) } }
                a = nodes[a].parent
            }
        }

        var done: [Action] = []
        for entry in groups.sorted(by: { $0.key < $1.key }) {
            let c = entry.key
            let (kind, buttons) = entry.value
            guard !buttons.isEmpty else { continue }
            func pick(_ labels: [String]) -> Int? {
                for l in labels { if let b = buttons.first(where: { nodes[$0].label == l }) { return b } }
                return nil
            }
            let choice: Int?
            switch kind {
            case .consent:
                let byText = buttons.first { has(nodes[$0].label, ["cookie", "consent"]) && has(nodes[$0].label, ["reject", "decline", "refuse", "necessary", "essential"]) }
                choice = cookies == .accept
                    ? (pick(acceptLabels) ?? pick(neutral))
                    : (pick(rejectStrong) ?? byText ?? pick(rejectWeak) ?? pick(neutral))
            case .promo:
                choice = pick(neutral)
            case .browser:
                choice = pick(browserButtons)
            }
            guard let b = choice else { continue }
            if AXUIElementPerformAction(nodes[b].el, kAXPressAction as CFString) == .success {
                let ctx = nodes[c].text.trimmingCharacters(in: .whitespaces)
                done.append(Action(kind: kind.rawValue, button: nodes[b].label,
                                   context: String(ctx.prefix(80))))
            }
        }
        return done
    }
}

/// Keeps a recorded browser clean while a take runs: one thorough sweep before the first frame,
/// then a light check every 1.5 s for banners that load late.
final class PopupWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var actions: [PopupCleaner.Action] = []
    private var task: Task<Void, Never>?

    var dismissed: [PopupCleaner.Action] { lock.lock(); defer { lock.unlock() }; return actions }

    private func add(_ a: [PopupCleaner.Action]) {
        guard !a.isEmpty else { return }
        lock.lock(); actions += a; lock.unlock()
        for x in a { NSLog("AgentCut: dismissed %@ popup via \"%@\"", x.kind, x.button) }
    }

    /// Blocking first sweep (call before capture starts so the banner never reaches frame one).
    func prepare(pid: pid_t?, windowFrame: CGRect?, cookies: PopupCleaner.CookieChoice) async {
        guard PopupCleaner.enabled, AXIsProcessTrusted() else { return }
        let r = await Task.detached { () -> [PopupCleaner.Action] in
            guard let p = pid ?? PopupCleaner.defaultBrowser()?.processIdentifier else { return [] }
            return PopupCleaner.sweep(pid: p, windowFrame: windowFrame, cookies: cookies, passes: 3)
        }.value
        add(r)
    }

    func start(pid: pid_t?, windowFrame: CGRect?, cookies: PopupCleaner.CookieChoice) {
        guard PopupCleaner.enabled, AXIsProcessTrusted() else { return }
        task = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { break }
                guard let p = pid ?? PopupCleaner.defaultBrowser()?.processIdentifier else { continue }
                let r = PopupCleaner.sweep(pid: p, windowFrame: windowFrame, cookies: cookies, passes: 1)
                self?.add(r)
            }
        }
    }

    func stop() { task?.cancel(); task = nil }
}
