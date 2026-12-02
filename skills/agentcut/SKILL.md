---
name: agentcut
description: Record the screen (Mac or Windows), a window, an app or a USB iPhone (Mac) with AgentCut and turn it into a polished tutorial video (auto-zoom, device mockups, captions) and a step-by-step guide. Use when asked to record a walkthrough, onboarding, training, troubleshooting, demo or bug-report video, or to document a process as steps with screenshots.
---

# AgentCut recording workflow

AgentCut is a macOS app with an MCP server (`agentcut_*` tools). The app must be installed at
`/Applications/AgentCut.app` (DMG) or `~/Applications/AgentCut.app` (built from source); the MCP
bridge launches it if needed.
On Windows the app installs to `%LOCALAPPDATA%\Programs\AgentCut` (tools and arguments are identical;
`source_id` for an app is the process name, e.g. `chrome`, `msedge`, and no permissions are needed).

## Pick the template from the use case

| Use case | Template |
|---|---|
| Product onboarding, first-run flow | `onboarding` |
| Internal training, SOP | `training` |
| Support fix, how to resolve an issue | `troubleshooting` |
| Launch or feature highlight | `feature-demo` or `laptop-showcase` |
| Bug repro for engineers | `bug-report` |
| iOS app (Simulator window or USB iPhone) | `mobile-app` (9:16) or `mobile-showcase` (16:9) |
| Reel / TikTok / Shorts from a desktop flow | `social-vertical` |
| LinkedIn / feed square | `square-tutorial` |

## Steps

1. `agentcut_status`. If permissions are false, call `agentcut_request_permissions` and ask the user to approve
   AgentCut in System Settings, then relaunch it.
   On a Mac, the first call from a new program shows an "Allow ... to control AgentCut?" prompt. If a call
   fails with "not allowed to control AgentCut", ask the user to click Allow, then retry.
2. `agentcut_list_sources` and choose the narrowest source:
   - Browser work: `source_kind: "window"`, `source_id: "Google Chrome"` (or the window id).
   - Native app: `window` or `app` with the bundle id.
   - iOS Simulator: `window` with `source_id: "Simulator"` (clicks are tracked).
   - Physical iPhone/iPad: `iphone` (touches are not tracked, so add steps yourself).
3. `agentcut_start_recording` with `template`, `title` (short, human), `mode` (`both` by default).
4. Do the task. Before each meaningful action call `agentcut_add_step` with an imperative title
   ("Click Create account", "Enter your work email"). If you know roughly where the action is,
   pass `x`/`y` (0-1, relative to the recorded area) so the camera zooms there. Real mouse clicks are
   captured automatically, but browser automation via CDP does not move the real cursor, so explicit
   steps matter for agent-driven browser recordings. Pause about 1 second between actions so zooms read well.
5. `agentcut_stop_recording`. It returns steps, screenshot paths and guide paths, and starts the render.
6. `agentcut_render` (or poll `agentcut_get_project`) until `render.status` is `done`. Re-render with a different
   `template`, `mockup` or `aspect` to produce more formats from the same take.
7. Report the MP4 path and the guide HTML/Markdown paths to the user.

## Notes

- Recordings live in `~/Movies/AgentCut/<project-id>/` (raw.mov, events.json, steps.json, steps/*.png, guide.*, renders/*.mp4).
- Typed text is never stored, only that typing happened and which shortcuts were pressed.
- `agentcut_focus` holds the camera on a point for a few seconds (for explaining something without clicking).
