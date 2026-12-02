---
title: AgentCut | The screen recorder built for AI agents
url: https://getagentcut.com/
description: Free, open-source screen recorder your AI agent drives over MCP. One take gives you a polished demo video and a step-by-step guide. Mac and Windows.
---

# AgentCut: the screen recorder built for AI agents

AgentCut is a free, open-source (MIT) desktop screen recorder for macOS 15+ and Windows 10+ that an AI agent controls over MCP (Model Context Protocol) or a local HTTP API. The agent starts the recording, narrates each step while it works, points the camera, and stops. From that one take you get:

1. **A polished MP4 video**: auto-zoom on clicks and typing, click ripples, numbered step captions, keystroke pills, an intro card, a device or browser frame and a gradient background. No manual editing.
2. **A step-by-step guide**: one annotated screenshot per step, as `guide.md` (Markdown) and a self-contained `guide.html`.

## When to use AgentCut

- Record a product demo, onboarding flow, training video, support fix or bug repro while an agent performs the task.
- Turn a process into written documentation with screenshots (SOPs, how-to guides, help-center articles).
- Produce the same take in 16:9, 9:16 and 1:1 for web, Reels/TikTok/Shorts and LinkedIn without re-recording.

## How it works

1. **Start**: the agent picks a display, window, app or USB iPhone and a template (`agentcut_start_recording`).
2. **Narrate**: before each action it calls `agentcut_add_step` with a short imperative title, optionally with `x`/`y` to aim the camera.
3. **Direct**: `agentcut_focus` holds the camera on a point.
4. **Done**: `agentcut_stop_recording` returns the steps, screenshots and guide, and starts the render.

## Features

- Auto camera: calm zoom on every click, then back out. No cursor chasing.
- Captions from the agent's words or from the clicked control's accessibility name.
- Re-render, don't re-record: the same take in 16:9, 9:16 or 1:1, with another template or mockup.
- Browser recordings crop to the web page, without tabs and toolbar.
- Works with Claude Code, Claude Desktop and any MCP client.
- Private by design: typed text is never stored, and nothing leaves your machine.
- Sources: display, window, app, region (API) or a USB iPhone/iPad (Mac).
- 10 templates: onboarding, training, troubleshooting, feature-demo, laptop-showcase, bug-report, mobile-app, mobile-showcase, social-vertical, square-tutorial. Custom templates are JSON.

## Pricing

Free. MIT license. No account, no watermark.

## Download

- macOS 15+ (Apple Silicon and Intel): https://github.com/AmirS2411/agentcut/releases/latest
- Windows 10 version 2004+ (x64, preview): https://github.com/AmirS2411/agentcut/releases?q=windows&expanded=true

Connect it to Claude Code (Mac):

```bash
claude mcp add agentcut -s user -- /Applications/AgentCut.app/Contents/MacOS/agentcut-mcp
```

## More

- Developers (MCP tools, HTTP API, CLI): https://getagentcut.com/developers
- About: https://getagentcut.com/about
- Contact: https://getagentcut.com/contact
- Privacy: https://getagentcut.com/privacy
- llms.txt: https://getagentcut.com/llms.txt
- Source code: https://github.com/AmirS2411/agentcut
