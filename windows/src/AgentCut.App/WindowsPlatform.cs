using System.IO;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Windows.Automation;
using AgentCut.Core;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace AgentCut.App;

/// <summary>Windows capture (ffmpeg gdigrab), WASAPI audio, low-level input hooks and UI Automation labels.</summary>
public sealed class WindowsPlatform : IPlatform
{
    public string OsName => "Windows";

    /// <summary>Raised on the calling thread before capture starts / after it stops (used to hide AgentCut windows).</summary>
    public event Action<bool>? CaptureActive;

    public Dictionary<string, bool> Permissions => new() { ["screen_recording"] = true, ["accessibility"] = true };

    public void RequestPermissions() { } // Windows needs no capture or accessibility permission.

    public void Open(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); } catch { }
    }

    static readonly int SelfPid = Environment.ProcessId;

    // Sources

    sealed record Win(IntPtr Hwnd, string Title, string Process, string AppName, Native.RECT Rect, uint Pid);

    static readonly ConcurrentDictionary<uint, (string Name, string Desc)> ProcCache = new();

    static (string Name, string Desc) ProcessInfo(uint pid)
    {
        if (ProcCache.TryGetValue(pid, out var v)) return v;
        string name = "app", desc = "";
        try
        {
            using var p = Process.GetProcessById((int)pid);
            name = p.ProcessName;
            try { desc = p.MainModule?.FileVersionInfo.FileDescription ?? ""; } catch { }
        }
        catch { }
        if (string.IsNullOrWhiteSpace(desc)) desc = name.Length > 0 ? char.ToUpper(name[0]) + name[1..] : name;
        v = (name, desc.Trim());
        ProcCache[pid] = v;
        return v;
    }

    /// <summary>Visible top-level app windows in z-order (front first), excluding AgentCut itself.</summary>
    static List<Win> Windows()
    {
        var list = new List<Win>();
        Native.EnumWindows((h, _) =>
        {
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h) || Native.Cloaked(h)) return true;
            if (Native.GetWindow(h, 4) != IntPtr.Zero) return true; // owned popups
            if ((Native.GetWindowLong(h, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) != 0) return true;
            var title = Native.Title(h);
            if (title.Length == 0 || title == "Program Manager") return true;
            Native.GetWindowThreadProcessId(h, out var pid);
            if (pid == SelfPid) return true;
            var r = Native.Bounds(h);
            if (r.Width < 200 || r.Height < 150) return true;
            var (name, desc) = ProcessInfo(pid);
            list.Add(new Win(h, title, name, desc, r, pid));
            return true;
        }, IntPtr.Zero);
        return list;
    }

    static List<System.Windows.Forms.Screen> Screens() =>
        System.Windows.Forms.Screen.AllScreens.OrderBy(s => s.Primary ? 0 : 1).ThenBy(s => s.Bounds.X).ToList();

    public Task<List<SourceInfo>> ListSourcesAsync() => Task.Run(() =>
    {
        var output = new List<SourceInfo>();
        var screens = Screens();
        for (var i = 0; i < screens.Count; i++)
        {
            var s = screens[i];
            output.Add(new SourceInfo
            {
                Kind = SourceKind.Display, Id = (i + 1).ToString(CultureInfo.InvariantCulture),
                Name = $"Display {i + 1}" + (s.Primary ? " (main)" : ""),
                Detail = $"{s.Bounds.Width}×{s.Bounds.Height} · {s.DeviceName.TrimStart('\\', '.')}",
                Width = s.Bounds.Width, Height = s.Bounds.Height,
            });
        }
        var wins = Windows();
        foreach (var w in wins)
            output.Add(new SourceInfo
            {
                Kind = SourceKind.Window, Id = w.Hwnd.ToInt64().ToString(CultureInfo.InvariantCulture), Name = w.Title,
                Detail = w.AppName, Width = w.Rect.Width, Height = w.Rect.Height,
            });
        foreach (var g in wins.GroupBy(w => w.Process, StringComparer.OrdinalIgnoreCase))
            output.Add(new SourceInfo { Kind = SourceKind.App, Id = g.Key, Name = g.First().AppName, Detail = g.Key + ".exe" });
        return output;
    });

    // Capture

    sealed record Target(RectD Rect, string Description, bool IsMobile, string? Url);

    static readonly HashSet<string> Browsers = new(StringComparer.OrdinalIgnoreCase)
        { "chrome", "msedge", "brave", "firefox", "opera", "vivaldi", "arc", "chromium" };

    static Target Resolve(SourceSpec spec)
    {
        switch (spec.Kind)
        {
            case SourceKind.Display:
            {
                var screens = Screens();
                System.Windows.Forms.Screen? s = null;
                if (int.TryParse(spec.Id, out var n) && n >= 1 && n <= screens.Count) s = screens[n - 1];
                else if (!string.IsNullOrWhiteSpace(spec.Id))
                    s = screens.FirstOrDefault(x => x.DeviceName.Contains(spec.Id, StringComparison.OrdinalIgnoreCase))
                        ?? throw new AgentCutException("Display not found. Call list_sources for valid ids.");
                s ??= screens[0];
                var b = s.Bounds;
                return new Target(new RectD(b.X, b.Y, b.Width, b.Height), $"Display {screens.IndexOf(s) + 1}", false, null);
            }
            case SourceKind.Region:
            {
                var r = spec.Rect;
                if (r is not { Length: 4 } || r[2] < 16 || r[3] < 16) throw new AgentCutException("region needs [x, y, width, height] in screen pixels");
                return new Target(new RectD(r[0], r[1], r[2], r[3]), $"Region {r[2]:0}×{r[3]:0}", false, null);
            }
            case SourceKind.Window or SourceKind.App:
            {
                var wins = Windows();
                Win? w;
                var q = spec.Id?.Trim() ?? "";
                if (spec.Kind == SourceKind.Window && long.TryParse(q, out var hv))
                    w = wins.FirstOrDefault(x => x.Hwnd.ToInt64() == hv);
                else if (q.Length > 0)
                {
                    var exe = q.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? q[..^4] : q;
                    w = spec.Kind == SourceKind.App
                        ? wins.FirstOrDefault(x => x.Process.Equals(exe, StringComparison.OrdinalIgnoreCase))
                          ?? wins.FirstOrDefault(x => x.AppName.Contains(q, StringComparison.OrdinalIgnoreCase))
                        : wins.FirstOrDefault(x => x.Title.Contains(q, StringComparison.OrdinalIgnoreCase))
                          ?? wins.FirstOrDefault(x => x.AppName.Contains(q, StringComparison.OrdinalIgnoreCase))
                          ?? wins.FirstOrDefault(x => x.Process.Equals(exe, StringComparison.OrdinalIgnoreCase));
                }
                else
                {
                    var fg = Native.GetForegroundWindow();
                    w = wins.FirstOrDefault(x => x.Hwnd == fg) ?? wins.FirstOrDefault();
                }
                if (w == null)
                    throw new AgentCutException(spec.Kind == SourceKind.App
                        ? $"App {q} not found or has no windows"
                        : "Window not found. Call list_sources for valid ids.");
                var rect = new RectD(w.Rect.Left, w.Rect.Top, w.Rect.Width, w.Rect.Height);
                var name = w.Title.Contains(w.AppName, StringComparison.OrdinalIgnoreCase) ? w.Title : $"{w.AppName} · {w.Title}";
                // Browsers: record only the web page (no tab strip, toolbar or extension badges).
                if (Browsers.Contains(w.Process) && Settings.Current.WebContentOnly && Uia.WebArea(w.Hwnd, rect) is { } web)
                {
                    var host = web.Url != null && Uri.TryCreate(web.Url, UriKind.Absolute, out var u) ? u.Host : null;
                    return new Target(web.Rect, host ?? name, web.Rect.W < 600 && web.Rect.H > web.Rect.W, web.Url);
                }
                return new Target(rect, name, false, null);
            }
            default:
                throw new AgentCutException("iPhone/iPad capture is only available in AgentCut for Mac.");
        }
    }

    static RectD ClipToDesktop(RectD r)
    {
        double vx = Native.GetSystemMetrics(Native.SM_XVIRTUALSCREEN), vy = Native.GetSystemMetrics(Native.SM_YVIRTUALSCREEN);
        double vw = Native.GetSystemMetrics(Native.SM_CXVIRTUALSCREEN), vh = Native.GetSystemMetrics(Native.SM_CYVIRTUALSCREEN);
        var x = Math.Max(r.X, vx); var y = Math.Max(r.Y, vy);
        var right = Math.Min(r.MaxX, vx + vw); var bottom = Math.Min(r.MaxY, vy + vh);
        var w = ((int)(right - x)) & ~1; var h = ((int)(bottom - y)) & ~1;
        if (w < 16 || h < 16) throw new AgentCutException("The source is off screen. Move the window onto a display and try again.");
        return new RectD(Math.Round(x), Math.Round(y), w, h);
    }

    public async Task<ICapture> StartCaptureAsync(SourceSpec spec, string projectDir, bool systemAudio, bool microphone)
    {
        var target = await Task.Run(() => Resolve(spec));
        var rect = ClipToDesktop(target.Rect);
        int w = (int)rect.W, h = (int)rect.H;
        var fps = Settings.Current.CaptureFps > 0 ? Settings.Current.CaptureFps : (w * h > 2560 * 1440 ? 30 : 60);
        var audio = new List<IAudioRecorder>();
        try
        {
            if (systemAudio) audio.Add(new WasapiRecorder(Path.Combine(projectDir, "system.wav"), loopback: true));
            if (microphone) audio.Add(new WasapiRecorder(Path.Combine(projectDir, "mic.wav"), loopback: false));
        }
        catch (Exception e)
        {
            foreach (var a in audio) a.Stop();
            throw new AgentCutException($"Could not start audio capture: {e.Message}");
        }
        var inv = CultureInfo.InvariantCulture;
        var cap = new FfmpegCapture(
            ["-f", "gdigrab", "-framerate", fps.ToString(inv), "-draw_mouse", "1",
             "-offset_x", ((int)rect.X).ToString(inv), "-offset_y", ((int)rect.Y).ToString(inv),
             "-video_size", $"{w}x{h}", "-i", "desktop"],
            rect, w, h, fps, projectDir, audio)
        {
            Description = target.Description, IsMobile = target.IsMobile, PageUrl = target.Url,
        };
        CaptureActive?.Invoke(true);
        try { await cap.StartAsync(); }
        catch
        {
            CaptureActive?.Invoke(false);
            throw;
        }
        return new CaptureHandle(cap, () => CaptureActive?.Invoke(false));
    }

    sealed class CaptureHandle(FfmpegCapture inner, Action onStopped) : ICapture
    {
        public RectD CaptureRect => inner.CaptureRect;
        public int PixelWidth => inner.PixelWidth;
        public int PixelHeight => inner.PixelHeight;
        public string Description => inner.Description;
        public bool IsMobile => inner.IsMobile;
        public string? PageUrl => inner.PageUrl;
        public double StartedAt => inner.StartedAt;
        public async Task StopAsync()
        {
            try { await inner.StopAsync(); }
            finally { onStopped(); }
        }
    }

    // Input

    public IDisposable StartInput(InputRecorder recorder) => new InputHooks(recorder);

    public string DescribeAtCursor(out double gx, out double gy)
    {
        Native.GetCursorPos(out var p);
        gx = p.X; gy = p.Y;
        var root = Native.GetAncestor(Native.WindowFromPoint(p), Native.GA_ROOT);
        Native.GetWindowThreadProcessId(root, out var pid);
        return pid == SelfPid ? "" : Uia.DescribeClick(p.X, p.Y, false);
    }
}

