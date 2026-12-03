import Foundation
import AppKit
import ScreenCaptureKit
import AVFoundation
import CoreMediaIO

// MARK: - Capture target resolution

struct CaptureTarget {
    var filter: SCContentFilter
    var captureRect: CGRect      // global points, top-left origin
    var pixelSize: CGSize
    var sourceRect: CGRect?      // display-local points, for regions
    var description: String
    var isMobile: Bool
    var pageURL: String? = nil
    /// App process and window frame behind the capture, used to dismiss popups in it.
    var appPID: pid_t? = nil
    var windowFrame: CGRect? = nil
}

// MARK: - Browser web-content detection (Accessibility)

enum BrowserContent {
    static let browsers: Set<String> = ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
                                        "com.apple.Safari", "com.microsoft.edgemac", "company.thebrowser.Browser",
                                        "com.brave.Browser", "org.mozilla.firefox", "com.operasoftware.Opera",
                                        // Playwright's own browsers ("Chromium", "Google Chrome for Testing") and Vivaldi
                                        "org.chromium.Chromium", "com.google.chrome.for.testing", "com.vivaldi.Vivaldi"]

    static var enabled: Bool { UserDefaults.standard.object(forKey: "webContentOnly") as? Bool ?? true }

    private static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let pv = value(e, "AXPosition"), let sv = value(e, "AXSize"),
              CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(unsafeBitCast(pv, to: AXValue.self), .cgPoint, &p)
        AXValueGetValue(unsafeBitCast(sv, to: AXValue.self), .cgSize, &sz)
        return CGRect(origin: p, size: sz)
    }

    private static func elements(_ e: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let v = value(e, name), CFGetTypeID(v) == CFArrayGetTypeID() else { return [] }
        return (v as! [AnyObject]).compactMap { o in
            CFGetTypeID(o) == AXUIElementGetTypeID() ? unsafeBitCast(o, to: AXUIElement.self) : nil
        }
    }

    /// Frame (global points, top-left origin) and URL of the web page area inside a browser window.
    static func webArea(pid: pid_t, windowFrame: CGRect) -> (CGRect, String?)? {
        guard enabled, AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        for w in elements(app, "AXWindows") {
            guard let wf = frame(w), abs(wf.minX - windowFrame.minX) < 6, abs(wf.minY - windowFrame.minY) < 6 else { continue }
            var queue: [(AXUIElement, Int)] = [(w, 0)]
            var visited = 0
            while !queue.isEmpty && visited < 600 {
                let (e, d) = queue.removeFirst()
                visited += 1
                if AXDescriber.attr(e, "AXRole") == "AXWebArea", let f = frame(e), f.width > 200, f.height > 150 {
                    var url: String? = nil
                    if let u = value(e, "AXURL") {
                        url = (u as? URL)?.absoluteString ?? (u as? String)
                    }
                    return (f.intersection(wf), url)
                }
                if d < 12 { queue += elements(e, "AXChildren").map { ($0, d + 1) } }
            }
        }
        return nil
    }
}

@MainActor
enum SourceResolver {
    static let selfBundle = Bundle.main.bundleIdentifier ?? "com.amiros.agentcut"
    static let simulatorBundle = "com.apple.iphonesimulator"

