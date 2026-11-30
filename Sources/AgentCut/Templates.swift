import Foundation

enum MockupKind: String, Codable, CaseIterable, Identifiable {
    case none, window, browser, laptop, iphone, ipad
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "No frame"
        case .window: return "Desktop window"
        case .browser: return "Browser"
        case .laptop: return "Laptop"
        case .iphone: return "Phone"
        case .ipad: return "Tablet"
        }
    }
}

enum AspectRatio: String, Codable, CaseIterable, Identifiable {
    case landscape = "16:9"
    case portrait = "9:16"
    case square = "1:1"
    case classic = "4:3"
    case source = "source"
    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self).lowercased()
        switch s {
        case "16:9", "landscape", "horizontal", "wide": self = .landscape
        case "9:16", "portrait", "vertical", "story", "reel": self = .portrait
        case "1:1", "square": self = .square
        case "4:3", "classic": self = .classic
        default: self = .source
        }
    }
}

struct Template: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var useCase: String
    var summary: String
    var aspect: AspectRatio
    var mockup: MockupKind
    var background: [String]
    var backgroundAngle: Double
    var padding: Double          // fraction of min(canvas w, h)
    var cornerRadius: Double     // px at 1080p
    var shadow: Bool
    var fill: Bool               // aspect-fill content (crop) instead of fit
    var autoZoom: Bool
    var zoomScale: Double
    var followCursor: Bool
    var clickEffects: Bool
    var captions: Bool
    var stepNumbers: Bool
    var keystrokeOverlay: Bool
    var introCard: Bool
    var accent: String
    var exportGuide: Bool
    var fps: Double
}

