using System.Collections.Concurrent;
using System.Globalization;

namespace AgentCut.Core;

/// <summary>POST /record/start body (snake_case on the wire).</summary>
public sealed class StartRequest
{
    public SourceSpec? Source { get; set; }
    public string? Template { get; set; }
    public RecordMode? Mode { get; set; }
    public string? Title { get; set; }
    public bool? SystemAudio { get; set; }
    public bool? Microphone { get; set; }
    public bool? AutoRender { get; set; }
    public int? Countdown { get; set; }
}

public abstract record RenderState
{
    public sealed record Running(double Progress) : RenderState;
    public sealed record Done(string Path) : RenderState;
    public sealed record Failed(string Error) : RenderState;
}

/// <summary>One take: capture + input tracking + agent steps, merged into the project files on stop.</summary>
public sealed class RecordingSession(ProjectMeta meta, Template template, bool autoRender, IPlatform platform)
{
    public ProjectMeta Meta = meta;
    public Template Template { get; } = template;
    public bool AutoRender { get; } = autoRender;
    ICapture? _capture;
    InputRecorder? _input;
    IDisposable? _hooks;
    double _t0;
    readonly object _gate = new();
    readonly List<InputEvent> _agentEvents = [];
    readonly List<Step> _agentSteps = [];

    public int StepCount { get { lock (_gate) return (_input?.StepCount ?? 0) + _agentSteps.Count; } }
    public NPoint? CursorPoint => _input?.LastCursor;
    public InputRecorder? Input => _input;

    public async Task StartAsync()
    {
        var dir = ProjectStore.Dir(Meta.Id);
        Directory.CreateDirectory(dir);
        if (Meta.Source.Kind == SourceKind.Iphone)
            throw new AgentCutException("iPhone/iPad capture is only available in AgentCut for Mac. Record a window, an app, a region or a display.");
        var cap = await platform.StartCaptureAsync(Meta.Source, dir, Meta.SystemAudio, Meta.Microphone);
        _capture = cap;
        Meta.SourceDescription = cap.Description;
        Meta.IsMobile = cap.IsMobile;
        Meta.CaptureWidth = cap.PixelWidth;
        Meta.CaptureHeight = cap.PixelHeight;
        Meta.Url = cap.PageUrl;
        _input = new InputRecorder(cap.CaptureRect, wantsSteps: true);
        try { _hooks = platform.StartInput(_input); } catch { _hooks = null; }
        _t0 = cap.StartedAt;
        ProjectStore.Save(Meta, Meta.Id, "meta.json");
    }

    public int AddStep(string title, string? detail, NPoint? point)
    {
        var now = Clock.Now;
        lock (_gate)
        {
            _agentSteps.Add(new Step { T = now, Title = title, Detail = detail, Point = point, Origin = "agent" });
            if (point != null) _agentEvents.Add(new InputEvent { T = now, Kind = EventKind.Click, Point = point });
        }
        return StepCount;
    }

    public void AddMarker(string label)
    {
        lock (_gate) _agentEvents.Add(new InputEvent { T = Clock.Now, Kind = EventKind.Marker, Label = label });
    }

    public void AddFocus(NPoint point, double scale, double duration)
    {
        lock (_gate) _agentEvents.Add(new InputEvent { T = Clock.Now, Kind = EventKind.Zoom, Point = point, Scale = scale, Duration = duration });
    }

    public async Task<(ProjectMeta, List<Step>)> StopAsync()
    {
        _hooks?.Dispose();
        if (_capture != null)
        {
            await _capture.StopAsync();
            _t0 = _capture.StartedAt;
        }
        if (_input != null) await _input.DrainAsync(TimeSpan.FromSeconds(2.5)); // let pending UI Automation lookups land

        var (log, autoSteps) = _input?.Finalize(_t0) ?? (new EventLog(), []);
        List<Step> agent;
        lock (_gate)
        {
            log.Events.AddRange(_agentEvents.Select(e => e.Shifted(-_t0)).Where(e => e.T >= 0));
            agent = _agentSteps.Select(s => { var c = s.Clone(); c.T = Math.Max(0, s.T - _t0); return c; }).ToList();
        }
        log.Events = log.Events.OrderBy(e => e.T).ToList();

        // Agent steps win over auto steps that land within a second (agent knows intent).
        var merged = new List<Step>(agent);
        foreach (var a in autoSteps)
        {
            var hit = merged.FirstOrDefault(m => m.Origin == "agent" && Math.Abs(m.T - a.T) < 1.0);
            if (hit != null) hit.Point ??= a.Point;
            else merged.Add(a);
        }
        merged = merged.OrderBy(s => s.T).ToList();
        for (var i = 0; i < merged.Count; i++) merged[i].Id = i + 1;

        var raw = ProjectStore.RawVideo(Meta.Id);
        var info = await Media.ProbeAsync(raw);
        Meta.Duration = info.Duration > 0 ? info.Duration : await Media.DecodedDurationAsync(raw);
        Meta.CaptureWidth = info.Width;
        Meta.CaptureHeight = info.Height;
        merged = await StepShots.ExtractAsync(Meta.Id, merged, Template.Accent, Meta.Duration);

        ProjectStore.Save(log, Meta.Id, "events.json");
        ProjectStore.Save(merged, Meta.Id, "steps.json");
        if ((Meta.Mode != RecordMode.Video || Template.ExportGuide) && merged.Count > 0)
        {
            var (md, html) = GuideExporter.Export(Meta, merged);
            Meta.GuideMarkdown = Path.GetFileName(md);
            Meta.GuideHTML = Path.GetFileName(html);
        }
        ProjectStore.Save(Meta, Meta.Id, "meta.json");
        return (Meta, merged);
    }
}

