import Foundation
import AppKit

private struct StepRequest: Codable { var title: String; var detail: String?; var x: Double?; var y: Double? }
private struct MarkerRequest: Codable { var label: String }
private struct FocusRequest: Codable { var x: Double; var y: Double; var scale: Double?; var duration: Double? }
private struct RenderRequest: Codable { var projectId: String; var template: String?; var mockup: MockupKind?; var aspect: AspectRatio?; var wait: Bool? }
private struct ProjectRequest: Codable { var projectId: String }
private struct PopupRequest: Codable { var app: String?; var cookies: PopupCleaner.CookieChoice? }

@MainActor
enum APIRouter {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func obj<T: Encodable>(_ v: T) -> Any {
        guard let d = try? encoder.encode(v), let o = try? JSONSerialization.jsonObject(with: d) else { return NSNull() }
        return o
    }

    static func body<T: Decodable>(_ req: HTTPRequest, _ t: T.Type) throws -> T {
        do {
            return try decoder.decode(T.self, from: req.body.isEmpty ? Data("{}".utf8) : req.body)
        } catch {
            throw AgentCutError.message("Invalid request body: \(error)")
        }
    }

    static func handle(_ req: HTTPRequest) async -> HTTPResponse {
        if req.path == "/health" { return .json(["ok": true, "app": "AgentCut", "version": appVersion]) }
        guard APIToken.matches(req.headers["x-agentcut-token"]) else {
            return .json(["error": "Missing or invalid X-AgentCut-Token header. The token is in \(APIToken.url.path)"], status: 401)
        }
        if let refusal = await ClientGate.shared.check(clientPort: req.clientPort) {
            return .json(["error": refusal], status: 403)
        }
        let m = AppModel.shared
        do {
            switch (req.method, req.path) {
            case ("GET", "/status"):
                return .json(status())

            case ("GET", "/sources"):
                await m.refreshSources()
                var list = m.sources
                if let k = req.query["kind"], let kind = SourceKind(rawValue: k) { list = list.filter { $0.kind == kind } }
                return .json(["sources": obj(list)])

            case ("GET", "/templates"):
                m.reloadTemplates()
                return .json([
                    "templates": obj(m.templates),
                    "mockups": MockupKind.allCases.map { $0.rawValue },
                    "aspects": AspectRatio.allCases.map { $0.rawValue },
                    "modes": RecordMode.allCases.map { $0.rawValue },
                ])

            case ("POST", "/record/start"):
                let r = try body(req, StartRequest.self)
                let meta = try await m.start(r)
                return .json(["status": "recording", "project": obj(meta), "folder": ProjectStore.dir(meta.id).path])

            case ("POST", "/record/stop"):
                let (meta, steps) = try await m.stop()
                return .json(projectJSON(meta, steps: steps))

            case ("POST", "/step"):
                let r = try body(req, StepRequest.self)
                let point = (r.x != nil && r.y != nil) ? NPoint(x: min(max(r.x!, 0), 1), y: min(max(r.y!, 0), 1)) : nil
                let n = try m.addStep(title: r.title, detail: r.detail, point: point)
                return .json(["ok": true, "step_count": n])

            case ("POST", "/marker"):
                let r = try body(req, MarkerRequest.self)
                try m.addMarker(r.label)
                return .json(["ok": true])

            case ("POST", "/focus"):
                let r = try body(req, FocusRequest.self)
                try m.addFocus(point: NPoint(x: min(max(r.x, 0), 1), y: min(max(r.y, 0), 1)),
                               scale: max(1, min(4, r.scale ?? 2)), duration: max(0.5, min(30, r.duration ?? 3)))
                return .json(["ok": true])

            case ("GET", "/projects"):
                m.refreshProjects()
                return .json(["projects": m.projects.prefix(50).map { projectSummary($0) }])

            case ("POST", "/render"):
                let r = try body(req, RenderRequest.self)
                try validID(r.projectId)
                try m.startRender(projectID: r.projectId, templateID: r.template, mockup: r.mockup, aspect: r.aspect)
                if r.wait ?? true {
                    let deadline = Date().addingTimeInterval(50)
                    while Date() < deadline {
                        if case .running = m.renderState[r.projectId] {
                            try? await Task.sleep(nanoseconds: 250_000_000)
                        } else { break }
                    }
                }
                return .json(renderJSON(r.projectId))

            case ("POST", "/guide"):
                let r = try body(req, ProjectRequest.self)
                try validID(r.projectId)
                let (md, html) = try m.exportGuide(projectID: r.projectId)
                return .json(["markdown": md.path, "html": html.path])

            case ("POST", "/popups/dismiss"):
                let r = try body(req, PopupRequest.self)
                guard Permissions.accessibility else {
                    return .json(["dismissed": [Any](), "accessibility": false,
                                  "note": "Accessibility permission is off, so AgentCut cannot close popups. Run the page_script in the browser instead, or grant Accessibility to AgentCut."])
                }
                let target = r.app.flatMap { PopupCleaner.app(named: $0) } ?? PopupCleaner.defaultBrowser()
                guard let app = target else {
                    return .json(["error": r.app.map { "App \($0) is not running" } ?? "No browser is running"], status: 404)
                }
                let pid = app.processIdentifier
                let cookies = r.cookies ?? .reject
                let done = await Task.detached { PopupCleaner.sweep(pid: pid, cookies: cookies, passes: 3) }.value
                return .json(["app": app.localizedName ?? app.bundleIdentifier ?? "", "accessibility": true,
                              "dismissed": obj(done)])

            case ("POST", "/permissions/request"):
                if !Permissions.screen { Permissions.requestScreen() }
                if !Permissions.accessibility { Permissions.requestAccessibility() }
                return .json(status())

            case ("POST", "/open"):
                let r = try body(req, ProjectRequest.self)
                try validID(r.projectId)
                guard m.project(r.projectId) != nil else { return .json(["error": "Project not found"], status: 404) }
                NSWorkspace.shared.open(ProjectStore.dir(r.projectId))
                return .json(["ok": true])

            default:
                if req.method == "GET", req.path.hasPrefix("/projects/") {
                    let id = String(req.path.dropFirst("/projects/".count))
                    guard ProjectStore.isValidID(id) else { return .json(["error": "Invalid project id"], status: 400) }
                    guard let meta = m.project(id) else { return .json(["error": "Project not found"], status: 404) }
                    let steps = (try? ProjectStore.load([Step].self, id, "steps.json")) ?? []
                    var j = projectJSON(meta, steps: steps)
                    j["render"] = renderJSON(id)
                    return .json(j)
                }
                return .json(["error": "Not found: \(req.method) \(req.path)"], status: 404)
            }
        } catch {
            return .json(["error": error.localizedDescription], status: 400)
        }
    }

