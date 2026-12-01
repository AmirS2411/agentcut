// agentcut-mcp: a stdio MCP server that bridges AI agents to the AgentCut app's local API.
// The app does the capture; this bridge only forwards calls. Same 13 tools as the macOS bridge.

using System.Diagnostics;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

const string Version = "0.1.1";
var port = Environment.GetEnvironmentVariable("AGENTCUT_PORT") is { Length: > 0 } p ? p : "7878";
var apiBase = $"http://127.0.0.1:{port}";
var supportDir = Environment.GetEnvironmentVariable("AGENTCUT_SUPPORT") is { Length: > 0 } s
    ? s
    : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "AgentCut");
var tokenPath = Path.Combine(supportDir, "api-token");
var http = new HttpClient(new SocketsHttpHandler { UseProxy = false }) { Timeout = Timeout.InfiniteTimeSpan };
var writeOpts = new JsonSerializerOptions { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
var prettyOpts = new JsonSerializerOptions { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping, WriteIndented = true };
var stdout = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true, NewLine = "\n" };

void Log(string msg) => Console.Error.WriteLine($"[agentcut-mcp] {msg}");

string Token()
{
    try { return File.ReadAllText(tokenPath).Trim(); } catch { return ""; }
}

(int Status, JsonNode? Json) Http(string method, string path, JsonNode? body = null, double timeout = 120)
{
    try
    {
        using var req = new HttpRequestMessage(new HttpMethod(method), apiBase + path);
        req.Headers.Add("X-AgentCut-Token", Token());
        if (body != null) req.Content = new StringContent(body.ToJsonString(writeOpts), Encoding.UTF8, "application/json");
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(timeout));
        using var resp = http.Send(req, cts.Token);
        var text = resp.Content.ReadAsStringAsync(cts.Token).GetAwaiter().GetResult();
        JsonNode? json;
        try { json = JsonNode.Parse(text); } catch { json = new JsonObject { ["error"] = text }; }
        return ((int)resp.StatusCode, json);
    }
    catch (Exception e)
    {
        return (0, new JsonObject { ["error"] = e.Message });
    }
}

bool AppRunning() => Http("GET", "/health", timeout: 2).Status == 200;

string? FindApp()
{
    var exe = OperatingSystem.IsWindows() ? "AgentCut.exe" : "AgentCut";
    var candidates = new List<string>();
    if (Environment.GetEnvironmentVariable("AGENTCUT_APP") is { Length: > 0 } env) candidates.Add(env);
    candidates.Add(Path.Combine(AppContext.BaseDirectory, exe));
    candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "AgentCut", exe));
    candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "AgentCut", exe));
    return candidates.FirstOrDefault(File.Exists);
}

bool EnsureApp()
{
    if (AppRunning()) return true;
    var app = FindApp();
    if (app == null) { Log("AgentCut app not found"); return false; }
    Log($"AgentCut is not running, launching {app}");
    try
    {
        var psi = new ProcessStartInfo(app) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(app)! };
        psi.ArgumentList.Add("--background");
        Process.Start(psi);
    }
    catch (Exception e) { Log($"launch failed: {e.Message}"); return false; }
    for (var i = 0; i < 40; i++)
    {
        Thread.Sleep(500);
        if (AppRunning()) return true;
    }
    return false;
}

// Tool definitions

JsonObject Schema(JsonObject props, params string[] required) => new()
{
    ["type"] = "object",
    ["properties"] = props,
    ["required"] = new JsonArray(required.Select(r => (JsonNode)r).ToArray()),
};
JsonObject Str(string? description = null, params string[] values)
{
    var o = new JsonObject { ["type"] = "string" };
    if (values.Length > 0) o["enum"] = new JsonArray(values.Select(v => (JsonNode)v).ToArray());
    if (description != null) o["description"] = description;
    return o;
}
JsonObject Num(string? description = null) => description == null ? new() { ["type"] = "number" } : new() { ["type"] = "number", ["description"] = description };
JsonObject Tool(string name, string description, JsonObject schema) => new() { ["name"] = name, ["description"] = description, ["inputSchema"] = schema };