/// <summary>App state shared by the UI, HUD, hotkeys and the HTTP API (port of the macOS AppModel).</summary>
public sealed class Engine
{
    public static Engine Shared { get; private set; } = null!;

    public IPlatform Platform { get; }
    public string Version { get; }
    public Renderer Renderer { get; } = new();

    public List<SourceInfo> Sources { get; private set; } = [];
    public List<ProjectMeta> Projects { get; private set; } = [];
    public List<Template> Templates { get; private set; } = TemplateLibrary.All();
    public bool IsRecording { get; private set; }
    public bool IsFinishing { get; private set; }
    public int Countdown { get; private set; }
    public string CurrentTitle { get; private set; } = "";
    public ConcurrentDictionary<string, RenderState> RenderStates { get; } = new();

    RecordingSession? _session;
    DateTime _startDate;
    readonly SemaphoreSlim _lock = new(1, 1);

    /// <summary>Raised on any state change (from any thread). UIs marshal to their own thread.</summary>
    public event Action? Changed;
    /// <summary>Banner text, isError.</summary>
    public event Action<string, bool>? Banner;

    public Engine(IPlatform platform, string version)
    {
        Platform = platform;
        Version = version;
        Shared = this;
        RefreshProjects();
    }

    void Notify() { try { Changed?.Invoke(); } catch { } }
    public void Show(string message, bool error = false) { try { Banner?.Invoke(message, error); } catch { } }

    public string? CurrentProjectId => _session?.Meta.Id;
    public double Elapsed => IsRecording ? (DateTime.UtcNow - _startDate).TotalSeconds : 0;
    public int LiveSteps => _session?.StepCount ?? 0;

    public async Task RefreshSourcesAsync()
    {
        try { Sources = await Platform.ListSourcesAsync(); }
        catch (Exception e) { Show($"Could not list sources: {e.Message}", true); }
        Notify();
    }

    public void RefreshProjects() { Projects = ProjectStore.List(); Notify(); }
    public void ReloadTemplates() { Templates = TemplateLibrary.All(); Notify(); }

    public Template Template(string? id) =>
        Templates.FirstOrDefault(t => t.Id == id) ?? Templates.FirstOrDefault(t => t.Id == "onboarding") ?? TemplateLibrary.BuiltIn[0];

    public ProjectMeta? Project(string id)
    {
        if (string.IsNullOrWhiteSpace(id) || id.Contains("..") || id.IndexOfAny(['/', '\\']) >= 0) return null;
        return ProjectStore.TryLoad<ProjectMeta>(id, "meta.json") ?? Projects.FirstOrDefault(p => p.Id == id);
    }

    // Recording

    public async Task<ProjectMeta> StartAsync(StartRequest r)
    {
        await _lock.WaitAsync();
        try
        {
            if (_session != null || Countdown > 0) throw new AgentCutException("Already recording");
            var spec = r.Source ?? new SourceSpec { Kind = SourceKind.Display };
            var tpl = Template(r.Template);
            var name = string.IsNullOrWhiteSpace(r.Title)
                ? "Recording " + DateTime.Now.ToString("MMM d, HH:mm", CultureInfo.InvariantCulture)
                : r.Title.Trim();
            var meta = new ProjectMeta
            {
                Id = ProjectStore.NewId(name), Title = name, CreatedAt = DateTime.UtcNow, Source = spec,
                Mode = r.Mode ?? RecordMode.Both, Template = tpl.Id,
                SystemAudio = r.SystemAudio ?? false, Microphone = r.Microphone ?? false,
            };

            var cd = Math.Clamp(r.Countdown ?? 0, 0, 10);
            for (var i = cd; i > 0; i--)
            {
                Countdown = i;
                Notify();
                await Task.Delay(1000);
            }
            Countdown = 0;

            var s = new RecordingSession(meta, tpl, r.AutoRender ?? true, Platform);
            try { await s.StartAsync(); }
            catch
            {
                Notify();
                try { Directory.Delete(ProjectStore.Dir(meta.Id), true); } catch { }
                throw;
            }
            _session = s;
            CurrentTitle = s.Meta.Title;
            IsRecording = true;
            _startDate = DateTime.UtcNow;
            Notify();
            return s.Meta;
        }
        finally { _lock.Release(); }
    }