/// <summary>WASAPI system audio (loopback) or microphone into a WAV file.</summary>
public sealed class WasapiRecorder : IAudioRecorder
{
    readonly IWaveIn _capture;
    readonly WaveFileWriter _writer;
    readonly WasapiOut? _silence;
    readonly object _gate = new();
    bool _stopped;

    public string WavPath { get; }
    public double? StartedAt { get; private set; }

    public WasapiRecorder(string path, bool loopback)
    {
        WavPath = path;
        if (loopback)
        {
            var device = new MMDeviceEnumerator().GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            var cap = new WasapiLoopbackCapture(device);
            _capture = cap;
            // Loopback delivers nothing while the device is idle; a silent stream keeps the clock running.
            _silence = new WasapiOut(device, AudioClientShareMode.Shared, true, 100);
            _silence.Init(new SilenceProvider(cap.WaveFormat));
            _silence.Play();
        }
        else
        {
            _capture = new WasapiCapture(new MMDeviceEnumerator().GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications));
        }
        _writer = new WaveFileWriter(path, _capture.WaveFormat);
        _capture.DataAvailable += (_, e) =>
        {
            lock (_gate)
            {
                if (_stopped || e.BytesRecorded == 0) return;
                StartedAt ??= Clock.Now - (double)e.BytesRecorded / _capture.WaveFormat.AverageBytesPerSecond;
                _writer.Write(e.Buffer, 0, e.BytesRecorded);
            }
        };
        _capture.StartRecording();
    }

    public void Stop()
    {
        lock (_gate)
        {
            if (_stopped) return;
            _stopped = true;
        }
        try { _capture.StopRecording(); } catch { }
        try { _silence?.Stop(); _silence?.Dispose(); } catch { }
        lock (_gate) _writer.Dispose();
        _capture.Dispose();
    }
}

