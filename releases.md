---
title: AgentCut releases and changelog
url: https://getagentcut.com/releases
description: What changed in each AgentCut release for macOS and Windows, including security updates. Latest: 0.1.4, recording options as questions in Claude and an Updates screen.
---

# AgentCut releases

Download the latest version: [Mac](https://getagentcut.com/download/mac) (macOS 15+, Apple Silicon and Intel) or [Windows](https://getagentcut.com/download/windows) (Windows 10 2004+, x64, preview). Every build is made by GitHub Actions and published on [GitHub Releases](https://github.com/AmirS2411/agentcut/releases) with SHA-256 checksums. From 0.1.2 on, AgentCut checks for new versions once a day and offers the download (Settings > Check for Updates).

## 0.1.4: options as questions in Claude, Updates screen

December 3, 2026 · Mac and Windows

### New

- **Recording options as questions in Claude.** Most people use AgentCut through Claude rather than the app window. The new MCP tool `agentcut_ask_options` asks the same choices as the app's Record screen: use case (template), output (video, guide or both), format (16:9, 9:16, 1:1), frame (browser, laptop, iPhone, none) and audio. In Claude Code the questions appear as a form inside Claude (MCP elicitation). In other agents they come back as ready-made questions for the agent's own question tool.
- **Updates screen (Mac).** A new Updates pane in the main window shows your version, what is new, the latest release and a download button. The version also shows at the bottom of the sidebar and in the menu bar menu. On Windows, the version and update check are in the sidebar and Settings.
- **Release notes in the app.** Each GitHub release now starts with its "What's new" section, which the Updates pane shows before you download.

Details: [Mac release](https://github.com/AmirS2411/agentcut/releases/tag/v0.1.4) · [Windows release](https://github.com/AmirS2411/agentcut/releases/tag/windows-v0.1.4)

## 0.1.3: built for agents

December 3, 2026 · Mac and Windows

### New

- **Playwright first for browser recordings.** Agents are told to drive a headed Playwright browser (Playwright MCP) and record its window. The Claude in Chrome extension is the fallback, because its own indicators and permission popups show up on the page and end up in the video. Playwright's Chromium and Google Chrome for Testing windows are cropped to the web page, like Chrome.
- **Automatic popup closing (Mac).** Before the first frame and every 1.5 seconds during a take, AgentCut closes cookie and consent banners (choosing reject or necessary only), newsletter, discount and get-the-app popups, and browser bubbles such as "Restore pages?" and "Chrome is being controlled by automated test software". It uses Accessibility, presses buttons only, and never touches the bar of the agent's own browser connection. Turn it off in Record > Browsers or with `dismiss_popups: false`.
- **New MCP tool `agentcut_dismiss_popups`** (and `POST /popups/dismiss`) runs the cleanup on demand and returns a page script for Playwright `browser_evaluate`. On Windows only the page script is available for now.

### Changed

- **No on-screen timer.** The floating recording HUD is gone on Mac and Windows. When an agent starts AgentCut, its main window stays closed, so nothing of AgentCut appears on screen or in the video. The menu bar icon still shows when it is recording.

### Updating

- **Mac:** download the DMG and replace AgentCut in Applications, then click Open Anyway once. Screen Recording and Accessibility carry over from 0.1.2. Popup closing needs Accessibility to be on.
- **Windows:** run the new installer over the old one.

Details: [Mac release](https://github.com/AmirS2411/agentcut/releases/tag/v0.1.3) · [Windows release](https://github.com/AmirS2411/agentcut/releases/tag/windows-v0.1.3)

## 0.1.2: security update

December 2, 2026 · Mac and Windows · Recommended for everyone

### Security

- **Approval for programs that control AgentCut (Mac).** AgentCut holds the Screen Recording, Microphone and Accessibility permissions. Before 0.1.2, another program running on your Mac could use them through AgentCut's local agent API without asking you. Now each new program needs your approval once: AgentCut shows "Allow ... to control AgentCut?". Approved programs are listed, and can be removed, in AgentCut > AI Agents. Approvals are signed with a key in your keychain, so a program cannot approve itself.
- **Crash fix.** A malformed request to the local API could close the Mac app and stop a recording. Both apps now reject such requests.
- **Hardening.** The agent API only ever listens on 127.0.0.1, and project ids sent to the API are validated on both platforms.

### New

- **Check for updates** on Mac (AgentCut > Settings…, the app menu and the menu bar) and Windows (Settings pane and tray menu), with an optional daily automatic check. AgentCut only asks GitHub for the latest release; nothing installs without you.
- **Mac permissions now survive updates.** Releases share one code signature, so Screen Recording and Accessibility carry over to future versions. The "Permissions needed" banner adds Reset and Relaunch for stuck permissions.

### Updating from 0.1.1

- **Mac:** download the DMG, drag AgentCut to Applications and replace the old copy. Click Open Anyway once (System Settings > Privacy & Security), then grant Screen Recording and Accessibility one last time. If AgentCut still says "Permissions needed", click Reset in that banner, turn AgentCut on again, then Relaunch. The first time Claude or another agent calls AgentCut, click Allow.
- **Windows:** run the new installer over the old one. Recordings and settings are kept.

Advisories: [GHSA-mqw2-j22m-v5vj](https://github.com/AmirS2411/agentcut/security/advisories/GHSA-mqw2-j22m-v5vj) (medium, program approval) · [GHSA-2jm9-g45r-94x9](https://github.com/AmirS2411/agentcut/security/advisories/GHSA-2jm9-g45r-94x9) (low, crash fix)

Details: [Mac release](https://github.com/AmirS2411/agentcut/releases/tag/v0.1.2) · [Windows release](https://github.com/AmirS2411/agentcut/releases/tag/windows-v0.1.2) · [Security policy](https://github.com/AmirS2411/agentcut/blob/main/SECURITY.md)

## 0.1.1: first public release

December 1, 2026 · Mac, with a Windows preview the same day

- Native screen recorder that AI agents control over MCP (13 tools) or a local HTTP API.
- One take gives a polished MP4 (auto-zoom, click ripples, step captions, keystroke pills, device mockups) and a step-by-step guide (annotated PNGs, Markdown and HTML).
- 10 built-in templates plus custom JSON templates; re-render any take in 16:9, 9:16 or 1:1.
- Browser recordings cropped to the web page. Typed text is never stored; recordings stay on your computer.

Details: [Mac release](https://github.com/AmirS2411/agentcut/releases/tag/v0.1.1) · [Windows release](https://github.com/AmirS2411/agentcut/releases/tag/windows-v0.1.1)

## Reporting a security issue

Use **Security > Report a vulnerability** on the [GitHub repository](https://github.com/AmirS2411/agentcut/security) or email amirshn@gmail.com. Please do not open a public issue.
