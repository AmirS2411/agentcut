# End-to-end smoke test for AgentCut for Windows (runs on a GitHub Actions Windows runner or any PC).
# Launches the app, drives a real recording of the desktop and of a Notepad window with synthetic
# mouse and keyboard input, checks events/steps/guide/screenshots, renders, and exercises the MCP bridge.
# Usage: pwsh scripts/smoke-test.ps1 -AppDir dist\AgentCut -OutDir smoke
param(
  [string]$AppDir = "dist\AgentCut",
  [string]$OutDir = "smoke"
)
$ErrorActionPreference = "Stop"
$AppDir = (Resolve-Path $AppDir).Path
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$env:AGENTCUT_RECORDINGS = Join-Path $OutDir "recordings"
$env:AGENTCUT_KEEP_LOGS = "1"
$base = "http://127.0.0.1:7878"

Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Input {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool repaint);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(60); mouse_event(2,0,0,0,UIntPtr.Zero); mouse_event(4,0,0,0,UIntPtr.Zero); }
}
"@

function Fail($msg) { Write-Host "::error::$msg"; throw $msg }
function Check($cond, $msg) { if (-not $cond) { Fail $msg } else { Write-Host "ok  $msg" } }

function Api($method, $path, $body = $null) {
  $h = @{ "X-AgentCut-Token" = $script:token }
  if ($null -ne $body) {
    return Invoke-RestMethod -Method $method -Uri "$base$path" -Headers $h -ContentType "application/json" -Body ($body | ConvertTo-Json -Depth 8) -TimeoutSec 180
  }
  return Invoke-RestMethod -Method $method -Uri "$base$path" -Headers $h -TimeoutSec 180
}

# 1. Launch
Write-Host "== launch"
$proc = Start-Process -FilePath (Join-Path $AppDir "AgentCut.exe") -ArgumentList "--background" -PassThru
$up = $false
for ($i = 0; $i -lt 60; $i++) {
  try { $h = Invoke-RestMethod "$base/health" -TimeoutSec 2; $up = $true; break } catch { Start-Sleep -Milliseconds 500 }
}
Check $up "app answers /health"
Write-Host ($h | ConvertTo-Json -Compress)
$script:token = (Get-Content (Join-Path $env:APPDATA "AgentCut\api-token") -Raw).Trim()
try { Invoke-RestMethod "$base/status" -TimeoutSec 5 | Out-Null; Fail "status without token should be 401" } catch { Check ($_.Exception.Response.StatusCode.value__ -eq 401) "token required" }

# 2. MCP bridge
Write-Host "== mcp"
$lines = @(
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}',
  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}',
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"agentcut_status","arguments":{}}}',
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"agentcut_list_sources","arguments":{"kind":"display"}}}'
) -join "`n"
$mcpOut = $lines | & (Join-Path $AppDir "agentcut-mcp.exe") 2>$null
$mcpOut | Set-Content (Join-Path $OutDir "mcp.jsonl")
$resp = $mcpOut | ForEach-Object { $_ | ConvertFrom-Json }
Check ($resp[1].result.tools.Count -eq 15) "MCP lists 15 tools"
Check (-not $resp[2].result.isError) "MCP agentcut_status works"
Check ($resp[3].result.content[0].text -match '"display"') "MCP agentcut_list_sources returns displays"

