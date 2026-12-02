---
title: AgentCut releases and changelog
url: https://getagentcut.com/releases
description: What changed in each AgentCut release for macOS and Windows, including security updates. Latest: 0.1.2, a security update with update checking.
---

# AgentCut releases

Download the latest version: [Mac](https://getagentcut.com/download/mac) (macOS 15+, Apple Silicon and Intel) or [Windows](https://getagentcut.com/download/windows) (Windows 10 2004+, x64, preview). Every build is made by GitHub Actions and published on [GitHub Releases](https://github.com/AmirS2411/agentcut/releases) with SHA-256 checksums. From 0.1.2 on, AgentCut checks for new versions once a day and offers the download (Settings > Check for Updates).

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
