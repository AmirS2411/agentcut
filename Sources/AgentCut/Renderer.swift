import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct RenderOptions {
    var template: Template
    var mockup: MockupKind? = nil
    var aspect: AspectRatio? = nil
}

/// Turns raw.mov + events.json + steps.json into a polished MP4:
/// constant frame rate, auto-zoom camera, click effects, mockup frame, captions, key pills, intro card.
final class Renderer {
    private let ci = CIContext(options: [.cacheIntermediates: false])

    private struct TimedOverlay {
        var start: Double
        var end: Double
        var image: CIImage
    }

    private func fade(_ img: CIImage, _ a: Double) -> CIImage {
        if a >= 0.999 { return img }
        return img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, a)))])
    }

    private func envelope(_ t: Double, _ o: TimedOverlay, fadeTime: Double = 0.25) -> Double {
        min(1, max(0, (t - o.start) / fadeTime), max(0, (o.end - t) / fadeTime))
    }

    func render(meta: ProjectMeta, options: RenderOptions, progress: @escaping (Double) -> Void) async throws -> URL {
        let id = meta.id
        let dir = ProjectStore.dir(id)
        let raw = ProjectStore.rawVideo(id)
        guard FileManager.default.fileExists(atPath: raw.path) else { throw AgentCutError.message("raw.mov missing for \(id)") }
        let log = (try? ProjectStore.load(EventLog.self, id, "events.json")) ?? EventLog()
        let steps = (try? ProjectStore.load([Step].self, id, "steps.json")) ?? []

        let asset = AVURLAsset(url: raw)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw AgentCutError.message("No video track in recording")
        }
        let natural = try await vTrack.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0.1 else { throw AgentCutError.message("Recording is empty") }

        let tpl = options.template
        var mockup = options.mockup ?? tpl.mockup
        if meta.isMobile && options.mockup == nil && ![MockupKind.iphone, .ipad, .none].contains(mockup) { mockup = .iphone }
        if !meta.isMobile && options.mockup == nil && (mockup == .iphone || mockup == .ipad) &&
            natural.width > natural.height { mockup = .laptop }
        let aspect = options.aspect ?? tpl.aspect
        let canvas = MockupRenderer.canvasSize(aspect: aspect, source: natural)
        let barTitle = meta.url.flatMap { URL(string: $0)?.host?.replacingOccurrences(of: "www.", with: "") } ?? meta.title
        let layout = MockupRenderer.layout(canvas: canvas, mockup: mockup, contentSize: natural, template: tpl, title: barTitle)
        let fps = max(24, min(60, tpl.fps))
        let accent = CGColor.hex(tpl.accent)
        let unit = min(canvas.width, canvas.height) / 1080

        let cr = layout.contentRect
        let crCI = CGRect(x: cr.minX, y: canvas.height - cr.maxY, width: cr.width, height: cr.height)
        let kFit = layout.fill ? max(cr.width / natural.width, cr.height / natural.height)
                               : min(cr.width / natural.width, cr.height / natural.height)
        let visX = min(1, Double(cr.width / (natural.width * kFit)))
        let visY = min(1, Double(cr.height / (natural.height * kFit)))

        let activity = tpl.autoZoom ? await ActivityAnalyzer.analyze(asset: asset, duration: duration) : []
        // Devices: never crop inside the screen; the camera gently moves the whole device instead.
        let camZoom = layout.device ? min(1.06, tpl.zoomScale) : tpl.zoomScale   // subtle push; the whole device stays in frame
        let cams = CameraPlanner(events: log.events, cursor: log.cursor, activity: activity, duration: duration, fps: fps,
                                 zoomScale: camZoom, autoZoom: tpl.autoZoom, follow: tpl.followCursor,
                                 alwaysFollow: !layout.device && layout.fill && (visX < 0.98 || visY < 0.98),
                                 visibleX: layout.device ? 1 : visX, visibleY: layout.device ? 1 : visY).plan()

        // Static layers
        let underCI = CIImage(cgImage: layout.under)
        let overCI = layout.over.map { CIImage(cgImage: $0) }
        let maskRect = layout.squareTop
            ? CGRect(x: crCI.minX, y: crCI.minY, width: crCI.width, height: crCI.height + layout.contentRadius * 2)
            : crCI
        let mask: CIImage? = layout.contentRadius > 0.5
            ? CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: maskRect),
                "inputRadius": layout.contentRadius,
                "inputColor": CIColor.white,
              ])?.outputImage?.cropped(to: crCI)
            : nil

        // Timed overlays
        var overlays: [TimedOverlay] = []
        let bottomMargin = (aspect == .portrait ? 0.07 : 0.05) * canvas.height
        if tpl.captions && !steps.isEmpty {
            let captionsFrom = (tpl.introCard && duration > 3) ? 2.0 : 0   // never under the intro card
            for (i, s) in steps.enumerated() {
                let start = max(captionsFrom, s.t - 0.4)
                let nextT = i + 1 < steps.count ? steps[i + 1].t - 0.4 : duration
                let end = min(nextT, s.t + 6.0)
                guard end - start > 0.3 else { continue }
                if let area = layout.captionArea {
                    let img = OverlayArt.caption(number: tpl.stepNumbers ? i + 1 : nil, text: s.title, canvas: canvas,
                                                 accent: accent, maxWidth: area.width, scale: 1.35)
                    let x = area.minX
                    let y = canvas.height - area.midY - CGFloat(img.height) / 2
                    overlays.append(TimedOverlay(start: start, end: end,
                                                 image: CIImage(cgImage: img).transformed(by: CGAffineTransform(translationX: x, y: y))))
                } else {
                    let img = OverlayArt.caption(number: tpl.stepNumbers ? i + 1 : nil, text: s.title, canvas: canvas, accent: accent)
                    let x = (canvas.width - CGFloat(img.width)) / 2
                    overlays.append(TimedOverlay(start: start, end: end,
                                                 image: CIImage(cgImage: img).transformed(by: CGAffineTransform(translationX: x, y: bottomMargin))))
                }
            }
        }
        if tpl.keystrokeOverlay {
            let keys = log.events.filter { ($0.kind == .shortcut || $0.kind == .key) && $0.label != nil }
            var cache: [String: CGImage] = [:]
            for (i, e) in keys.enumerated() {
                let label = e.label!
                let img = cache[label] ?? OverlayArt.keyPill(label, canvas: canvas)
                cache[label] = img
                let end = min(e.t + 1.2, i + 1 < keys.count ? keys[i + 1].t : e.t + 1.2)
                let x = (canvas.width - CGFloat(img.width)) / 2
                let y = canvas.height - bottomMargin - CGFloat(img.height) - 40 * unit
                overlays.append(TimedOverlay(start: e.t, end: max(end, e.t + 0.35),
                                             image: CIImage(cgImage: img).transformed(by: CGAffineTransform(translationX: x, y: y))))
            }
        }
        var introOverlay: TimedOverlay? = nil
        if tpl.introCard && duration > 3 {
            let lightBg = (tpl.background.first.map { CGColor.hex($0).luminance } ?? 0) > 0.6
            let img = OverlayArt.intro(title: meta.title, subtitle: tpl.name, canvas: canvas, accent: accent, light: lightBg)
            introOverlay = TimedOverlay(start: -1, end: 2.2, image: CIImage(cgImage: img))
        }
        let clicks = log.events.filter { ($0.kind == .click || $0.kind == .rightClick) && $0.point != nil }

        // Reader
        let reader = try AVAssetReader(asset: asset)
        let rOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        rOut.alwaysCopiesSampleData = false
        guard reader.canAdd(rOut) else { throw AgentCutError.message("Cannot read recording") }
        reader.add(rOut)
        guard reader.startReading() else { throw reader.error ?? AgentCutError.message("Cannot read recording") }

        // Writer
        let tmp = dir.appendingPathComponent("render-tmp.mov")
        try? FileManager.default.removeItem(at: tmp)
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let W = Int(canvas.width), H = Int(canvas.height)
        let bitrate = Int(Double(W * H) * fps * 0.12)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: W,
            AVVideoHeightKey: H,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
                AVVideoMaxKeyFrameIntervalKey: Int(fps * 2),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        vIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: W,
            kCVPixelBufferHeightKey as String: H,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(vIn) else { throw AgentCutError.message("Cannot create output video") }
        writer.add(vIn)
        guard writer.startWriting() else { throw writer.error ?? AgentCutError.message("Cannot start writing") }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = Art.sRGB
        let canvasRect = CGRect(origin: .zero, size: canvas)
        var current: CVPixelBuffer? = nil
        var pending: CMSampleBuffer? = rOut.copyNextSampleBuffer()
        let n = cams.count
        let timescale = CMTimeScale(fps.rounded())

        for i in 0..<n {
            try Task.checkCancellation()
            let t = Double(i) / fps
            while let p = pending, CMSampleBufferGetPresentationTimeStamp(p).seconds <= t + 0.0005 {
                if let pb = CMSampleBufferGetImageBuffer(p) { current = pb }
                pending = rOut.copyNextSampleBuffer()
            }
            if current == nil, let p = pending { current = CMSampleBufferGetImageBuffer(p) }
            guard let src = current else { break }

            let cam = cams[i]
            var img = CIImage(cvPixelBuffer: src)
            let SW = img.extent.width, SH = img.extent.height
            let k = layout.fill ? max(cr.width / SW, cr.height / SH) : min(cr.width / SW, cr.height / SH)
            let S = layout.device ? k : k * CGFloat(cam.scale)
            var px = layout.device ? SW / 2 : CGFloat(cam.cx) * SW
            var py = layout.device ? SH / 2 : (1 - CGFloat(cam.cy)) * SH
            if SW * S >= crCI.width { px = min(max(px, crCI.width / (2 * S)), SW - crCI.width / (2 * S)) } else { px = SW / 2 }
            if SH * S >= crCI.height { py = min(max(py, crCI.height / (2 * S)), SH - crCI.height / (2 * S)) }
            else { py = layout.topAlign ? SH - crCI.height / (2 * S) : SH / 2 }
            let tf = CGAffineTransform(translationX: -px, y: -py)
                .concatenating(CGAffineTransform(scaleX: S, y: S))
                .concatenating(CGAffineTransform(translationX: crCI.midX, y: crCI.midY))
            img = img.transformed(by: tf)

            if tpl.clickEffects {
                for e in clicks where t >= e.t && t <= e.t + 0.55 {
                    let p = e.point!
                    let age = (t - e.t) / 0.55
                    let sp = CGPoint(x: CGFloat(p.x) * SW, y: (1 - CGFloat(p.y)) * SH).applying(tf)
                    let r = (20 + 40 * CGFloat(age)) * unit * max(1, CGFloat(cam.scale) * 0.7)
                    let comps = accent.converted(to: colorSpace, intent: .defaultIntent, options: nil)?.components ?? [1, 1, 0, 1]
                    let a = 0.6 * (1 - age)
                    if let g = CIFilter(name: "CIRadialGradient", parameters: [
                        "inputCenter": CIVector(x: sp.x, y: sp.y),
                        "inputRadius0": r * 0.35,
                        "inputRadius1": r,
                        "inputColor0": CIColor(red: comps[0], green: comps[1], blue: comps[2], alpha: CGFloat(a)),
                        "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
                    ])?.outputImage?.cropped(to: CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r)) {
                        img = g.composited(over: img)
                    }
                }
            }

            img = img.cropped(to: crCI)
            if let m = mask {
                img = img.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: m,
                ])
            }
            var out = img.composited(over: underCI)
            if let o = overCI { out = o.composited(over: out) }
            if layout.device && cam.scale > 1.001 {
                let Sc = CGFloat(cam.scale)
                let fxp = crCI.minX + CGFloat(cam.cx) * crCI.width
                let fyp = crCI.minY + (1 - CGFloat(cam.cy)) * crCI.height
                let ww = canvas.width / Sc, wh = canvas.height / Sc
                let ox = min(max(fxp - ww / 2, 0), canvas.width - ww)
                let oy = min(max(fyp - wh / 2, 0), canvas.height - wh)
                out = out.cropped(to: canvasRect)
                    .transformed(by: CGAffineTransform(translationX: -ox, y: -oy).concatenating(CGAffineTransform(scaleX: Sc, y: Sc)))
            }
            for o in overlays where t >= o.start && t <= o.end {
                out = fade(o.image, envelope(t, o)).composited(over: out)
            }
            if let intro = introOverlay, t <= intro.end {
                out = fade(intro.image, min(1, (intro.end - t) / 0.5)).composited(over: out)
            }
            out = out.cropped(to: canvasRect)

            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? AgentCutError.message("Writer pool unavailable") }
            var dstOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &dstOut)
            guard let dst = dstOut else { throw AgentCutError.message("Out of frame buffers") }
            ci.render(out, to: dst, bounds: canvasRect, colorSpace: colorSpace)
            while !vIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            if !adaptor.append(dst, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: timescale)) {
                throw writer.error ?? AgentCutError.message("Failed writing frame \(i)")
            }
            if i % 20 == 0 { progress(Double(i) / Double(n) * 0.95) }
        }

        vIn.markAsFinished()
        await writer.finishWriting()
        reader.cancelReading()
        guard writer.status == .completed else { throw writer.error ?? AgentCutError.message("Render failed") }

        // Mux audio
        let rendersDir = dir.appendingPathComponent("renders", isDirectory: true)
        try FileManager.default.createDirectory(at: rendersDir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "HHmmss"
        let outURL = rendersDir.appendingPathComponent("\(tpl.id)-\(aspect == .source ? "source" : aspect.rawValue.replacingOccurrences(of: ":", with: "x"))-\(f.string(from: Date())).mp4")
        try await mux(video: tmp, audioFrom: asset, to: outURL, workDir: dir)
        try? FileManager.default.removeItem(at: tmp)
        progress(1)
        return outURL
    }

    private func mux(video: URL, audioFrom source: AVURLAsset, to out: URL, workDir: URL) async throws {
        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: video)
        let vDur = try await vAsset.load(.duration)
        if let vt = try await vAsset.loadTracks(withMediaType: .video).first,
           let ct = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try ct.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vt, at: .zero)
        }
        var audioTracks = try await source.loadTracks(withMediaType: .audio)
        if audioTracks.count > 1 {
            // Mix system audio + microphone into one track so every player hears both.
            let mixComp = AVMutableComposition()
            for at in audioTracks {
                let range = try await at.load(.timeRange)
                if let t = mixComp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try? t.insertTimeRange(range, of: at, at: range.start)
                }
            }
            let mixed = workDir.appendingPathComponent("audio-mix.m4a")
            try? FileManager.default.removeItem(at: mixed)
            if let ex = AVAssetExportSession(asset: mixComp, presetName: AVAssetExportPresetAppleM4A) {
                try await ex.export(to: mixed, as: .m4a)
                let mixedAsset = AVURLAsset(url: mixed)
                audioTracks = try await mixedAsset.loadTracks(withMediaType: .audio)
            }
        }
        for at in audioTracks.prefix(1) {
            let range = try await at.load(.timeRange)
            let clipped = CMTimeRangeGetIntersection(range, otherRange: CMTimeRange(start: .zero, duration: vDur))
            if clipped.duration.seconds > 0,
               let ct = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? ct.insertTimeRange(clipped, of: at, at: clipped.start)
            }
        }
        try? FileManager.default.removeItem(at: out)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw AgentCutError.message("Cannot create export session")
        }
        try await ex.export(to: out, as: .mp4)
        try? FileManager.default.removeItem(at: workDir.appendingPathComponent("audio-mix.m4a"))
    }
}

