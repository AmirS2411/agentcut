namespace AgentCut.Core;

public readonly record struct CameraState(double Scale, double Cx, double Cy);

/// <summary>Activity sampled from the video itself (frame differencing): where pixels change and how much.</summary>
public readonly record struct ActivitySample(double T, double X, double Y, double Area);

/// <summary>
/// Plans a smooth virtual camera (auto-zoom + auto-focus). Straight port of the macOS CameraPlanner:
/// editor-style shots (one calm shot per step) or a spring-smoothed follow camera for reframing wide content.
/// </summary>
public sealed class CameraPlanner
{
    public List<InputEvent> Events = [];
    public List<CursorSample> Cursor = [];
    public List<ActivitySample> Activity = [];
    public double Duration;
    public double Fps;
    public double ZoomScale;
    public bool AutoZoom;
    public bool Follow;
    public bool AlwaysFollow;
    /// <summary>Fraction of the source visible at scale 1 (below 1 when content is aspect-filled).</summary>
    public double VisibleX = 1;
    public double VisibleY = 1;

    public NPoint? CursorAt(double t)
    {
        if (Cursor.Count == 0) return null;
        if (t <= Cursor[0].T) return Cursor[0].P;
        if (t >= Cursor[^1].T) return Cursor[^1].P;
        int lo = 0, hi = Cursor.Count - 1;
        while (hi - lo > 1)
        {
            var mid = (lo + hi) / 2;
            if (Cursor[mid].T <= t) lo = mid; else hi = mid;
        }
        var a = Cursor[lo]; var b = Cursor[hi];
        var f = (t - a.T) / Math.Max(1e-6, b.T - a.T);
        return new NPoint(a.P.X + (b.P.X - a.P.X) * f, a.P.Y + (b.P.Y - a.P.Y) * f);
    }

    bool CursorMoving(double t)
    {
        if (CursorAt(t - 0.5) is not { } a || CursorAt(t) is not { } b) return false;
        return Math.Abs(a.X - b.X) + Math.Abs(a.Y - b.Y) > 0.01;
    }

    static bool IsLocal(ActivitySample a) => a.Area > 0.002 && a.Area < 0.18;

    NPoint? LocalActivity(double t)
    {
        var near = Activity.Where(a => Math.Abs(a.T - t) <= 0.35 && IsLocal(a)).ToList();
        if (near.Count == 0) return null;
        var w = near.Sum(a => a.Area);
        return new NPoint(near.Sum(a => a.X * a.Area) / w, near.Sum(a => a.Y * a.Area) / w);
    }

    public List<CameraState> Plan() => AlwaysFollow ? PlanFollow() : PlanShots();

    // Editor-style camera: one calm shot per step

    record struct Key(double T, double S, double X, double Y);

    static double Smoother(double x)
    {
        var v = Math.Clamp(x, 0, 1);
        return v * v * v * (v * (v * 6 - 15) + 10);
    }

    (double, double) Target(NPoint p, double scale)
    {
        double halfW = Math.Min(0.5, VisibleX * 0.5 / scale), halfH = Math.Min(0.5, VisibleY * 0.5 / scale);
        double bx = p.X * 0.8 + 0.5 * 0.2, by = p.Y * 0.8 + 0.5 * 0.2;
        return (Math.Clamp(bx, halfW, 1 - halfW), Math.Clamp(by, halfH, 1 - halfH));
    }

    sealed class Shot
    {
        public double First, Last, End, Scale;
        public NPoint P = new();
        public bool PageChange;
    }

