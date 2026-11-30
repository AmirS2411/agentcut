import Foundation
import CoreGraphics
import CoreText

/// Static artwork for a render: background, device/window frame and the content slot.
struct CanvasLayout {
    var canvas: CGSize
    var contentRect: CGRect      // top-left origin
    var contentRadius: CGFloat
    var squareTop: Bool          // window-style frames: content meets the toolbar
    var fill: Bool
    var under: CGImage
    var over: CGImage?
    /// Device mockups: content keeps its own framing (no crop zoom inside the screen); the camera moves the whole device.
    var device: Bool = false
    /// Content is fitted to the screen width and pinned under the status bar.
    var topAlign: Bool = false
    /// Where captions go when they sit beside a device (top-left coordinates). nil = bottom center.
    var captionArea: CGRect? = nil
}

enum Art {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func context(_ size: CGSize) -> CGContext {
        CGContext(data: nil, width: max(1, Int(size.width.rounded())), height: max(1, Int(size.height.rounded())),
                  bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func roundedPath(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        let rad = max(0, min(radius, min(r.width, r.height) / 2 - 0.01))
        return CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
    }

    static func font(_ size: CGFloat, bold: Bool) -> CTFont {
        CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    static func attributed(_ s: String, size: CGFloat, bold: Bool, color: CGColor, center: Bool = false) -> CFAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size, bold: bold),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        if center {
            var align = CTTextAlignment.center
            let style: CTParagraphStyle = withUnsafePointer(to: &align) { p in
                var setting = CTParagraphStyleSetting(spec: .alignment,
                                                      valueSize: MemoryLayout<CTTextAlignment>.size,
                                                      value: UnsafeRawPointer(p))
                return CTParagraphStyleCreate(&setting, 1)
            }
            attrs[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)] = style
        }
        return NSAttributedString(string: s, attributes: attrs) as CFAttributedString
    }

    static func measure(_ a: CFAttributedString, maxWidth: CGFloat) -> CGSize {
        let fs = CTFramesetterCreateWithAttributedString(a)
        let s = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(location: 0, length: 0), nil,
                                                             CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        return CGSize(width: ceil(s.width), height: ceil(s.height))
    }