# 2b. Recording options as questions: MCP elicitation round trip, then the fallback without elicitation
$elicit = @(
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"elicitation":{}}}}',
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"agentcut_ask_options","arguments":{"topic":"smoke test"}}}',
  '{"jsonrpc":"2.0","id":"agentcut-elicit-1","result":{"action":"accept","content":{"template":"bug-report","mode":"video","aspect":"9:16","mockup":"none","microphone":false}}}'
) -join "`n"
$eOut = @($elicit | & (Join-Path $AppDir "agentcut-mcp.exe") 2>$null | ForEach-Object { $_ | ConvertFrom-Json })
$eOut | ConvertTo-Json -Depth 12 | Set-Content (Join-Path $OutDir "mcp-elicit.json")
$eReq = $eOut | Where-Object { $_.method -eq "elicitation/create" } | Select-Object -First 1
Check ($null -ne $eReq -and $eReq.params.requestedSchema.properties.template.enum -contains "onboarding") "MCP asks options through elicitation"
$eRes = ($eOut | Where-Object { $_.id -eq 2 } | Select-Object -First 1).result.content[0].text | ConvertFrom-Json
Check ($eRes.start_args.template -eq "bug-report" -and $eRes.start_args.mode -eq "video" -and $eRes.render_args.aspect -eq "9:16" -and $eRes.render_args.mockup -eq "none" -and $eRes.start_args.auto_render -eq $false) "elicitation answers become start_args and render_args"

$plain = @(
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}',
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"agentcut_ask_options","arguments":{}}}'
) -join "`n"
$pOut = @($plain | & (Join-Path $AppDir "agentcut-mcp.exe") 2>$null | ForEach-Object { $_ | ConvertFrom-Json })
$pRes = ($pOut | Where-Object { $_.id -eq 2 } | Select-Object -First 1).result.content[0].text | ConvertFrom-Json
Check ($pRes.asked_via -eq "agent" -and @($pRes.questions).Count -eq 4 -and @($pRes.all_templates).Count -ge 10) "without elicitation, options come back as 4 questions"

# 3. Sources
$src = Api GET "/sources"
$src | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $OutDir "sources.json")
Check (@($src.sources | Where-Object kind -eq "display").Count -ge 1) "at least one display"

# Notepad as the thing being documented
$np = Start-Process notepad -PassThru
Start-Sleep -Seconds 2
$np.Refresh()
$hwnd = $np.MainWindowHandle
if ($hwnd -eq 0) { $hwnd = (Get-Process | Where-Object { $_.MainWindowTitle -match "Notepad" } | Select-Object -First 1).MainWindowHandle }
[Input]::MoveWindow($hwnd, 120, 90, 1100, 700, $true) | Out-Null
[Input]::SetForegroundWindow($hwnd) | Out-Null
Start-Sleep -Milliseconds 700

function Drive($r) {
  # Click in the text area, type, use a shortcut, scroll.
  [Input]::Click($r.L + 300, $r.T + 300); Start-Sleep -Milliseconds 400
  [System.Windows.Forms.SendKeys]::SendWait("Hello from AgentCut"); Start-Sleep -Milliseconds 400
  [System.Windows.Forms.SendKeys]::SendWait("{ENTER}"); Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait("^a"); Start-Sleep -Milliseconds 600
  [Input]::Click($r.L + 500, $r.T + 400); Start-Sleep -Milliseconds 600
  for ($k = 0; $k -lt 20; $k++) { [Input]::SetCursorPos($r.L + 200 + $k * 20, $r.T + 200 + $k * 10); Start-Sleep -Milliseconds 30 }
}

