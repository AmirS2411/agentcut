namespace AgentCut.Core;

/// <summary>
/// Collects clicks, shortcuts, scrolls and cursor samples for one take (platform hooks feed it).
/// Typed text is never stored: plain keystrokes are logged only as "typing happened".
/// Times are absolute (Clock.Now) until Finalize rebases them to the first video frame.
/// </summary>
public sealed class InputRecorder(RectD captureRect, bool wantsSteps)
{
    readonly object _gate = new();
    readonly List<InputEvent> _events = [];
    readonly List<CursorSample> _cursor = [];
    readonly List<Step> _steps = [];
    double _lastScroll;
    int _pending;

    public RectD CaptureRect { get; } = captureRect;
    public NPoint? LastCursor { get; private set; }

    public int StepCount { get { lock (_gate) return _steps.Count + _pending; } }

    public NPoint? Normalize(double gx, double gy, bool strict)
    {
        var r = CaptureRect;
        if (r.W <= 0 || r.H <= 0) return null;
        var x = (gx - r.X) / r.W;
        var y = (gy - r.Y) / r.H;
        if (strict && (x < -0.005 || x > 1.005 || y < -0.005 || y > 1.005)) return null;
        return NPoint.Clamped(x, y);
    }

    public void Cursor(double t, double gx, double gy)
    {
        var p = Normalize(gx, gy, false);
        if (p == null) return;
        lock (_gate) { _cursor.Add(new CursorSample { T = t, P = p }); LastCursor = p; }
    }

    /// <summary>A click inside the capture area. describe runs on a worker (UI Automation can be slow).</summary>
    public void Click(double t, double gx, double gy, bool right, Func<string>? describe)
    {
        var p = Normalize(gx, gy, true);
        if (p == null) return;
        lock (_gate) _events.Add(new InputEvent { T = t, Kind = right ? EventKind.RightClick : EventKind.Click, Point = p });
        if (!wantsSteps) return;
        lock (_gate) _pending++;
        _ = Task.Run(() =>
        {
            string title;
            try
            {
                var work = Task.Run(() => describe?.Invoke() ?? "");
                title = work.Wait(TimeSpan.FromSeconds(2)) ? work.Result : "";
            }
            catch { title = ""; }
            if (string.IsNullOrWhiteSpace(title)) title = right ? "Right-click here" : "Click here";
            lock (_gate)
            {
                _steps.Add(new Step { T = t, Title = title, Point = p, Origin = "auto" });
                _pending--;
            }
        });
    }

    /// <summary>shortcut: "Ctrl+S" style label. special: Enter/Tab/Esc label. Both null = plain typing.</summary>
    public void Key(double t, string? shortcut, string? special)
    {
        lock (_gate)
        {
            if (shortcut != null)
            {
                _events.Add(new InputEvent { T = t, Kind = EventKind.Shortcut, Label = shortcut });
                if (wantsSteps) _steps.Add(new Step { T = t, Title = $"Press {shortcut}", Origin = "auto" });
            }
            else
            {
                _events.Add(new InputEvent { T = t, Kind = EventKind.Key, Label = special });
            }
        }
    }

    public void Scroll(double t, double gx, double gy)
    {
        lock (_gate)
        {
            if (t - _lastScroll > 0.25)
                _events.Add(new InputEvent { T = t, Kind = EventKind.Scroll, Point = Normalize(gx, gy, false) });
            _lastScroll = t;
        }
    }

    /// <summary>Waits for pending click descriptions (UI Automation lookups) to land.</summary>
    public async Task DrainAsync(TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            lock (_gate) if (_pending == 0) return;
            await Task.Delay(50);
        }
    }

    /// <summary>Converts absolute times to recording-relative times and post-processes steps.</summary>
    public (EventLog Log, List<Step> Steps) Finalize(double t0)
    {
        lock (_gate)
        {
            var log = new EventLog
            {
                Events = _events.Select(e => e.Shifted(-t0)).Where(e => e.T >= 0).OrderBy(e => e.T).ToList(),
                Cursor = _cursor.Select(c => new CursorSample { T = c.T - t0, P = c.P }).Where(c => c.T >= 0).ToList(),
            };
            var rel = _steps.Select(s => { var c = s.Clone(); c.T -= t0; return c; })
                .Where(s => s.T >= 0).OrderBy(s => s.T).ToList();
            return (log, PostProcess(rel, log.Events));
        }
    }

    public static List<Step> PostProcess(List<Step> input, List<InputEvent> events)
    {
        // Merge double-clicks.
        var output = new List<Step>();
        foreach (var s in input)
        {
            if (output.Count > 0)
            {
                var last = output[^1];
                if (last.Origin == "auto" && s.Origin == "auto" && s.T - last.T < 0.45 &&
                    last.Point is { } a && s.Point is { } b && Math.Abs(a.X - b.X) < 0.01 && Math.Abs(a.Y - b.Y) < 0.01 &&
                    last.Title.StartsWith("Click", StringComparison.Ordinal))
                {
                    last.Title = "Double-click" + last.Title["Click".Length..];
                    continue;
                }
            }
            output.Add(s);
        }
        // Add a typing hint after clicks on text fields.
        var clickTimes = events.Where(e => e.Kind == EventKind.Click).Select(e => e.T).ToList();
        foreach (var s in output.Where(s => s.Title.EndsWith(" field", StringComparison.Ordinal) && s.Detail == null))
        {
            var start = s.T;
            var next = clickTimes.Where(c => c > start + 0.3).DefaultIfEmpty(double.PositiveInfinity).First();
            if (events.Any(e => e.Kind == EventKind.Key && e.T > start && e.T < Math.Min(next, start + 8)))
                s.Detail = "Type the required text.";
        }
        return output;
    }
}