var tools = new JsonArray(
    Tool("agentcut_status",
        "Get AgentCut status: whether it is recording, elapsed time, live step count and permission state.",
        Schema([])),
    Tool("agentcut_list_sources",
        "List recordable sources: displays, windows (with ids), apps (process names) and, on Mac, connected iPhones/iPads. Use before starting a recording.",
        Schema(new JsonObject { ["kind"] = Str("Optional filter", "display", "window", "app", "iphone") })),
    Tool("agentcut_list_templates",
        "List video templates (onboarding, training, troubleshooting, feature-demo, laptop-showcase, bug-report, mobile-app, mobile-showcase, social-vertical, square-tutorial and custom ones) plus available mockups and aspect ratios.",
        Schema([])),
    Tool("agentcut_start_recording",
        "Start recording the screen, a window, an app or a region (USB iPhone on Mac only). Clicks, shortcuts and cursor movement are tracked for auto-zoom and automatic step-by-step instructions. For browser work, record the browser window (source_kind=window, source_id='Google Chrome' or 'Microsoft Edge').",
        Schema(new JsonObject
        {
            ["source_kind"] = Str("What to record. Default: display", "display", "window", "app", "region", "iphone"),
            ["source_id"] = Str("Display id, window id or window/app name (e.g. 'Google Chrome'), app process name (e.g. 'chrome'), or device id. Omit for the default."),
            ["region"] = new JsonObject { ["type"] = "array", ["items"] = new JsonObject { ["type"] = "number" }, ["description"] = "For source_kind=region: [x, y, width, height] in screen pixels, top-left origin" },
            ["template"] = Str("Template id. Default: onboarding"),
            ["mode"] = Str("video = polished video, steps = step-by-step guide with screenshots, both = default", "video", "steps", "both"),
            ["title"] = Str("Title for the intro card, browser bar and guide heading"),
            ["system_audio"] = new JsonObject { ["type"] = "boolean" },
            ["microphone"] = new JsonObject { ["type"] = "boolean" },
            ["auto_render"] = new JsonObject { ["type"] = "boolean", ["description"] = "Render the video with the template automatically after stop. Default true" },
            ["countdown"] = new JsonObject { ["type"] = "integer", ["description"] = "Seconds of countdown before recording. Default 0" },
        })),
    Tool("agentcut_add_step",
        "Add a documented step to the current recording, right before performing the action. The title becomes an on-video caption and a guide step with a screenshot. Optional x/y (0-1, relative to the recorded area, top-left origin) zooms the camera to that spot.",
        Schema(new JsonObject
        {
            ["title"] = Str("Imperative instruction, e.g. 'Click Create account'"),
            ["detail"] = Str("Optional extra explanation"),
            ["x"] = Num(), ["y"] = Num(),
        }, "title")),
    Tool("agentcut_add_marker",
        "Drop a named marker (chapter point) in the current recording.",
        Schema(new JsonObject { ["label"] = Str() }, "label")),
    Tool("agentcut_focus",
        "Zoom the camera to a point for a while (manual auto-focus). x/y are 0-1 relative to the recorded area, top-left origin.",
        Schema(new JsonObject
        {
            ["x"] = Num(), ["y"] = Num(),
            ["scale"] = Num("Zoom factor 1-4, default 2"),
            ["duration"] = Num("Seconds, default 3"),
        }, "x", "y")),
    Tool("agentcut_stop_recording",
        "Stop the current recording. Returns the project id, steps with screenshot paths, guide paths, and starts the template render if auto_render was on.",
        Schema([])),
    Tool("agentcut_render",
        "Render a recording to MP4 with a template (auto-zoom, mockup frame, background, captions). Waits up to ~50s; if still rendering, poll agentcut_get_project.",
        Schema(new JsonObject
        {
            ["project_id"] = Str(),
            ["template"] = Str("Template id; defaults to the one used when recording"),
            ["mockup"] = Str(null, "none", "window", "browser", "laptop", "iphone", "ipad"),
            ["aspect"] = Str(null, "16:9", "9:16", "1:1", "4:3", "source"),
        }, "project_id")),
    Tool("agentcut_export_guide",
        "(Re)generate the step-by-step guide (Markdown + self-contained HTML with screenshots) for a recording.",
        Schema(new JsonObject { ["project_id"] = Str() }, "project_id")),
    Tool("agentcut_list_projects",
        "List recent recordings with ids, titles, durations and rendered files.",
        Schema([])),
    Tool("agentcut_get_project",
        "Get a recording's details: steps, screenshots, guide paths, renders and render progress.",
        Schema(new JsonObject { ["project_id"] = Str() }, "project_id")),
    Tool("agentcut_request_permissions",
        "Ask the OS for the permissions AgentCut needs (macOS: Screen Recording and Accessibility in System Settings; Windows: none required, returns status).",
        Schema([])));

const string Instructions = """
AgentCut records screen activity on this computer and turns it into polished videos and step-by-step guides.
Workflow: agentcut_list_sources -> agentcut_start_recording (pick a template that matches the use case) -> perform the task, calling agentcut_add_step with a short imperative title before each meaningful action -> agentcut_stop_recording -> agentcut_render (or rely on auto_render) -> share the MP4 / guide paths with the user.
For browser tasks record the browser window, not the whole display. Keep steps short ("Click Save", "Enter your email").
""";