# 4. Display recording driven by synthetic input + agent steps
Write-Host "== record display"
$start = Api POST "/record/start" @{ source = @{ kind = "display" }; title = "Smoke test display"; template = "training"; auto_render = $false }
Check ($start.status -eq "recording") "recording started ($($start.project.capture_width)x$($start.project.capture_height))"
$id = $start.project.id
Start-Sleep -Milliseconds 800
$r = New-Object Input+RECT; [Input]::GetWindowRect($hwnd, [ref]$r) | Out-Null
Api POST "/step" @{ title = "Open Notepad"; x = 0.3; y = 0.3 } | Out-Null
Drive $r
Api POST "/focus" @{ x = 0.5; y = 0.5; scale = 2; duration = 2 } | Out-Null
Api POST "/marker" @{ label = "typed" } | Out-Null
Start-Sleep -Seconds 2
$st = Api GET "/status"
Check ($st.recording -and $st.steps -ge 2) "status shows recording with $($st.steps) live steps"
$stop = Api POST "/record/stop" @{}
$stop | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $OutDir "stop-display.json")
$dir = $stop.folder
Check (Test-Path $stop.raw_video) "raw.mp4 written"
Check ($stop.project.duration -gt 3) "duration $($stop.project.duration)s"
$events = Get-Content (Join-Path $dir "events.json") -Raw | ConvertFrom-Json
$kinds = $events.events | ForEach-Object kind
Check (($kinds | Where-Object { $_ -eq "click" }).Count -ge 2) "clicks captured by the mouse hook"
Check (($kinds | Where-Object { $_ -eq "shortcut" }).Count -ge 1) "shortcut captured by the keyboard hook ($(( $events.events | Where-Object kind -eq 'shortcut' | ForEach-Object label) -join ', '))"
Check (($kinds | Where-Object { $_ -eq "key" }).Count -ge 1) "typing captured without characters"
Check ($events.cursor.Count -gt 20) "cursor samples: $($events.cursor.Count)"
$typed = Get-Content (Join-Path $dir "events.json") -Raw
Check (-not ($typed -match "Hello")) "typed text is never stored"
Check ($stop.steps.Count -ge 2) "steps: $(( $stop.steps | ForEach-Object { $_.title }) -join ' | ')"
Check (Test-Path $stop.steps[0].screenshot) "step screenshot written"
Check (Test-Path $stop.guide_html) "guide.html written"

Write-Host "== render"
$render = Api POST "/render" @{ project_id = $id; template = "training" }
for ($i = 0; $i -lt 120 -and $render.status -eq "rendering"; $i++) { Start-Sleep -Seconds 2; $render = (Api GET "/projects/$id").render }
Check ($render.status -eq "done") "render done: $($render.path) $($render.error)"
Check ((Get-Item $render.path).Length -gt 50000) "render has content"

# 5. Window recording of Notepad with a vertical template
Write-Host "== record window"
[Input]::SetForegroundWindow($hwnd) | Out-Null
$start2 = Api POST "/record/start" @{ source = @{ kind = "window"; id = "Notepad" }; title = "Smoke test window"; template = "social-vertical"; auto_render = $true; countdown = 1 }
Check ($start2.status -eq "recording") "window recording started: $($start2.project.source_description) $($start2.project.capture_width)x$($start2.project.capture_height)"
Start-Sleep -Milliseconds 500
Drive $r
Start-Sleep -Seconds 1
$stop2 = Api POST "/record/stop" @{}
$stop2 | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $OutDir "stop-window.json")
$id2 = $stop2.project.id
$p2 = Api GET "/projects/$id2"
for ($i = 0; $i -lt 120 -and $p2.render.status -eq "rendering"; $i++) { Start-Sleep -Seconds 2; $p2 = Api GET "/projects/$id2" }
Check ($p2.render.status -eq "done") "auto render done: $($p2.render.path) $($p2.render.error)"

# 6. System audio (best effort: CI runners may have no audio endpoint)
Write-Host "== audio (optional)"
try {
  $a = Api POST "/record/start" @{ source = @{ kind = "display" }; title = "Audio"; system_audio = $true; auto_render = $false; mode = "video" }
  [System.Media.SystemSounds]::Asterisk.Play(); Start-Sleep -Seconds 3
  $as = Api POST "/record/stop" @{}
  Write-Host "audio take: duration $($as.project.duration)"
} catch { Write-Host "audio skipped: $($_.ErrorDetails.Message)$($_.Exception.Message)" }

$projects = Api GET "/projects"
Check ($projects.projects.Count -ge 2) "projects listed"

# Frames for review
$ff = Join-Path $AppDir "ffmpeg.exe"
& $ff -v error -y -ss 4 -i $render.path -frames:v 1 (Join-Path $OutDir "display-render.png")
& $ff -v error -y -ss 3 -i $p2.render.path -frames:v 1 (Join-Path $OutDir "window-render.png")

Stop-Process -Id $np.Id -ErrorAction SilentlyContinue
Stop-Process -Id $proc.Id -ErrorAction SilentlyContinue
Write-Host "SMOKE TEST PASSED"
