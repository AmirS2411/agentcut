using System.Diagnostics;
using AgentCut.Core;

// Usage:
//   harness serve                 run the engine + API with a synthetic screen (test pattern)
//   harness render-all <id>       render an existing project with every built-in template
var cmd = args.FirstOrDefault() ?? "serve";
var engine = new Engine(new FakePlatform(), "0.1.1-harness");

if (cmd == "render-all")
{
    var id = args[1];
    var meta = engine.Project(id) ?? throw new Exception("no project " + id);
    foreach (var t in TemplateLibrary.BuiltIn)
    {
        var sw = Stopwatch.StartNew();
        var path = await engine.Renderer.RenderAsync(meta, new RenderOptions { Template = t }, _ => { });
        Console.WriteLine($"{t.Id}: {path} ({sw.Elapsed.TotalSeconds:0.0}s)");
    }
    return;
}

var server = new ControlServer(new ApiRouter(engine));
if (!server.Start()) { Console.Error.WriteLine("port busy"); return; }
engine.Banner += (m, err) => Console.WriteLine((err ? "ERROR " : "") + m);
Console.WriteLine($"harness listening on 127.0.0.1:{ControlServer.Port}, recordings in {ProjectStore.Root}");
await Task.Delay(Timeout.Infinite);

sealed class FakeAudio : IAudioRecorder
{
    readonly Process _p;
    public string WavPath { get; }
    public double? StartedAt { get; private set; }
    public FakeAudio(string path, int hz)
    {
        WavPath = path;
        StartedAt = Clock.Now;
        _p = Process.Start(Media.Start(["-re", "-f", "lavfi", "-i", $"sine=frequency={hz}:sample_rate=48000", "-ac", "2", path], stdin: true))!;
        _p.ErrorDataReceived += (_, _) => { };
        _p.BeginErrorReadLine();
    }
    public void Stop()
    {
        try { _p.StandardInput.Write("q"); _p.StandardInput.Close(); } catch { }
        if (!_p.WaitForExit(5000)) _p.Kill();
    }
}

sealed class FakePlatform : IPlatform
{
    public string OsName => "Harness";
    public Dictionary<string, bool> Permissions => new() { ["screen_recording"] = true, ["accessibility"] = true };
    public void RequestPermissions() { }
    public void Open(string path) => Console.WriteLine("open " + path);

    public Task<List<SourceInfo>> ListSourcesAsync() => Task.FromResult(new List<SourceInfo>
    {
        new() { Kind = SourceKind.Display, Id = "1", Name = "Test pattern (main)", Detail = "1920×1080", Width = 1920, Height = 1080 },
        new() { Kind = SourceKind.Window, Id = "4242", Name = "Fake browser", Detail = "harness", Width = 1280, Height = 800 },
    });

    public async Task<ICapture> StartCaptureAsync(SourceSpec spec, string projectDir, bool systemAudio, bool microphone)
    {
        var (w, h) = spec.Kind == SourceKind.Window ? (1280, 800) : (1920, 1080);
        var audio = new List<IAudioRecorder>();
        if (systemAudio) audio.Add(new FakeAudio(Path.Combine(projectDir, "system.wav"), 440));
        if (microphone) audio.Add(new FakeAudio(Path.Combine(projectDir, "mic.wav"), 660));
        var cap = new FfmpegCapture(["-f", "lavfi", "-i", $"testsrc2=size={w}x{h}:rate=30,realtime"],
            new RectD(0, 0, w, h), w, h, 30, projectDir, audio)
        {
            Description = spec.Kind == SourceKind.Window ? "example.com" : "Test pattern",
            PageUrl = spec.Kind == SourceKind.Window ? "https://www.example.com/signup" : null,
        };
        await cap.StartAsync();
        return cap;
    }

    /// <summary>Simulated user: cursor drifts, one real click at 2 s, a shortcut at 3 s, typing at 3.5 s.</summary>
    public IDisposable StartInput(InputRecorder rec)
    {
        var cts = new CancellationTokenSource();
        _ = Task.Run(async () =>
        {
            var start = Clock.Now;
            var clicked = false; var keyed = false; var typed = false;
            while (!cts.IsCancelled())
            {
                var t = Clock.Now - start;
                var r = rec.CaptureRect;
                rec.Cursor(Clock.Now, r.X + r.W * (0.3 + 0.2 * Math.Sin(t)), r.Y + r.H * (0.4 + 0.1 * Math.Cos(t)));
                if (!clicked && t > 2) { clicked = true; rec.Click(Clock.Now, r.X + r.W * 0.7, r.Y + r.H * 0.3, false, () => "Click the “Email” field"); }
                if (!keyed && t > 3) { keyed = true; rec.Key(Clock.Now, "Ctrl+S", null); }
                if (!typed && t > 3.5) { typed = true; rec.Key(Clock.Now, null, null); }
                await Task.Delay(33);
            }
        });
        return new Disposer(cts.Cancel);
    }

    public string DescribeAtCursor(out double gx, out double gy) { gx = 500; gy = 300; return "Click the “Save” button"; }
}

sealed class Disposer(Action a) : IDisposable { public void Dispose() => a(); }
static class CtsExt { public static bool IsCancelled(this CancellationTokenSource c) => c.IsCancellationRequested; }
