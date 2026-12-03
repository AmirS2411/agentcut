import SwiftUI
import AppKit

enum Pane: String, CaseIterable, Identifiable {
    case record = "Record", projects = "Recordings", templates = "Templates", agents = "AI Agents", updates = "Updates"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .record: return "record.circle"
        case .projects: return "film.stack"
        case .templates: return "rectangle.3.group"
        case .agents: return "sparkles"
        case .updates: return "arrow.down.circle"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State private var pane: Pane? = .record
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label(p.rawValue, systemImage: p.icon).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            .safeAreaInset(edge: .bottom) {
                // Version at the bottom of the sidebar; opens Updates.
                Button { pane = .updates } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AgentCut \(updates.currentVersion)").font(.caption).foregroundStyle(.secondary)
                        if case .available(let v) = updates.status {
                            Text("Update available: \(v)").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .help("Version and updates")
            }
        } detail: {
            switch pane ?? .record {
            case .record: RecordView()
            case .projects: ProjectsView()
            case .templates: TemplatesView()
            case .agents: AgentsView()
            case .updates: UpdatesView()
            }
        }
        .task {
            await model.refreshSources()
            model.refreshProjects()
        }
        .overlay(alignment: .bottom) {
            if let b = model.banner {
                Text(b)
                    .font(.callout)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(model.bannerIsError ? Color.red.opacity(0.9) : Color.black.opacity(0.8), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.bottom, 18)
                    .onTapGesture { model.banner = nil }
            }
        }
    }
}

// MARK: - Shared bits

struct SectionBox<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct TemplateCard: View {
    let template: Template
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                LinearGradient(colors: template.background.map { Color(cgColor: CGColor.hex($0)) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RoundedRectangle(cornerRadius: 4)
                    .fill(.white.opacity(0.92))
                    .aspectRatio(template.mockup == .iphone ? 0.5 : 1.6, contentMode: .fit)
                    .padding(template.mockup == .iphone ? 10 : 16)
            }
            .aspectRatio(template.aspect == .portrait ? 0.75 : 1.6, contentMode: .fit)
            .frame(maxHeight: 96)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(template.name).font(.subheadline.weight(.semibold))
            Text(template.summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            HStack(spacing: 6) {
                Tag(template.aspect.rawValue)
                Tag(template.mockup.label)
                if template.autoZoom { Tag("auto-zoom") }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
        .contentShape(Rectangle())
    }
}

struct Tag: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.secondary.opacity(0.15), in: Capsule())
    }
}

struct PermissionsRow: View {
    @State private var screen = Permissions.screen
    @State private var ax = Permissions.accessibility
    let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        if !screen || !ax {
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Permissions needed").font(.subheadline.weight(.semibold))
                    Text("Screen Recording captures video. Accessibility enables click labels, shortcut tracking and auto step names.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Already turned on in System Settings? macOS needs a relaunch after Screen Recording is granted, and an old entry from a previous version can block the new one: click Reset, turn AgentCut on again, then Relaunch.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if !screen {
                    Button("Screen Recording") {
                        Permissions.requestScreen()
                        Permissions.openPrivacy("Privacy_ScreenCapture")
                    }
                }
                if !ax {
                    Button("Accessibility") {
                        Permissions.requestAccessibility()
                        Permissions.openPrivacy("Privacy_Accessibility")
                    }
                }
                Button("Reset") {
                    Permissions.reset()
                    Permissions.openPrivacy(!screen ? "Privacy_ScreenCapture" : "Privacy_Accessibility")
                }
                .help("Remove AgentCut's old permission entries so macOS can grant this version")
                Button("Relaunch") { Permissions.relaunch() }
            }
            .padding(12)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .onReceive(timer) { _ in
                screen = Permissions.screen
                ax = Permissions.accessibility
            }
        }
    }
}

// MARK: - Record