// MARK: - Step screenshots and guides

enum StepShots {
    static func extract(id: String, steps: [Step], accent: String) async -> [Step] {
        guard !steps.isEmpty else { return steps }
        let asset = AVURLAsset(url: ProjectStore.rawVideo(id))
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        gen.requestedTimeToleranceAfter = .zero
        gen.maximumSize = CGSize(width: 1800, height: 1800)
        let folder = ProjectStore.dir(id).appendingPathComponent("steps", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var out = steps
        for i in out.indices {
            let t = max(0, min(duration - 0.05, out[i].t - 0.06))
            guard let res = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { continue }
            let img = annotate(res.image, point: out[i].point, accent: CGColor.hex(accent))
            let name = String(format: "step-%02d.png", i + 1)
            if writePNG(img, to: folder.appendingPathComponent(name)) { out[i].screenshot = "steps/\(name)" }
        }
        return out
    }

    static func annotate(_ img: CGImage, point: NPoint?, accent: CGColor) -> CGImage {
        guard let p = point else { return img }
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let ctx = Art.context(CGSize(width: w, height: h))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let c = CGPoint(x: CGFloat(p.x) * w, y: (1 - CGFloat(p.y)) * h)
        let r = max(14, w * 0.022)
        let ring = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        ctx.setFillColor(accent.copy(alpha: 0.22) ?? accent)
        ctx.fillEllipse(in: ring)
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(max(3, w * 0.004))
        ctx.strokeEllipse(in: ring)
        return ctx.makeImage() ?? img
    }

    @discardableResult
    static func writePNG(_ img: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest)
    }
}