enum TemplateLibrary {
    static let builtIn: [Template] = [
        Template(id: "onboarding", name: "Onboarding", useCase: "Onboarding",
                 summary: "Welcome flows and first-run walkthroughs. Browser frame, numbered captions, intro card.",
                 aspect: .landscape, mockup: .browser, background: ["#4F7CFF", "#7B5CFF"], backgroundAngle: 135,
                 padding: 0.07, cornerRadius: 14, shadow: true, fill: false, autoZoom: true, zoomScale: 1.55,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: false,
                 introCard: true, accent: "#FFD24D", exportGuide: true, fps: 60),
        Template(id: "training", name: "Training", useCase: "Training",
                 summary: "Internal training and SOPs. Desktop window frame, captions, shortcut overlay.",
                 aspect: .landscape, mockup: .window, background: ["#0F172A", "#1E3A5F"], backgroundAngle: 160,
                 padding: 0.06, cornerRadius: 12, shadow: true, fill: false, autoZoom: true, zoomScale: 1.7,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: true,
                 introCard: true, accent: "#38BDF8", exportGuide: true, fps: 60),
        Template(id: "troubleshooting", name: "Troubleshooting", useCase: "Troubleshooting",
                 summary: "Support fixes and how-to-resolve videos. Tight zoom, shortcut overlay, guide export.",
                 aspect: .landscape, mockup: .none, background: ["#1F2937", "#111827"], backgroundAngle: 180,
                 padding: 0.04, cornerRadius: 10, shadow: true, fill: false, autoZoom: true, zoomScale: 1.85,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: true,
                 introCard: false, accent: "#F97316", exportGuide: true, fps: 60),
        Template(id: "feature-demo", name: "Feature Demo", useCase: "Marketing",
                 summary: "Product launches and feature highlights. Vibrant gradient, smooth zoom, no captions.",
                 aspect: .landscape, mockup: .browser, background: ["#FF7A59", "#FF3D7F", "#7B2FF7"], backgroundAngle: 120,
                 padding: 0.08, cornerRadius: 16, shadow: true, fill: false, autoZoom: true, zoomScale: 1.6,
                 followCursor: true, clickEffects: true, captions: false, stepNumbers: false, keystrokeOverlay: false,
                 introCard: true, accent: "#FFFFFF", exportGuide: false, fps: 60),
        Template(id: "laptop-showcase", name: "Laptop Showcase", useCase: "Marketing",
                 summary: "Desktop app or website inside a laptop frame on a soft background.",
                 aspect: .landscape, mockup: .laptop, background: ["#F5F7FA", "#DDE3EC"], backgroundAngle: 180,
                 padding: 0.07, cornerRadius: 4, shadow: true, fill: false, autoZoom: true, zoomScale: 1.6,
                 followCursor: true, clickEffects: true, captions: false, stepNumbers: false, keystrokeOverlay: false,
                 introCard: false, accent: "#2563EB", exportGuide: false, fps: 60),
        Template(id: "bug-report", name: "Bug Report", useCase: "QA / Bug report",
                 summary: "Raw, unzoomed capture at source size with clicks, keys and a step log for engineers.",
                 aspect: .source, mockup: .none, background: ["#111111"], backgroundAngle: 0,
                 padding: 0, cornerRadius: 0, shadow: false, fill: false, autoZoom: false, zoomScale: 1.0,
                 followCursor: false, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: true,
                 introCard: false, accent: "#EF4444", exportGuide: true, fps: 30),
        Template(id: "mobile-app", name: "Mobile App", useCase: "Mobile",
                 summary: "Vertical phone frame for app walkthroughs (Simulator window or a connected iPhone).",
                 aspect: .portrait, mockup: .iphone, background: ["#E0EAFC", "#CFDEF3"], backgroundAngle: 180,
                 padding: 0.07, cornerRadius: 0, shadow: true, fill: true, autoZoom: true, zoomScale: 1.5,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: false,
                 introCard: false, accent: "#2563EB", exportGuide: true, fps: 60),
        Template(id: "mobile-showcase", name: "Mobile Showcase", useCase: "Mobile",
                 summary: "Phone frame centered on a wide gradient for websites, decks and YouTube.",
                 aspect: .landscape, mockup: .iphone, background: ["#141E30", "#243B55"], backgroundAngle: 135,
                 padding: 0.06, cornerRadius: 0, shadow: true, fill: true, autoZoom: true, zoomScale: 1.4,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: false,
                 introCard: true, accent: "#60A5FA", exportGuide: false, fps: 60),
        Template(id: "social-vertical", name: "Social Vertical", useCase: "Social",
                 summary: "Turns a desktop recording into a 9:16 reel that pans and zooms with the cursor.",
                 aspect: .portrait, mockup: .none, background: ["#000000"], backgroundAngle: 0,
                 padding: 0, cornerRadius: 0, shadow: false, fill: true, autoZoom: true, zoomScale: 1.5,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: false, keystrokeOverlay: false,
                 introCard: true, accent: "#FACC15", exportGuide: false, fps: 60),
        Template(id: "square-tutorial", name: "Square Tutorial", useCase: "Social",
                 summary: "1:1 tutorial for LinkedIn and feeds with captions.",
                 aspect: .square, mockup: .window, background: ["#0EA5E9", "#6366F1"], backgroundAngle: 135,
                 padding: 0.06, cornerRadius: 12, shadow: true, fill: false, autoZoom: true, zoomScale: 1.6,
                 followCursor: true, clickEffects: true, captions: true, stepNumbers: true, keystrokeOverlay: false,
                 introCard: true, accent: "#FDE047", exportGuide: false, fps: 60),
    ]

    static var customFolder: URL {
        let u = ProjectStore.support.appendingPathComponent("Templates", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Custom templates are JSON files in ~/Library/Application Support/AgentCut/Templates.
    /// They may set "base" to a built-in id and override only the fields they need.
    static func all() -> [Template] {
        var out = builtIn
        let fm = FileManager.default
        // Custom templates live in Application Support and in <recordings folder>/Templates.
        let folders = [customFolder, ProjectStore.root.appendingPathComponent("Templates", isDirectory: true)]
        let files = folders.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        let enc = JSONEncoder()
        let dec = JSONDecoder()
        for f in files where f.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: f),
                  let overrides = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let baseID = overrides["base"] as? String ?? "onboarding"
            let base = builtIn.first { $0.id == baseID } ?? builtIn[0]
            guard let baseData = try? enc.encode(base),
                  var dict = (try? JSONSerialization.jsonObject(with: baseData)) as? [String: Any] else { continue }
            for (k, v) in overrides where k != "base" { dict[k] = v }
            if overrides["id"] == nil { dict["id"] = f.deletingPathExtension().lastPathComponent }
            guard let merged = try? JSONSerialization.data(withJSONObject: dict),
                  let tpl = try? dec.decode(Template.self, from: merged) else { continue }
            out.removeAll { $0.id == tpl.id }
            out.append(tpl)
        }
        return out
    }
}
