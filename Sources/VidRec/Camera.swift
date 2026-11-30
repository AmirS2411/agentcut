import Foundation

struct CameraState {
    var scale: Double
    var cx: Double   // normalized focus center, top-left origin
    var cy: Double
}

/// Activity sampled from the video itself (frame differencing): where pixels change and how much.
struct ActivitySample {
    var t: Double
    var x: Double
    var y: Double
    var area: Double   // fraction of the frame that changed
}

/// Plans a smooth virtual camera (auto-zoom + auto-focus).
/// Zoom windows open on clicks, typing, agent steps and sustained localized on-screen activity.
/// Inside a window the focus comes from (in order): an imminent click, a moving cursor, localized activity.
/// Page-wide changes (navigation, scrolling) zoom out. Focus is biased toward the center so the subject
/// never parks against an edge, and everything is smoothed with critically damped springs.
struct CameraPlanner {
    var events: [InputEvent]
    var cursor: [CursorSample]
    var activity: [ActivitySample] = []
    var duration: Double
    var fps: Double
    var zoomScale: Double
    var autoZoom: Bool
    var follow: Bool
    var alwaysFollow: Bool
    /// Fraction of the source visible at scale 1 (below 1 when content is aspect-filled).
    var visibleX: Double
    var visibleY: Double

    private struct Window { var start: Double; var end: Double; var scale: Double }

