using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentCut.Core;

/// <summary>HTTP routes, snake_case JSON in and out. Same contract as the macOS APIRouter.</summary>
public sealed class ApiRouter(Engine engine)
{
    sealed class StepRequest { public string Title { get; set; } = ""; public string? Detail { get; set; } public double? X { get; set; } public double? Y { get; set; } }
    sealed class MarkerRequest { public string Label { get; set; } = ""; }
    sealed class FocusRequest { public double X { get; set; } public double Y { get; set; } public double? Scale { get; set; } public double? Duration { get; set; } }
    sealed class RenderRequest { public string ProjectId { get; set; } = ""; public string? Template { get; set; } public string? Mockup { get; set; } public string? Aspect { get; set; } public bool? Wait { get; set; } }
    sealed class ProjectRequest { public string ProjectId { get; set; } = ""; }

    static T Body<T>(HttpRequest req) where T : new()
    {
        try
        {
            if (req.Body.Length == 0) return new T();
            return JsonSerializer.Deserialize<T>(req.Body, Json.Api) ?? new T();
        }
        catch (Exception e)
        {
            throw new AgentCutException($"Invalid request body: {e.Message}");
        }
    }

    static void ValidId(string id)
    {
        if (!ProjectStore.IsValidId(id)) throw new AgentCutException("Invalid project id");
    }

    static JsonNode? Obj<T>(T v) => Json.Node(v, Json.Api);

    static JsonObject Ok() => new() { ["ok"] = true };

    public async Task<HttpResponse> HandleAsync(HttpRequest req)
    {
        if (req.Path == "/health")
            return HttpResponse.Json(new JsonObject { ["ok"] = true, ["app"] = "AgentCut", ["version"] = engine.Version, ["platform"] = engine.Platform.OsName });
        if (!ApiToken.Matches(req.Headers.GetValueOrDefault("x-agentcut-token")))
            return HttpResponse.Json(new JsonObject { ["error"] = $"Missing or invalid X-AgentCut-Token header. The token is in {ApiToken.FilePath}" }, 401);
        var m = engine;
        try
        {
            switch (req.Method, req.Path)
            {
                case ("GET", "/status"):
                    return HttpResponse.Json(Status());

                case ("GET", "/sources"):
                {
                    await m.RefreshSourcesAsync();
                    IEnumerable<SourceInfo> list = m.Sources;
                    if (req.Query.TryGetValue("kind", out var k) && SourceKinds.Parse(k) is { } kind) list = list.Where(s => s.Kind == kind);
                    return HttpResponse.Json(new JsonObject { ["sources"] = Obj(list.ToList()) });
                }

                case ("GET", "/templates"):
                    m.ReloadTemplates();
                    return HttpResponse.Json(new JsonObject
                    {
                        ["templates"] = Obj(m.Templates),
                        ["mockups"] = new JsonArray(MockupKinds.All.Select(x => (JsonNode)x.Raw()).ToArray()),
                        ["aspects"] = new JsonArray(AspectRatios.All.Select(x => (JsonNode)x.Raw()).ToArray()),
                        ["modes"] = new JsonArray("video", "steps", "both"),
                    });

                case ("POST", "/record/start"):
                {
                    var r = Body<StartRequest>(req);
                    var meta = await m.StartAsync(r);
                    return HttpResponse.Json(new JsonObject { ["status"] = "recording", ["project"] = Obj(meta), ["folder"] = ProjectStore.Dir(meta.Id) });
                }

                case ("POST", "/record/stop"):
                {
                    var (meta, steps) = await m.StopAsync();
                    return HttpResponse.Json(ProjectJson(meta, steps));
                }

                case ("POST", "/step"):
                {
                    var r = Body<StepRequest>(req);
                    if (string.IsNullOrWhiteSpace(r.Title)) throw new AgentCutException("title is required");
                    var point = r.X is { } x && r.Y is { } y ? NPoint.Clamped(x, y) : null;
                    var n = m.AddStep(r.Title, r.Detail, point);
                    return HttpResponse.Json(new JsonObject { ["ok"] = true, ["step_count"] = n });
                }

                case ("POST", "/marker"):
                    m.AddMarker(Body<MarkerRequest>(req).Label);
                    return HttpResponse.Json(Ok());

                case ("POST", "/focus"):
                {
                    var r = Body<FocusRequest>(req);
                    m.AddFocus(NPoint.Clamped(r.X, r.Y), Math.Clamp(r.Scale ?? 2, 1, 4), Math.Clamp(r.Duration ?? 3, 0.5, 30));
                    return HttpResponse.Json(Ok());
                }

                case ("GET", "/projects"):
                    m.RefreshProjects();
                    return HttpResponse.Json(new JsonObject
                    {
                        ["projects"] = new JsonArray(m.Projects.Take(50).Select(p => (JsonNode)ProjectSummary(p)).ToArray()),
                    });

                case ("POST", "/render"):
                {
                    var r = Body<RenderRequest>(req);
                    ValidId(r.ProjectId);
                    MockupKind? mockup = r.Mockup is { Length: > 0 } ms
                        ? MockupKinds.Parse(ms) ?? throw new AgentCutException($"Unknown mockup {ms}") : null;
                    AspectRatio? aspect = r.Aspect is { Length: > 0 } a ? AspectRatios.Parse(a) : null;
                    m.StartRender(r.ProjectId, r.Template, mockup, aspect);
                    if (r.Wait ?? true)
                    {
                        var deadline = DateTime.UtcNow.AddSeconds(50);
                        while (DateTime.UtcNow < deadline && m.RenderStates.TryGetValue(r.ProjectId, out var st) && st is RenderState.Running)
                            await Task.Delay(250);
                    }
                    return HttpResponse.Json(RenderJson(r.ProjectId));
                }

                case ("POST", "/guide"):
                {
                    var r = Body<ProjectRequest>(req);
                    ValidId(r.ProjectId);
                    var (md, html) = m.ExportGuide(r.ProjectId);
                    return HttpResponse.Json(new JsonObject { ["markdown"] = md, ["html"] = html });
                }

                case ("POST", "/permissions/request"):
                    m.Platform.RequestPermissions();
                    return HttpResponse.Json(Status());

                case ("POST", "/open"):
                {
                    var r = Body<ProjectRequest>(req);
                    ValidId(r.ProjectId);
                    if (m.Project(r.ProjectId) == null) return HttpResponse.Json(new JsonObject { ["error"] = "Project not found" }, 404);
                    m.Platform.Open(ProjectStore.Dir(r.ProjectId));
                    return HttpResponse.Json(Ok());
                }
            }
            if (req.Method == "GET" && req.Path.StartsWith("/projects/", StringComparison.Ordinal))
            {
                var id = req.Path["/projects/".Length..];
                if (!ProjectStore.IsValidId(id)) return HttpResponse.Json(new JsonObject { ["error"] = "Invalid project id" }, 400);
                var meta = m.Project(id);
                if (meta == null) return HttpResponse.Json(new JsonObject { ["error"] = "Project not found" }, 404);
                var steps = ProjectStore.TryLoad<List<Step>>(id, "steps.json") ?? [];
                var j = ProjectJson(meta, steps);
                j["render"] = RenderJson(id);
                return HttpResponse.Json(j);
            }
            return HttpResponse.Json(new JsonObject { ["error"] = $"Not found: {req.Method} {req.Path}" }, 404);
        }
        catch (Exception e)
        {
            return HttpResponse.Json(new JsonObject { ["error"] = e is AgentCutException ? e.Message : $"{e.GetType().Name}: {e.Message}" }, 400);
        }
    }

