---
title: AgentCut privacy policy
url: https://getagentcut.com/privacy
description: What the AgentCut app and getagentcut.com collect, and what they do not. Recordings stay local, typed text is never stored and the API is localhost-only.
updated: 2026-12-01
---

# Privacy

Last updated: December 1, 2026

AgentCut is built to keep your recordings on your own computer. This page covers the AgentCut desktop app (macOS and Windows) and this website, getagentcut.com.

## The AgentCut app

- **No account and no telemetry.** The app does not send analytics, crash reports or usage data anywhere. It makes no network requests to the maintainer or to third parties.
- **Recordings stay local.** Video, audio, screenshots, steps and guides are written to a folder on your computer (`~/Movies/AgentCut` on Mac, `%USERPROFILE%\Videos\AgentCut` on Windows). Nothing is uploaded. You decide what to share.
- **Typed text is never stored.** AgentCut records that typing happened and which keyboard shortcuts were pressed, so it can zoom and show key pills. It never logs the characters you type and never reads the value of text fields.
- **Accessibility names only.** On Mac, Accessibility access is used to name the control you clicked (for example "Click the Save button") and to find the web content area of a browser window. It is optional.
- **Local API.** The HTTP API listens only on 127.0.0.1 and every call needs a random token stored in your user folder, so other websites and other computers cannot control it.
- **AI agents.** When an AI agent drives AgentCut over MCP, the tool results (step titles, file paths, project status) go to that agent and its provider under that provider's terms. AgentCut does not send your video files to the agent.

## This website

- getagentcut.com is a static site hosted on Cloudflare Pages. It sets no cookies and runs no advertising scripts. It uses Cloudflare Web Analytics, which counts page views without cookies and without tracking you across sites.
- Cloudflare processes standard request data (such as IP address, user agent and requested URL) to deliver and protect the site, under Cloudflare's privacy policy.
- Fonts are loaded from Google Fonts, so Google receives your IP address and user agent when the page loads.
- Downloads are served by GitHub Releases, under GitHub's privacy statement.

## Contact

Questions about privacy: amirshn@gmail.com or https://getagentcut.com/contact

If this policy changes, the date at the top of this page changes with it.
