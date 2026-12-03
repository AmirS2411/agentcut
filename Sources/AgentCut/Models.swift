import Foundation
import CoreGraphics

// MARK: - Errors

enum AgentCutError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

// MARK: - Event log

/// Normalized point inside the captured area. Origin top-left, 0...1 on both axes.
struct NPoint: Codable, Hashable {
    var x: Double
    var y: Double
}

enum EventKind: String, Codable {
    case click, rightClick, key, shortcut, scroll, marker, zoom
}

struct InputEvent: Codable {
    var t: Double
    var kind: EventKind
    var point: NPoint? = nil
    var label: String? = nil
    var scale: Double? = nil
    var duration: Double? = nil
}

struct CursorSample: Codable {
    var t: Double
    var p: NPoint
}

struct EventLog: Codable {
    var events: [InputEvent] = []
    var cursor: [CursorSample] = []
}

struct Step: Codable, Identifiable {
    var id: Int
    var t: Double
    var title: String
    var detail: String? = nil
    var point: NPoint? = nil
    var screenshot: String? = nil
    var origin: String = "auto"   // auto | agent | user
}

// MARK: - Sources

enum SourceKind: String, Codable, CaseIterable, Identifiable {
    case display, window, app, region, iphone
    var id: String { rawValue }
    var label: String {
        switch self {
        case .display: return "Full Screen"
        case .window: return "Window"
        case .app: return "App"
        case .region: return "Region"
        case .iphone: return "iPhone / iPad"
        }
    }
}

struct SourceSpec: Codable {
    var kind: SourceKind
    /// display id, window id (or window/app name), bundle id, or device unique id
    var id: String? = nil
    /// region in global points [x, y, w, h], top-left origin
    var rect: [Double]? = nil
}

struct SourceInfo: Codable, Identifiable, Hashable {
    var kind: SourceKind
    var id: String
    var name: String
    var detail: String
    var width: Int
    var height: Int
}

enum RecordMode: String, Codable, CaseIterable, Identifiable {
    case video, steps, both
    var id: String { rawValue }
    var label: String {
        switch self {
        case .video: return "Video"
        case .steps: return "Step-by-step guide"
        case .both: return "Video + guide"
        }
    }
}

// MARK: - Project

struct ProjectMeta: Codable, Identifiable {
    var id: String
    var title: String
    var createdAt: Date
    var source: SourceSpec
    var sourceDescription: String = ""
    var mode: RecordMode
    var template: String
    var systemAudio: Bool = false
    var microphone: Bool = false
    var duration: Double = 0
    var captureWidth: Double = 0
    var captureHeight: Double = 0
    var isMobile: Bool = false
    var renders: [String] = []
    var guideMarkdown: String? = nil
    var guideHTML: String? = nil
    /// Page URL when a browser was recorded (shown in the browser mockup's address bar).
    var url: String? = nil
    /// Popups AgentCut closed in the recorded browser ("consent: reject all").
    var popupsDismissed: [String]? = nil
}

enum ProjectStore {
    static let defaultRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Movies/AgentCut", isDirectory: true)

    /// Recordings folder: user setting "recordingsFolder" (Record screen > Save to), else ~/Movies/AgentCut.
    static var root: URL {
        let custom = UserDefaults.standard.string(forKey: "recordingsFolder")?.trimmingCharacters(in: .whitespaces)
        let u = (custom?.isEmpty == false)
            ? URL(fileURLWithPath: (custom! as NSString).expandingTildeInPath, isDirectory: true)
            : defaultRoot
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static var support: URL {
        let u = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentCut", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// A project id is a single folder name inside the recordings root: no separators, no "." or "..".
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 120 && !id.hasPrefix(".")
            && !id.contains(where: { $0 == "/" || $0 == "\\" || $0 == ":" || $0 == "\0" })
    }

    static func dir(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    static func rawVideo(_ id: String) -> URL { dir(id).appendingPathComponent("raw.mov") }
    static func file(_ id: String, _ name: String) -> URL { dir(id).appendingPathComponent(name) }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func save<T: Encodable>(_ value: T, _ id: String, _ name: String) throws {
        try FileManager.default.createDirectory(at: dir(id), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: file(id, name), options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, _ id: String, _ name: String) throws -> T {
        try decoder.decode(T.self, from: Data(contentsOf: file(id, name)))
    }

    static func newID(title: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let slug = title.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { acc, c in
                if c == "-" && acc.hasSuffix("-") { return }
                acc.append(c)
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let short = String(slug.prefix(40))
        return short.isEmpty ? f.string(from: Date()) : "\(f.string(from: Date()))-\(short)"
    }

    static func list() -> [ProjectMeta] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return items.compactMap { url -> ProjectMeta? in
            guard let d = try? Data(contentsOf: url.appendingPathComponent("meta.json")) else { return nil }
            return try? decoder.decode(ProjectMeta.self, from: d)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }
}

// MARK: - Helpers

extension CGColor {
    static func hex(_ s: String, alpha: CGFloat = 1) -> CGColor {
        var str = s.trimmingCharacters(in: .whitespaces)
        if str.hasPrefix("#") { str.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: str).scanHexInt64(&v)
        let r = CGFloat((v >> 16) & 0xff) / 255
        let g = CGFloat((v >> 8) & 0xff) / 255
        let b = CGFloat(v & 0xff) / 255
        return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    var luminance: CGFloat {
        guard let c = converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let comps = c.components, comps.count >= 3 else { return 0.5 }
        return 0.2126 * comps[0] + 0.7152 * comps[1] + 0.0722 * comps[2]
    }
}

func formatDuration(_ s: Double) -> String {
    let total = Int(s.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}
