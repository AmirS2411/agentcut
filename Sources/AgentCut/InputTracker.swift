import Foundation
import AppKit
import ApplicationServices

/// Tracks clicks, shortcuts, scrolls and cursor position during a recording.
/// Typed text is never stored: plain keystrokes are logged only as "typing happened".
@MainActor
final class InputTracker {
    let captureRect: CGRect
    let wantsSteps: Bool

    private var monitors: [Any] = []
    private var timer: Timer?
    private var events: [InputEvent] = []     // t = absolute CACurrentMediaTime
    private var cursor: [CursorSample] = []
    private var steps: [Step] = []
    private var lastScroll: Double = 0

    var stepCount: Int { steps.count }

    init(captureRect: CGRect, wantsSteps: Bool) {
        self.captureRect = captureRect
        self.wantsSteps = wantsSteps
    }

    func start() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
        }) {
            monitors.append(m)
        }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleCursor() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        timer?.invalidate()
        timer = nil
    }

    // MARK: Coordinates

    static func globalTopLeft(_ p: NSPoint) -> CGPoint {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: h - p.y)
    }

    func normalize(_ g: CGPoint, strict: Bool) -> NPoint? {
        let r = captureRect
        guard r.width > 0, r.height > 0 else { return nil }
        let x = (g.x - r.minX) / r.width
        let y = (g.y - r.minY) / r.height
        if strict && (x < -0.005 || x > 1.005 || y < -0.005 || y > 1.005) { return nil }
        return NPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    var cursorPoint: NPoint? { normalize(Self.globalTopLeft(NSEvent.mouseLocation), strict: false) }

    private func sampleCursor() {
        if let p = cursorPoint { cursor.append(CursorSample(t: CACurrentMediaTime(), p: p)) }
    }

    // MARK: Events

    private func handle(_ e: NSEvent) {
        let now = CACurrentMediaTime()
        switch e.type {
        case .leftMouseDown, .rightMouseDown:
            let g = Self.globalTopLeft(NSEvent.mouseLocation)
            guard let p = normalize(g, strict: true) else { return }
            let right = e.type == .rightMouseDown
            events.append(InputEvent(t: now, kind: right ? .rightClick : .click, point: p))
            if wantsSteps {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let title = AXDescriber.describeClick(at: g, right: right)
                    Task { @MainActor in
                        self?.steps.append(Step(id: 0, t: now, title: title, point: p, origin: "auto"))
                    }
                }
            }
        case .keyDown:
            let (shortcut, special) = KeyLabel.label(for: e)
            if let s = shortcut {
                events.append(InputEvent(t: now, kind: .shortcut, label: s))
                if wantsSteps { steps.append(Step(id: 0, t: now, title: "Press \(s)", origin: "auto")) }
            } else {
                events.append(InputEvent(t: now, kind: .key, label: special))
            }
        case .scrollWheel:
            if now - lastScroll > 0.25 {
                events.append(InputEvent(t: now, kind: .scroll, point: cursorPoint))
            }
            lastScroll = now
        default:
            break
        }
    }

    /// Converts absolute times to recording-relative times and post-processes steps.
    func finalize(t0: Double) -> (EventLog, [Step]) {
        var log = EventLog()
        log.events = events.map { var e = $0; e.t -= t0; return e }.filter { $0.t >= 0 }
        log.cursor = cursor.map { CursorSample(t: $0.t - t0, p: $0.p) }.filter { $0.t >= 0 }
        let rel = steps.map { var s = $0; s.t -= t0; return s }.filter { $0.t >= 0 }.sorted { $0.t < $1.t }
        return (log, Self.postProcess(rel, events: log.events))
    }

    static func postProcess(_ input: [Step], events: [InputEvent]) -> [Step] {
        // Merge double-clicks.
        var out: [Step] = []
        for s in input {
            if var last = out.last, last.origin == "auto", s.origin == "auto",
               s.t - last.t < 0.45, let a = last.point, let b = s.point,
               abs(a.x - b.x) < 0.01, abs(a.y - b.y) < 0.01, last.title.hasPrefix("Click") {
                last.title = "Double-click" + last.title.dropFirst("Click".count)
                out[out.count - 1] = last
                continue
            }
            out.append(s)
        }
        // Add a typing hint after clicks on text fields.
        let clickTimes = events.filter { $0.kind == .click }.map { $0.t }
        for i in out.indices where out[i].title.hasSuffix(" field") && out[i].detail == nil {
            let start = out[i].t
            let next = clickTimes.first { $0 > start + 0.3 } ?? .infinity
            if events.contains(where: { $0.kind == .key && $0.t > start && $0.t < min(next, start + 8) }) {
                out[i].detail = "Type the required text."
            }
        }
        return out
    }
}