struct RecordView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("recordingsFolder") private var recordingsFolder = ""
    @AppStorage("webContentOnly") private var webContentOnly = true
    @AppStorage("dismissPopups") private var dismissPopups = true

    private var filtered: [SourceInfo] { model.sources.filter { $0.kind == model.selKind } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("New recording").font(.largeTitle.weight(.bold))
                PermissionsRow()

                SectionBox(title: "1 · What to record") {
                    Picker("", selection: $model.selKind) {
                        ForEach([SourceKind.display, .window, .app, .iphone]) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    HStack {
                        Picker("Source", selection: $model.selSourceID) {
                            ForEach(filtered) { s in Text(s.detail.isEmpty ? s.name : "\(s.name)  ·  \(s.detail)").tag(s.id) }
                        }
                        Button { Task { await model.refreshSources() } } label: { Image(systemName: "arrow.clockwise") }
                            .help("Refresh sources")
                    }
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                    if model.selKind == .window || model.selKind == .app {
                        Toggle("Browsers: record only the web page (hide tabs and toolbar)", isOn: $webContentOnly)
                        Toggle("Browsers: close cookie banners and popups (needs Accessibility)", isOn: $dismissPopups)
                            .help("Rejects optional cookies, closes newsletter and app-install popups and browser bubbles such as Restore pages, before and during the take.")
                    }
                }

                SectionBox(title: "2 · Output") {
                    Picker("Mode", selection: $model.selMode) {
                        ForEach(RecordMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Title (intro card, browser bar and guide heading)", text: $model.title)
                        .textFieldStyle(.roundedBorder)
                }

                SectionBox(title: "3 · Template") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                        ForEach(model.templates) { t in
                            TemplateCard(template: t, selected: model.selTemplate == t.id)
                                .onTapGesture { model.selTemplate = t.id }
                        }
                    }
                }

                SectionBox(title: "4 · Audio and start") {
                    Toggle("Record system audio", isOn: $model.systemAudio)
                    Toggle("Record microphone", isOn: $model.microphone)
                    Toggle("3-second countdown", isOn: $model.useCountdown)
                    HStack {
                        Text("Save to")
                        TextField(ProjectStore.defaultRoot.path, text: $recordingsFolder)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { model.refreshProjects(); model.reloadTemplates() }
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.canCreateDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                recordingsFolder = url.path
                                model.refreshProjects()
                                model.reloadTemplates()
                            }
                        }
                        if !recordingsFolder.isEmpty {
                            Button("Default") { recordingsFolder = ""; model.refreshProjects(); model.reloadTemplates() }
                        }
                    }
                }

                HStack {
                    Text("Shortcuts: ⌃⌥⌘R start/stop · ⌃⌥⌘S add step").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.toggleRecording() } label: {
                        Label(model.isRecording ? "Stop Recording" : "Start Recording",
                              systemImage: model.isRecording ? "stop.fill" : "record.circle")
                            .frame(minWidth: 200)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                    .disabled(model.isFinishing || model.countdown > 0)
                }
            }
            .padding(28)
        }
        .onChange(of: model.selKind) { _, _ in
            model.selSourceID = filtered.first?.id ?? ""
        }
    }

    private var hint: String {
        switch model.selKind {
        case .display: return "Records the whole screen. AgentCut's own windows are hidden from the recording."
        case .window: return "Records one window, even when it moves or is covered. Pick the Simulator window to record iOS apps with clicks tracked."
        case .app: return "Records every window of one app on its display."
        case .iphone: return filtered.isEmpty
            ? "Connect an iPhone or iPad with a cable, unlock it and tap Trust, then refresh."
            : "Records the device screen over USB. Touches are not tracked, so add steps with ⌃⌥⌘S or via an agent."
        case .region: return "Regions are available through the API (rect in screen points)."
        }
    }
}

// MARK: - Recordings