    /// Draws text inside rect (bottom-left coordinates).
    static func draw(_ a: CFAttributedString, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.textMatrix = .identity
        let fs = CTFramesetterCreateWithAttributedString(a)
        let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    static func drawLineCentered(_ s: String, size: CGFloat, bold: Bool, color: CGColor, center: CGPoint, ctx: CGContext) {
        let line = CTLineCreateWithAttributedString(attributed(s, size: size, bold: bold, color: color))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: center.x - w / 2, y: center.y - (ascent - descent) / 2)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    static func gradient(_ hexes: [String], angle: Double, in rect: CGRect, ctx: CGContext) {
        let colors = (hexes.isEmpty ? ["#111111"] : hexes).map { CGColor.hex($0) }
        if colors.count == 1 {
            ctx.setFillColor(colors[0])
            ctx.fill(rect)
            return
        }
        let locs = (0..<colors.count).map { CGFloat($0) / CGFloat(colors.count - 1) }
        guard let g = CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: locs) else { return }
        let a = angle * .pi / 180
        let dx = cos(a), dy = -sin(a)  // degrees measured clockwise from left-to-right, top-left space
        let half = (abs(rect.width * dx) + abs(rect.height * dy)) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        ctx.drawLinearGradient(g, start: CGPoint(x: c.x - dx * half, y: c.y - dy * half),
                               end: CGPoint(x: c.x + dx * half, y: c.y + dy * half),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

enum MockupRenderer {
    static func canvasSize(aspect: AspectRatio, source: CGSize) -> CGSize {
        switch aspect {
        case .landscape: return CGSize(width: 1920, height: 1080)
        case .portrait: return CGSize(width: 1080, height: 1920)
        case .square: return CGSize(width: 1080, height: 1080)
        case .classic: return CGSize(width: 1440, height: 1080)
        case .source:
            let m = max(source.width, source.height)
            let k = m > 3840 ? 3840 / m : 1
            func even(_ v: CGFloat) -> CGFloat { CGFloat(max(2, Int((v * k).rounded()) & ~1)) }
            return CGSize(width: even(source.width), height: even(source.height))
        }
    }

    /// Frame insets as fractions of content width: (left, right, top, bottom), plus a forced screen aspect.
    private static func geometry(_ m: MockupKind, contentAspect: CGFloat) -> (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat?) {
        switch m {
        case .none: return (0, 0, 0, 0, nil)
        case .window: return (0, 0, 0.034, 0, nil)
        case .browser: return (0, 0, 0.058, 0, nil)
        case .laptop: return (0.03, 0.03, 0.035, 0.095, nil)
        case .iphone:
            return contentAspect > 1 ? (0.025, 0.025, 0.055, 0.055, 19.5 / 9) : (0.055, 0.055, 0.055, 0.055, 9 / 19.5)
        case .ipad:
            return contentAspect > 1 ? (0.04, 0.04, 0.055, 0.055, 4 / 3) : (0.055, 0.055, 0.04, 0.04, 3 / 4)
        }
    }

    static func layout(canvas: CGSize, mockup: MockupKind, contentSize: CGSize, template: Template, title: String) -> CanvasLayout {
        let W = canvas.width, H = canvas.height
        let unit = min(W, H) / 1080
        let isDevice = mockup == .iphone || mockup == .ipad
        var fill = template.fill || isDevice
        let pad = CGFloat(template.padding) * min(W, H)
        var avail = CGRect(x: pad, y: pad, width: W - 2 * pad, height: H - 2 * pad)
        var captionArea: CGRect? = nil
        if isDevice && W > H * 1.2 {
            // Landscape canvas: device on the left, step captions in the open space on the right.
            avail = CGRect(x: pad, y: pad, width: W * 0.54 - pad, height: H - 2 * pad)
            captionArea = CGRect(x: W * 0.55, y: pad, width: W * 0.4, height: H - 2 * pad)
        }
        let contentAspect = contentSize.width / max(1, contentSize.height)
        let (l, r, t, b, forced) = geometry(mockup, contentAspect: contentAspect)
        let aspect = forced ?? contentAspect

        var content: CGRect
        var frame: CGRect
        if mockup == .none && fill {
            content = avail
            frame = avail
        } else {
            let w = min(avail.width / (1 + l + r), avail.height / (1 / aspect + t + b))
            let h = w / aspect
            let fw = w * (1 + l + r), fh = h + w * (t + b)
            frame = CGRect(x: avail.midX - fw / 2, y: avail.midY - fh / 2, width: fw, height: fh)
            content = CGRect(x: frame.minX + w * l, y: frame.minY + w * t, width: w, height: h)
        }
        content = content.integral
        let screen = content
        let cw = content.width
        let short = min(content.width, content.height)
        // A phone browser capture is wider than a real phone screen: show it full-width under a status bar
        // instead of cropping its sides. Captures that already have phone proportions fill the screen.
        var topAlign = false
        var statusH: CGFloat = 0
        if mockup == .iphone && content.height > content.width && contentAspect > 0.52 {
            statusH = (screen.width * 0.13).rounded()
            content = CGRect(x: screen.minX, y: screen.minY + statusH, width: screen.width, height: screen.height - statusH)
            topAlign = true
            fill = false
        }

        var radius = CGFloat(template.cornerRadius) * unit
        var squareTop = false
        switch mockup {
        case .window, .browser: squareTop = true
        case .laptop: radius = 3 * unit
        case .iphone: radius = short * 0.12; squareTop = false
        case .ipad: radius = short * 0.035
        case .none: break
        }

        // Bottom-left helpers
        func bl(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: H - rect.maxY, width: rect.width, height: rect.height) }

        let ctx = Art.context(canvas)
        Art.gradient(template.background, angle: template.backgroundAngle, in: CGRect(origin: .zero, size: canvas), ctx: ctx)

        func shadowed(_ path: CGPath, color: CGColor) {
            ctx.saveGState()
            if template.shadow {
                ctx.setShadow(offset: CGSize(width: 0, height: -22 * unit), blur: 60 * unit,
                              color: CGColor(gray: 0, alpha: 0.38))
            }
            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath()
            ctx.restoreGState()
        }

        var over: CGImage? = nil

        switch mockup {
        case .none:
            if template.shadow && pad > 0 {
                shadowed(Art.roundedPath(bl(content), radius), color: CGColor(gray: 0, alpha: 1))
            }

        case .window, .browser:
            let barH = content.minY - frame.minY
            shadowed(Art.roundedPath(bl(frame), radius), color: CGColor.hex(mockup == .browser ? "#E9E9EC" : "#F2F2F4"))
            let bar = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: barH)
            let barBL = bl(bar)
            let dotR = barH * (mockup == .browser ? 0.12 : 0.17)
            let colors = ["#FF5F57", "#FEBC2E", "#28C840"]
            for (i, c) in colors.enumerated() {
                let cx = bar.minX + barH * 0.55 + CGFloat(i) * dotR * 3.3
                ctx.setFillColor(CGColor.hex(c))
                ctx.fillEllipse(in: CGRect(x: cx - dotR, y: barBL.midY - dotR, width: dotR * 2, height: dotR * 2))
            }
            if mockup == .browser {
                let pw = min(cw * 0.48, cw - barH * 4)
                let ph = barH * 0.5
                let pill = CGRect(x: barBL.midX - pw / 2, y: barBL.midY - ph / 2, width: pw, height: ph)
                ctx.addPath(Art.roundedPath(pill, ph / 2))
                ctx.setFillColor(CGColor(gray: 1, alpha: 0.95))
                ctx.fillPath()
                let label = title.isEmpty ? "" : title
                if !label.isEmpty {
                    Art.drawLineCentered(String(label.prefix(60)), size: ph * 0.48, bold: false,
                                         color: CGColor(gray: 0.35, alpha: 1),
                                         center: CGPoint(x: pill.midX, y: pill.midY), ctx: ctx)
                }
            } else if !title.isEmpty {
                Art.drawLineCentered(String(title.prefix(70)), size: barH * 0.36, bold: true,
                                     color: CGColor(gray: 0.3, alpha: 1),
                                     center: CGPoint(x: barBL.midX, y: barBL.midY), ctx: ctx)
            }
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.12))
            ctx.fill(CGRect(x: barBL.minX, y: barBL.minY, width: barBL.width, height: max(1, unit)))

        case .laptop:
            let baseH = cw * 0.06
            let lid = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - baseH)
            shadowed(Art.roundedPath(bl(lid), cw * 0.028), color: CGColor.hex("#0E0E10"))
            ctx.addPath(Art.roundedPath(bl(lid).insetBy(dx: unit, dy: unit), cw * 0.027))
            ctx.setStrokeColor(CGColor.hex("#34343A"))
            ctx.setLineWidth(2 * unit)
            ctx.strokePath()
            let bw = frame.width * 1.14, bh = baseH * 0.55
            let base = CGRect(x: frame.midX - bw / 2, y: lid.maxY, width: bw, height: bh)
            let baseBL = bl(base)
            ctx.saveGState()
            ctx.addPath(Art.roundedPath(baseBL, bh * 0.45))
            ctx.clip()
            Art.gradient(["#E4E4E8", "#A7A7AD"], angle: 90, in: baseBL, ctx: ctx)
            ctx.restoreGState()
            let notch = CGRect(x: base.midX - bw * 0.07, y: base.minY, width: bw * 0.14, height: bh * 0.32)
            ctx.addPath(Art.roundedPath(bl(notch), bh * 0.16))
            ctx.setFillColor(CGColor.hex("#8E8E94"))
            ctx.fillPath()

