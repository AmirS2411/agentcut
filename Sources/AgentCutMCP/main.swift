// agentcut-mcp: a stdio MCP server that bridges AI agents to the AgentCut app's local API.
// The app holds the Screen Recording / Accessibility permissions; this bridge only forwards calls.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let version = "0.1.4"
let bundleID = "com.amiros.agentcut"
let port = ProcessInfo.processInfo.environment["AGENTCUT_PORT"] ?? "7878"
let apiBase = "http://127.0.0.1:\(port)"
let tokenURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/AgentCut/api-token")

func log(_ s: String) {
    FileHandle.standardError.write(Data("[agentcut-mcp] \(s)\n".utf8))
}

func token() -> String {
    (try? String(contentsOf: tokenURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}

final class ResultBox: @unchecked Sendable {
    var status = 0
    var json: Any? = nil
}

func http(_ method: String, _ path: String, _ body: [String: Any]? = nil, timeout: Double = 120) -> (Int, Any?) {
    guard let url = URL(string: apiBase + path) else { return (0, ["error": "bad url"]) }
    var req = URLRequest(url: url)
    req.httpMethod = method
    req.timeoutInterval = timeout
    req.setValue(token(), forHTTPHeaderField: "X-AgentCut-Token")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let b = body { req.httpBody = try? JSONSerialization.data(withJSONObject: b) }
    let sem = DispatchSemaphore(value: 0)
    let box = ResultBox()
    URLSession.shared.dataTask(with: req) { data, resp, err in
        if let err {
            box.json = ["error": err.localizedDescription]
        } else {
            box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let d = data { box.json = try? JSONSerialization.jsonObject(with: d) }
        }
        sem.signal()
    }.resume()
    sem.wait()
    return (box.status, box.json)
}

func appRunning() -> Bool { http("GET", "/health", timeout: 2).0 == 200 }

func ensureApp() -> Bool {
    if appRunning() { return true }
    log("AgentCut is not running, launching it")
    // -g plus --background: start hidden, no main window. Agents drive AgentCut; the user sees nothing.
    for args in [["-g", "-b", bundleID, "--args", "--background"], ["-g", "-a", "AgentCut", "--args", "--background"]] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
        if p.terminationStatus == 0 { break }
    }
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.5)
        if appRunning() { return true }
    }
    return false
}

// MARK: - Page script (copy of skills/agentcut/dismiss-popups.js; keep both in sync)