(JsonNode Result, bool IsError) CallTool(string name, JsonObject a)
{
    if (!EnsureApp())
        return (new JsonObject { ["error"] = "AgentCut is not running and could not be launched. Install AgentCut for Windows (AgentCut-Setup.exe) and open it once." }, true);
    (JsonNode, bool) Done((int Status, JsonNode? Json) r) => (r.Json ?? new JsonObject { ["error"] = "no response" }, r.Status < 200 || r.Status >= 300);
    switch (name)
    {
        case "agentcut_status": return Done(Http("GET", "/status"));
        case "agentcut_list_sources":
        {
            var k = a["kind"]?.ToString();
            return Done(Http("GET", "/sources" + (string.IsNullOrEmpty(k) ? "" : "?kind=" + Uri.EscapeDataString(k))));
        }
        case "agentcut_list_templates": return Done(Http("GET", "/templates"));
        case "agentcut_start_recording":
        {
            var source = new JsonObject { ["kind"] = a["source_kind"]?.ToString() ?? "display" };
            if (a["source_id"] is { } id) source["id"] = id.ToString();
            if (a["region"] is { } r) source["rect"] = r.DeepClone();
            var body = new JsonObject { ["source"] = source };
            foreach (var key in new[] { "template", "mode", "title", "system_audio", "microphone", "auto_render", "countdown" })
                if (a[key] is { } v) body[key] = v.DeepClone();
            return Done(Http("POST", "/record/start", body, timeout: 30));
        }
        case "agentcut_add_step": return Done(Http("POST", "/step", a));
        case "agentcut_add_marker": return Done(Http("POST", "/marker", a));
        case "agentcut_focus": return Done(Http("POST", "/focus", a));
        case "agentcut_stop_recording": return Done(Http("POST", "/record/stop", new JsonObject(), timeout: 180));
        case "agentcut_render":
        {
            var body = (JsonObject)a.DeepClone();
            body["wait"] = true;
            return Done(Http("POST", "/render", body, timeout: 75));
        }
        case "agentcut_export_guide": return Done(Http("POST", "/guide", a));
        case "agentcut_list_projects": return Done(Http("GET", "/projects"));
        case "agentcut_get_project":
            return Done(Http("GET", "/projects/" + Uri.EscapeDataString(a["project_id"]?.ToString() ?? "")));
        case "agentcut_request_permissions": return Done(Http("POST", "/permissions/request"));
        default: return (new JsonObject { ["error"] = $"Unknown tool {name}" }, true);
    }
}

void Send(JsonObject obj) => stdout.WriteLine(obj.ToJsonString(writeOpts));

if (args.Contains("--help") || args.Contains("-h"))
{
    Console.WriteLine($"agentcut-mcp {Version}: MCP stdio server for AgentCut. Add it to your MCP client as a command; it talks to the AgentCut app on {apiBase}.");
    return;
}

Log($"started v{Version}");
var stdin = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
string? line;
while ((line = stdin.ReadLine()) != null)
{
    if (line.Trim().Length == 0) continue;
    JsonObject? msg;
    try { msg = JsonNode.Parse(line) as JsonObject; } catch { continue; }
    if (msg == null) continue;
    var method = msg["method"]?.ToString() ?? "";
    var id = msg["id"]?.DeepClone();
    if (id == null) continue; // notification
    var prms = msg["params"] as JsonObject ?? [];
    switch (method)
    {
        case "initialize":
            Send(new JsonObject
            {
                ["jsonrpc"] = "2.0", ["id"] = id,
                ["result"] = new JsonObject
                {
                    ["protocolVersion"] = prms["protocolVersion"]?.ToString() ?? "2025-06-18",
                    ["capabilities"] = new JsonObject { ["tools"] = new JsonObject { ["listChanged"] = false } },
                    ["serverInfo"] = new JsonObject { ["name"] = "agentcut", ["version"] = Version },
                    ["instructions"] = Instructions,
                },
            });
            break;
        case "ping":
            Send(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = id, ["result"] = new JsonObject() });
            break;
        case "tools/list":
            Send(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = id, ["result"] = new JsonObject { ["tools"] = tools.DeepClone() } });
            break;
        case "tools/call":
        {
            var name = prms["name"]?.ToString() ?? "";
            var callArgs = prms["arguments"] as JsonObject ?? [];
            var (result, isError) = CallTool(name, callArgs);
            Send(new JsonObject
            {
                ["jsonrpc"] = "2.0", ["id"] = id,
                ["result"] = new JsonObject
                {
                    ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = result.ToJsonString(prettyOpts) }),
                    ["isError"] = isError,
                },
            });
            break;
        }
        default:
            Send(new JsonObject
            {
                ["jsonrpc"] = "2.0", ["id"] = id,
                ["error"] = new JsonObject { ["code"] = -32601, ["message"] = $"Method not found: {method}" },
            });
            break;
    }
}