        case .iphone, .ipad:
            let isPhone = mockup == .iphone
            let bodyR = isPhone ? short * 0.165 + (frame.width - cw) / 2 : short * 0.05 + (frame.width - cw) / 2
            shadowed(Art.roundedPath(bl(frame), bodyR), color: CGColor.hex(isPhone ? "#0B0B0C" : "#121214"))
            ctx.addPath(Art.roundedPath(bl(screen), radius))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillPath()
            if statusH > 0 {
                let sb = bl(CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: statusH))
                let ink = CGColor(gray: 0.08, alpha: 1)
                Art.drawLineCentered("9:41", size: statusH * 0.36, bold: true, color: ink,
                                     center: CGPoint(x: sb.minX + screen.width * 0.17, y: sb.midY - statusH * 0.04), ctx: ctx)
                let bw = screen.width * 0.07, bh = statusH * 0.26
                let bx = sb.maxX - screen.width * 0.1 - bw / 2, by = sb.midY - bh / 2 - statusH * 0.04
                ctx.setStrokeColor(ink); ctx.setLineWidth(max(1, bh * 0.12))
                ctx.addPath(Art.roundedPath(CGRect(x: bx, y: by, width: bw, height: bh), bh * 0.3)); ctx.strokePath()
                ctx.setFillColor(ink)
                ctx.addPath(Art.roundedPath(CGRect(x: bx + bh * 0.18, y: by + bh * 0.18, width: bw * 0.7, height: bh * 0.64), bh * 0.2)); ctx.fillPath()
                for k in 0..<4 {
                    let barH = bh * (0.35 + 0.22 * CGFloat(k))
                    ctx.fill(CGRect(x: bx - screen.width * 0.11 + CGFloat(k) * bh * 0.42, y: by, width: bh * 0.26, height: barH))
                }
            }
            ctx.addPath(Art.roundedPath(bl(frame).insetBy(dx: short * 0.006, dy: short * 0.006), bodyR - short * 0.006))
            ctx.setStrokeColor(CGColor.hex("#3A3A3F"))
            ctx.setLineWidth(short * 0.01)
            ctx.strokePath()
            if !isPhone {
                let camR = short * 0.008
                let landscape = content.width > content.height
                let cam = landscape
                    ? CGPoint(x: (frame.minX + content.minX) / 2, y: H - frame.midY)
                    : CGPoint(x: frame.midX, y: H - (frame.minY + content.minY) / 2)
                ctx.setFillColor(CGColor.hex("#2A2A2E"))
                ctx.fillEllipse(in: CGRect(x: cam.x - camR, y: cam.y - camR, width: camR * 2, height: camR * 2))
            } else {
                // Dynamic-island style pill drawn above the content.
                let o = Art.context(canvas)
                let landscape = screen.width > screen.height
                let pillLong = short * 0.3, pillShort = short * 0.088
                let pill: CGRect = landscape
                    ? CGRect(x: screen.minX + short * 0.035, y: screen.midY - pillLong / 2, width: pillShort, height: pillLong)
                    : CGRect(x: screen.midX - pillLong / 2, y: screen.minY + short * 0.03, width: pillLong, height: pillShort)
                o.addPath(Art.roundedPath(bl(pill), pillShort / 2))
                o.setFillColor(CGColor(gray: 0, alpha: 1))
                o.fillPath()
                over = o.makeImage()
            }
        }

        if topAlign { squareTop = true }
        return CanvasLayout(canvas: canvas, contentRect: content, contentRadius: radius, squareTop: squareTop,
                            fill: fill, under: ctx.makeImage()!, over: over,
                            device: isDevice, topAlign: topAlign, captionArea: captionArea)
    }
}

