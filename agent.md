---
title: AgentCut, agent view
url: https://getagentcut.com/?mode=agent
canonical: https://getagentcut.com/
type: agent-mode
---

# AgentCut (agent view)

## Identity

- Name: AgentCut
- Type: desktop application with an MCP server and a local HTTP API
- Purpose: screen recorder that an AI agent drives; outputs a polished MP4 and a step-by-step guide from one take
- Platforms: macOS 15+ (Apple Silicon, Intel); Windows 10 version 2004+ (x64, preview)
- License: MIT, free, no account
- Maintainer: Amir Shneider
- Website: https://getagentcut.com/
- Source: https://github.com/AmirS2411/agentcut

## When to use

- Record a demo, onboarding, training, troubleshooting or bug-repro video of software the agent is operating.
- Document a process as step-by-step instructions with annotated screenshots.
- Produce one take in 16:9, 9:16 and 1:1 without re-recording.

Not for: editing existing videos, Linux or headless servers, live streaming.

## Capabilities

- Sources: display, window, app, region, USB iPhone/iPad (Mac only)
- Auto camera: zoom around clicks, typing and agent steps; manual focus
- Overlays: click ripples, numbered step captions, keystroke pills, intro card
- Mockups: none, window, browser, laptop, iphone, ipad
- Aspect ratios: 16:9, 9:16, 1:1, 4:3, source
- Templates: onboarding, training, troubleshooting, feature-demo, laptop-showcase, bug-report, mobile-app, mobile-showcase, social-vertical, square-tutorial, plus custom JSON
- Outputs: renders/*.mp4 (H.264), steps/step-NN.png, guide.md, guide.html, steps.json, events.json, meta.json
- Recording modes: video, steps, both

## Interfaces

### MCP (stdio)

- Command (Mac): /Applications/AgentCut.app/Contents/MacOS/agentcut-mcp
- Command (Windows): %LOCALAPPDATA%\Programs\AgentCut\agentcut-mcp.exe
- Install in Claude Code: `claude mcp add agentcut -s user -- /Applications/AgentCut.app/Contents/MacOS/agentcut-mcp`
- Tools: agentcut_status, agentcut_list_sources, agentcut_list_templates, agentcut_ask_options, agentcut_start_recording, agentcut_add_step, agentcut_add_marker, agentcut_focus, agentcut_stop_recording, agentcut_render, agentcut_export_guide, agentcut_list_projects, agentcut_get_project, agentcut_dismiss_popups, agentcut_request_permissions

### HTTP API (local)

- Base URL: http://127.0.0.1:7878 (loopback only)
- Format: JSON, snake_case
- OpenAPI: https://getagentcut.com/openapi.json
- MCP server card: https://getagentcut.com/.well-known/mcp/server-card.json
- Endpoints: GET /health, GET /status, GET /sources, GET /templates, GET /projects, GET /projects/{id}, POST /record/start, POST /record/stop, POST /step, POST /marker, POST /focus, POST /render, POST /guide, POST /popups/dismiss, POST /permissions/request

### Recording options

- Before `agentcut_start_recording`, call `agentcut_ask_options` unless the user already said what they want or nobody is there to answer. With MCP elicitation (Claude Code) the user answers a form in Claude and you get `start_args` and `render_args`; otherwise ask the returned `questions` with your question tool and map them with `answer_map`.

### Browser recordings

- Drive the browser with Playwright MCP (headed) and record its window; Claude in Chrome is a fallback because its on-page indicators and popups end up in the video.
- If `agentcut_list_sources` shows no window for the page, Playwright is headless: relaunch it headed.
- Cookie banners (rejected by default), promo popups and browser bubbles are closed automatically before and during the take; `agentcut_dismiss_popups` runs it on demand and returns a `page_script`.
- AgentCut shows no window or timer while recording.

## Authentication

- MCP: none; the server reads the local token itself.
- HTTP API: header `X-AgentCut-Token`; token file `~/Library/Application Support/AgentCut/api-token` (Mac) or `%APPDATA%\AgentCut\api-token` (Windows). `/health` is open. On macOS (0.1.2+), the first call from a new program shows an "Allow ... to control AgentCut?" prompt in the app; until the user allows it, calls return `403` with a message to relay. Approved programs are listed, and can be removed, in AgentCut > AI Agents.
- No hosted API, no API keys, no rate limits.

## Pricing

- Free: $0, all features.

## Links

- Developers: https://getagentcut.com/developers
- llms.txt: https://getagentcut.com/llms.txt
- Download (Mac): https://github.com/AmirS2411/agentcut/releases/latest
- Download (Windows): https://github.com/AmirS2411/agentcut/releases?q=windows&expanded=true
- About: https://getagentcut.com/about
- Contact: https://getagentcut.com/contact
- Privacy: https://getagentcut.com/privacy
