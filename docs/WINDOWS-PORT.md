# AgentCut for Windows: port plan

Status: v0.1.1 preview shipped (2026-12-01). Code in [`windows/`](../windows/README.md). This document was the original plan; the shipped design is described in `windows/README.md`.

## Why it is a port, not an installer

Every capture and input layer in AgentCut is a macOS framework: ScreenCaptureKit, AVFoundation, CoreMediaIO, Core Image, AppKit/SwiftUI, Carbon hotkeys and the Accessibility API. None of them exist on Windows, and Swift on Windows has no UI or capture stack to replace them. A Windows installer needs a Windows app behind it.

## What stays the same

The contract agents depend on, so one skill and one set of MCP tools work on both platforms:

- The 13 `agentcut_*` MCP tools and their schemas.
- The HTTP API on `127.0.0.1:7878`, snake_case JSON, `X-AgentCut-Token`, token file, local-only.
- Project folder layout (`raw` capture, `meta.json`, `events.json`, `steps.json`, `steps/step-NN.png`, `guide.md`, `guide.html`, `renders/*.mp4`).
- Template JSON format and the 10 built-in templates.
- Normalized 0..1 top-left coordinates. Privacy rule: typed characters are never stored.

## Proposed stack

Native C# / .NET 9, WinUI 3 (or WPF for a smaller first cut). No Electron: capture quality and low overhead are the product.

| macOS piece | Windows replacement |
|---|---|
| ScreenCaptureKit (display, window, app, exclude own windows) | Windows.Graphics.Capture (`GraphicsCaptureItem` for monitor and window), `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` for the HUD |
| SCRecordingOutput, HEVC 60fps, system audio + mic | Media Foundation `IMFSinkWriter` (H.264/HEVC via hardware encoder), WASAPI loopback + mic capture |
| InputTracker (NSEvent global monitors) | Low-level hooks `WH_MOUSE_LL` / `WH_KEYBOARD_LL` on a dedicated thread (log shortcuts and "typing happened" only) |
| AXDescriber (clicked control names) | UI Automation (`IUIAutomation::ElementFromPoint`, `Name` + `ControlType`) |
| BrowserContent (web area crop + URL) | UI Automation on Chrome/Edge: `Document` control bounds, address bar value |
| Carbon global hotkeys | `RegisterHotKey` (Ctrl+Alt+Win+R / S) |
| Renderer (Core Image composite) | Direct2D / Win2D compositing into Media Foundation, same camera planner math |
| CameraPlanner, ActivityAnalyzer, templates, guide export | Straight ports of the logic (pure math and file IO) |
| NWListener HTTP server | `HttpListener` or Kestrel bound to 127.0.0.1 only |
| USB iPhone/iPad capture (CoreMediaIO) | Out of scope for v1 |
| `agentcut-mcp` stdio bridge | Port to C# (`agentcut-mcp.exe`), or reuse one cross-platform bridge in TypeScript/Go |

## Installer

- MSIX package (clean install/uninstall, auto-update via App Installer) plus a plain `AgentCut-Setup.exe` (Inno Setup or WiX) for users who block MSIX.
- Installs to `%LocalAppData%\Programs\AgentCut`, Start menu entry, optional "start at login".
- Recordings in `%UserProfile%\Videos\AgentCut`, support files in `%AppData%\AgentCut`.
- Code signing: an OV/EV certificate or Azure Trusted Signing, otherwise SmartScreen warns on every download.
- Built and published by a `windows-latest` GitHub Actions job next to the macOS DMG job.

## Milestones

1. Spike: Windows.Graphics.Capture to MP4 at 60fps with loopback audio, HUD excluded from capture.
2. Input hooks + UI Automation labels, `events.json` / `steps.json` parity with macOS.
3. HTTP API + MCP bridge; the existing `skills/agentcut/SKILL.md` drives a full take.
4. Renderer port: camera planner, overlays, mockups, templates. Byte-for-byte equal JSON, visually matched renders.
5. Guide export, HUD, tray menu, hotkeys, settings.
6. Installer, signing, release pipeline.

Rough effort: 4 to 6 weeks of focused work for parity minus iPhone capture.

## Open decisions

- WinUI 3 vs WPF for the first release.
- One shared MCP bridge for both platforms, or one per platform.
- Code-signing provider and budget.
- Minimum Windows version (Windows.Graphics.Capture border-less capture needs Windows 11 or Windows 10 20348+).