struct ProjectsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: String?

    var body: some View {
        HSplitView {
            List(model.projects, selection: $selection) { p in
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title).font(.headline).lineLimit(1)
                    Text("\(p.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(formatDuration(p.duration)) · \(p.template)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
                .tag(p.id)
            }
            .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)

            Group {
                if let id = selection, let p = model.projects.first(where: { $0.id == id }) {
                    ProjectDetail(project: p).id(p.id)
                } else {
                    ContentUnavailableView("Select a recording", systemImage: "film",
                                           description: Text("Recordings are saved in ~/Movies/AgentCut"))
                }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            model.refreshProjects()
            if selection == nil { selection = model.projects.first?.id }
        }
    }
}

struct ProjectDetail: View {
    @EnvironmentObject var model: AppModel
    let project: ProjectMeta
    @State private var templateID = ""
    @State private var mockup = ""
    @State private var aspect = ""
    @State private var steps: [Step] = []

    private var dir: URL { ProjectStore.dir(project.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.title).font(.title.weight(.bold))
                    Text("\(project.sourceDescription) · \(formatDuration(project.duration)) · \(Int(project.captureWidth))×\(Int(project.captureHeight)) · \(steps.count) steps")
                        .foregroundStyle(.secondary)
                }

                SectionBox(title: "Render video") {
                    HStack {
                        Picker("Template", selection: $templateID) {
                            ForEach(model.templates) { Text($0.name).tag($0.id) }
                        }
                        Picker("Frame", selection: $mockup) {
                            Text("Template default").tag("")
                            ForEach(MockupKind.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                        Picker("Aspect", selection: $aspect) {
                            Text("Template default").tag("")
                            ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0.rawValue) }
                        }
                    }
                    HStack {
                        Button {
                            do {
                                try model.startRender(projectID: project.id, templateID: templateID,
                                                      mockup: MockupKind(rawValue: mockup),
                                                      aspect: AspectRatio(rawValue: aspect))
                            } catch { model.show(error.localizedDescription, error: true) }
                        } label: { Label("Render", systemImage: "wand.and.stars") }
                        .buttonStyle(.borderedProminent)
                        renderStatus
                    }
                }

                SectionBox(title: "Files") {
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent("meta.json")]) }
                        Button("Play raw recording") { NSWorkspace.shared.open(ProjectStore.rawVideo(project.id)) }
                        Button("Export guide") {
                            do {
                                let (_, html) = try model.exportGuide(projectID: project.id)
                                NSWorkspace.shared.open(html)
                            } catch { model.show(error.localizedDescription, error: true) }
                        }
                        if let g = project.guideHTML {
                            Button("Open guide") { NSWorkspace.shared.open(dir.appendingPathComponent(g)) }
                        }
                    }
                    ForEach(Array(project.renders.reversed()), id: \.self) { r in
                        HStack {
                            Image(systemName: "film")
                            Text((r as NSString).lastPathComponent).font(.callout.monospaced())
                            Spacer()
                            Button("Play") { NSWorkspace.shared.open(dir.appendingPathComponent(r)) }
                            Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent(r)]) }
                        }
                    }
                }

                if !steps.isEmpty {
                    SectionBox(title: "Steps") {
                        ForEach(steps) { s in
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(s.id)").font(.caption.weight(.bold)).frame(width: 22, height: 22)
                                    .background(Color.accentColor.opacity(0.2), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title)
                                    if let d = s.detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Text(formatDuration(s.t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(s.origin).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .onAppear {
            templateID = project.template
            steps = (try? ProjectStore.load([Step].self, project.id, "steps.json")) ?? []
        }
    }

    @ViewBuilder private var renderStatus: some View {
        switch model.renderState[project.id] {
        case .running(let p):
            ProgressView(value: p).frame(width: 180)
            Text("\(Int(p * 100))%").font(.caption.monospacedDigit())
        case .done(let url):
            Button("Play result") { NSWorkspace.shared.open(url) }
        case .failed(let msg):
            Text(msg).font(.caption).foregroundStyle(.red).lineLimit(2)
        case nil:
            EmptyView()
        }
    }
}

// MARK: - Templates

struct TemplatesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Templates").font(.largeTitle.weight(.bold))
                    Spacer()
                    Button("Reload") { model.reloadTemplates() }
                    Button("Open custom templates folder") { NSWorkspace.shared.open(TemplateLibrary.customFolder) }
                    Button("New from selected") { createCustom() }
                }
                Text("Custom templates are JSON files. Set \"base\" to a built-in id and override any field (accent, background, mockup, aspect, zoomScale, captions…).")
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14)], spacing: 14) {
                    ForEach(model.templates) { t in
                        TemplateCard(template: t, selected: model.selTemplate == t.id)
                            .onTapGesture { model.selTemplate = t.id }
                    }
                }
            }
            .padding(28)
        }
    }

    private func createCustom() {
        let base = model.template(model.selTemplate)
        let id = "\(base.id)-custom-\(Int(Date().timeIntervalSince1970) % 10000)"
        let json: [String: Any] = ["base": base.id, "id": id, "name": "\(base.name) (Custom)", "accent": base.accent,
                                   "background": base.background, "zoomScale": base.zoomScale]
        let url = TemplateLibrary.customFolder.appendingPathComponent("\(id).json")
        if let d = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: url)
            model.reloadTemplates()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

