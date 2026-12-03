// agentcut-mcp: a stdio MCP server that bridges AI agents to the AgentCut app's local API.
// The app does the capture; this bridge only forwards calls. Same 15 tools as the macOS bridge.

using System.Diagnostics;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

const string Version = "0.1.4";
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

var stdin = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
var pendingLines = new Queue<string>();
string[] supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
var negotiatedVersion = "2025-06-18";
var clientElicits = false;
var elicitCounter = 0;

void Log(string msg) => Console.Error.WriteLine($"[agentcut-mcp] {msg}");

string? NextLine() => pendingLines.Count > 0 ? pendingLines.Dequeue() : stdin.ReadLine();

// Shows the user a form in the MCP client (elicitation) and waits for the answer. Null when the client cannot ask.
JsonObject? Elicit(string message, JsonObject schema)
{
    if (!clientElicits) return null;
    var rid = $"agentcut-elicit-{++elicitCounter}";
    stdout.WriteLine(new JsonObject
    {
        ["jsonrpc"] = "2.0", ["id"] = rid, ["method"] = "elicitation/create",
        ["params"] = new JsonObject { ["message"] = message, ["requestedSchema"] = schema },
    }.ToJsonString(writeOpts));
    string? l;
    while ((l = stdin.ReadLine()) != null)
    {
        JsonObject? m;
        try { m = JsonNode.Parse(l) as JsonObject; } catch { continue; }
        if (m == null) continue;
        if (m["method"] == null && m["id"]?.ToString() == rid)
        {
            if (m["result"] is JsonObject r) return r;
            Log($"elicitation failed: {m["error"]?.ToJsonString()}");
            clientElicits = false;
            return null;
        }
        if (m["method"]?.ToString() == "ping" && m["id"] != null)
        {
            stdout.WriteLine(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = m["id"]!.DeepClone(), ["result"] = new JsonObject() }.ToJsonString(writeOpts));
            continue;
        }
        pendingLines.Enqueue(l);
    }
    return null;
}

// Single-select field: titled options (oneOf) on 2025-11-25, enum + enumNames before.
JsonObject Choice(string title, (string Value, string Title)[] options, string def)
{
    var f = new JsonObject { ["type"] = "string", ["title"] = title, ["default"] = def };
    if (string.CompareOrdinal(negotiatedVersion, "2025-11-25") >= 0)
        f["oneOf"] = new JsonArray(options.Select(o => (JsonNode)new JsonObject { ["const"] = o.Value, ["title"] = o.Title }).ToArray());
    else
    {
        f["enum"] = new JsonArray(options.Select(o => (JsonNode)o.Value).ToArray());
        f["enumNames"] = new JsonArray(options.Select(o => (JsonNode)o.Title).ToArray());
    }
    return f;
}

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
    Tool("agentcut_ask_options",
        "Ask the user how the recording should look, with the same choices as the AgentCut app's Record screen: use case (template), output (video, guide or both), format (16:9, 9:16, 1:1), frame (browser, laptop, iPhone, none) and audio. In clients that support MCP elicitation (Claude Code) AgentCut shows the form itself and returns ready start_args and render_args. In other clients it returns questions to ask with your own structured question tool (AskUserQuestion in Claude) plus a map back to arguments. Call it before agentcut_start_recording unless the user already said what they want or nobody is there to answer.",
        Schema(new JsonObject { ["topic"] = Str("What will be recorded, shown with the questions (e.g. 'Create an account on acme.com')") })),
    Tool("agentcut_list_templates",
        "List video templates (onboarding, training, troubleshooting, feature-demo, laptop-showcase, bug-report, mobile-app, mobile-showcase, social-vertical, square-tutorial and custom ones) plus available mockups and aspect ratios.",
        Schema([])),
    Tool("agentcut_start_recording",
        "Start recording the screen, a window, an app or a region (USB iPhone on Mac only). Clicks, shortcuts and cursor movement are tracked for auto-zoom and automatic step-by-step instructions. For browser work, drive a Playwright browser (Playwright MCP) and record its window; use the Claude in Chrome extension only as a fallback, because its indicators and permission popups show up on the page.",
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
    Tool("agentcut_dismiss_popups",
        "Close cookie/consent banners (rejecting optional cookies), newsletter/discount/get-the-app popups and similar clutter so they do not appear in the video. Returns page_script: run it in the page with Playwright browser_evaluate (or Claude in Chrome javascript_tool as (page_script)()) after navigating and before agentcut_start_recording. On Mac the app also presses them natively; on Windows only the page script is available.",
        Schema(new JsonObject
        {
            ["app"] = Str("Browser name. Default: the frontmost browser"),
            ["cookies"] = Str("Default reject", "reject", "accept"),
        })),
    Tool("agentcut_request_permissions",
        "Ask the OS for the permissions AgentCut needs (macOS: Screen Recording and Accessibility in System Settings; Windows: none required, returns status).",
        Schema([])));