    public JsonObject Status()
    {
        var m = engine;
        var perms = new JsonObject();
        foreach (var (k, v) in m.Platform.Permissions) perms[k] = v;
        return new JsonObject
        {
            ["app"] = "AgentCut",
            ["version"] = m.Version,
            ["platform"] = m.Platform.OsName,
            ["recording"] = m.IsRecording,
            ["finishing"] = m.IsFinishing,
            ["project_id"] = m.CurrentProjectId ?? "",
            ["title"] = m.IsRecording ? m.CurrentTitle : "",
            ["elapsed_seconds"] = Fmt.Round(m.Elapsed, 1),
            ["steps"] = m.LiveSteps,
            ["permissions"] = perms,
            ["recordings_folder"] = ProjectStore.Root,
        };
    }

    static JsonObject ProjectSummary(ProjectMeta p) => new()
    {
        ["id"] = p.Id,
        ["title"] = p.Title,
        ["created_at"] = p.CreatedAt.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"),
        ["duration_seconds"] = Fmt.Round(p.Duration, 1),
        ["template"] = p.Template,
        ["mode"] = p.Mode.Raw(),
        ["renders"] = new JsonArray(p.Renders.Select(r => (JsonNode)Local(p.Id, r)).ToArray()),
    };

    static string Local(string id, string rel) => Path.Combine(ProjectStore.Dir(id), rel.Replace('/', Path.DirectorySeparatorChar));

    JsonObject ProjectJson(ProjectMeta meta, List<Step> steps)
    {
        var j = new JsonObject
        {
            ["project"] = Obj(meta),
            ["folder"] = ProjectStore.Dir(meta.Id),
            ["raw_video"] = ProjectStore.RawVideo(meta.Id),
            ["steps"] = new JsonArray(steps.Select(s =>
            {
                var d = new JsonObject { ["number"] = s.Id, ["time"] = Fmt.Round(s.T, 2), ["title"] = s.Title, ["origin"] = s.Origin };
                if (s.Detail != null) d["detail"] = s.Detail;
                if (s.Screenshot != null) d["screenshot"] = Local(meta.Id, s.Screenshot);
                return (JsonNode)d;
            }).ToArray()),
            ["renders"] = new JsonArray(meta.Renders.Select(r => (JsonNode)Local(meta.Id, r)).ToArray()),
        };
        if (meta.GuideMarkdown != null) j["guide_markdown"] = Local(meta.Id, meta.GuideMarkdown);
        if (meta.GuideHTML != null) j["guide_html"] = Local(meta.Id, meta.GuideHTML);
        if (engine.RenderStates.TryGetValue(meta.Id, out var st) && st is RenderState.Running) j["render"] = RenderJson(meta.Id);
        return j;
    }

    JsonObject RenderJson(string id) => engine.RenderStates.TryGetValue(id, out var st)
        ? st switch
        {
            RenderState.Running r => new JsonObject { ["status"] = "rendering", ["progress"] = Fmt.Round(r.Progress, 2) },
            RenderState.Done d => new JsonObject { ["status"] = "done", ["path"] = d.Path },
            RenderState.Failed f => new JsonObject { ["status"] = "failed", ["error"] = f.Error },
            _ => new JsonObject { ["status"] = "idle" },
        }
        : new JsonObject { ["status"] = "idle" };
}
