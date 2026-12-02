---
title: About AgentCut
url: https://getagentcut.com/about
description: Who builds AgentCut, why it exists and how the free, MIT-licensed project is run. Built by Amir Shneider with Claude, for macOS and Windows.
---

# About AgentCut

AgentCut is a screen recorder built for AI agents. It exists because agents can now operate software on their own, and the most useful record of that work is a short video and a written guide that a person can follow later. Classic screen recorders assume a person sits at the keyboard, records, then spends an hour adding zooms, captions and documentation by hand. AgentCut moves that work to the agent: it records, narrates each step as it acts, tells the camera where to look, and AgentCut produces a finished video and a step-by-step guide from the same take.

## Who builds it

AgentCut is built by Amir Shneider, a marketer and builder based in Israel, together with Claude, Anthropic's AI model. Amir started the project in November 2026 to produce product demos, onboarding videos and support guides without manual editing. The first public release, v0.1.1, shipped on December 1, 2026 for macOS, followed the same day by a Windows preview.

## How the project is run

- **Open source**: the full source code is public on GitHub under the MIT license: https://github.com/AmirS2411/agentcut
- **Free**: there is no paid tier, no account and no watermark.
- **Local first**: recordings, renders and guides stay on your computer. The app's API listens only on 127.0.0.1 and requires a token.
- **Native**: a Swift app on macOS (ScreenCaptureKit, AVFoundation, Core Image) and a C#/.NET app on Windows. Both expose the same MCP tools, HTTP API, templates and project format.
- **Releases**: builds are produced by GitHub Actions and published as GitHub Releases with SHA-256 checksums.

## Status

AgentCut is at version 0.1. The Mac build is not notarized yet, so macOS asks you to click "Open Anyway" once per version. The Windows installer is not code-signed yet, so SmartScreen asks you to click "Run anyway". Known limits and open work are tracked in the GitHub repository.

## Links

- Website: https://getagentcut.com/
- Developers: https://getagentcut.com/developers
- Contact: https://getagentcut.com/contact
- Privacy: https://getagentcut.com/privacy