    static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    }

    static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }

    static func scale(for displayID: CGDirectDisplayID) -> CGFloat {
        screen(for: displayID)?.backingScaleFactor ?? 2
    }

    static func usableWindows(_ c: SCShareableContent) -> [SCWindow] {
        c.windows.filter {
            $0.windowLayer == 0 && $0.isOnScreen &&
            $0.frame.width >= 200 && $0.frame.height >= 150 &&
            $0.owningApplication?.bundleIdentifier != selfBundle &&
            $0.owningApplication != nil
        }
    }

    static func list() async throws -> [SourceInfo] {
        var out: [SourceInfo] = []
        let c = try await content()
        let mainID = CGMainDisplayID()
        for d in c.displays.sorted(by: { ($0.displayID == mainID ? 0 : 1) < ($1.displayID == mainID ? 0 : 1) }) {
            let name = screen(for: d.displayID)?.localizedName ?? "Display \(d.displayID)"
            out.append(SourceInfo(kind: .display, id: String(d.displayID),
                                  name: d.displayID == mainID ? "\(name) (main)" : name,
                                  detail: "\(d.width)×\(d.height)", width: d.width, height: d.height))
        }
        let wins = usableWindows(c)
        for w in wins {
            let app = w.owningApplication?.applicationName ?? "App"
            let title = (w.title ?? "").isEmpty ? app : w.title!
            out.append(SourceInfo(kind: .window, id: String(w.windowID), name: title, detail: app,
                                  width: Int(w.frame.width), height: Int(w.frame.height)))
        }
        var seen = Set<String>()
        for w in wins {
            guard let a = w.owningApplication, !seen.contains(a.bundleIdentifier) else { continue }
            seen.insert(a.bundleIdentifier)
            out.append(SourceInfo(kind: .app, id: a.bundleIdentifier, name: a.applicationName,
                                  detail: a.bundleIdentifier, width: 0, height: 0))
        }
        for dev in DeviceScreens.devices() {
            out.append(SourceInfo(kind: .iphone, id: dev.uniqueID, name: dev.localizedName,
                                  detail: "USB device screen", width: 0, height: 0))
        }
        return out
    }

    static func display(containing p: CGPoint, in c: SCShareableContent) -> SCDisplay? {
        c.displays.first { CGDisplayBounds($0.displayID).contains(p) }
            ?? c.displays.first { $0.displayID == CGMainDisplayID() }
            ?? c.displays.first
    }

    static func resolve(_ spec: SourceSpec) async throws -> CaptureTarget {
        let c = try await content()
        let selfApps = c.applications.filter { $0.bundleIdentifier == selfBundle }

        switch spec.kind {
        case .display:
            let d: SCDisplay?
            if let id = spec.id, let n = UInt32(id) {
                d = c.displays.first { $0.displayID == n }
            } else {
                d = c.displays.first { $0.displayID == CGMainDisplayID() } ?? c.displays.first
            }
            guard let display = d else { throw AgentCutError.message("Display not found") }
            let rect = CGDisplayBounds(display.displayID)
            let s = scale(for: display.displayID)
            let filter = SCContentFilter(display: display, excludingApplications: selfApps, exceptingWindows: [])
            return CaptureTarget(filter: filter, captureRect: rect,
                                 pixelSize: CGSize(width: rect.width * s, height: rect.height * s),
                                 sourceRect: nil,
                                 description: screen(for: display.displayID)?.localizedName ?? "Display",
                                 isMobile: false)

        case .window:
            let wins = usableWindows(c)
            var w: SCWindow?
            if let id = spec.id, let n = UInt32(id) {
                w = c.windows.first { $0.windowID == n }
            } else if let q = spec.id?.lowercased(), !q.isEmpty {
                w = wins.first { ($0.title ?? "").lowercased().contains(q) }
                    ?? wins.first { ($0.owningApplication?.applicationName ?? "").lowercased().contains(q) }
                    ?? wins.first { ($0.owningApplication?.bundleIdentifier ?? "").lowercased() == q }
            } else {
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                w = wins.first { $0.owningApplication?.bundleIdentifier == front } ?? wins.first
            }
            guard let window = w else { throw AgentCutError.message("Window not found. Call list_sources for valid ids.") }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let s = CGFloat(filter.pointPixelScale)
            let size = filter.contentRect.size
            let app = window.owningApplication
            let name = [app?.applicationName, window.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            // Browsers: record only the web page (no tab strip, toolbar or extension badges on the chrome).
            if let app, BrowserContent.browsers.contains(app.bundleIdentifier),
               let (web, url) = BrowserContent.webArea(pid: app.processID, windowFrame: window.frame) {
                let local = CGRect(x: web.minX - window.frame.minX, y: web.minY - window.frame.minY,
                                   width: web.width, height: web.height)
                return CaptureTarget(filter: filter, captureRect: web,
                                     pixelSize: CGSize(width: web.width * s, height: web.height * s),
                                     sourceRect: local, description: url.flatMap { URL(string: $0)?.host } ?? name,
                                     isMobile: web.width < 600 && web.height > web.width, pageURL: url,
                                     appPID: app.processID, windowFrame: window.frame)
            }
            return CaptureTarget(filter: filter, captureRect: window.frame,
                                 pixelSize: CGSize(width: size.width * s, height: size.height * s),
                                 sourceRect: nil, description: name,
                                 isMobile: app?.bundleIdentifier == simulatorBundle,
                                 appPID: app?.processID, windowFrame: window.frame)

        case .app:
            let bundle = spec.id ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            guard let app = c.applications.first(where: { $0.bundleIdentifier == bundle })
                    ?? c.applications.first(where: { $0.applicationName.lowercased() == bundle.lowercased() }) else {
                throw AgentCutError.message("App \(bundle) not found or has no windows")
            }
            let appWins = usableWindows(c).filter { $0.owningApplication?.bundleIdentifier == app.bundleIdentifier }
            let biggest = appWins.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            let center = biggest.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero
            guard let display = display(containing: center, in: c) else { throw AgentCutError.message("No display") }
            let rect = CGDisplayBounds(display.displayID)
            let s = scale(for: display.displayID)
            let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
            return CaptureTarget(filter: filter, captureRect: rect,
                                 pixelSize: CGSize(width: rect.width * s, height: rect.height * s),
                                 sourceRect: nil, description: app.applicationName,
                                 isMobile: app.bundleIdentifier == simulatorBundle, appPID: app.processID)

        case .region:
            guard let r = spec.rect, r.count == 4, r[2] > 10, r[3] > 10 else {
                throw AgentCutError.message("Region needs rect [x, y, width, height] in screen points")
            }
            let rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
            guard let display = display(containing: CGPoint(x: rect.midX, y: rect.midY), in: c) else {
                throw AgentCutError.message("No display for region")
            }
            let db = CGDisplayBounds(display.displayID)
            let clipped = rect.intersection(db)
            let local = CGRect(x: clipped.minX - db.minX, y: clipped.minY - db.minY,
                               width: clipped.width, height: clipped.height)
            let s = scale(for: display.displayID)
            let filter = SCContentFilter(display: display, excludingApplications: selfApps, exceptingWindows: [])
            return CaptureTarget(filter: filter, captureRect: clipped,
                                 pixelSize: CGSize(width: clipped.width * s, height: clipped.height * s),
                                 sourceRect: local, description: "Region \(Int(clipped.width))×\(Int(clipped.height))",
                                 isMobile: false)

        case .iphone:
            throw AgentCutError.message("iPhone sources use the device recorder")
        }
    }
}

