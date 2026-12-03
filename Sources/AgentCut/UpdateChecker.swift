import Foundation
import AppKit
import SwiftUI

// "Check for updates": asks GitHub for the newest stable Mac release (tag vX.Y.Z) and offers the DMG.
// Nothing is sent but a plain request to api.github.com. It never installs anything by itself and
// never interrupts a recording.

struct AppRelease: Sendable, Equatable {
    let version: String
    let pageURL: URL
    let downloadURL: URL?
    var notes: String = ""
}

// MARK: - Changelog (CHANGELOG.md bundled in the app, and release notes from GitHub)

enum Changelog {
    /// The bundled CHANGELOG.md (copied into Contents/Resources by build.sh).
    static var bundled: String {
        guard let u = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let s = try? String(contentsOf: u, encoding: .utf8) else { return "" }
        return s
    }

    /// The body of the `## <version> ...` section, without its heading. Empty when missing.
    static func section(_ version: String, in text: String) -> String {
        var out: [String] = []
        var inside = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                if inside { break }
                let head = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                inside = head == version || head.hasPrefix(version + " ") || head.hasPrefix(version + ":")
                continue
            }
            if inside { out.append(line) }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Release notes from GitHub: the "What's new" part when the release has one.
    static func whatsNew(fromRelease body: String) -> String {
        guard let r = body.range(of: "## What's new") else { return "" }
        var rest = String(body[r.upperBound...])
        if let next = rest.range(of: "\n## ") { rest = String(rest[..<next.lowerBound]) }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(String)
    case failed(String)
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let releasesAPI = URL(string: "https://api.github.com/repos/AmirS2411/agentcut/releases?per_page=30")!
    static let releasesPage = URL(string: "https://github.com/AmirS2411/agentcut/releases")!
    private static let autoKey = "autoCheckUpdates"
    private static let lastKey = "lastUpdateCheck"
    private static let interval: TimeInterval = 24 * 60 * 60

    @Published private(set) var status: UpdateStatus = .idle
    @Published private(set) var latest: AppRelease?
    @Published var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: Self.autoKey) }
    }
    private var timer: Timer?

    private init() {
        autoCheck = UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var lastChecked: Date? { UserDefaults.standard.object(forKey: Self.lastKey) as? Date }

    // MARK: Versions

    /// "0.1.2", "v0.1.2" or "0.1.2-dev.7" → [0, 1, 2]. Nil when it is not X.Y.Z.
    nonisolated static func parse(_ s: String) -> [Int]? {
        var core = s.hasPrefix("v") ? String(s.dropFirst()) : s
        if let dash = core.firstIndex(of: "-") { core = String(core[..<dash]) }
        let parts = core.split(separator: ".").map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        return parts.map { $0! }
    }

    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = parse(candidate), let b = parse(current) else { return false }
        return a.lexicographicallyPrecedes(b) == false && a != b
    }

    /// Only github.com links are ever opened.
    nonisolated static func safeURL(_ s: String?) -> URL? {
        guard let s, let u = URL(string: s), u.scheme == "https", u.host == "github.com" else { return nil }
        return u
    }

    // MARK: Fetch

    nonisolated static func fetchLatest() async throws -> AppRelease? {
        var req = URLRequest(url: releasesAPI, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("AgentCut-UpdateCheck", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw AgentCutError.message("GitHub answered \(code). Try again later.") }
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var best: AppRelease?
        for r in list {
            guard (r["draft"] as? Bool) != true, (r["prerelease"] as? Bool) != true,
                  let tag = r["tag_name"] as? String, tag.hasPrefix("v"), parse(tag) != nil,
                  let page = safeURL(r["html_url"] as? String) else { continue }
            let version = String(tag.dropFirst())
            if let b = best, !isNewer(version, than: b.version) { continue }
            let assets = r["assets"] as? [[String: Any]] ?? []
            let dmg = assets.first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
            best = AppRelease(version: version, pageURL: page,
                              downloadURL: safeURL(dmg?["browser_download_url"] as? String),
                              notes: Changelog.whatsNew(fromRelease: r["body"] as? String ?? ""))
        }
        return best
    }

    // MARK: Checking

    /// Starts the daily background check (when enabled).
    func start() {
        checkIfDue()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { UpdateChecker.shared.checkIfDue() }
        }
    }

    private func checkIfDue() {
        guard autoCheck else { return }
        if let last = lastChecked, Date().timeIntervalSince(last) < Self.interval { return }
        Task { await check(announce: .ifAvailable) }
    }

    enum Announce { case never, ifAvailable, always }

    func check(announce: Announce = .never) async {
        if status == .checking { return }
        status = .checking
        do {
            let rel = try await Self.fetchLatest()
            UserDefaults.standard.set(Date(), forKey: Self.lastKey)
            latest = rel
            if let rel, Self.isNewer(rel.version, than: currentVersion) {
                status = .available(rel.version)
                if announce != .never { present(rel) }
            } else {
                status = .upToDate
                if announce == .always { inform("AgentCut is up to date", "You have the latest version, \(currentVersion).") }
            }
        } catch {
            status = .failed(error.localizedDescription)
            if announce == .always { inform("Could not check for updates", error.localizedDescription) }
        }
    }

    /// Menu command: check now and always say the result.
    func checkFromMenu() { Task { await check(announce: .always) } }

    func download() {
        guard let rel = latest else { NSWorkspace.shared.open(Self.releasesPage); return }
        NSWorkspace.shared.open(rel.downloadURL ?? rel.pageURL)
    }

    func openReleaseNotes() { NSWorkspace.shared.open(latest?.pageURL ?? Self.releasesPage) }

    // MARK: Alerts (never during a recording; hidden from screen capture)

    private func present(_ rel: AppRelease) {
        guard !AppModel.shared.isRecording, !AppModel.shared.isFinishing else { return }
        let alert = NSAlert()
        alert.messageText = "AgentCut \(rel.version) is available"
        alert.informativeText = "You have \(currentVersion). Download the new version, then drag it to Applications to replace this one."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        alert.window.sharingType = .none
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: download()
        case .alertSecondButtonReturn: openReleaseNotes()
        default: break
        }
    }

    private func inform(_ title: String, _ text: String) {
        guard !AppModel.shared.isRecording else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.window.sharingType = .none
        NSApp.activate()
        alert.runModal()
    }
}