const string Instructions = """
AgentCut records screen activity on this computer and turns it into polished videos and step-by-step guides.
Workflow: agentcut_list_sources -> agentcut_ask_options (asks the user for use case, output, format and frame unless they already said or nobody is there to answer) -> agentcut_start_recording -> perform the task, calling agentcut_add_step with a short imperative title before each meaningful action -> agentcut_stop_recording -> agentcut_render (or rely on auto_render) -> share the MP4 / guide paths with the user.
For browser tasks, drive the browser with Playwright MCP (browser_* tools) when it is available and record the Playwright window (agentcut_list_sources, then source_kind=window with the window id or page title). Use the Claude in Chrome extension only as a fallback: it draws its own indicators and permission popups on the page, and they end up in the video. Record the browser window, not the whole display. Headless check: after the first navigation, agentcut_list_sources(kind=window) must list a window named after the page title; if none appears, Playwright runs headless and there is nothing to film, so relaunch Playwright MCP headed (without --headless) or fall back to Claude in Chrome.
Before starting, navigate to the first page, call agentcut_dismiss_popups and run its page_script in the page. Run it again if a banner appears later.
AgentCut shows no window or timer while recording; it is meant to be driven by agents only. Keep steps short ("Click Save", "Enter your email").
""";

const string PageScript = """"
() => {
  // AgentCut page cleaner: closes cookie/consent banners (rejects optional cookies) and promo popups
  // (newsletter, discount, get-the-app) in the current page and its open shadow roots.
  // Playwright MCP: pass this function to browser_evaluate. Claude in Chrome: run `(<this>)()` with javascript_tool.
  // Keep in sync with the copies in Sources/AgentCutMCP/main.swift and windows/src/AgentCut.Mcp/Program.cs.
  const done = [];
  const norm = s => (s || '').replace(/\s+/g, ' ').trim().toLowerCase().replace(/[.!:…]+$/, '');
  const REJECT = /^(reject|decline|refuse|deny)( all)?( cookies)?$|^(only|use) (necessary|essential)|^(necessary|essential)( cookies)? only$|^continue without (accepting|agreeing)$|^reject (non-essential|optional|additional)|^(i )?do not accept$|^allow (necessary|essential) only$/;
  const NEUTRAL = /^(ok|okay|got it|i understand|understood|dismiss|close( banner| dialog| modal| popup)?|no,? thanks|no thank you|not now|maybe later|skip|x|×|✕|✖)$/;
  const CONSENT_HINT = /cookie|consent|gdpr|onetrust|didomi|cookiebot|usercentrics|truste|quantcast|qc-cmp|sp_message|fc-consent|cmp|cc-banner|cc-window|iubenda|osano|termly/;
  const CONSENT_TEXT = /cookie|consent|gdpr|your privacy|privacy choices|privacy preferences|personal data/;
  const PROMO_TEXT = /newsletter|subscribe|sign up for|% off|discount|coupon|download (our|the) app|get the app|open in app|turn on notifications|enable notifications|join our/;
  const DIALOG = el => el.matches?.('[role=dialog],[role=alertdialog],[aria-modal=true],dialog[open]') ||
    /modal|popup|pop-up|overlay|newsletter|interstitial|lightbox/.test(String(el.className || '') + ' ' + (el.id || ''));
  const visible = el => {
    const r = el.getBoundingClientRect(), cs = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none' && cs.opacity !== '0';
  };
  const label = el => norm(el.innerText || el.value || el.getAttribute('aria-label') || el.title || '');
  const up = el => el.parentElement || (el.getRootNode && el.getRootNode().host) || null;
  const buttons = [];
  const collect = root => {
    root.querySelectorAll('button,[role=button],a,input[type=button],input[type=submit]').forEach(b => buttons.push(b));
    root.querySelectorAll('*').forEach(e => { if (e.shadowRoot) collect(e.shadowRoot); });
  };
  collect(document);
  const handled = new Set();
  const containerOf = b => {
    for (let a = up(b), i = 0; a && a !== document.body && a !== document.documentElement && i < 14; a = up(a), i++) {
      const hint = (String(a.className || '') + ' ' + (a.id || '') + ' ' + (a.getAttribute('aria-label') || '')).toLowerCase();
      const text = (a.innerText || '').toLowerCase();
      const small = text.length < 1800;
      if (CONSENT_HINT.test(hint) || (small && CONSENT_TEXT.test(text))) return [a, 'consent'];
      if (DIALOG(a) && small && PROMO_TEXT.test(text)) return [a, 'promo'];
    }
    return null;
  };
  const groups = new Map();
  for (const b of buttons) {
    if (!visible(b)) continue;
    const l = label(b);
    if (!l || l.length > 60) continue;
    const c = containerOf(b);
    if (!c) continue;
    if (!groups.has(c[0])) groups.set(c[0], { kind: c[1], items: [] });
    groups.get(c[0]).items.push([b, l]);
  }
  for (const [box, g] of groups) {
    if ([...handled].some(h => h.contains(box) || box.contains(h))) continue;
    const pick = re => g.items.find(([, l]) => re.test(l));
    const hit = g.kind === 'consent'
      ? (pick(REJECT) || g.items.find(([, l]) => /cookie/.test(l) && /reject|decline|necessary|essential/.test(l)) || pick(NEUTRAL))
      : pick(NEUTRAL);
    if (!hit) continue;
    hit[0].click();
    handled.add(box);
    done.push(g.kind + ': ' + hit[1]);
  }
  return { dismissed: done, note: done.length ? 'Closed ' + done.length + ' popup(s).' : 'Nothing to close in this frame.' };
}
"""";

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
        case "agentcut_ask_options": return AskOptions(a);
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
        case "agentcut_dismiss_popups":
        {
            var r = Http("POST", "/popups/dismiss", a, timeout: 30);
            var native = r.Status is >= 200 and < 300;
            var o = native && r.Json is JsonObject j ? (JsonObject)j.DeepClone()
                : new JsonObject { ["dismissed"] = new JsonArray(), ["note"] = "This AgentCut version closes popups through the page script only." };
            o["page_script"] = PageScript;
            o["page_script_usage"] = "Playwright MCP: browser_evaluate with function = page_script. Claude in Chrome: javascript_tool with text = (page_script)().";
            return (o, false);
        }
        default: return (new JsonObject { ["error"] = $"Unknown tool {name}" }, true);
    }
}

