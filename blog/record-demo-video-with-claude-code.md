---
title: How to record a product demo video with Claude Code
seo_title: How to record a product demo video with Claude Code | AgentCut
url: https://getagentcut.com/blog/record-demo-video-with-claude-code
description: Connect AgentCut to Claude Code with one command, then ask Claude to record a demo. You get a polished MP4 and a step-by-step guide from one take.
date: 2026-12-02
type: howto
---

# How to record a product demo video with Claude Code

Claude Code can already operate your app in a browser or on the desktop. With AgentCut connected, it can also film what it does: start a recording, narrate each step, aim the camera and hand you a finished video and a written guide.

## What you need

- AgentCut installed: [Mac](https://getagentcut.com/download/mac) (macOS 15+) or [Windows](https://getagentcut.com/download/windows) (Windows 10+, preview).
- Claude Code.
- On Mac, Screen Recording permission for AgentCut (Accessibility is optional and only used to name buttons in captions).

## Step 1: Connect AgentCut to Claude Code

On Mac:

```bash
claude mcp add agentcut -s user -- /Applications/AgentCut.app/Contents/MacOS/agentcut-mcp
```

On Windows (PowerShell):

```powershell
claude mcp add agentcut -s user -- "$env:LOCALAPPDATA\Programs\AgentCut\agentcut-mcp.exe"
```

Claude now has 15 `agentcut_*` tools. The MCP server starts the app if it is not running.

## Step 2: Ask for the demo

Be specific about the flow, the audience and the format:

```text
Record a demo of creating a new project in our app at localhost:3000.
Use the feature-demo template, browser frame, and make a guide too.
Keep it under 60 seconds.
```

Claude will check permissions, pick the browser window as the source, start recording, and call `agentcut_add_step` before each action ("Click New project", "Name it Q1 launch"). Those step titles become the on-screen captions and the guide headings.

## Step 3: Get the files

When Claude stops the recording, AgentCut renders the video and writes the guide. Each take is a folder:

- `renders/*.mp4`: the finished video with auto-zoom, click ripples and captions.
- `guide.md` and `guide.html`, with `steps/step-NN.png` screenshots.

## Step 4: Make more formats without recording again

Ask Claude to re-render the same take:

```text
Re-render that take as social-vertical for Reels, and as square-tutorial for LinkedIn.
```

The 10 built-in templates cover onboarding, training, troubleshooting, feature demos, laptop and iPhone showcases, bug reports, vertical social and square tutorials. You can add your own brand colors with a small JSON template.

## Tips for a clean demo

- **Record the narrowest source.** A single browser window looks better than a full display, and AgentCut crops browser recordings to the page itself.
- **Pause between actions.** About one second per step gives the camera time to settle.
- **Pass coordinates for browser automation.** Playwright and other DevTools-driven clicks do not move the real cursor, so Claude should send `x`/`y` with each step. The AgentCut skill tells it to.
- **Use real data.** Typed text is never stored, but it is visible in the video, so use a demo account.

## Without Claude Code

The same works from Claude Desktop (add the server to `claude_desktop_config.json`), any MCP client, or a script calling the local HTTP API at `127.0.0.1:7878`. Details are on the [developers page](https://getagentcut.com/developers).

Related: [MCP screen recorder](https://getagentcut.com/blog/mcp-screen-recorder) · [AI step-by-step guide generator](https://getagentcut.com/blog/ai-step-by-step-guide-generator)