    /// <summary>
    /// Clicks and steps become shots: ease in (0.9 s), hold perfectly still, then either pan straight to the next
    /// nearby shot or ease back out (1 s). No cursor chasing, no re-centering during a hold.
    /// </summary>
    public List<CameraState> PlanShots()
    {
        var zoom = AutoZoom ? ZoomScale : 1;
        var anchors = new List<(double T, NPoint P, double S)>();
        if (zoom > 1.01)
            foreach (var e in Events.Where(e => e.Kind is EventKind.Click or EventKind.RightClick && e.Point != null))
                anchors.Add((e.T, e.Point!, zoom));
        foreach (var e in Events.Where(e => e.Kind == EventKind.Zoom))
            anchors.Add((e.T, e.Point ?? new NPoint(0.5, 0.5), Math.Max(1, e.Scale ?? ZoomScale)));
        anchors = anchors.OrderBy(a => a.T).ToList();
        var typing = Events.Where(e => e.Kind is EventKind.Key or EventKind.Shortcut).Select(e => e.T).ToList();
        var calm = Events.Where(e => e.Kind == EventKind.Scroll).Select(e => e.T)
            .Concat(Activity.Where(a => a.Area >= 0.3).Select(a => a.T)).ToList();

        var shots = new List<Shot>();
        foreach (var (t, p, sc) in anchors)
        {
            var cur = shots.Count > 0 ? shots[^1] : null;
            if (cur != null && t - cur.Last <= 3.0 &&
                Math.Abs(p.X - cur.P.X) < VisibleX * 0.5 / sc * 0.8 && Math.Abs(p.Y - cur.P.Y) < VisibleY * 0.5 / sc * 0.8)
            {
                cur.Last = t;
                cur.End = t + 2.8;
            }
            else
            {
                shots.Add(new Shot { First = t, Last = t, End = t + 2.8, P = p, Scale = sc });
            }
        }
        for (var i = 0; i < shots.Count; i++)
        {
            var sh = shots[i];
            // Typing keeps the shot; a page-wide change (navigation, scroll) ends it.
            var keys = typing.Where(k => k > sh.First && k < sh.End + 1.5).ToList();
            if (keys.Count > 0) sh.End = Math.Max(sh.End, keys.Max() + 1.2);
            var calms = calm.Where(c => c > sh.Last + 0.4 && c < sh.End).ToList();
            if (calms.Count > 0)
            {
                sh.End = Math.Max(sh.Last + 0.8, calms.Min());
                sh.PageChange = true;
            }
            if (i + 1 < shots.Count) sh.End = Math.Min(sh.End, shots[i + 1].First - 0.9);
            sh.End = Math.Min(sh.End, Duration);
        }

        var ks = new List<Key> { new(0, 1, 0.5, 0.5) };
        for (var i = 0; i < shots.Count; i++)
        {
            var sh = shots[i];
            var (tx, ty) = Target(sh.P, sh.Scale);
            var start = Math.Max(ks[^1].T, sh.First - 0.9);
            ks.Add(new Key(start, ks[^1].S, ks[^1].X, ks[^1].Y));
            ks.Add(new Key(Math.Max(start + 0.5, sh.First), sh.Scale, tx, ty));
            var holdEnd = Math.Max(ks[^1].T, sh.End);
            ks.Add(new Key(holdEnd, sh.Scale, tx, ty));
            var next = i + 1 < shots.Count ? shots[i + 1] : null;
            if (next != null && !sh.PageChange && next.First - 0.9 - holdEnd < 1.2) continue; // pan straight across
            ks.Add(new Key(holdEnd + 1.0, 1, 0.5, 0.5));
        }
        ks.Add(new Key(Math.Max(Duration, ks[^1].T) + 1, ks[^1].S, ks[^1].X, ks[^1].Y));

        var n = Math.Max(1, (int)Math.Ceiling(Duration * Fps));
        var output = new List<CameraState>(n);
        var k = 0;
        for (var i = 0; i < n; i++)
        {
            var t = i / Fps;
            while (k + 1 < ks.Count - 1 && ks[k + 1].T <= t) k++;
            var a = ks[k]; var b = ks[Math.Min(k + 1, ks.Count - 1)];
            var f = b.T > a.T ? Smoother((t - a.T) / (b.T - a.T)) : 1;
            var sc = a.S + (b.S - a.S) * f;
            double cx = a.X + (b.X - a.X) * f, cy = a.Y + (b.Y - a.Y) * f;
            double chw = Math.Min(0.5, VisibleX * 0.5 / sc), chh = Math.Min(0.5, VisibleY * 0.5 / sc);
            output.Add(new CameraState(sc, Math.Clamp(cx, chw, 1 - chw), Math.Clamp(cy, chh, 1 - chh)));
        }
        return output;
    }

    // Follow camera (vertical reframing of wide content)

    record struct Window(double Start, double End, double Scale);