enum GuideExporter {
    /// Step titles come from on-screen accessibility labels, so a web page can put markup in them.
    /// Escape Markdown/HTML syntax so guide.md stays plain text in any renderer.
    static func mdEscape(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "\\", "`", "*", "_", "[", "]", "(", ")", "<", ">", "#", "!", "|": out.append("\\"); out.append(ch)
            case "\n", "\r": out.append(" ")
            default: out.append(ch)
            }
        }
        return out
    }

    static func export(meta: ProjectMeta, steps: [Step]) throws -> (URL, URL) {
        let dir = ProjectStore.dir(meta.id)
        let date = meta.createdAt.formatted(date: .long, time: .shortened)
        var md = "# \(mdEscape(meta.title))\n\n_\(steps.count) steps · recorded \(date) · \(mdEscape(meta.sourceDescription))_\n\n"
        for (i, s) in steps.enumerated() {
            md += "## Step \(i + 1): \(mdEscape(s.title))\n\n"
            if let d = s.detail { md += "\(mdEscape(d))\n\n" }
            if let shot = s.screenshot { md += "![Step \(i + 1)](\(shot))\n\n" }
        }
        let mdURL = dir.appendingPathComponent("guide.md")
        try md.write(to: mdURL, atomically: true, encoding: .utf8)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var cards = ""
        for (i, s) in steps.enumerated() {
            var imgTag = ""
            if let shot = s.screenshot, let data = try? Data(contentsOf: dir.appendingPathComponent(shot)) {
                imgTag = "<img src=\"data:image/png;base64,\(data.base64EncodedString())\" alt=\"Step \(i + 1)\">"
            }
            cards += """
            <section class="step"><div class="num">\(i + 1)</div><div class="body"><h2>\(esc(s.title))</h2>\(s.detail.map { "<p>\(esc($0))</p>" } ?? "")\(imgTag)</div></section>

            """
        }
        let html = """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(esc(meta.title))</title>
        <style>
        body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;background:#f6f7f9;color:#111;margin:0}
        main{max-width:980px;margin:0 auto;padding:48px 24px}
        h1{font-size:34px;margin:0 0 6px}.meta{color:#667;margin:0 0 36px}
        .step{display:flex;gap:18px;background:#fff;border-radius:16px;padding:22px;margin-bottom:18px;box-shadow:0 1px 3px rgba(0,0,0,.06)}
        .num{flex:0 0 40px;height:40px;border-radius:20px;background:#2563eb;color:#fff;font-weight:700;display:flex;align-items:center;justify-content:center}
        .body{flex:1;min-width:0}h2{font-size:20px;margin:6px 0 10px}p{color:#444;margin:0 0 12px}
        img{width:100%;border-radius:10px;border:1px solid #e5e7eb}
        </style></head><body><main>
        <h1>\(esc(meta.title))</h1><p class="meta">\(steps.count) steps · \(esc(date))</p>
        \(cards)
        </main></body></html>
        """
        let htmlURL = dir.appendingPathComponent("guide.html")
        try html.write(to: htmlURL, atomically: true, encoding: .utf8)
        return (mdURL, htmlURL)
    }
}


