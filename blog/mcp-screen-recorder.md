---
title: "MCP screen recorder: let your AI agent record its own demos"
seo_title: MCP screen recorder for Claude and AI agents | AgentCut
url: https://getagentcut.com/blog/mcp-screen-recorder
description: AgentCut is a screen recorder with an MCP server. Claude and other agents start, narrate, direct and render recordings, then get a video and a guide back.
date: 2026-12-02
type: guide
---

# MCP screen recorder: let your AI agent record its own demos

Agents now operate software: they click through admin panels, test checkout flows and set up accounts. The Model Context Protocol (MCP) lets them use tools. AgentCut is the screen recorder they call through MCP, so the work they do becomes a video and a guide a person can follow later.

## Why a plain screen recorder falls short

A recorder that only starts and stops gives the agent a raw file. Someone still has to cut it, zoom in, add captions and write the steps. AgentCut takes direction during the take, so the output is finished when the recording stops.

## What the agent can do

| Tool | What the agent uses it for |
|---|---|
| `agentcut_status` | Check the app, version and permissions |
| `agentcut_list_sources` | Find the window, display, app or device to record |
| `agentcut_start_recording` | Start with a template, mode (video, steps or both) and title |
| `agentcut_add_step` | Narrate the next action; optional `x`/`y` aims the camera |
| `agentcut_focus` | Hold the camera on a point |
| `agentcut_add_marker` | Drop a labelled marker on the timeline |
| `agentcut_stop_recording` | Stop and get the steps, screenshots and guide paths |
| `agentcut_render` | Render or re-render with another template, frame or aspect |
| `agentcut_export_guide` | Write `guide.md` and `guide.html` |

Plus tools to list templates and projects, read one project and request permissions. The full list is on the [developers page](https://getagentcut.com/developers).

## A typical session

1. The agent checks status and picks the browser window.
2. It starts a recording with `template: "onboarding"` and `mode: "both"`.
3. Before each action it calls `agentcut_add_step` ("Open Billing", "Click Add card"), then acts, then waits about a second.
4. It stops, the render starts, and it reports the MP4 and guide paths.

The steps the agent names take priority over auto-detected clicks within one second, so captions match intent.

## Works with

- **Claude Code**: `claude mcp add agentcut -s user -- /Applications/AgentCut.app/Contents/MacOS/agentcut-mcp`
- **Claude Desktop**: add the same path to `claude_desktop_config.json`.
- **Any MCP client** that runs stdio servers, and any script through the local HTTP API (OpenAPI spec at [getagentcut.com/openapi.json](https://getagentcut.com/openapi.json)).

## Safe by design

- The HTTP API listens only on 127.0.0.1 and every call needs a token stored in your user folder.
- Typed text is never stored. AgentCut shows no window or timer while it records, so nothing of its own lands in the video.
- No system permission prompt appears during a take, so it never ends up in the video.

## Get it

Free and open source (MIT) for macOS 15+ and Windows 10+ (preview): [download for Mac](https://getagentcut.com/download/mac), [download for Windows](https://getagentcut.com/download/windows), [source on GitHub](https://github.com/AmirS2411/agentcut).

Related: [Record a demo with Claude Code](https://getagentcut.com/blog/record-demo-video-with-claude-code) · [AgentCut vs Cap](https://getagentcut.com/blog/agentcut-vs-cap)
