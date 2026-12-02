---
title: How to record a bug report video engineers can act on
seo_title: Bug report screen recording engineers can act on | AgentCut
url: https://getagentcut.com/blog/bug-report-screen-recording
description: Record a bug once and get a labelled repro video plus numbered steps with screenshots. Free and local with AgentCut's bug-report template.
date: 2026-12-02
type: howto
---

# How to record a bug report video engineers can act on

"It broke when I clicked the thing" costs an engineer half an hour. A good bug report shows the exact steps, in order, with what was clicked and what happened. AgentCut records that once and gives you both a repro video and written steps to paste into the ticket.

## Use the bug-report template

The `bug-report` template is built for accuracy, not polish:

- Keeps the original size and 30 fps, with no zoom, so nothing is hidden.
- Shows a ripple on every click and a label for every keyboard shortcut.
- Numbers each step and names the control when Accessibility is on: "Click the Submit order button".

## Record the repro

1. Open AgentCut, choose the window where the bug happens and select `bug-report`.
2. Press `⌃⌥⌘R` (Mac) or `Ctrl+Alt+Shift+R` (Windows).
3. Reproduce the bug. Press `⌃⌥⌘S` to add a step for something that has no click, like "Wait for the spinner".
4. Press the hotkey again to stop.

## Paste it into the ticket

You get:

- The repro video in `renders/` (named after the template, for example `bug-report-source-....mp4`).
- `guide.md`: numbered steps with a screenshot each. Paste it into Jira, Linear or GitHub Issues as the "Steps to reproduce".
- `events.json`: the timed list of clicks and shortcuts, if someone needs exact timings.

## Let an AI agent reproduce it

If an agent is testing your app (for example Claude Code driving a browser), it can record its own repro: "Reproduce the checkout error with the bug-report template and give me the steps." It narrates each action, so the steps read clearly, and it passes click coordinates when it drives the browser over the DevTools protocol.

## Privacy for bug reports

Typed text is never stored in the step data, only that typing happened. It is still visible on screen in the video, so use a test account when the bug involves personal data. Nothing is uploaded; you choose where the files go.

## FAQ

**Can I record a phone bug?** On a Mac you can record an iPhone or iPad over USB, and the iOS Simulator with touches tracked.

**Does it record sound?** System audio and your microphone are optional and mixed into the video.

**Is it free for company use?** Yes. AgentCut is MIT-licensed with no paid tier.

Related: [AI step-by-step guide generator](https://getagentcut.com/blog/ai-step-by-step-guide-generator) · [MCP screen recorder](https://getagentcut.com/blog/mcp-screen-recorder)