(JsonNode, bool) AskOptions(JsonObject a)
{
    var templates = (Http("GET", "/templates").Json as JsonObject)?["templates"] as JsonArray ?? [];
    if (templates.Count == 0)
        foreach (var (id, name, use) in new[] { ("onboarding", "Onboarding", "Onboarding"), ("training", "Training", "Training"), ("troubleshooting", "Troubleshooting", "Troubleshooting"), ("feature-demo", "Feature Demo", "Marketing"), ("laptop-showcase", "Laptop Showcase", "Marketing"), ("bug-report", "Bug Report", "QA / Bug report"), ("mobile-app", "Mobile App", "Mobile"), ("mobile-showcase", "Mobile Showcase", "Mobile"), ("social-vertical", "Social Vertical", "Social"), ("square-tutorial", "Square Tutorial", "Social") })
            templates.Add(new JsonObject { ["id"] = id, ["name"] = name, ["use_case"] = use });
    var topic = a["topic"]?.ToString();
    const string nextStep = "Call agentcut_start_recording with start_args (plus source and title). After agentcut_stop_recording, if render_args is not empty, call agentcut_render with project_id and render_args.";

    var tplOptions = templates.OfType<JsonObject>().Where(t => t["id"] != null).Select(t =>
    {
        var id = t["id"]!.ToString(); var name = t["name"]?.ToString() ?? id; var use = t["use_case"]?.ToString() ?? "";
        return (id, string.IsNullOrEmpty(use) || use == name ? name : $"{name} ({use})");
    }).ToArray();
    var schema = new JsonObject
    {
        ["type"] = "object",
        ["properties"] = new JsonObject
        {
            ["template"] = Choice("What is the recording for?", tplOptions, "onboarding"),
            ["mode"] = Choice("What should AgentCut make?", [("both", "Video + step-by-step guide"), ("video", "Video only"), ("steps", "Step-by-step guide only")], "both"),
            ["aspect"] = Choice("Video format", [("template", "Template default"), ("16:9", "Landscape 16:9"), ("9:16", "Vertical 9:16 (Reels, TikTok, Shorts)"), ("1:1", "Square 1:1"), ("4:3", "4:3"), ("source", "Same as the recorded area")], "template"),
            ["mockup"] = Choice("Frame around the screen", [("template", "Template default"), ("browser", "Browser window"), ("window", "App window"), ("laptop", "Laptop"), ("iphone", "iPhone"), ("ipad", "iPad"), ("none", "No frame")], "template"),
            ["system_audio"] = new JsonObject { ["type"] = "boolean", ["title"] = "Record system audio", ["default"] = false },
            ["microphone"] = new JsonObject { ["type"] = "boolean", ["title"] = "Record the microphone (narration)", ["default"] = false },
        },
        ["required"] = new JsonArray("template", "mode"),
    };
    var message = "AgentCut recording options" + (string.IsNullOrEmpty(topic) ? "" : $" for: {topic}") + ". Same choices as the Record screen in the AgentCut app.";
    if (Elicit(message, schema) is { } r)
    {
        var action = r["action"]?.ToString() ?? "cancel";
        if (action != "accept" || r["content"] is not JsonObject c)
            return (new JsonObject { ["asked_via"] = "elicitation", ["action"] = action, ["next"] = "The user did not choose options. Do not ask again; use the template that fits the task (default onboarding), or ask in chat if it really matters." }, false);
        var start = new JsonObject(); var render = new JsonObject();
        if (c["template"]?.ToString() is { Length: > 0 } t) start["template"] = t;
        if (c["mode"]?.ToString() is { Length: > 0 } md) start["mode"] = md;
        foreach (var k in new[] { "system_audio", "microphone" }) if (c[k] is JsonValue v && v.TryGetValue<bool>(out var b)) start[k] = b;
        if (c["aspect"]?.ToString() is { Length: > 0 } asp && asp != "template") render["aspect"] = asp;
        if (c["mockup"]?.ToString() is { Length: > 0 } mk && mk != "template") render["mockup"] = mk;
        if (render.Count > 0) start["auto_render"] = false;
        return (new JsonObject { ["asked_via"] = "elicitation", ["action"] = "accept", ["answers"] = c.DeepClone(), ["start_args"] = start, ["render_args"] = render, ["next"] = nextStep }, false);
    }

    JsonObject Opt(string label, string desc) => new() { ["label"] = label, ["description"] = desc };
    JsonObject Q(string header, string question, params JsonObject[] options) => new() { ["header"] = header, ["question"] = question, ["multiSelect"] = false, ["options"] = new JsonArray(options) };
    var questions = new JsonArray(
        Q("Use case", "What is this recording for?",
            Opt("Onboarding / how-to (Recommended)", "Calm zooms, step captions and a guide (template onboarding)"),
            Opt("Product demo", "Polished launch or feature highlight (template feature-demo)"),
            Opt("Bug report", "Plain capture at source size for engineers (template bug-report)"),
            Opt("Social clip", "Vertical 9:16 with a follow camera for Reels, TikTok, Shorts (template social-vertical)")),
        Q("Output", "What should AgentCut make from the take?",
            Opt("Video + guide (Recommended)", "An MP4 and a step-by-step guide with screenshots"),
            Opt("Video only", "Just the MP4"),
            Opt("Guide only", "Just the step-by-step guide (Markdown and HTML)")),
        Q("Format", "Which video format?",
            Opt("Template default (Recommended)", "Use the format the template is built for"),
            Opt("Landscape 16:9", "YouTube, websites, docs"),
            Opt("Vertical 9:16", "Reels, TikTok, Shorts"),
            Opt("Square 1:1", "LinkedIn and feeds")),
        Q("Frame", "Which frame around the screen?",
            Opt("Template default (Recommended)", "Use the template's frame"),
            Opt("Browser window", "Browser frame with the page address"),
            Opt("Laptop", "Laptop mockup"),
            Opt("No frame", "Just the screen on the background")));
    JsonObject M(string k, string v) => new() { [k] = v };
    var answerMap = new JsonObject
    {
        ["Use case"] = new JsonObject { ["Onboarding / how-to (Recommended)"] = M("template", "onboarding"), ["Product demo"] = M("template", "feature-demo"), ["Bug report"] = M("template", "bug-report"), ["Social clip"] = M("template", "social-vertical") },
        ["Output"] = new JsonObject { ["Video + guide (Recommended)"] = M("mode", "both"), ["Video only"] = M("mode", "video"), ["Guide only"] = M("mode", "steps") },
        ["Format"] = new JsonObject { ["Template default (Recommended)"] = new JsonObject(), ["Landscape 16:9"] = M("aspect", "16:9"), ["Vertical 9:16"] = M("aspect", "9:16"), ["Square 1:1"] = M("aspect", "1:1") },
        ["Frame"] = new JsonObject { ["Template default (Recommended)"] = new JsonObject(), ["Browser window"] = M("mockup", "browser"), ["Laptop"] = M("mockup", "laptop"), ["No frame"] = M("mockup", "none") },
    };
    return (new JsonObject
    {
        ["asked_via"] = "agent",
        ["next"] = "Ask these four questions with your structured question tool in one call (in Claude: AskUserQuestion). Skip any the user already answered, and skip all of them if nobody is there to answer. Map each answer with answer_map; a typed answer for Use case can name any template in all_templates. aspect and mockup go to agentcut_render; when either is set, start with auto_render=false. Record system audio or the microphone only if the user asks. " + nextStep,
        ["questions"] = questions,
        ["answer_map"] = answerMap,
        ["all_templates"] = new JsonArray(templates.OfType<JsonObject>().Select(t => (JsonNode)new JsonObject { ["id"] = t["id"]?.DeepClone(), ["name"] = t["name"]?.DeepClone(), ["use_case"] = t["use_case"]?.DeepClone(), ["summary"] = t["summary"]?.DeepClone() }).ToArray()),
        ["defaults"] = new JsonObject { ["template"] = "onboarding", ["mode"] = "both" },
    }, false);
}

