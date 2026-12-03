import Foundation
import AppKit
import AVFoundation
import SwiftUI

// MARK: - API request payloads (snake_case on the wire)

struct StartRequest: Codable {
    var source: SourceSpec?
    var template: String?
    var mode: RecordMode?
    var title: String?
    var systemAudio: Bool?
    var microphone: Bool?
    var autoRender: Bool?
    var countdown: Int?
    /// Close cookie banners, promo modals and browser bubbles in the recorded browser. Default true.
    var dismissPopups: Bool?
    /// Answer for cookie banners: "reject" (default, most private) or "accept".
    var cookies: PopupCleaner.CookieChoice?
}

enum RenderState {
    case running(Double)
    case done(URL)
    case failed(String)
}

// MARK: - Recording session

@MainActor
final class RecordingSession {
    var meta: ProjectMeta
    let template: Template
    let autoRender: Bool
    private var screen: ScreenRecorder?
    private var device: DeviceRecorder?
    private var tracker: InputTracker?
    private var t0: Double = 0
    private var agentEvents: [InputEvent] = []
    private var agentSteps: [Step] = []
    var dismissPopups = true
    var cookieChoice: PopupCleaner.CookieChoice = .reject
    private let popups = PopupWatcher()

    init(meta: ProjectMeta, template: Template, autoRender: Bool) {
        self.meta = meta
        self.template = template
        self.autoRender = autoRender
    }

    var stepCount: Int { (tracker?.stepCount ?? 0) + agentSteps.count }
    var cursorPoint: NPoint? { tracker?.cursorPoint }

    func start() async throws {
        let raw = ProjectStore.rawVideo(meta.id)
        try FileManager.default.createDirectory(at: ProjectStore.dir(meta.id), withIntermediateDirectories: true)
        if meta.source.kind == .iphone {
            let dev = try DeviceScreens.device(id: meta.source.id)
            meta.sourceDescription = dev.localizedName
            meta.isMobile = true
            let r = DeviceRecorder()
            try r.start(device: dev, url: raw)
            device = r
            t0 = CACurrentMediaTime()
        } else {
            var target = try await SourceResolver.resolve(meta.source)
            if dismissPopups {
                // Clean the page before the first frame. Closing a browser bar resizes the web area, so resolve again.
                await popups.prepare(pid: target.appPID, windowFrame: target.windowFrame, cookies: cookieChoice)
                if popups.dismissed.contains(where: { $0.kind == "browser" }) {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    target = try await SourceResolver.resolve(meta.source)
                }
            }
            meta.sourceDescription = target.description
            meta.isMobile = target.isMobile
            meta.captureWidth = target.pixelSize.width
            meta.captureHeight = target.pixelSize.height
            meta.url = target.pageURL
            let r = ScreenRecorder()
            try await r.start(target: target, url: raw, systemAudio: meta.systemAudio, microphone: meta.microphone)
            screen = r
            let tr = InputTracker(captureRect: target.captureRect, wantsSteps: true)
            tr.start()
            tracker = tr
            t0 = r.startedAt ?? CACurrentMediaTime()
            if dismissPopups { popups.start(pid: target.appPID, windowFrame: target.windowFrame, cookies: cookieChoice) }
        }
        try ProjectStore.save(meta, meta.id, "meta.json")
    }

    func addStep(title: String, detail: String?, point: NPoint?) -> Int {
        let now = CACurrentMediaTime()
        agentSteps.append(Step(id: 0, t: now, title: title, detail: detail, point: point, origin: "agent"))
        if let p = point { agentEvents.append(InputEvent(t: now, kind: .click, point: p)) }
        return stepCount
    }

    func addMarker(_ label: String) {
        agentEvents.append(InputEvent(t: CACurrentMediaTime(), kind: .marker, label: label))
    }

    func addFocus(point: NPoint, scale: Double, duration: Double) {
        agentEvents.append(InputEvent(t: CACurrentMediaTime(), kind: .zoom, point: point, scale: scale, duration: duration))
    }

    func stop() async throws -> (ProjectMeta, [Step]) {
        popups.stop()
        let closed = popups.dismissed.map { "\($0.kind): \($0.button)" }
        if !closed.isEmpty { meta.popupsDismissed = closed }
        tracker?.stop()
        if let s = screen {
            try await s.stop()
            t0 = s.startedAt ?? t0
        }
        if let d = device {
            await d.stop()
            t0 = d.startedAt ?? t0
        }
        try? await Task.sleep(nanoseconds: 350_000_000)   // let pending accessibility lookups land

        var (log, autoSteps) = tracker?.finalize(t0: t0) ?? (EventLog(), [])
        log.events += agentEvents.map { var e = $0; e.t -= t0; return e }.filter { $0.t >= 0 }
        log.events.sort { $0.t < $1.t }

        // Agent steps win over auto steps that land within a second (agent knows intent).
        let agent = agentSteps.map { var s = $0; s.t = max(0, s.t - t0); return s }
        var merged = agent
        for a in autoSteps {
            if let i = merged.firstIndex(where: { $0.origin == "agent" && abs($0.t - a.t) < 1.0 }) {
                if merged[i].point == nil { merged[i].point = a.point }
            } else {
                merged.append(a)
            }
        }
        merged.sort { $0.t < $1.t }
        for i in merged.indices { merged[i].id = i + 1 }

        let asset = AVURLAsset(url: ProjectStore.rawVideo(meta.id))
        meta.duration = (try? await asset.load(.duration).seconds) ?? 0
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize) {
            meta.captureWidth = size.width
            meta.captureHeight = size.height
        }
        merged = await StepShots.extract(id: meta.id, steps: merged, accent: template.accent)

