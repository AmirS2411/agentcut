# AgentCut for Windows

Native Windows port of AgentCut (C# / .NET 10, WPF). Same contract as the Mac app, so one skill and one set of MCP tools work on both:

- The 13 `agentcut_*` MCP tools and their schemas (`agentcut-mcp.exe`).
- The HTTP API on `127.0.0.1:7878`, snake_case JSON, `X-AgentCut-Token`, local-only.
- Project folder layout (`raw.mp4`, `meta.json`, `events.json`, `steps.json`, `steps/step-NN.png`, `guide.md`, `guide.html`, `renders/*.mp4`) and JSON formats.
- Template JSON format and the 10 built-in templates. Custom templates go in `%APPDATA%\AgentCut\Templates` or `<recordings>\Templates`.
- Normalized 0..1 top-left coordinates. Typed characters are never stored.

Install from the [Windows release](https://github.com/AmirS2411/agentcut/releases?q=windows&expanded=true). Requirements: Windows 10 version 2004 or later, x64.

## How it maps from macOS

| macOS | Windows |
|---|---|
| ScreenCaptureKit, HEVC | ffmpeg `gdigrab` (bundled `ffmpeg.exe`), H.264, wall-clock frame timestamps so events line up |
| System audio + mic | WASAPI loopback + microphone (NAudio), aligned and mixed into `raw.mp4` on stop |
| NSEvent monitors | `WH_MOUSE_LL` / `WH_KEYBOARD_LL` hooks on their own thread |
| Accessibility names | UI Automation (`AutomationElement.FromPoint`); field values are never read |
| Browser web-area crop + URL | UI Automation `Document` bounds and the address bar in Chrome, Edge, Brave, Firefox, Opera, Vivaldi |
| Core Image renderer | Same camera planner and layouts, composited with SkiaSharp, decoded/encoded by ffmpeg |
| Excluded from capture | `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` on the HUD and, while recording, the main window |
| Menu bar, Carbon hotkeys | Tray icon, `RegisterHotKey`: Ctrl+Alt+Shift+R start/stop, Ctrl+Alt+Shift+S add step |
| `~/Movies/AgentCut` | `%USERPROFILE%\Videos\AgentCut` (Record > Save to changes it) |
| `~/Library/Application Support/AgentCut` | `%APPDATA%\AgentCut` (`api-token`, `settings.json`, `Templates\`) |

Differences: no iPhone/iPad capture (Mac only); window and app sources record the window's rectangle of the screen, so keep it unobstructed; shortcuts are labeled `Ctrl+S` style; capture runs at 60 fps up to 1440p and 30 fps above (Record > Capture frame rate).

## Layout

```
AgentCut.slnx
src/AgentCut.Core/     cross-platform core: models, templates, camera, renderer, mockups, guide,
                       ffmpeg capture/mux, input post-processing, HTTP server and API router
src/AgentCut.App/      WPF app: capture sources, audio, hooks, UI Automation, tray, HUD, hotkeys, UI
src/AgentCut.Mcp/      agentcut-mcp.exe (stdio MCP bridge, launches the app if needed)
tools/AgentCut.Harness/ test host: core + API with a synthetic screen (ffmpeg testsrc2), runs on Linux/macOS
installer/AgentCut.iss Inno Setup script (per-user install, Start menu, optional start at sign-in)
scripts/smoke-test.ps1 end-to-end test on a real Windows desktop
```

## Build

```powershell
winget install Microsoft.DotNet.SDK.10
cd windows
dotnet publish src/AgentCut.App -c Release -r win-x64 --self-contained -o dist/AgentCut
dotnet publish src/AgentCut.Mcp -c Release -r win-x64 --self-contained -o dist/AgentCut
# put ffmpeg.exe (any recent build with libx264) in dist/AgentCut, or set AGENTCUT_FFMPEG
dist/AgentCut/AgentCut.exe
pwsh scripts/smoke-test.ps1 -AppDir dist/AgentCut
```

The core, MCP bridge and harness also build and run on Linux and macOS (`dotnet build AgentCut.slnx`; the WPF app compiles there too via `EnableWindowsTargeting`, but only runs on Windows):

```bash
AGENTCUT_PORT=7899 AGENTCUT_RECORDINGS=/tmp/ac dotnet run --project tools/AgentCut.Harness -- serve
```

Environment overrides: `AGENTCUT_PORT`, `AGENTCUT_RECORDINGS`, `AGENTCUT_SUPPORT`, `AGENTCUT_FFMPEG`, `AGENTCUT_APP` (for the bridge), `AGENTCUT_KEEP_LOGS=1` (keep `capture.log`).

## CI and releases

`.github/workflows/windows.yml` runs on pull requests and pushes that touch `windows/`: it publishes the app, bundles ffmpeg (BtbN GPL build), runs `scripts/smoke-test.ps1` on the runner's real desktop (display and window recordings driven by synthetic mouse and keyboard input, hooks, UI Automation, render, MCP bridge), then builds the installer and zip as artifacts.

Release: bump `Directory.Build.props` (and the version in `src/AgentCut.Mcp/Program.cs`) and merge to `main`. The push builds, smoke-tests and publishes `windows-vX.Y.Z` automatically when that release does not exist yet. A manual run with `release_tag` = `windows-vX.Y.Z` does the same (re-running replaces the assets). It publishes a prerelease with `AgentCut-Setup-X.Y.Z.exe`, `AgentCut-X.Y.Z-win-x64.zip` and `.sha256` files.

Not code-signed yet: SmartScreen warns on first run (More info > Run anyway). Signing needs an OV/EV certificate or Azure Trusted Signing; add it as a step before the installer build.

## Licenses

The installer bundles `ffmpeg.exe` from [BtbN/FFmpeg-Builds](https://github.com/BtbN/FFmpeg-Builds) (GPL; `ffmpeg-LICENSE.txt` and `ffmpeg-SOURCE.txt` sit next to it), [SkiaSharp](https://github.com/mono/SkiaSharp) (MIT) and [NAudio](https://github.com/naudio/NAudio) (MIT).