// MARK: - Overlays (captions, key pills, intro card)

enum OverlayArt {
    static func caption(number: Int?, text: String, canvas: CGSize, accent: CGColor,
                        maxWidth: CGFloat? = nil, scale: CGFloat = 1) -> CGImage {
        let unit = min(canvas.width, canvas.height) / 1080 * scale
        let fontSize = 34 * unit
        let padH = 26 * unit, padV = 18 * unit
        let badge = number == nil ? 0 : fontSize * 1.5
        let gap = number == nil ? 0 : padH * 0.6
        let maxText = (maxWidth ?? canvas.width * 0.82) - badge - gap - padH * 2
        let attr = Art.attributed(text, size: fontSize, bold: true, color: CGColor(gray: 1, alpha: 1))
        let ts = Art.measure(attr, maxWidth: maxText)
        let w = padH * 2 + badge + gap + ts.width
        let h = max(badge, ts.height) + padV * 2
        let ctx = Art.context(CGSize(width: w, height: h))
        ctx.addPath(Art.roundedPath(CGRect(x: 0, y: 0, width: w, height: h), min(h / 2, 30 * unit)))
        ctx.setFillColor(CGColor(srgbRed: 0.06, green: 0.06, blue: 0.08, alpha: 0.84))
        ctx.fillPath()
        if let n = number {
            let c = CGPoint(x: padH + badge / 2, y: h / 2)
            ctx.setFillColor(accent)
            ctx.fillEllipse(in: CGRect(x: c.x - badge / 2, y: c.y - badge / 2, width: badge, height: badge))
            let numColor = accent.luminance > 0.6 ? CGColor(gray: 0.08, alpha: 1) : CGColor(gray: 1, alpha: 1)
            Art.drawLineCentered("\(n)", size: fontSize * 0.9, bold: true, color: numColor, center: c, ctx: ctx)
        }
        Art.draw(attr, in: CGRect(x: padH + badge + gap, y: (h - ts.height) / 2, width: ts.width + 2, height: ts.height), ctx: ctx)
        return ctx.makeImage()!
    }