        try ProjectStore.save(log, meta.id, "events.json")
        try ProjectStore.save(merged, meta.id, "steps.json")
        if meta.mode != .video || template.exportGuide, !merged.isEmpty {
            let (md, html) = try GuideExporter.export(meta: meta, steps: merged)
            meta.guideMarkdown = md.lastPathComponent
            meta.guideHTML = html.lastPathComponent
        }
        try ProjectStore.save(meta, meta.id, "meta.json")
        return (meta, merged)
    }
}

// MARK: - App model

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var sources: [SourceInfo] = []
    @Published var projects: [ProjectMeta] = []
    @Published var templates: [Template] = TemplateLibrary.all()
    @Published var isRecording = false
    @Published var isFinishing = false
    @Published var countdown = 0
    @Published var elapsed: Double = 0
    @Published var liveSteps = 0
    @Published var currentTitle = ""
    @Published var renderState: [String: RenderState] = [:]
    @Published var banner: String?
    @Published var bannerIsError = false

    // Record screen selections
    @Published var selKind: SourceKind = .display
    @Published var selSourceID = ""
    @Published var selTemplate = "onboarding"
    @Published var selMode: RecordMode = .both
    @Published var title = ""
    @Published var systemAudio = false
    @Published var microphone = false
    @Published var useCountdown = true

    private var session: RecordingSession?
    private var startDate: Date?
    private var tick: Timer?
    let renderer = Renderer()

    var currentProjectID: String? { session?.meta.id }

    func show(_ message: String, error: Bool = false) {
        banner = message
        bannerIsError = error
        let m = message
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.banner == m { self.banner = nil }
        }
    }

    func refreshSources() async {
        do {
            sources = try await SourceResolver.list()
            if !sources.contains(where: { $0.kind == selKind && $0.id == selSourceID }) {
                selSourceID = sources.first { $0.kind == selKind }?.id ?? ""
            }
        } catch {
            show("Could not list sources: \(error.localizedDescription). Check Screen Recording permission.", error: true)
        }
    }

    func refreshProjects() { projects = ProjectStore.list() }
    func reloadTemplates() { templates = TemplateLibrary.all() }

    func template(_ id: String?) -> Template {
        templates.first { $0.id == id } ?? templates.first { $0.id == selTemplate } ?? TemplateLibrary.builtIn[0]
    }

    func project(_ id: String) -> ProjectMeta? {
        projects.first { $0.id == id } ?? (try? ProjectStore.load(ProjectMeta.self, id, "meta.json"))
    }

    // MARK: Recording

    func start(_ r: StartRequest) async throws -> ProjectMeta {
        guard session == nil, countdown == 0 else { throw AgentCutError.message("Already recording") }
        let spec = r.source ?? SourceSpec(kind: .display)
        if spec.kind != .iphone && !Permissions.screen {
            Permissions.requestScreen()
            throw AgentCutError.message("Screen Recording permission is required. Enable AgentCut in System Settings > Privacy & Security > Screen & System Audio Recording, then relaunch AgentCut.")
        }
        // Accessibility is optional (click labels). Never prompt on start: the system dialog would land in the recording.

        let tpl = template(r.template)
        let df = DateFormatter(); df.dateFormat = "MMM d, HH:mm"
        let name = (r.title?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? "Recording \(df.string(from: Date()))"
        let meta = ProjectMeta(id: ProjectStore.newID(title: name), title: name, createdAt: Date(), source: spec,
                               mode: r.mode ?? .both, template: tpl.id,
                               systemAudio: r.systemAudio ?? false, microphone: r.microphone ?? false)

        let cd = max(0, min(10, r.countdown ?? 0))
        if cd > 0 {
            for i in stride(from: cd, to: 0, by: -1) {
                countdown = i
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            countdown = 0
        }

        let s = RecordingSession(meta: meta, template: tpl, autoRender: r.autoRender ?? true)
        s.dismissPopups = r.dismissPopups ?? true
        s.cookieChoice = r.cookies ?? .reject
        try await s.start()
        session = s
        currentTitle = s.meta.title
        isRecording = true
        elapsed = 0
        liveSteps = 0
        startDate = Date()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                let m = AppModel.shared
                m.elapsed = Date().timeIntervalSince(m.startDate ?? Date())
                m.liveSteps = m.session?.stepCount ?? 0
            }
        }
        return s.meta
    }

    func stop() async throws -> (ProjectMeta, [Step]) {
        guard let s = session else { throw AgentCutError.message("Not recording") }
        isFinishing = true
        defer { isFinishing = false }
        tick?.invalidate()
        tick = nil
        let result: (ProjectMeta, [Step])
        do {
            result = try await s.stop()
        } catch {
            session = nil
            isRecording = false
            throw error
        }
        session = nil
        isRecording = false
        refreshProjects()
        if s.autoRender && result.0.mode != .steps {
            try? startRender(projectID: result.0.id, templateID: nil, mockup: nil, aspect: nil)
        }
        show("Saved \u{201C}\(result.0.title)\u{201D} with \(result.1.count) steps")
        return result
    }

    func addStep(title: String, detail: String?, point: NPoint?) throws -> Int {
        guard let s = session else { throw AgentCutError.message("Not recording") }
        let n = s.addStep(title: title, detail: detail, point: point)
        liveSteps = n
        return n
    }

    func addMarker(_ label: String) throws {
        guard let s = session else { throw AgentCutError.message("Not recording") }
        s.addMarker(label)
    }

    func addFocus(point: NPoint, scale: Double, duration: Double) throws {
        guard let s = session else { throw AgentCutError.message("Not recording") }
        s.addFocus(point: point, scale: scale, duration: duration)
    }

    /// Menu bar / hotkey / button entry point.
    func toggleRecording() {
        if isRecording {
            Task {
                do { _ = try await stop() } catch { show(error.localizedDescription, error: true) }
            }
            return
        }
        guard countdown == 0, !isFinishing else { return }
        var spec = SourceSpec(kind: selKind, id: selSourceID.isEmpty ? nil : selSourceID)
        if selKind == .region { spec.kind = .display }
        let req = StartRequest(source: spec, template: selTemplate, mode: selMode, title: title,
                               systemAudio: systemAudio, microphone: microphone, autoRender: true,
                               countdown: useCountdown ? 3 : 0)
        Task {
            do { _ = try await start(req) } catch { show(error.localizedDescription, error: true) }
        }
    }

    /// Hotkey: add a manual step describing whatever is under the cursor.
    func quickStep() {
        guard let s = session else { return }
        let g = InputTracker.globalTopLeft(NSEvent.mouseLocation)
        let point = s.cursorPoint
        DispatchQueue.global(qos: .userInitiated).async {
            let title = AXDescriber.describeClick(at: g, right: false)
            Task { @MainActor in
                _ = try? AppModel.shared.addStep(title: title, detail: nil, point: point)
            }
        }
    }

    // MARK: Rendering

    func startRender(projectID: String, templateID: String?, mockup: MockupKind?, aspect: AspectRatio?) throws {
        guard let meta = project(projectID) else { throw AgentCutError.message("Project \(projectID) not found") }
        if case .running = renderState[projectID] { return }
        let tpl = template(templateID ?? meta.template)
        let opts = RenderOptions(template: tpl, mockup: mockup, aspect: aspect)
        renderState[projectID] = .running(0)
        let renderer = self.renderer
        Task.detached(priority: .userInitiated) {
            do {
                let url = try await renderer.render(meta: meta, options: opts) { p in
                    Task { @MainActor in
                        if case .running = AppModel.shared.renderState[projectID] {
                            AppModel.shared.renderState[projectID] = .running(p)
                        }
                    }
                }
                await MainActor.run { AppModel.shared.renderFinished(projectID, url) }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run {
                    AppModel.shared.renderState[projectID] = .failed(msg)
                    AppModel.shared.show("Render failed: \(msg)", error: true)
                }
            }
        }
    }

    private func renderFinished(_ id: String, _ url: URL) {
        renderState[id] = .done(url)
        if var meta = project(id) {
            meta.renders.append("renders/\(url.lastPathComponent)")
            try? ProjectStore.save(meta, id, "meta.json")
        }
        refreshProjects()
        show("Rendered \(url.lastPathComponent)")
    }

    func exportGuide(projectID: String) throws -> (URL, URL) {
        guard var meta = project(projectID) else { throw AgentCutError.message("Project \(projectID) not found") }
        let steps = (try? ProjectStore.load([Step].self, projectID, "steps.json")) ?? []
        guard !steps.isEmpty else { throw AgentCutError.message("This recording has no steps") }
        let (md, html) = try GuideExporter.export(meta: meta, steps: steps)
        meta.guideMarkdown = md.lastPathComponent
        meta.guideHTML = html.lastPathComponent
        try ProjectStore.save(meta, projectID, "meta.json")
        refreshProjects()
        return (md, html)
    }
}