/// <summary>Global low-level mouse and keyboard hooks on a dedicated message-loop thread.</summary>
public sealed class InputHooks : IDisposable
{
    readonly InputRecorder _rec;
    readonly Thread _thread;
    readonly BlockingCollection<Action> _work = new();
    readonly CancellationTokenSource _cts = new();
    uint _threadId;
    Native.HookProc? _mouseProc, _keyProc;

    public InputHooks(InputRecorder rec)
    {
        _rec = rec;
        _thread = new Thread(HookLoop) { IsBackground = true, Name = "AgentCut input hooks" };
        _thread.Start();
        new Thread(() =>
        {
            try { foreach (var a in _work.GetConsumingEnumerable(_cts.Token)) try { a(); } catch { } }
            catch (OperationCanceledException) { }
        }) { IsBackground = true, Name = "AgentCut input worker" }.Start();
        _ = Task.Run(async () =>
        {
            while (!_cts.IsCancellationRequested)
            {
                if (Native.GetCursorPos(out var p)) _rec.Cursor(Clock.Now, p.X, p.Y);
                await Task.Delay(33);
            }
        });
    }

    void HookLoop()
    {
        _threadId = Native.GetCurrentThreadId();
        _mouseProc = MouseProc;
        _keyProc = KeyProc;
        var mod = Native.GetModuleHandle(null);
        var hm = Native.SetWindowsHookEx(Native.WH_MOUSE_LL, _mouseProc, mod, 0);
        var hk = Native.SetWindowsHookEx(Native.WH_KEYBOARD_LL, _keyProc, mod, 0);
        while (Native.GetMessage(out _, IntPtr.Zero, 0, 0) > 0) { }
        if (hm != IntPtr.Zero) Native.UnhookWindowsHookEx(hm);
        if (hk != IntPtr.Zero) Native.UnhookWindowsHookEx(hk);
    }

