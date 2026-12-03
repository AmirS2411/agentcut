import SwiftUI
import AppKit

/// Main window > Updates: this version, what is new in it, and the latest release on GitHub.
struct UpdatesView: View {
    @ObservedObject private var updates = UpdateChecker.shared

    private var availableVersion: String? {
        if case .available(let v) = updates.status { return v }
        return nil
    }

    private var statusLine: String {
        switch updates.status {
        case .idle:
            if let d = updates.lastChecked { return "Last checked \(d.formatted(date: .abbreviated, time: .shortened))." }
            return "Not checked yet."
        case .checking: return "Checking GitHub for a new version…"
        case .upToDate: return "You have the latest version."
        case .available(let v): return "AgentCut \(v) is available."
        case .failed(let e): return "Could not check: \(e)"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Updates").font(.largeTitle.weight(.bold))

                SectionBox(title: "This Mac") {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("AgentCut \(updates.currentVersion)").font(.title2.weight(.semibold))
                        if availableVersion == nil, updates.status == .upToDate {
                            Text("Up to date").font(.callout).foregroundStyle(.green)
                        }
                    }
                    Text(statusLine).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        if let v = availableVersion {
                            Button("Download AgentCut \(v)") { updates.download() }
                                .buttonStyle(.borderedProminent)
                        }
                        Button("Check Now") { Task { await updates.check() } }
                            .disabled(updates.status == .checking)
                        if updates.status == .checking { ProgressView().controlSize(.small) }
                        Spacer()
                        Button("All Releases") { NSWorkspace.shared.open(UpdateChecker.releasesPage) }
                    }
                    Toggle("Check for updates automatically (once a day)", isOn: $updates.autoCheck)
                    Text("To update, download the new version and drag it to Applications to replace this one. Your recordings, templates and permissions are kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let v = availableVersion {
                    SectionBox(title: "New in \(v)") {
                        if let notes = updates.latest?.notes, !notes.isEmpty {
                            NotesText(markdown: notes)
                        } else {
                            Text("See the release notes on GitHub.").foregroundStyle(.secondary)
                        }
                        Button("Release Notes") { updates.openReleaseNotes() }
                    }
                }

                let current = Changelog.section(updates.currentVersion, in: Changelog.bundled)
                SectionBox(title: "What's new in \(updates.currentVersion)") {
                    if current.isEmpty {
                        Text("No notes for this build.").foregroundStyle(.secondary)
                    } else {
                        NotesText(markdown: current)
                    }
                }

                Text("AgentCut only asks api.github.com for the list of releases. Nothing else is sent, and nothing installs without you.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .task {
            if updates.status == .idle { await updates.check() }
        }
    }
}

/// Renders the small Markdown subset used in CHANGELOG.md: ### headings, "- " bullets, inline bold/code/links.
struct NotesText: View {
    let markdown: String

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("### ") {
                    Text(String(line.dropFirst(4))).font(.headline).padding(.top, 4)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        Text(inline(String(line.dropFirst(2)))).fixedSize(horizontal: false, vertical: true)
                    }
                } else if !line.isEmpty {
                    Text(inline(line)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }
}