// MARK: - On-screen activity (auto-focus input)

enum ActivityAnalyzer {
    /// Samples the video every `step` seconds at 64x36 and reports where pixels changed.
    static func analyze(asset: AVURLAsset, duration: Double, step: Double = 0.2) async -> [ActivitySample] {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.maximumSize = CGSize(width: 160, height: 160)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 20)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        let gw = 64, gh = 36
        var prev: [UInt8]? = nil
        var out: [ActivitySample] = []
        var t = 0.0
        while t < duration {
            guard let res = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { t += step; continue }
            let px = gray(res.image, gw, gh)
            if let p = prev {
                var sx = 0.0, sy = 0.0, n = 0
                for j in 0..<gh {
                    for i in 0..<gw where abs(Int(px[j * gw + i]) - Int(p[j * gw + i])) > 16 {
                        sx += Double(i); sy += Double(j); n += 1
                    }
                }
                let area = Double(n) / Double(gw * gh)
                out.append(n > 0
                    ? ActivitySample(t: t, x: (sx / Double(n) + 0.5) / Double(gw), y: (sy / Double(n) + 0.5) / Double(gh), area: area)
                    : ActivitySample(t: t, x: 0.5, y: 0.5, area: 0))
            }
            prev = px
            t += step
        }
        return out
    }

    static func gray(_ img: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: w * h)
        buf.withUnsafeMutableBytes { ptr in
            if let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                ctx.interpolationQuality = .low
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        return buf
    }
}