    IntPtr MouseProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            var msg = (int)wParam;
            if (msg is Native.WM_LBUTTONDOWN or Native.WM_RBUTTONDOWN or Native.WM_MOUSEWHEEL or Native.WM_MOUSEHWHEEL)
            {
                var data = System.Runtime.InteropServices.Marshal.PtrToStructure<Native.MSLLHOOKSTRUCT>(lParam);
                var t = Clock.Now;
                int x = data.pt.X, y = data.pt.Y;
                _work.Add(() => HandleMouse(msg, t, x, y));
            }
        }
        return Native.CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    void HandleMouse(int msg, double t, int x, int y)
    {
        if (msg is Native.WM_MOUSEWHEEL or Native.WM_MOUSEHWHEEL) { _rec.Scroll(t, x, y); return; }
        // Clicks on AgentCut's own HUD or window are not part of the tutorial.
        var root = Native.GetAncestor(Native.WindowFromPoint(new Native.POINT { X = x, Y = y }), Native.GA_ROOT);
        Native.GetWindowThreadProcessId(root, out var pid);
        if (pid == Environment.ProcessId) return;
        var right = msg == Native.WM_RBUTTONDOWN;
        _rec.Click(t, x, y, right, () => Uia.DescribeClick(x, y, right));
    }

    IntPtr KeyProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && (int)wParam is Native.WM_KEYDOWN or Native.WM_SYSKEYDOWN)
        {
            var k = System.Runtime.InteropServices.Marshal.PtrToStructure<Native.KBDLLHOOKSTRUCT>(lParam);
            var t = Clock.Now;
            var (shortcut, special, plain) = KeyLabel.Label(k.vkCode, k.scanCode, (k.flags & 0x20) != 0, (k.flags & 1) != 0);
            if (shortcut != null || special != null || plain)
            {
                if (shortcut is not ("Ctrl+Alt+Shift+R" or "Ctrl+Alt+Shift+S")) // AgentCut's own hotkeys
                    _work.Add(() => _rec.Key(t, shortcut, special));
            }
        }
        return Native.CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    public void Dispose()
    {
        if (_threadId != 0) Native.PostThreadMessage(_threadId, Native.WM_QUIT, IntPtr.Zero, IntPtr.Zero);
        // Let queued events land before the worker stops.
        var deadline = DateTime.UtcNow.AddSeconds(1);
        while (_work.Count > 0 && DateTime.UtcNow < deadline) Thread.Sleep(20);
        _cts.Cancel();
    }
}