    func cursorAt(_ t: Double) -> NPoint? {
        guard let first = cursor.first, let last = cursor.last else { return nil }
        if t <= first.t { return first.p }
        if t >= last.t { return last.p }
        var lo = 0, hi = cursor.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cursor[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = cursor[lo], b = cursor[hi]
        let f = (t - a.t) / max(1e-6, b.t - a.t)
        return NPoint(x: a.p.x + (b.p.x - a.p.x) * f, y: a.p.y + (b.p.y - a.p.y) * f)
    }

    private func cursorMoving(_ t: Double) -> Bool {
        guard let a = cursorAt(t - 0.5), let b = cursorAt(t) else { return false }
        return abs(a.x - b.x) + abs(a.y - b.y) > 0.01
    }

    private func isLocal(_ a: ActivitySample) -> Bool { a.area > 0.002 && a.area < 0.18 }

    private func localActivity(near t: Double) -> NPoint? {
        let near = activity.filter { abs($0.t - t) <= 0.35 && isLocal($0) }
        guard !near.isEmpty else { return nil }
        let w = near.reduce(0) { $0 + $1.area }
        return NPoint(x: near.reduce(0) { $0 + $1.x * $1.area } / w, y: near.reduce(0) { $0 + $1.y * $1.area } / w)
    }

    func plan() -> [CameraState] {
        alwaysFollow ? planFollow() : planShots()
    }

    // MARK: Editor-style camera: one calm shot per step

    private struct Key { var t: Double; var s: Double; var x: Double; var y: Double }

    private func smoother(_ x: Double) -> Double {
        let v = min(max(x, 0), 1)
        return v * v * v * (v * (v * 6 - 15) + 10)
    }

    private func target(_ p: NPoint, scale: Double) -> (Double, Double) {
        let halfW = min(0.5, visibleX * 0.5 / scale), halfH = min(0.5, visibleY * 0.5 / scale)
        let bx = p.x * 0.8 + 0.5 * 0.2, by = p.y * 0.8 + 0.5 * 0.2
        return (min(max(bx, halfW), 1 - halfW), min(max(by, halfH), 1 - halfH))
    }

    /// Clicks and steps become shots: ease in (0.9 s), hold perfectly still, then either pan straight to the next
    /// nearby shot or ease back out (1 s). No cursor chasing, no re-centering during a hold.
    func planShots() -> [CameraState] {
        struct Shot { var first: Double; var last: Double; var end: Double; var p: NPoint; var scale: Double; var pageChange = false }
        let zoom = autoZoom ? zoomScale : 1
        var anchors: [(Double, NPoint, Double)] = []
        if zoom > 1.01 {
            for e in events where e.kind == .click || e.kind == .rightClick {
                if let p = e.point { anchors.append((e.t, p, zoom)) }
            }
        }
        for e in events where e.kind == .zoom { anchors.append((e.t, e.point ?? NPoint(x: 0.5, y: 0.5), max(1, e.scale ?? zoomScale))) }
        anchors.sort { $0.0 < $1.0 }
        let typing = events.filter { $0.kind == .key || $0.kind == .shortcut }.map { $0.t }
        let calm = events.filter { $0.kind == .scroll }.map { $0.t } + activity.filter { $0.area >= 0.3 }.map { $0.t }

        var shots: [Shot] = []
        for (t, p, sc) in anchors {
            if var cur = shots.last, t - cur.last <= 3.0,
               abs(p.x - cur.p.x) < visibleX * 0.5 / sc * 0.8, abs(p.y - cur.p.y) < visibleY * 0.5 / sc * 0.8 {
                cur.last = t
                cur.end = t + 2.8
                shots[shots.count - 1] = cur
            } else {
                shots.append(Shot(first: t, last: t, end: t + 2.8, p: p, scale: sc))
            }
        }
        for i in shots.indices {
            // Typing keeps the shot; a page-wide change (navigation, scroll) ends it.
            if let lastKey = typing.filter({ $0 > shots[i].first && $0 < shots[i].end + 1.5 }).max() {
                shots[i].end = max(shots[i].end, lastKey + 1.2)
            }
            if let c = calm.filter({ $0 > shots[i].last + 0.4 && $0 < shots[i].end }).min() {
                shots[i].end = max(shots[i].last + 0.8, c)
                shots[i].pageChange = true
            }
            if i + 1 < shots.count { shots[i].end = min(shots[i].end, shots[i + 1].first - 0.9) }
            shots[i].end = min(shots[i].end, duration)
        }

        var keys: [Key] = [Key(t: 0, s: 1, x: 0.5, y: 0.5)]
        for (i, sh) in shots.enumerated() {
            let (tx, ty) = target(sh.p, scale: sh.scale)
            let start = max(keys.last!.t, sh.first - 0.9)
            keys.append(Key(t: start, s: keys.last!.s, x: keys.last!.x, y: keys.last!.y))
            keys.append(Key(t: max(start + 0.5, sh.first), s: sh.scale, x: tx, y: ty))
            let holdEnd = max(keys.last!.t, sh.end)
            keys.append(Key(t: holdEnd, s: sh.scale, x: tx, y: ty))
            let next = i + 1 < shots.count ? shots[i + 1] : nil
            if let n = next, !sh.pageChange, n.first - 0.9 - holdEnd < 1.2 {
                continue   // stay zoomed; the next shot pans straight across
            }
            keys.append(Key(t: holdEnd + 1.0, s: 1, x: 0.5, y: 0.5))
        }
        keys.append(Key(t: max(duration, keys.last!.t) + 1, s: keys.last!.s, x: keys.last!.x, y: keys.last!.y))

        let n = max(1, Int((duration * fps).rounded(.up)))
        var out: [CameraState] = []
        out.reserveCapacity(n)
        var k = 0
        for i in 0..<n {
            let t = Double(i) / fps
            while k + 1 < keys.count - 1 && keys[k + 1].t <= t { k += 1 }
            let a = keys[k], b = keys[min(k + 1, keys.count - 1)]
            let f = b.t > a.t ? smoother((t - a.t) / (b.t - a.t)) : 1
            let sc = a.s + (b.s - a.s) * f
            var cx = a.x + (b.x - a.x) * f, cy = a.y + (b.y - a.y) * f
            let chw = min(0.5, visibleX * 0.5 / sc), chh = min(0.5, visibleY * 0.5 / sc)
            cx = min(max(cx, chw), 1 - chw); cy = min(max(cy, chh), 1 - chh)
            out.append(CameraState(scale: sc, cx: cx, cy: cy))
        }
        return out
    }

    // MARK: Follow camera (vertical reframing of wide content)

    func planFollow() -> [CameraState] {
        let clicks = events.filter { ($0.kind == .click || $0.kind == .rightClick) && $0.point != nil }
        let manual = events.filter { $0.kind == .zoom }
        // Page-wide changes behave like scrolls: zoom out while the page changes.
        let calm = events.filter { $0.kind == .scroll }.map { $0.t } + activity.filter { $0.area >= 0.3 }.map { $0.t }

        var windows: [Window] = []
        if autoZoom && zoomScale > 1.01 {
            for e in clicks { windows.append(Window(start: e.t - 0.5, end: e.t + 2.6, scale: zoomScale)) }
            for e in events where e.kind == .key || e.kind == .shortcut {
                windows.append(Window(start: e.t - 0.2, end: e.t + 1.8, scale: zoomScale))
            }
            // Sustained localized activity (typing, a menu opening) also earns a zoom when nothing else explains it.
            var i = 1
            while i < activity.count {
                let a = activity[i - 1], b = activity[i]
                if isLocal(a), isLocal(b), abs(a.x - b.x) < 0.15, abs(a.y - b.y) < 0.15,
                   !clicks.contains(where: { abs($0.t - a.t) < 2 }) {
                    windows.append(Window(start: a.t - 0.3, end: b.t + 1.6, scale: 1 + (zoomScale - 1) * 0.8))
                    i += 2
                } else { i += 1 }
            }
        }
        windows.sort { $0.start < $1.start }
        var merged: [Window] = []
        for w in windows {
            if var last = merged.last, w.start <= last.end + 0.9 {
                last.end = max(last.end, w.end)
                last.scale = max(last.scale, w.scale)
                merged[merged.count - 1] = last
            } else {
                merged.append(w)
            }
        }

        let n = max(1, Int((duration * fps).rounded(.up)))
        let dt = 1.0 / fps
        var out: [CameraState] = []
        out.reserveCapacity(n)

        var s = 1.0, cx = 0.5, cy = 0.5
        var vs = 0.0, vx = 0.0, vy = 0.0
        var tx = 0.5, ty = 0.5
        var wasFocused = false
        var ci = 0, wi = 0
        var lastFocus: NPoint? = nil

        for i in 0..<n {
            let t = Double(i) * dt
            while ci < clicks.count && clicks[ci].t < t { lastFocus = clicks[ci].point; ci += 1 }
            while wi < merged.count && merged[wi].end < t { wi += 1 }

            var targetScale = 1.0
            var focus: NPoint? = nil
            var snap = false
            let calmNow = calm.contains { t >= $0 - 0.15 && t <= $0 + 0.8 }

            if let m = manual.last(where: { t >= $0.t && t <= $0.t + ($0.duration ?? 3) }) {
                targetScale = max(1, m.scale ?? zoomScale)
                focus = m.point ?? cursorAt(t)
            } else if wi < merged.count, t >= merged[wi].start, !calmNow {
                targetScale = merged[wi].scale
                if ci < clicks.count, clicks[ci].t - t <= 0.6 {
                    focus = clicks[ci].point; snap = true
                } else if follow, !cursor.isEmpty, cursorMoving(t) {
                    focus = cursorAt(t)
                } else if let a = localActivity(near: t) {
                    focus = a
                } else {
                    focus = lastFocus ?? cursorAt(t)
                }
            } else if alwaysFollow {
                focus = (!cursor.isEmpty ? cursorAt(t) : nil) ?? localActivity(near: t) ?? lastFocus
            }
            if let f = focus { lastFocus = f }

            let halfW = min(0.5, visibleX * 0.5 / targetScale)
            let halfH = min(0.5, visibleY * 0.5 / targetScale)

            if var f = focus {
                // Center bias keeps context around the subject instead of pinning it to an edge.
                f = NPoint(x: f.x * 0.82 + 0.5 * 0.18, y: f.y * 0.82 + 0.5 * 0.18)
                if !wasFocused || snap {
                    tx = f.x; ty = f.y
                } else {
                    let dzX = halfW * 0.22, dzY = halfH * 0.22
                    if f.x > tx + dzX { tx = f.x - dzX } else if f.x < tx - dzX { tx = f.x + dzX }
                    if f.y > ty + dzY { ty = f.y - dzY } else if f.y < ty - dzY { ty = f.y + dzY }
                }
                wasFocused = true
            } else {
                tx = 0.5; ty = 0.5; wasFocused = false
            }
            tx = min(max(tx, halfW), 1 - halfW)
            ty = min(max(ty, halfH), 1 - halfH)

            let sub = 4
            let h = dt / Double(sub)
            let ks = 30.0, kp = 40.0
            for _ in 0..<sub {
                vs += (ks * (targetScale - s) - 2 * ks.squareRoot() * vs) * h
                s += vs * h
                vx += (kp * (tx - cx) - 2 * kp.squareRoot() * vx) * h
                cx += vx * h
                vy += (kp * (ty - cy) - 2 * kp.squareRoot() * vy) * h
                cy += vy * h
            }
            s = max(1, s)
            let chw = min(0.5, visibleX * 0.5 / s), chh = min(0.5, visibleY * 0.5 / s)
            cx = min(max(cx, chw), 1 - chw)
            cy = min(max(cy, chh), 1 - chh)
            out.append(CameraState(scale: s, cx: cx, cy: cy))
        }
        return out
    }
}
