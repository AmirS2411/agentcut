# AgentCut changelog

Each section is shown in the app (Updates) and added to the GitHub release notes. Keep the heading format `## X.Y.Z (YYYY-MM-DD)`.

## 0.1.4 (2026-12-03)

### New
- **Recording options as questions in Claude.** New MCP tool `agentcut_ask_options` asks the user the same choices as the app's Record screen: use case (template), output (video, guide or both), format (16:9, 9:16, 1:1), frame (browser, laptop, iPhone, none) and audio. In Claude Code it appears as a form inside Claude (MCP elicitation); in other agents it returns ready-made questions for the agent's own question tool.
- **Updates screen.** A new Updates pane in the main window shows your version, what is new, the latest release and a download button. The version also shows at the bottom of the sidebar and in the menu bar menu.

## 0.1.3 (2026-12-03)

### New
- **Playwright first for browser recordings.** Agents drive a headed Playwright browser and record its window. The Claude in Chrome extension is the fallback, because its own indicators and popups end up in the video.
- **Automatic popup closing (Mac).** Before and during a take, AgentCut closes cookie banners (choosing reject or necessary only), newsletter and get-the-app popups, and browser bubbles such as "Restore pages?". Turn it off in Record > Browsers.
- **New MCP tool `agentcut_dismiss_popups`** runs the cleanup on demand and returns a page script for Playwright.

### Changed
- **No on-screen timer.** The floating recording HUD is gone. When an agent starts AgentCut, its window stays closed.

## 0.1.2 (2026-12-02)

### Security
- Each new program that controls AgentCut needs your approval once ("Allow ... to control AgentCut?").
- A malformed request to the local API can no longer crash the app.

### New
- Check for updates, with an optional daily check.
- Mac permissions carry over to future updates.

## 0.1.1 (2026-12-01)

- First public release: MCP server and local HTTP API, polished video plus step-by-step guide from one take, 10 templates, browser recordings cropped to the web page.