/// <summary>Key labels. Plain typing is reported only as "typing happened", never which key.</summary>
public static class KeyLabel
{
    static readonly Dictionary<uint, string> Named = new()
    {
        [0x0D] = "Enter", [0x09] = "Tab", [0x1B] = "Esc", [0x08] = "Backspace", [0x2E] = "Del", [0x2D] = "Ins",
        [0x20] = "Space", [0x25] = "←", [0x27] = "→", [0x28] = "↓", [0x26] = "↑", [0x21] = "PgUp", [0x22] = "PgDn",
        [0x24] = "Home", [0x23] = "End", [0x2C] = "PrtSc",
    };
    static readonly HashSet<uint> Modifiers = [0x10, 0x11, 0x12, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0x5B, 0x5C, 0x14, 0x90, 0x91];
    static readonly HashSet<uint> Special = [0x0D, 0x09, 0x1B];

    /// <summary>(shortcut, specialKey, plainTyping). Modifier-only presses return all empty.</summary>
    public static (string? Shortcut, string? Special, bool Plain) Label(uint vk, uint scan, bool altFlag, bool extended)
    {
        if (Modifiers.Contains(vk)) return (null, null, false);
        bool ctrl = Native.Down(0x11), alt = altFlag || Native.Down(0x12), shift = Native.Down(0x10), win = Native.Down(0x5B) || Native.Down(0x5C);
        var mods = new StringBuilder();
        if (ctrl) mods.Append("Ctrl+");
        if (alt) mods.Append("Alt+");
        if (shift) mods.Append("Shift+");
        if (win) mods.Append("Win+");
        var key = Name(vk, scan, extended);
        if ((ctrl || alt || win) && key.Length > 0) return (mods + key, null, false);
        if (vk is >= 0x70 and <= 0x87) return (mods + key, null, false); // function keys are commands
        if (Special.Contains(vk)) return (null, (shift ? "Shift+" : "") + key, false);
        return (null, null, true);
    }

    static string Name(uint vk, uint scan, bool extended)
    {
        if (Named.TryGetValue(vk, out var n)) return n;
        if (vk is >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A) return ((char)vk).ToString();
        if (vk is >= 0x70 and <= 0x87) return $"F{vk - 0x6F}";
        var sb = new StringBuilder(32);
        var lp = (int)(scan << 16) | (extended ? 1 << 24 : 0);
        return Native.GetKeyNameText(lp, sb, sb.Capacity) > 0 ? sb.ToString() : "";
    }
}

/// <summary>UI Automation: names for clicked controls and the web content area of browser windows.</summary>
public static class Uia
{
    static string? Clean(string? s)
    {
        var t = s?.Replace('\n', ' ').Replace('\r', ' ').Trim();
        return string.IsNullOrEmpty(t) ? null : t;
    }

    static string Truncate(string s) => s.Length > 48 ? s[..45] + "…" : s;

    static string AppNameAt(int x, int y)
    {
        var root = Native.GetAncestor(Native.WindowFromPoint(new Native.POINT { X = x, Y = y }), Native.GA_ROOT);
        Native.GetWindowThreadProcessId(root, out var pid);
        try
        {
            using var p = Process.GetProcessById((int)pid);
            var d = "";
            try { d = p.MainModule?.FileVersionInfo.FileDescription ?? ""; } catch { }
            return string.IsNullOrWhiteSpace(d) ? p.ProcessName : d.Trim();
        }
        catch { return ""; }
    }