// MARK: - AI agents

struct AgentsView: View {
    @ObservedObject private var gate = ClientGate.shared

    private var mcpPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agentcut-mcp").path
    }

    private var desktopConfig: String {
        """
        {
          "mcpServers": {
            "agentcut": {
              "command": "\(mcpPath)"
            }
          }
        }
        """
    }

    private var claudeCodeCommand: String { "claude mcp add agentcut -s user -- \"\(mcpPath)\"" }

    private var curlExample: String {
        """
        TOKEN=$(cat "\(APIToken.url.path)")
        curl -s -H "X-AgentCut-Token: $TOKEN" http://127.0.0.1:\(ControlServer.port)/status
        curl -s -H "X-AgentCut-Token: $TOKEN" -d '{"source":{"kind":"window","id":"Google Chrome"},"template":"onboarding","title":"Create an account"}' http://127.0.0.1:\(ControlServer.port)/record/start
        """
    }

    private var approvedPrograms: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Approved programs").font(.headline).padding(.top, 8)
            Text("AgentCut asks once before a new program can use the agent API, because approved programs can record your screen, audio and microphone through AgentCut.")
                .font(.callout).foregroundStyle(.secondary)
            if gate.clients.isEmpty {
                Text("None yet.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(gate.clients) { c in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name)
                        Text(c.displayKey).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Remove") { gate.remove(c.key) }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("AI Agents").font(.largeTitle.weight(.bold))
                Text("AgentCut ships an MCP server so Claude (Desktop, Code, Cowork) and other agents can list sources, start and stop recordings, add narrated steps, focus the camera, render with templates and export guides.")
                    .foregroundStyle(.secondary)
                CodeBox(title: "Claude Code", code: claudeCodeCommand)
                CodeBox(title: "Claude Desktop (claude_desktop_config.json)", code: desktopConfig)
                CodeBox(title: "Local HTTP API", code: curlExample)
                Text("Typical agent flow: agentcut_list_sources → agentcut_ask_options (the Record screen's choices, asked as questions in Claude) → agentcut_start_recording → (agent works, calling agentcut_add_step before each action) → agentcut_stop_recording → agentcut_render.")
                    .font(.callout)
                Text("Browser tasks: let the agent drive a Playwright browser (Playwright MCP) rather than the Claude in Chrome extension, which draws its own indicators and permission popups on the page and ends up in the video. AgentCut closes cookie banners, promo popups and browser bubbles by itself before and during the take (agentcut_dismiss_popups runs it on demand).")
                    .font(.callout).foregroundStyle(.secondary)
                approvedPrograms
            }
            .padding(28)
        }
    }
}

struct CodeBox: View {
    let title: String
    let code: String
    var body: some View {
        SectionBox(title: title) {
            HStack(alignment: .top) {
                Text(code).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .help("Copy")
            }
        }
    }
}