void Send(JsonObject obj) => stdout.WriteLine(obj.ToJsonString(writeOpts));

if (args.Contains("--help") || args.Contains("-h"))
{
    Console.WriteLine($"agentcut-mcp {Version}: MCP stdio server for AgentCut. Add it to your MCP client as a command; it talks to the AgentCut app on {apiBase}.");
    return;
}

Log($"started v{Version}");
string? line;
while ((line = NextLine()) != null)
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
        {
            var requested = prms["protocolVersion"]?.ToString() ?? "2025-06-18";
            negotiatedVersion = supportedVersions.Contains(requested) ? requested : supportedVersions[0];
            clientElicits = (prms["capabilities"] as JsonObject)?["elicitation"] != null && string.CompareOrdinal(negotiatedVersion, "2025-06-18") >= 0;
            Log($"client protocol {requested} -> {negotiatedVersion}, elicitation {clientElicits}");
            Send(new JsonObject
            {
                ["jsonrpc"] = "2.0", ["id"] = id,
                ["result"] = new JsonObject
                {
                    ["protocolVersion"] = negotiatedVersion,
                    ["capabilities"] = new JsonObject { ["tools"] = new JsonObject { ["listChanged"] = false } },
                    ["serverInfo"] = new JsonObject { ["name"] = "agentcut", ["version"] = Version },
                    ["instructions"] = Instructions,
                },
            });
            break;
        }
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