// MARK: - Settings window (AgentCut > Settings…, ⌘,)

struct SettingsView: View {
    @ObservedObject private var updates = UpdateChecker.shared

    private var statusText: String {
        switch updates.status {
        case .idle:
            if let d = updates.lastChecked { return "Last checked \(d.formatted(date: .abbreviated, time: .shortened))" }
            return ""
        case .checking: return "Checking…"
        case .upToDate: return "AgentCut is up to date."
        case .available(let v): return "AgentCut \(v) is available."
        case .failed(let e): return e
        }
    }

    var body: some View {
        Form {
            Section("Updates") {
                LabeledContent("Version", value: updates.currentVersion)
                Toggle("Automatically check for updates", isOn: $updates.autoCheck)
                HStack {
                    Button("Check for Updates") { Task { await updates.check() } }
                        .disabled(updates.status == .checking)
                    if updates.status == .checking { ProgressView().controlSize(.small) }
                    Text(statusText).foregroundStyle(.secondary)
                }
                if case .available(let v) = updates.status {
                    HStack {
                        Button("Download AgentCut \(v)") { updates.download() }
                            .buttonStyle(.borderedProminent)
                        Button("Release Notes") { updates.openReleaseNotes() }
                    }
                }
                Text("AgentCut asks GitHub for the latest release once a day. Nothing else is sent, and nothing installs without you.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