    public async Task<(ProjectMeta Meta, List<Step> Steps)> StopAsync()
    {
        await _lock.WaitAsync();
        try
        {
            var s = _session ?? throw new AgentCutException("Not recording");
            IsFinishing = true;
            Notify();
            (ProjectMeta, List<Step>) result;
            try { result = await s.StopAsync(); }
            finally
            {
                _session = null;
                IsRecording = false;
                IsFinishing = false;
                Notify();
            }
            RefreshProjects();
            if (s.AutoRender && result.Item1.Mode != RecordMode.Steps)
            {
                try { StartRender(result.Item1.Id, null, null, null); } catch { }
            }
            Show($"Saved “{result.Item1.Title}” with {result.Item2.Count} steps");
            return result;
        }
        finally { _lock.Release(); }
    }

    public int AddStep(string title, string? detail, NPoint? point)
    {
        var s = _session ?? throw new AgentCutException("Not recording");
        var n = s.AddStep(title, detail, point);
        Notify();
        return n;
    }

    public void AddMarker(string label) => (_session ?? throw new AgentCutException("Not recording")).AddMarker(label);

    public void AddFocus(NPoint point, double scale, double duration) =>
        (_session ?? throw new AgentCutException("Not recording")).AddFocus(point, scale, duration);

    /// <summary>Hotkey / HUD: add a manual step describing whatever is under the cursor.</summary>
    public void QuickStep()
    {
        var s = _session;
        if (s == null) return;
        _ = Task.Run(() =>
        {
            try
            {
                var title = Platform.DescribeAtCursor(out var gx, out var gy);
                // Empty title: the cursor is on AgentCut itself (HUD button), so the step has no point.
                var p = title.Length == 0 ? null : s.Input?.Normalize(gx, gy, false) ?? s.CursorPoint;
                if (_session == s) AddStep(title.Length == 0 ? "Next step" : title, null, p);
            }
            catch { }
        });
    }

    // Rendering

    public void StartRender(string projectId, string? templateId, MockupKind? mockup, AspectRatio? aspect)
    {
        var meta = Project(projectId) ?? throw new AgentCutException($"Project {projectId} not found");
        if (RenderStates.TryGetValue(projectId, out var st) && st is RenderState.Running) return;
        var tpl = Template(templateId ?? meta.Template);
        var opts = new RenderOptions { Template = tpl, Mockup = mockup, Aspect = aspect };
        RenderStates[projectId] = new RenderState.Running(0);
        Notify();
        _ = Task.Run(async () =>
        {
            try
            {
                var path = await Renderer.RenderAsync(meta, opts, p =>
                {
                    if (RenderStates.TryGetValue(projectId, out var cur) && cur is RenderState.Running)
                    {
                        RenderStates[projectId] = new RenderState.Running(p);
                        Notify();
                    }
                });
                RenderFinished(projectId, path);
            }
            catch (Exception e)
            {
                RenderStates[projectId] = new RenderState.Failed(e.Message);
                Notify();
                Show($"Render failed: {e.Message}", true);
            }
        });
    }

    void RenderFinished(string id, string path)
    {
        RenderStates[id] = new RenderState.Done(path);
        var meta = Project(id);
        if (meta != null)
        {
            meta.Renders.Add($"renders/{Path.GetFileName(path)}");
            ProjectStore.Save(meta, id, "meta.json");
        }
        RefreshProjects();
        Show($"Rendered {Path.GetFileName(path)}");
    }

    public (string Markdown, string Html) ExportGuide(string projectId)
    {
        var meta = Project(projectId) ?? throw new AgentCutException($"Project {projectId} not found");
        var steps = ProjectStore.TryLoad<List<Step>>(projectId, "steps.json") ?? [];
        if (steps.Count == 0) throw new AgentCutException("This recording has no steps");
        var (md, html) = GuideExporter.Export(meta, steps);
        meta.GuideMarkdown = Path.GetFileName(md);
        meta.GuideHTML = Path.GetFileName(html);
        ProjectStore.Save(meta, projectId, "meta.json");
        RefreshProjects();
        return (md, html);
    }
}