// MARK: - Screen recorder (ScreenCaptureKit)

final class ScreenRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, SCStreamOutput {
    private var stream: SCStream?
    private var recording: SCRecordingOutput?
    private let queue = DispatchQueue(label: "agentcut.capture")
    private let lock = NSLock()
    private var _startedAt: Double?
    private var _finished = false
    private var _error: Error?
    private var outputURL: URL?

    var startedAt: Double? { lock.lock(); defer { lock.unlock() }; return _startedAt }
    private var finished: Bool { lock.lock(); defer { lock.unlock() }; return _finished }

    func start(target: CaptureTarget, url: URL, systemAudio: Bool, microphone: Bool) async throws {
        let cfg = SCStreamConfiguration()
        cfg.width = max(2, Int(target.pixelSize.width.rounded()) & ~1)
        cfg.height = max(2, Int(target.pixelSize.height.rounded()) & ~1)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.showsCursor = true
        cfg.queueDepth = 6
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        if let r = target.sourceRect { cfg.sourceRect = r }
        cfg.capturesAudio = systemAudio
        cfg.excludesCurrentProcessAudio = true
        cfg.captureMicrophone = microphone

        let s = SCStream(filter: target.filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if systemAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if microphone { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }

        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = url
        rc.outputFileType = .mov
        rc.videoCodecType = .hevc
        let out = SCRecordingOutput(configuration: rc, delegate: self)
        try s.addRecordingOutput(out)

        stream = s
        recording = out
        outputURL = url
        try await s.startCapture()
    }

    func stop() async throws {
        guard let s = stream else { return }
        try? await s.stopCapture()
        for _ in 0..<100 where !finished {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        stream = nil
        let err = lock.withLock { _error }
        if let e = err, let url = outputURL, !FileManager.default.fileExists(atPath: url.path) { throw e }
    }

    // SCStreamOutput: frames are written by SCRecordingOutput, nothing to do here.
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock(); _error = error; _finished = true; lock.unlock()
    }

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        lock.lock(); if _startedAt == nil { _startedAt = CACurrentMediaTime() }; lock.unlock()
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        lock.lock(); _finished = true; lock.unlock()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        lock.lock(); _error = error; _finished = true; lock.unlock()
    }
}

// MARK: - iPhone / iPad over USB (CoreMediaIO screen devices)

enum DeviceScreens {
    static func enable() {
        var prop = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var allow: UInt32 = 1
        CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil,
                                  UInt32(MemoryLayout<UInt32>.size), &allow)
    }

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed, position: .unspecified).devices
    }

    static func device(id: String?) throws -> AVCaptureDevice {
        let all = devices()
        if let id, let d = all.first(where: { $0.uniqueID == id || $0.localizedName.lowercased().contains(id.lowercased()) }) {
            return d
        }
        guard let d = all.first else {
            throw AgentCutError.message("No iPhone or iPad found. Connect it with a cable, unlock it and tap Trust. It can take a few seconds to appear. For the iOS Simulator, record its window instead.")
        }
        return d
    }
}

final class DeviceRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let lock = NSLock()
    private var _startedAt: Double?
    private var _finished = false

    var startedAt: Double? { lock.lock(); defer { lock.unlock() }; return _startedAt }

    func start(device: AVCaptureDevice, url: URL) throws {
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        guard session.canAddInput(input) else { throw AgentCutError.message("Cannot use \(device.localizedName)") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw AgentCutError.message("Cannot record \(device.localizedName)") }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        output.startRecording(to: url, recordingDelegate: self)
    }

    func stop() async {
        output.stopRecording()
        for _ in 0..<100 {
            let done = lock.withLock { _finished }
            if done { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        session.stopRunning()
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        lock.lock(); _startedAt = CACurrentMediaTime(); lock.unlock()
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        lock.lock(); _finished = true; lock.unlock()
    }
}

// MARK: - Permissions

enum Permissions {
    static var screen: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestScreen() { _ = CGRequestScreenCaptureAccess() }

    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Clears AgentCut's own Screen Recording and Accessibility entries (stale ones from older builds
    /// block the grant). Only this app's bundle id is reset; the user turns it on again afterwards.
    static func reset() {
        let id = Bundle.main.bundleIdentifier ?? "com.amiros.agentcut"
        for service in ["ScreenCapture", "Accessibility"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = ["reset", service, id]
            try? p.run()
            p.waitUntilExit()
        }
    }

    /// Quits and reopens AgentCut (Screen Recording only takes effect after a relaunch).
    @MainActor
    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    @MainActor
    static func openPrivacy(_ anchor: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(u)
        }
    }
}
