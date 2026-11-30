---
name: vidrec
description: Record the Mac screen, a window, an app or a USB iPhone with VidRec and turn it into a polished tutorial video (auto-zoom, device mockups, captions) and a step-by-step guide. Use when asked to record a walkthrough, onboarding, training, troubleshooting, demo or bug-report video, or to document a process as steps with screenshots.
---

# VidRec recording workflow

VidRec is a macOS app with an MCP server (`vidrec_*` tools). The app must be installed at
`~/Applications/VidRec.app`; the MCP bridge launches it if needed.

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

1. `vidrec_status`. If permissions are false, call `vidrec_request_permissions` and ask the user to approve
   VidRec in System Settings, then relaunch it.
2. `vidrec_list_sources` and choose the narrowest source:
   - Browser work: `source_kind: "window"`, `source_id: "Google Chrome"` (or the window id).
   - Native app: `window` or `app` with the bundle id.
   - iOS Simulator: `window` with `source_id: "Simulator"` (clicks are tracked).
   - Physical iPhone/iPad: `iphone` (touches are not tracked, so add steps yourself).
3. `vidrec_start_recording` with `template`, `title` (short, human), `mode` (`both` by default).
4. Do the task. Before each meaningful action call `vidrec_add_step` with an imperative title
   ("Click Create account", "Enter your work email"). If you know roughly where the action is,
   pass `x`/`y` (0-1, relative to the recorded area) so the camera zooms there. Real mouse clicks are
   captured automatically, but browser automation via CDP does not move the real cursor, so explicit
   steps matter for agent-driven browser recordings. Pause about 1 second between actions so zooms read well.
5. `vidrec_stop_recording`. It returns steps, screenshot paths and guide paths, and starts the render.
6. `vidrec_render` (or poll `vidrec_get_project`) until `render.status` is `done`. Re-render with a different
   `template`, `mockup` or `aspect` to produce more formats from the same take.
7. Report the MP4 path and the guide HTML/Markdown paths to the user.

## Notes

- Recordings live in `~/Movies/VidRec/<project-id>/` (raw.mov, events.json, steps.json, steps/*.png, guide.*, renders/*.mp4).
- Typed text is never stored, only that typing happened and which shortcuts were pressed.
- `vidrec_focus` holds the camera on a point for a few seconds (for explaining something without clicking).