// MARK: - Accessibility labels for auto steps

enum AXDescriber {
    static func attr(_ e: AXUIElement, _ name: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let s = v as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func parent(_ e: AXUIElement) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, "AXParent" as CFString, &v) == .success, let p = v,
              CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(p, to: AXUIElement.self)
    }

    static func label(_ e: AXUIElement, role: String) -> String? {
        let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField"]
        if textRoles.contains(role) {
            return attr(e, "AXTitle") ?? attr(e, "AXPlaceholderValue") ?? attr(e, "AXDescription") ?? attr(e, "AXHelp")
        }
        if let v = attr(e, "AXTitle") ?? attr(e, "AXDescription") { return v }
        if ["AXStaticText", "AXLink", "AXButton", "AXMenuItem", "AXCell", "AXRadioButton", "AXTab"].contains(role),
           let v = attr(e, "AXValue"), v.count <= 60 { return v }
        return attr(e, "AXHelp")
    }

    static func truncate(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ")
        return one.count > 48 ? String(one.prefix(45)) + "…" : one
    }

    static func describeClick(at p: CGPoint, right: Bool) -> String {
        let verb = right ? "Right-click" : "Click"
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName
        let fallback = appName.map { "\(verb) in \($0)" } ?? "\(verb) here"
        guard AXIsProcessTrusted() else { return fallback }

        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.3)
        var ref: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &ref) == .success, var el = ref else {
            return fallback
        }
        var role = attr(el, "AXRole") ?? ""
        var text = label(el, role: role)
        var hops = 0
        let stopRoles: Set<String> = ["AXWindow", "AXApplication", "AXWebArea", "AXScrollArea", "AXSplitGroup"]
        while text == nil, hops < 3, let par = parent(el) {
            let pr = attr(par, "AXRole") ?? ""
            if stopRoles.contains(pr) { break }
            el = par
            hops += 1
            if let t = label(par, role: pr) { text = t; role = pr }
        }
        guard let raw = text else { return fallback }
        let q = "\u{201C}\(truncate(raw))\u{201D}"
        switch role {
        case "AXButton", "AXMenuButton": return "\(verb) the \(q) button"
        case "AXLink": return "\(verb) the \(q) link"
        case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField": return "\(verb) the \(q) field"
        case "AXCheckBox", "AXSwitch", "AXToggle": return "Toggle \(q)"
        case "AXRadioButton", "AXTab", "AXTabButton", "AXCell", "AXRow", "AXOutlineRow": return "Select \(q)"
        case "AXPopUpButton": return "Open the \(q) menu"
        case "AXMenuItem": return "Choose \(q)"
        case "AXMenuBarItem": return "Open the \(q) menu"
        case "AXImage": return "\(verb) the \(q) image"
        default: return "\(verb) \(q)"
        }
    }
}

// MARK: - Key labels

enum KeyLabel {
    static let special: [UInt16: String] = [36: "↩", 76: "⌤", 48: "⇥", 53: "⎋"]
    static let named: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 53: "⎋", 51: "⌫", 117: "⌦", 49: "Space",
        123: "←", 124: "→", 125: "↓", 126: "↑", 116: "PgUp", 121: "PgDn", 115: "Home", 119: "End",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// Returns (shortcut, specialKey). Plain typing returns (nil, nil).
    static func label(for e: NSEvent) -> (String?, String?) {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods = ""
        if f.contains(.control) { mods += "⌃" }
        if f.contains(.option) { mods += "⌥" }
        if f.contains(.shift) { mods += "⇧" }
        if f.contains(.command) { mods += "⌘" }
        let key = named[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
        let commandLike = f.contains(.command) || f.contains(.control)
        if commandLike && !key.isEmpty { return (mods + key, nil) }
        if let s = special[e.keyCode] { return (nil, (f.contains(.shift) ? "⇧" : "") + s) }
        return (nil, nil)
    }
}