    static func validID(_ id: String) throws {
        guard ProjectStore.isValidID(id) else { throw AgentCutError.message("Invalid project id") }
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static func status() -> [String: Any] {
        let m = AppModel.shared
        return [
            "app": "AgentCut",
            "version": appVersion,
            "recording": m.isRecording,
            "finishing": m.isFinishing,
            "project_id": m.currentProjectID ?? "",
            "title": m.isRecording ? m.currentTitle : "",
            "elapsed_seconds": (m.elapsed * 10).rounded() / 10,
            "steps": m.liveSteps,
            "permissions": ["screen_recording": Permissions.screen, "accessibility": Permissions.accessibility],
            "recordings_folder": ProjectStore.root.path,
        ]
    }

    static func projectSummary(_ p: ProjectMeta) -> [String: Any] {
        [
            "id": p.id, "title": p.title, "created_at": ISO8601DateFormatter().string(from: p.createdAt),
            "duration_seconds": (p.duration * 10).rounded() / 10, "template": p.template, "mode": p.mode.rawValue,
            "renders": p.renders.map { ProjectStore.dir(p.id).appendingPathComponent($0).path },
        ]
    }

    static func projectJSON(_ meta: ProjectMeta, steps: [Step]) -> [String: Any] {
        let dir = ProjectStore.dir(meta.id)
        var j: [String: Any] = [
            "project": obj(meta),
            "folder": dir.path,
            "raw_video": ProjectStore.rawVideo(meta.id).path,
            "steps": steps.map { s -> [String: Any] in
                var d: [String: Any] = ["number": s.id, "time": (s.t * 100).rounded() / 100, "title": s.title, "origin": s.origin]
                if let x = s.detail { d["detail"] = x }
                if let shot = s.screenshot { d["screenshot"] = dir.appendingPathComponent(shot).path }
                return d
            },
            "renders": meta.renders.map { dir.appendingPathComponent($0).path },
        ]
        if let g = meta.guideMarkdown { j["guide_markdown"] = dir.appendingPathComponent(g).path }
        if let g = meta.guideHTML { j["guide_html"] = dir.appendingPathComponent(g).path }
        if case .running = AppModel.shared.renderState[meta.id] { j["render"] = renderJSON(meta.id) }
        return j
    }

    static func renderJSON(_ id: String) -> [String: Any] {
        switch AppModel.shared.renderState[id] {
        case .running(let p): return ["status": "rendering", "progress": (p * 100).rounded() / 100]
        case .done(let url): return ["status": "done", "path": url.path]
        case .failed(let msg): return ["status": "failed", "error": msg]
        case nil: return ["status": "idle"]
        }
    }
}