    static func keyPill(_ text: String, canvas: CGSize) -> CGImage {
        let unit = min(canvas.width, canvas.height) / 1080
        let size = 46 * unit
        let attr = Art.attributed(text, size: size, bold: true, color: CGColor(gray: 1, alpha: 1))
        let ts = Art.measure(attr, maxWidth: canvas.width * 0.6)
        let w = ts.width + 56 * unit, h = ts.height + 30 * unit
        let ctx = Art.context(CGSize(width: w, height: h))
        ctx.addPath(Art.roundedPath(CGRect(x: 0, y: 0, width: w, height: h), 18 * unit))
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 0.88))
        ctx.fillPath()
        Art.draw(attr, in: CGRect(x: 28 * unit, y: 15 * unit, width: ts.width + 2, height: ts.height), ctx: ctx)
        return ctx.makeImage()!
    }

    static func intro(title: String, subtitle: String, canvas: CGSize, accent: CGColor, light: Bool = false) -> CGImage {
        let unit = min(canvas.width, canvas.height) / 1080
        let ctx = Art.context(canvas)
        ctx.setFillColor(light ? CGColor(gray: 1, alpha: 0.94) : CGColor(srgbRed: 0.03, green: 0.03, blue: 0.05, alpha: 0.72))
        ctx.fill(CGRect(origin: .zero, size: canvas))
        let maxW = canvas.width * 0.8
        let ink = light ? CGColor(srgbRed: 0.16, green: 0.16, blue: 0.2, alpha: 1) : CGColor(gray: 1, alpha: 1)
        let t = Art.attributed(title, size: 78 * unit, bold: true, color: ink, center: true)
        let s = Art.attributed(subtitle, size: 32 * unit, bold: false, color: ink.copy(alpha: 0.7) ?? ink, center: true)
        let ts = Art.measure(t, maxWidth: maxW), ss = Art.measure(s, maxWidth: maxW)
        let gap = 28 * unit, bar = 8 * unit
        let total = ts.height + gap + bar + gap + ss.height
        var y = (canvas.height + total) / 2
        y -= ts.height
        Art.draw(t, in: CGRect(x: (canvas.width - maxW) / 2, y: y, width: maxW, height: ts.height), ctx: ctx)
        y -= gap + bar
        ctx.setFillColor(accent)
        ctx.addPath(Art.roundedPath(CGRect(x: canvas.width / 2 - 60 * unit, y: y, width: 120 * unit, height: bar), bar / 2))
        ctx.fillPath()
        y -= gap + ss.height
        Art.draw(s, in: CGRect(x: (canvas.width - maxW) / 2, y: y, width: maxW, height: ss.height), ctx: ctx)
        return ctx.makeImage()!
    }
}