let pageScript = #"""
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
"""#

// MARK: - Structured questions (MCP elicitation, with a fallback for clients without it)

/// Protocol versions whose elicitation is a server-to-client `elicitation/create` request.
let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
var negotiatedVersion = "2025-06-18"
var clientElicits = false
var pendingLines: [String] = []
var elicitCounter = 0

func nextLine() -> String? {
    if !pendingLines.isEmpty { return pendingLines.removeFirst() }
    return readLine(strippingNewline: true)
}

/// Shows the user a form in the MCP client and waits for the answer. Nil when the client cannot ask.
func elicit(_ message: String, _ schema: [String: Any]) -> [String: Any]? {
    guard clientElicits else { return nil }
    elicitCounter += 1
    let rid = "agentcut-elicit-\(elicitCounter)"
    send(["jsonrpc": "2.0", "id": rid, "method": "elicitation/create",
          "params": ["message": message, "requestedSchema": schema]])
    while let line = readLine(strippingNewline: true) {
        guard let d = line.data(using: .utf8),
              let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
        if m["method"] == nil, (m["id"] as? String) == rid {
            if let r = m["result"] as? [String: Any] { return r }
            log("elicitation failed: \(m["error"] ?? "unknown error")")
            clientElicits = false
            return nil
        }
        if (m["method"] as? String) == "ping", let id = m["id"] {
            send(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
            continue
        }
        pendingLines.append(line)   // handled after this tool call returns
    }
    return nil
}

/// Single-select field: titled options (oneOf) on 2025-11-25, enum + enumNames before.
func choice(_ title: String, _ options: [(String, String)], _ def: String) -> [String: Any] {
    var f: [String: Any] = ["type": "string", "title": title, "default": def]
    if negotiatedVersion >= "2025-11-25" {
        f["oneOf"] = options.map { ["const": $0.0, "title": $0.1] }
    } else {
        f["enum"] = options.map { $0.0 }
        f["enumNames"] = options.map { $0.1 }
    }
    return f
}

let builtinTemplates: [[String: Any]] = [
    ["id": "onboarding", "name": "Onboarding", "use_case": "Onboarding"],
    ["id": "training", "name": "Training", "use_case": "Training"],
    ["id": "troubleshooting", "name": "Troubleshooting", "use_case": "Troubleshooting"],
    ["id": "feature-demo", "name": "Feature Demo", "use_case": "Marketing"],
    ["id": "laptop-showcase", "name": "Laptop Showcase", "use_case": "Marketing"],
    ["id": "bug-report", "name": "Bug Report", "use_case": "QA / Bug report"],
    ["id": "mobile-app", "name": "Mobile App", "use_case": "Mobile"],
    ["id": "mobile-showcase", "name": "Mobile Showcase", "use_case": "Mobile"],
    ["id": "social-vertical", "name": "Social Vertical", "use_case": "Social"],
    ["id": "square-tutorial", "name": "Square Tutorial", "use_case": "Social"],
]

let modeOptions = [("both", "Video + step-by-step guide"), ("video", "Video only"), ("steps", "Step-by-step guide only")]
let aspectOptions = [("template", "Template default"), ("16:9", "Landscape 16:9"), ("9:16", "Vertical 9:16 (Reels, TikTok, Shorts)"),
                     ("1:1", "Square 1:1"), ("4:3", "4:3"), ("source", "Same as the recorded area")]
let mockupOptions = [("template", "Template default"), ("browser", "Browser window"), ("window", "App window"),
                     ("laptop", "Laptop"), ("iphone", "iPhone"), ("ipad", "iPad"), ("none", "No frame")]

/// Turns answers into arguments for agentcut_start_recording and agentcut_render.
func optionArgs(_ c: [String: Any]) -> ([String: Any], [String: Any]) {
    var start: [String: Any] = [:]
    var render: [String: Any] = [:]
    if let t = c["template"] as? String, !t.isEmpty { start["template"] = t }
    if let m = c["mode"] as? String, !m.isEmpty { start["mode"] = m }
    for k in ["system_audio", "microphone"] { if let b = c[k] as? Bool { start[k] = b } }
    if let a = c["aspect"] as? String, a != "template", !a.isEmpty { render["aspect"] = a }
    if let m = c["mockup"] as? String, m != "template", !m.isEmpty { render["mockup"] = m }
    if !render.isEmpty { start["auto_render"] = false }
    return (start, render)
}

func askOptions(_ a: [String: Any]) -> (Any, Bool) {
    var templates = ((http("GET", "/templates").1 as? [String: Any])?["templates"] as? [[String: Any]]) ?? []
    if templates.isEmpty { templates = builtinTemplates }
    let topic = (a["topic"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    let nextStep = "Call agentcut_start_recording with start_args (plus source and title). After agentcut_stop_recording, if render_args is not empty, call agentcut_render with project_id and render_args."

    let tplOptions = templates.compactMap { t -> (String, String)? in
        guard let id = t["id"] as? String else { return nil }
        let name = t["name"] as? String ?? id
        let use = t["use_case"] as? String ?? ""
        return (id, use.isEmpty || use == name ? name : "\(name) (\(use))")
    }
    let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "template": choice("What is the recording for?", tplOptions, "onboarding"),
            "mode": choice("What should AgentCut make?", modeOptions, "both"),
            "aspect": choice("Video format", aspectOptions, "template"),
            "mockup": choice("Frame around the screen", mockupOptions, "template"),
            "system_audio": ["type": "boolean", "title": "Record system audio", "default": false],
            "microphone": ["type": "boolean", "title": "Record the microphone (narration)", "default": false],
        ],
        "required": ["template", "mode"],
    ]
    let message = "AgentCut recording options" + (topic.map { " for: \($0)" } ?? "") + ". Same choices as the Record screen in the AgentCut app."
    if let r = elicit(message, schema) {
        let action = r["action"] as? String ?? "cancel"
        guard action == "accept", let content = r["content"] as? [String: Any] else {
            return (["asked_via": "elicitation", "action": action,
                     "next": "The user did not choose options. Do not ask again; use the template that fits the task (default onboarding), or ask in chat if it really matters."], false)
        }
        let (start, render) = optionArgs(content)
        return (["asked_via": "elicitation", "action": "accept", "answers": content,
                 "start_args": start, "render_args": render, "next": nextStep], false)
    }

    // No elicitation in this client: hand the agent questions shaped for its own question tool.
    func opt(_ label: String, _ desc: String) -> [String: Any] { ["label": label, "description": desc] }
    let questions: [[String: Any]] = [
        ["header": "Use case", "question": "What is this recording for?", "multiSelect": false, "options": [
            opt("Onboarding / how-to (Recommended)", "Calm zooms, step captions and a guide (template onboarding)"),
            opt("Product demo", "Polished launch or feature highlight (template feature-demo)"),
            opt("Bug report", "Plain capture at source size for engineers (template bug-report)"),
            opt("Social clip", "Vertical 9:16 with a follow camera for Reels, TikTok, Shorts (template social-vertical)")]],
        ["header": "Output", "question": "What should AgentCut make from the take?", "multiSelect": false, "options": [
            opt("Video + guide (Recommended)", "An MP4 and a step-by-step guide with screenshots"),
            opt("Video only", "Just the MP4"),
            opt("Guide only", "Just the step-by-step guide (Markdown and HTML)")]],
        ["header": "Format", "question": "Which video format?", "multiSelect": false, "options": [
            opt("Template default (Recommended)", "Use the format the template is built for"),
            opt("Landscape 16:9", "YouTube, websites, docs"),
            opt("Vertical 9:16", "Reels, TikTok, Shorts"),
            opt("Square 1:1", "LinkedIn and feeds")]],
        ["header": "Frame", "question": "Which frame around the screen?", "multiSelect": false, "options": [
            opt("Template default (Recommended)", "Use the template's frame"),
            opt("Browser window", "Browser frame with the page address"),
            opt("Laptop", "Laptop mockup"),
            opt("No frame", "Just the screen on the background")]],
    ]
    let answerMap: [String: Any] = [
        "Use case": ["Onboarding / how-to (Recommended)": ["template": "onboarding"], "Product demo": ["template": "feature-demo"],
                     "Bug report": ["template": "bug-report"], "Social clip": ["template": "social-vertical"]],
        "Output": ["Video + guide (Recommended)": ["mode": "both"], "Video only": ["mode": "video"], "Guide only": ["mode": "steps"]],
        "Format": ["Template default (Recommended)": [String: String](), "Landscape 16:9": ["aspect": "16:9"],
                   "Vertical 9:16": ["aspect": "9:16"], "Square 1:1": ["aspect": "1:1"]],
        "Frame": ["Template default (Recommended)": [String: String](), "Browser window": ["mockup": "browser"],
                  "Laptop": ["mockup": "laptop"], "No frame": ["mockup": "none"]],
    ]
    return (["asked_via": "agent",
             "next": "Ask these four questions with your structured question tool in one call (in Claude: AskUserQuestion). Skip any the user already answered, and skip all of them if nobody is there to answer. Map each answer with answer_map; a typed answer for Use case can name any template in all_templates. aspect and mockup go to agentcut_render; when either is set, start with auto_render=false. Record system audio or the microphone only if the user asks. " + nextStep,
             "questions": questions, "answer_map": answerMap,
             "all_templates": templates.map { t -> [String: Any] in ["id": t["id"] ?? "", "name": t["name"] ?? "", "use_case": t["use_case"] ?? "", "summary": t["summary"] ?? ""] },
             "defaults": ["template": "onboarding", "mode": "both"]], false)
}

// MARK: - Tool definitions

func schema(_ props: [String: Any], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": props, "required": required]
}

let tools: [[String: Any]] = [
    ["name": "agentcut_status",
     "description": "Get AgentCut status: whether it is recording, elapsed time, live step count and permission state.",
     "inputSchema": schema([:])],
    ["name": "agentcut_list_sources",
     "description": "List recordable sources: displays, windows (with ids), apps (bundle ids) and connected iPhones/iPads. Use before starting a recording.",
     "inputSchema": schema(["kind": ["type": "string", "enum": ["display", "window", "app", "iphone"], "description": "Optional filter"]])],
    ["name": "agentcut_ask_options",
     "description": "Ask the user how the recording should look, with the same choices as the AgentCut app's Record screen: use case (template), output (video, guide or both), format (16:9, 9:16, 1:1), frame (browser, laptop, iPhone, none) and audio. In clients that support MCP elicitation (Claude Code) AgentCut shows the form itself and returns ready start_args and render_args. In other clients it returns questions to ask with your own structured question tool (AskUserQuestion in Claude) plus a map back to arguments. Call it before agentcut_start_recording unless the user already said what they want or nobody is there to answer.",
     "inputSchema": schema(["topic": ["type": "string", "description": "What will be recorded, shown with the questions (e.g. 'Create an account on acme.com')"]])],
    ["name": "agentcut_list_templates",
     "description": "List video templates (onboarding, training, troubleshooting, feature-demo, laptop-showcase, bug-report, mobile-app, mobile-showcase, social-vertical, square-tutorial and custom ones) plus available mockups and aspect ratios.",
     "inputSchema": schema([:])],
    ["name": "agentcut_start_recording",
     "description": "Start recording the screen, a window, an app, a region or a USB iPhone. Clicks, shortcuts and cursor movement are tracked for auto-zoom and automatic step-by-step instructions. For browser work, drive a Playwright browser (Playwright MCP) and record its window; use the Claude in Chrome extension only as a fallback, because its indicators and permission popups show up on the page. Cookie banners, promo popups and browser bubbles are closed automatically before and during the take.",
     "inputSchema": schema([
        "source_kind": ["type": "string", "enum": ["display", "window", "app", "region", "iphone"], "description": "What to record. Default: display"],
        "source_id": ["type": "string", "description": "Display id, window id or window/app name (e.g. 'Google Chrome'), app bundle id, or device id. Omit for the default."],
        "region": ["type": "array", "items": ["type": "number"], "description": "For source_kind=region: [x, y, width, height] in screen points, top-left origin"],
        "template": ["type": "string", "description": "Template id. Default: onboarding"],
        "mode": ["type": "string", "enum": ["video", "steps", "both"], "description": "video = polished video, steps = step-by-step guide with screenshots, both = default"],
        "title": ["type": "string", "description": "Title for the intro card, browser bar and guide heading"],
        "system_audio": ["type": "boolean"],
        "microphone": ["type": "boolean"],
        "auto_render": ["type": "boolean", "description": "Render the video with the template automatically after stop. Default true"],
        "countdown": ["type": "integer", "description": "Seconds of countdown before recording. Default 0"],
        "dismiss_popups": ["type": "boolean", "description": "Close cookie banners, promo popups and browser bubbles in the recorded browser before and during the take. Default true"],
        "cookies": ["type": "string", "enum": ["reject", "accept"], "description": "Answer for cookie banners. Default reject (only necessary cookies)"],
     ])],
    ["name": "agentcut_dismiss_popups",
     "description": "Close cookie/consent banners (rejecting optional cookies by default), newsletter/discount/get-the-app popups and browser bubbles (Restore pages, automated-test-software bar, save password, notification prompts) in a browser, so they do not appear in the video. AgentCut presses the buttons through Accessibility, which also reaches cross-origin consent iframes. Also returns page_script: run it in the page with Playwright browser_evaluate (or Claude in Chrome javascript_tool as (page_script)()) for anything left. Call after navigating and before agentcut_start_recording; start_recording also runs it automatically.",
     "inputSchema": schema([
        "app": ["type": "string", "description": "Browser bundle id or name (e.g. 'Google Chrome', 'Chromium'). Default: the frontmost browser"],
        "cookies": ["type": "string", "enum": ["reject", "accept"], "description": "Default reject"],
     ])],
    ["name": "agentcut_add_step",
     "description": "Add a documented step to the current recording, right before performing the action. The title becomes an on-video caption and a guide step with a screenshot. Optional x/y (0-1, relative to the recorded area, top-left origin) zooms the camera to that spot.",
     "inputSchema": schema([
        "title": ["type": "string", "description": "Imperative instruction, e.g. 'Click Create account'"],
        "detail": ["type": "string", "description": "Optional extra explanation"],
        "x": ["type": "number"], "y": ["type": "number"],
     ], required: ["title"])],
    ["name": "agentcut_add_marker",
     "description": "Drop a named marker (chapter point) in the current recording.",
     "inputSchema": schema(["label": ["type": "string"]], required: ["label"])],
    ["name": "agentcut_focus",
     "description": "Zoom the camera to a point for a while (manual auto-focus). x/y are 0-1 relative to the recorded area, top-left origin.",
     "inputSchema": schema([
        "x": ["type": "number"], "y": ["type": "number"],
        "scale": ["type": "number", "description": "Zoom factor 1-4, default 2"],
        "duration": ["type": "number", "description": "Seconds, default 3"],
     ], required: ["x", "y"])],
    ["name": "agentcut_stop_recording",
     "description": "Stop the current recording. Returns the project id, steps with screenshot paths, guide paths, and starts the template render if auto_render was on.",
     "inputSchema": schema([:])],
    ["name": "agentcut_render",
     "description": "Render a recording to MP4 with a template (auto-zoom, mockup frame, background, captions). Waits up to ~50s; if still rendering, poll agentcut_get_project.",
     "inputSchema": schema([
        "project_id": ["type": "string"],
        "template": ["type": "string", "description": "Template id; defaults to the one used when recording"],
        "mockup": ["type": "string", "enum": ["none", "window", "browser", "laptop", "iphone", "ipad"]],
        "aspect": ["type": "string", "enum": ["16:9", "9:16", "1:1", "4:3", "source"]],
     ], required: ["project_id"])],
    ["name": "agentcut_export_guide",
     "description": "(Re)generate the step-by-step guide (Markdown + self-contained HTML with screenshots) for a recording.",
     "inputSchema": schema(["project_id": ["type": "string"]], required: ["project_id"])],
    ["name": "agentcut_list_projects",
     "description": "List recent recordings with ids, titles, durations and rendered files.",
     "inputSchema": schema([:])],
    ["name": "agentcut_get_project",
     "description": "Get a recording's details: steps, screenshots, guide paths, renders and render progress.",
     "inputSchema": schema(["project_id": ["type": "string"]], required: ["project_id"])],
    ["name": "agentcut_request_permissions",
     "description": "Ask macOS for Screen Recording and Accessibility permissions (the user must approve in System Settings).",
     "inputSchema": schema([:])],
]

let instructions = """
AgentCut records screen activity on this Mac and turns it into polished videos and step-by-step guides.
Workflow: agentcut_list_sources -> agentcut_ask_options (asks the user for use case, output, format and frame unless they already said or nobody is there to answer) -> agentcut_start_recording -> \
perform the task, calling agentcut_add_step with a short imperative title before each meaningful action -> \
agentcut_stop_recording -> agentcut_render (or rely on auto_render) -> share the MP4 / guide paths with the user.
For browser tasks, drive the browser with Playwright MCP (browser_* tools) when it is available and record the Playwright window (agentcut_list_sources, then source_kind=window with the window id or its page title; Playwright opens its own Chrome/Chromium window). Use the Claude in Chrome extension only as a fallback (no Playwright, or the user's signed-in session is required): it draws its own indicators and permission popups on the page, and they end up in the video. Record the browser window, not the whole display. Headless check: after the first navigation, agentcut_list_sources(kind=window) must list a window named after the page title; if none appears, Playwright runs headless and there is nothing to film, so relaunch Playwright MCP headed (without --headless) or fall back to Claude in Chrome.
Before starting, navigate to the first page and call agentcut_dismiss_popups, then run its page_script in the page. Recording also closes cookie banners, promo popups and browser bubbles automatically (rejecting optional cookies), so never click those yourself during the take.
AgentCut shows no window or timer while recording; it is meant to be driven by agents only. Keep steps short ("Click Save", "Enter your email").
The first time a program uses AgentCut, the app asks the user to allow it. If a call fails with "not allowed to control AgentCut", ask the user to click Allow in the AgentCut prompt, then retry.
"""

// MARK: - Tool calls

func callTool(_ name: String, _ a: [String: Any]) -> (Any, Bool) {
    guard ensureApp() else {
        return (["error": "AgentCut app is not running and could not be launched. Install it in /Applications (DMG) or ~/Applications (build.sh) and open it once."], true)
    }
    func done(_ r: (Int, Any?)) -> (Any, Bool) {
        (r.1 ?? ["error": "no response"], r.0 < 200 || r.0 >= 300)
    }
    switch name {
    case "agentcut_status": return done(http("GET", "/status"))
    case "agentcut_list_sources":
        let k = (a["kind"] as? String).map { "?kind=\($0)" } ?? ""
        return done(http("GET", "/sources\(k)"))
    case "agentcut_list_templates": return done(http("GET", "/templates"))
    case "agentcut_ask_options": return askOptions(a)
    case "agentcut_start_recording":
        var source: [String: Any] = ["kind": a["source_kind"] as? String ?? "display"]
        if let id = a["source_id"] { source["id"] = "\(id)" }
        if let r = a["region"] { source["rect"] = r }
        var body: [String: Any] = ["source": source]
        for k in ["template", "mode", "title", "system_audio", "microphone", "auto_render", "countdown", "dismiss_popups", "cookies"] {
            if let v = a[k] { body[k] = v }
        }
        return done(http("POST", "/record/start", body, timeout: 30))
    case "agentcut_add_step": return done(http("POST", "/step", a))
    case "agentcut_add_marker": return done(http("POST", "/marker", a))
    case "agentcut_focus": return done(http("POST", "/focus", a))
    case "agentcut_stop_recording": return done(http("POST", "/record/stop", [:], timeout: 180))
    case "agentcut_render":
        var body = a
        body["wait"] = true
        return done(http("POST", "/render", body, timeout: 75))
    case "agentcut_export_guide": return done(http("POST", "/guide", a))
    case "agentcut_list_projects": return done(http("GET", "/projects"))
    case "agentcut_get_project":
        let id = (a["project_id"] as? String ?? "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return done(http("GET", "/projects/\(id)"))
    case "agentcut_request_permissions": return done(http("POST", "/permissions/request"))
    case "agentcut_dismiss_popups":
        let r = http("POST", "/popups/dismiss", a, timeout: 30)
        var out = (r.1 as? [String: Any]) ?? ["error": "no response"]
        out["page_script"] = pageScript
        out["page_script_usage"] = "Playwright MCP: browser_evaluate with function = page_script. Claude in Chrome: javascript_tool with text = (page_script)()."
        return (out, r.0 < 200 || r.0 >= 300)
    default: return (["error": "Unknown tool \(name)"], true)
    }
}

// MARK: - JSON-RPC over stdio

func send(_ obj: [String: Any]) {
    guard var d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    d.append(0x0A)
    FileHandle.standardOutput.write(d)
}

func pretty(_ v: Any) -> String {
    guard JSONSerialization.isValidJSONObject(v),
          let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
        return "\(v)"
    }
    return String(decoding: d, as: UTF8.self)
}

if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") {
    print("agentcut-mcp \(version): MCP stdio server for AgentCut. Add it to your MCP client as a command; it talks to the AgentCut app on \(apiBase).")
    exit(0)
}

log("started v\(version)")
while let line = nextLine() {
    guard !line.isEmpty, let data = line.data(using: .utf8),
          let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
    let method = msg["method"] as? String ?? ""
    guard let id = msg["id"] else { continue }   // notification
    let params = msg["params"] as? [String: Any] ?? [:]

    switch method {
    case "initialize":
        let requested = params["protocolVersion"] as? String ?? "2025-06-18"
        negotiatedVersion = supportedVersions.contains(requested) ? requested : supportedVersions[0]
        let caps = params["capabilities"] as? [String: Any] ?? [:]
        clientElicits = caps["elicitation"] != nil && negotiatedVersion >= "2025-06-18"
        log("client protocol \(requested) -> \(negotiatedVersion), elicitation \(clientElicits)")
        send(["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": negotiatedVersion,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "agentcut", "version": version],
            "instructions": instructions,
        ]])
    case "ping":
        send(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
    case "tools/list":
        send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        let (result, isError) = callTool(name, args)
        send(["jsonrpc": "2.0", "id": id, "result": [
            "content": [["type": "text", "text": pretty(result)]],
            "isError": isError,
        ]])
    default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
    }
}