    static string? Label(AutomationElement e, ControlType type)
    {
        var c = e.Current;
        // Never read field values: they can hold typed text.
        if (type == ControlType.Edit) return Clean(c.Name) ?? Clean(c.HelpText);
        return Clean(c.Name) ?? Clean(c.HelpText);
    }

    public static string DescribeClick(int x, int y, bool right)
    {
        var verb = right ? "Right-click" : "Click";
        var app = AppNameAt(x, y);
        var fallback = app.Length > 0 ? $"{verb} in {app}" : $"{verb} here";
        try
        {
            var el = AutomationElement.FromPoint(new System.Windows.Point(x, y));
            if (el == null) return fallback;
            var type = el.Current.ControlType;
            var text = Label(el, type);
            var stop = new[] { ControlType.Window, ControlType.Document, ControlType.Pane, ControlType.TitleBar };
            var walker = TreeWalker.ControlViewWalker;
            for (var hops = 0; text == null && hops < 3; hops++)
            {
                var parent = walker.GetParent(el);
                if (parent == null) break;
                var pt = parent.Current.ControlType;
                if (stop.Contains(pt)) break;
                el = parent;
                if (Label(parent, pt) is { } t) { text = t; type = pt; }
            }
            if (text == null) return fallback;
            var q = $"“{Truncate(text)}”";
            if (type == ControlType.Button || type == ControlType.SplitButton) return $"{verb} the {q} button";
            if (type == ControlType.Hyperlink) return $"{verb} the {q} link";
            if (type == ControlType.Edit) return $"{verb} the {q} field";
            if (type == ControlType.CheckBox) return $"Toggle {q}";
            if (type == ControlType.RadioButton || type == ControlType.TabItem || type == ControlType.ListItem ||
                type == ControlType.TreeItem || type == ControlType.DataItem) return $"Select {q}";
            if (type == ControlType.ComboBox) return $"Open the {q} menu";
            if (type == ControlType.MenuItem)
            {
                var parent = walker.GetParent(el);
                return parent?.Current.ControlType == ControlType.MenuBar ? $"Open the {q} menu" : $"Choose {q}";
            }
            if (type == ControlType.Image) return $"{verb} the {q} image";
            return $"{verb} {q}";
        }
        catch
        {
            return fallback;
        }
    }

    public sealed record Web(RectD Rect, string? Url);

    /// <summary>Bounds (screen pixels) and URL of the page area inside a browser window, or null.</summary>
    public static Web? WebArea(IntPtr hwnd, RectD window)
    {
        var task = Task.Run(() =>
        {
            var root = AutomationElement.FromHandle(hwnd);
            var doc = root.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Document));
            if (doc == null) return null;
            var b = doc.Current.BoundingRectangle;
            if (b.IsEmpty || b.Width < 200 || b.Height < 150) return null;
            double x = Math.Max(b.X, window.X), y = Math.Max(b.Y, window.Y);
            double r = Math.Min(b.X + b.Width, window.MaxX), btm = Math.Min(b.Y + b.Height, window.MaxY);
            if (r - x < 200 || btm - y < 150) return null;
            string? url = null;
            try
            {
                var edits = root.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Edit));
                foreach (AutomationElement e in edits)
                {
                    var name = e.Current.Name ?? "";
                    if (!name.Contains("address", StringComparison.OrdinalIgnoreCase)) continue;
                    if (e.TryGetCurrentPattern(ValuePattern.Pattern, out var vp))
                    {
                        var v = ((ValuePattern)vp).Current.Value?.Trim();
                        if (!string.IsNullOrEmpty(v) && !v.Contains(' '))
                            url = v.Contains("://", StringComparison.Ordinal) ? v : "https://" + v;
                    }
                    break;
                }
            }
            catch { }
            return new Web(new RectD(Math.Round(x), Math.Round(y), Math.Round(r - x), Math.Round(btm - y)), url);
        });
        try { return task.Wait(TimeSpan.FromSeconds(3)) ? task.Result : null; }
        catch { return null; }
    }
}
