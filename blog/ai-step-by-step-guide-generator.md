---
title: "AI step-by-step guide generator: turn one screen recording into a guide"
seo_title: AI step-by-step guide generator from a screen recording | AgentCut
url: https://getagentcut.com/blog/ai-step-by-step-guide-generator
description: Record a task once and get a step-by-step guide with annotated screenshots, plus a polished video. Free, open source and local on Mac and Windows.
date: 2026-12-02
type: guide
---

# AI step-by-step guide generator: turn one screen recording into a guide

Writing a how-to guide by hand means doing the task, taking a screenshot after every click, cropping, adding arrows and writing a line for each step. A guide generator does that while you work. AgentCut does it for free, keeps everything on your computer, and gives you a finished video from the same recording.

## How it works

1. **Record the task once.** Press `⌃⌥⌘R` on Mac (or `Ctrl+Alt+Shift+R` on Windows), or let an AI agent record it for you.
2. **AgentCut tracks each step.** Clicks and keyboard shortcuts become steps. With Accessibility on, it names the control you clicked: "Click the Save button". An agent can name steps itself as it works.
3. **Stop, and the guide is ready.** You get one annotated screenshot per step and the guide in two formats.

## What the guide contains

- `steps/step-01.png`, `step-02.png` and so on, each with the click point marked and the step number.
- `guide.md`: Markdown you can paste into Notion, Confluence, GitHub, a help center or a docs site.
- `guide.html`: a self-contained page you can open, print or send.
- The video: auto-zoom on each step, click ripples, numbered captions, in 16:9, 9:16 or 1:1.

## Good uses

- **Customer onboarding and help-center articles.** Record the flow once, publish the guide and embed the video.
- **Internal SOPs and runbooks.** Turn "how we close the month" or "how to provision a laptop" into a guide anyone can follow.
- **Training.** The `training` and `onboarding` templates are tuned for slow, readable steps.
- **Bug reports.** The `bug-report` template keeps the source size, skips zoom and labels every click. See [how to record a bug report video](https://getagentcut.com/blog/bug-report-screen-recording).

## Let an AI agent write the guide while it works

If you use Claude Code, Claude Desktop or another MCP client, connect AgentCut and ask: "Show me how to invite a teammate in our admin panel, and make a guide." The agent starts the recording, announces each step before it acts ("Open Settings", "Click Invite"), and returns the video and the guide. Steps the agent names win over auto-detected clicks, so the guide reads the way a person would write it. Setup takes one command: see the [developer quickstart](https://getagentcut.com/developers).

## Privacy

Typed text is never stored, only the fact that typing happened and which shortcuts were pressed. Field values are never read. Nothing is uploaded: the guide and video are files on your computer.

## How it compares

Hosted tools such as Scribe, Guidde and Supademo turn recordings into guides in the cloud, with team libraries, editing and sharing. AgentCut is a local, open-source app: no account, no upload, and a video in the same pass. Pick a hosted tool if you need a shared library and in-browser editing. Pick AgentCut if you want files you own, an AI agent that can record, or a free option.

## FAQ

**What formats does the guide come in?** Markdown (`guide.md`), a self-contained HTML page (`guide.html`) and one PNG per step.

**Can I edit the guide?** Yes. It is plain Markdown and HTML, so edit it in any editor.

**Does it need an internet connection?** No. Recording, rendering and guide export run on your computer.

Related: [Record a demo with Claude Code](https://getagentcut.com/blog/record-demo-video-with-claude-code) · [Screen Studio alternative](https://getagentcut.com/blog/screen-studio-alternative)