    public List<CameraState> PlanFollow()
    {
        var clicks = Events.Where(e => e.Kind is EventKind.Click or EventKind.RightClick && e.Point != null).ToList();
        var manual = Events.Where(e => e.Kind == EventKind.Zoom).ToList();
        // Page-wide changes behave like scrolls: zoom out while the page changes.
        var calm = Events.Where(e => e.Kind == EventKind.Scroll).Select(e => e.T)
            .Concat(Activity.Where(a => a.Area >= 0.3).Select(a => a.T)).ToList();

        var windows = new List<Window>();
        if (AutoZoom && ZoomScale > 1.01)
        {
            foreach (var e in clicks) windows.Add(new Window(e.T - 0.5, e.T + 2.6, ZoomScale));
            foreach (var e in Events.Where(e => e.Kind is EventKind.Key or EventKind.Shortcut))
                windows.Add(new Window(e.T - 0.2, e.T + 1.8, ZoomScale));
            // Sustained localized activity (typing, a menu opening) also earns a zoom when nothing else explains it.
            var j = 1;
            while (j < Activity.Count)
            {
                var a = Activity[j - 1]; var b = Activity[j];
                if (IsLocal(a) && IsLocal(b) && Math.Abs(a.X - b.X) < 0.15 && Math.Abs(a.Y - b.Y) < 0.15 &&
                    !clicks.Any(c => Math.Abs(c.T - a.T) < 2))
                {
                    windows.Add(new Window(a.T - 0.3, b.T + 1.6, 1 + (ZoomScale - 1) * 0.8));
                    j += 2;
                }
                else j++;
            }
        }
        windows = windows.OrderBy(w => w.Start).ToList();
        var merged = new List<Window>();
        foreach (var w in windows)
        {
            if (merged.Count > 0 && w.Start <= merged[^1].End + 0.9)
            {
                var last = merged[^1];
                merged[^1] = last with { End = Math.Max(last.End, w.End), Scale = Math.Max(last.Scale, w.Scale) };
            }
            else merged.Add(w);
        }

        var n = Math.Max(1, (int)Math.Ceiling(Duration * Fps));
        var dt = 1.0 / Fps;
        var output = new List<CameraState>(n);
        double s = 1, cx = 0.5, cy = 0.5, vs = 0, vx = 0, vy = 0, tx = 0.5, ty = 0.5;
        var wasFocused = false;
        int ci = 0, wi = 0;
        NPoint? lastFocus = null;

        for (var i = 0; i < n; i++)
        {
            var t = i * dt;
            while (ci < clicks.Count && clicks[ci].T < t) { lastFocus = clicks[ci].Point; ci++; }
            while (wi < merged.Count && merged[wi].End < t) wi++;

            var targetScale = 1.0;
            NPoint? focus = null;
            var snap = false;
            var calmNow = calm.Any(c => t >= c - 0.15 && t <= c + 0.8);

            var m = manual.LastOrDefault(e => t >= e.T && t <= e.T + (e.Duration ?? 3));
            if (m != null)
            {
                targetScale = Math.Max(1, m.Scale ?? ZoomScale);
                focus = m.Point ?? CursorAt(t);
            }
            else if (wi < merged.Count && t >= merged[wi].Start && !calmNow)
            {
                targetScale = merged[wi].Scale;
                if (ci < clicks.Count && clicks[ci].T - t <= 0.6) { focus = clicks[ci].Point; snap = true; }
                else if (Follow && Cursor.Count > 0 && CursorMoving(t)) focus = CursorAt(t);
                else if (LocalActivity(t) is { } a) focus = a;
                else focus = lastFocus ?? CursorAt(t);
            }
            else if (AlwaysFollow)
            {
                focus = (Cursor.Count > 0 ? CursorAt(t) : null) ?? LocalActivity(t) ?? lastFocus;
            }
            if (focus != null) lastFocus = focus;

            var halfW = Math.Min(0.5, VisibleX * 0.5 / targetScale);
            var halfH = Math.Min(0.5, VisibleY * 0.5 / targetScale);

            if (focus != null)
            {
                // Center bias keeps context around the subject instead of pinning it to an edge.
                var f = new NPoint(focus.X * 0.82 + 0.5 * 0.18, focus.Y * 0.82 + 0.5 * 0.18);
                if (!wasFocused || snap) { tx = f.X; ty = f.Y; }
                else
                {
                    double dzX = halfW * 0.22, dzY = halfH * 0.22;
                    if (f.X > tx + dzX) tx = f.X - dzX; else if (f.X < tx - dzX) tx = f.X + dzX;
                    if (f.Y > ty + dzY) ty = f.Y - dzY; else if (f.Y < ty - dzY) ty = f.Y + dzY;
                }
                wasFocused = true;
            }
            else { tx = 0.5; ty = 0.5; wasFocused = false; }
            tx = Math.Clamp(tx, halfW, 1 - halfW);
            ty = Math.Clamp(ty, halfH, 1 - halfH);

            const int sub = 4;
            var h = dt / sub;
            const double kS = 30.0, kP = 40.0;
            for (var q = 0; q < sub; q++)
            {
                vs += (kS * (targetScale - s) - 2 * Math.Sqrt(kS) * vs) * h; s += vs * h;
                vx += (kP * (tx - cx) - 2 * Math.Sqrt(kP) * vx) * h; cx += vx * h;
                vy += (kP * (ty - cy) - 2 * Math.Sqrt(kP) * vy) * h; cy += vy * h;
            }
            s = Math.Max(1, s);
            double chw = Math.Min(0.5, VisibleX * 0.5 / s), chh = Math.Min(0.5, VisibleY * 0.5 / s);
            cx = Math.Clamp(cx, chw, 1 - chw);
            cy = Math.Clamp(cy, chh, 1 - chh);
            output.Add(new CameraState(s, cx, cy));
        }
        return output;
    }
}
