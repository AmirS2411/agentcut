using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using SkiaSharp;

namespace AgentCut.Core;

public sealed class RenderOptions
{
    public required Template Template;
    public MockupKind? Mockup;
    public AspectRatio? Aspect;
}

/// <summary>
/// Turns raw.mp4 + events.json + steps.json into a polished MP4: constant frame rate, auto-zoom camera,
/// click effects, mockup frame, captions, key pills, intro card. ffmpeg decodes and encodes; Skia composites.
/// </summary>
public sealed class Renderer
{
    sealed record TimedOverlay(double Start, double End, SKImage Image, float X, float Y);

    static double Envelope(double t, TimedOverlay o, double fadeTime = 0.25) =>
        Math.Min(1, Math.Min(Math.Max(0, (t - o.Start) / fadeTime), Math.Max(0, (o.End - t) / fadeTime)));

    public async Task<string> RenderAsync(ProjectMeta meta, RenderOptions options, Action<double> progress, CancellationToken ct = default)
    {
        var id = meta.Id;
        var dir = ProjectStore.Dir(id);
        var raw = ProjectStore.RawVideo(id);
        if (!File.Exists(raw)) throw new AgentCutException($"{Path.GetFileName(raw)} missing for {id}");
        var log = ProjectStore.TryLoad<EventLog>(id, "events.json") ?? new EventLog();
        var steps = ProjectStore.TryLoad<List<Step>>(id, "steps.json") ?? [];

        var info = await Media.ProbeAsync(raw);
        var duration = info.Duration > 0 ? info.Duration : await Media.DecodedDurationAsync(raw);
        if (duration <= 0.1) throw new AgentCutException("Recording is empty");
        int natW = info.Width, natH = info.Height;

        var tpl = options.Template;
        var mockup = options.Mockup ?? tpl.Mockup;
        if (meta.IsMobile && options.Mockup == null && mockup is not (MockupKind.Iphone or MockupKind.Ipad or MockupKind.None)) mockup = MockupKind.Iphone;
        if (!meta.IsMobile && options.Mockup == null && mockup is MockupKind.Iphone or MockupKind.Ipad && natW > natH) mockup = MockupKind.Laptop;
        var aspect = options.Aspect ?? tpl.Aspect;
        var (cw, ch) = MockupRenderer.CanvasSize(aspect, natW, natH);
        var barTitle = meta.Title;
        if (meta.Url != null && Uri.TryCreate(meta.Url, UriKind.Absolute, out var u) && u.Host.Length > 0)
            barTitle = u.Host.Replace("www.", "");
        using var layout = MockupRenderer.Layout(cw, ch, mockup, natW, natH, tpl, barTitle);
        var fps = Math.Clamp(tpl.Fps, 24, 60);
        var accent = Art.Hex(tpl.Accent);
        var unit = Math.Min(cw, ch) / 1080.0;

        var cr = layout.ContentRect;
        var kFit = layout.Fill ? Math.Max(cr.Width / (double)natW, cr.Height / (double)natH)
                               : Math.Min(cr.Width / (double)natW, cr.Height / (double)natH);
        var visX = Math.Min(1, cr.Width / (natW * kFit));
        var visY = Math.Min(1, cr.Height / (natH * kFit));

        var activity = tpl.AutoZoom ? await ActivityAnalyzer.AnalyzeAsync(raw, duration) : [];
        // Devices: never crop inside the screen; the camera gently moves the whole device instead.
        var camZoom = layout.Device ? Math.Min(1.06, tpl.ZoomScale) : tpl.ZoomScale;
        var cams = new CameraPlanner
        {
            Events = log.Events, Cursor = log.Cursor, Activity = activity, Duration = duration, Fps = fps,
            ZoomScale = camZoom, AutoZoom = tpl.AutoZoom, Follow = tpl.FollowCursor,
            AlwaysFollow = !layout.Device && layout.Fill && (visX < 0.98 || visY < 0.98),
            VisibleX = layout.Device ? 1 : visX, VisibleY = layout.Device ? 1 : visY,
        }.Plan();

        // Timed overlays
        var overlays = new List<TimedOverlay>();
        var bottomMargin = (aspect == AspectRatio.Portrait ? 0.07 : 0.05) * ch;
        if (tpl.Captions && steps.Count > 0)
        {
            var captionsFrom = tpl.IntroCard && duration > 3 ? 2.0 : 0; // never under the intro card
            for (var i = 0; i < steps.Count; i++)
            {
                var s = steps[i];
                var start = Math.Max(captionsFrom, s.T - 0.4);
                var nextT = i + 1 < steps.Count ? steps[i + 1].T - 0.4 : duration;
                var end = Math.Min(nextT, s.T + 6.0);
                if (end - start <= 0.3) continue;
                if (layout.CaptionArea is { } area)
                {
                    var img = OverlayArt.Caption(tpl.StepNumbers ? i + 1 : null, s.Title, cw, ch, accent, area.Width, 1.35);
                    overlays.Add(new TimedOverlay(start, end, img, area.Left, (float)(area.MidY - img.Height / 2.0)));
                }
                else
                {
                    var img = OverlayArt.Caption(tpl.StepNumbers ? i + 1 : null, s.Title, cw, ch, accent);
                    overlays.Add(new TimedOverlay(start, end, img, (cw - img.Width) / 2f, (float)(ch - bottomMargin - img.Height)));
                }
            }
        }
        if (tpl.KeystrokeOverlay)
        {
            var keys = log.Events.Where(e => e.Kind is EventKind.Shortcut or EventKind.Key && e.Label != null).ToList();
            var cache = new Dictionary<string, SKImage>();
            for (var i = 0; i < keys.Count; i++)
            {
                var e = keys[i];
                if (!cache.TryGetValue(e.Label!, out var img)) cache[e.Label!] = img = OverlayArt.KeyPill(e.Label!, cw, ch);
                var end = Math.Min(e.T + 1.2, i + 1 < keys.Count ? keys[i + 1].T : e.T + 1.2);
                overlays.Add(new TimedOverlay(e.T, Math.Max(end, e.T + 0.35), img, (cw - img.Width) / 2f, (float)(bottomMargin + 40 * unit)));
            }
        }
        TimedOverlay? intro = null;
        if (tpl.IntroCard && duration > 3)
        {
            var lightBg = tpl.Background.Count > 0 && Art.Luminance(Art.Hex(tpl.Background[0])) > 0.6;
            intro = new TimedOverlay(-1, 2.2, OverlayArt.Intro(meta.Title, tpl.Name, cw, ch, accent, lightBg), 0, 0);
        }
        var clicks = log.Events.Where(e => e.Kind is EventKind.Click or EventKind.RightClick && e.Point != null).ToList();

        // Output paths
        var rendersDir = Path.Combine(dir, "renders");
        Directory.CreateDirectory(rendersDir);
        var aspectTag = aspect == AspectRatio.Source ? "source" : aspect.Raw().Replace(":", "x");
        var outPath = Path.Combine(rendersDir, $"{tpl.Id}-{aspectTag}-{DateTime.Now:HHmmss}.mp4");
        var tmpPath = Path.Combine(dir, "render-tmp.mp4");
        File.Delete(tmpPath);

        // Decoder: constant-rate RGBA frames at the output fps (frame i shows the source at t = i / fps).
        var fpsArg = Media.F(fps);
        var decArgs = new List<string> { "-i", raw, "-map", "0:v:0", "-vf", $"fps={fpsArg},format=rgba", "-f", "rawvideo", "-pix_fmt", "rgba", "pipe:1" };
        using var dec = Process.Start(Media.Start(decArgs, stdout: true)) ?? throw new AgentCutException("Could not start ffmpeg");
        var decErr = new StringBuilder();
        dec.ErrorDataReceived += (_, e) => { if (e.Data != null) lock (decErr) decErr.AppendLine(e.Data); };
        dec.BeginErrorReadLine();

        // Encoder: raw RGBA frames in, H.264 out, audio copied from the recording.
        var encArgs = new List<string>
        {
            "-f", "rawvideo", "-pix_fmt", "rgba", "-s", $"{cw}x{ch}", "-r", fpsArg, "-i", "pipe:0",
        };
        if (info.HasAudio) encArgs.AddRange(["-i", raw]);
        encArgs.AddRange(["-map", "0:v:0"]);
        if (info.HasAudio) encArgs.AddRange(["-map", "1:a:0", "-c:a", "aac", "-b:a", "192k"]);
        encArgs.AddRange(Media.H264Args(cw, ch, fps, realtime: false));
        encArgs.AddRange(["-r", fpsArg, "-t", Media.F(cams.Count / fps), "-movflags", "+faststart", tmpPath]);
        using var enc = Process.Start(Media.Start(encArgs, stdin: true)) ?? throw new AgentCutException("Could not start ffmpeg");
        var encErr = new StringBuilder();
        enc.ErrorDataReceived += (_, e) => { if (e.Data != null) lock (encErr) encErr.AppendLine(e.Data); };
        enc.BeginErrorReadLine();

        var srcBytes = new byte[natW * natH * 4];
        var nextBytes = new byte[natW * natH * 4];
        var outBytes = new byte[cw * ch * 4];
        var srcHandle = GCHandle.Alloc(srcBytes, GCHandleType.Pinned);
        var nextHandle = GCHandle.Alloc(nextBytes, GCHandleType.Pinned);
        var outHandle = GCHandle.Alloc(outBytes, GCHandleType.Pinned);
        var srcInfo = new SKImageInfo(natW, natH, SKColorType.Rgba8888, SKAlphaType.Opaque);
        var outInfo = new SKImageInfo(cw, ch, SKColorType.Rgba8888, SKAlphaType.Premul);
        try
        {
            using var surface = SKSurface.Create(outInfo, outHandle.AddrOfPinnedObject(), outInfo.RowBytes)
                ?? throw new AgentCutException("Could not create render surface");
            var canvas = surface.Canvas;
            var decOut = dec.StandardOutput.BaseStream;
            var encIn = enc.StandardInput.BaseStream;
            var haveFrame = false;
            var decodedEnd = false;
            var n = cams.Count;
            var contentClip = ContentClip(layout);
            using var sampling0 = new SKPaint { IsAntialias = true };

            for (var i = 0; i < n; i++)
            {
                ct.ThrowIfCancellationRequested();
                var t = i / fps;
                if (!decodedEnd)
                {
                    if (await Media.ReadFrameAsync(decOut, nextBytes, ct))
                    {
                        (srcBytes, nextBytes) = (nextBytes, srcBytes);
                        (srcHandle, nextHandle) = (nextHandle, srcHandle);
                        haveFrame = true;
                    }
                    else decodedEnd = true;
                }
                if (!haveFrame) throw new AgentCutException("Could not decode the recording: " + Media.Tail(decErr.ToString()));

                using var pix = new SKPixmap(srcInfo, srcHandle.AddrOfPinnedObject(), srcInfo.RowBytes);
                using var src = SKImage.FromPixels(pix);
                var cam = cams[i];
                double SW = natW, SH = natH;
                var k = layout.Fill ? Math.Max(cr.Width / SW, cr.Height / SH) : Math.Min(cr.Width / SW, cr.Height / SH);
                var S = layout.Device ? k : k * cam.Scale;
                var px = layout.Device ? SW / 2 : cam.Cx * SW;
                var py = layout.Device ? SH / 2 : cam.Cy * SH;
                if (SW * S >= cr.Width) px = Math.Clamp(px, cr.Width / (2 * S), SW - cr.Width / (2 * S)); else px = SW / 2;
                if (SH * S >= cr.Height) py = Math.Clamp(py, cr.Height / (2 * S), SH - cr.Height / (2 * S));
                else py = layout.TopAlign ? cr.Height / (2 * S) : SH / 2;
                // Source -> canvas: translate(-p), scale(S), translate(content center)
                SKPoint Map(double x, double y) => new((float)((x - px) * S + cr.MidX), (float)((y - py) * S + cr.MidY));

                canvas.ResetMatrix();
                canvas.Save();
                // Device mockups: the camera moves the whole device (crop of the composed frame, scaled up).
                if (layout.Device && cam.Scale > 1.001)
                {
                    var sc = cam.Scale;
                    var fxp = cr.Left + cam.Cx * cr.Width;
                    var fyp = cr.Top + cam.Cy * cr.Height;
                    double ww = cw / sc, wh = ch / sc;
                    var ox = Math.Clamp(fxp - ww / 2, 0, cw - ww);
                    var oy = Math.Clamp(fyp - wh / 2, 0, ch - wh);
                    canvas.Scale((float)sc);
                    canvas.Translate((float)-ox, (float)-oy);
                }
                canvas.DrawImage(layout.Under, 0, 0);

                canvas.Save();
                canvas.ClipRoundRect(contentClip, SKClipOperation.Intersect, true);
                var tl = Map(0, 0);
                var dst = SKRect.Create(tl.X, tl.Y, (float)(SW * S), (float)(SH * S));
                var sampling = S < 0.75
                    ? new SKSamplingOptions(SKFilterMode.Linear, SKMipmapMode.Linear)
                    : new SKSamplingOptions(SKFilterMode.Linear, SKMipmapMode.None);
                canvas.DrawImage(src, dst, sampling, sampling0);

                if (tpl.ClickEffects)
                {
                    foreach (var e in clicks)
                    {
                        if (t < e.T || t > e.T + 0.55) continue;
                        var age = (t - e.T) / 0.55;
                        var sp = Map(e.Point!.X * SW, e.Point!.Y * SH);
                        var r = (float)((20 + 40 * age) * unit * Math.Max(1, cam.Scale * 0.7));
                        var a = (byte)Math.Round(255 * 0.6 * (1 - age));
                        using var shader = SKShader.CreateRadialGradient(sp, r,
                            [accent.WithAlpha(a), accent.WithAlpha(a), accent.WithAlpha(0)], [0f, 0.35f, 1f], SKShaderTileMode.Clamp);
                        using var rp = new SKPaint { Shader = shader, IsAntialias = true };
                        canvas.DrawCircle(sp, r, rp);
                    }
                }
                canvas.Restore();
                if (layout.Over != null) canvas.DrawImage(layout.Over, 0, 0);
                canvas.Restore();

                foreach (var o in overlays)
                {
                    if (t < o.Start || t > o.End) continue;
                    DrawFaded(canvas, o.Image, o.X, o.Y, Envelope(t, o));
                }
                if (intro != null && t <= intro.End) DrawFaded(canvas, intro.Image, 0, 0, Math.Min(1, (intro.End - t) / 0.5));
                canvas.Flush();

                try { await encIn.WriteAsync(outBytes, ct); }
                catch (IOException) { throw new AgentCutException("Encoder stopped: " + Media.Tail(encErr.ToString())); }
                if (i % 20 == 0) progress((double)i / n * 0.95);
            }
            encIn.Close();
        }
        finally
        {
            srcHandle.Free();
            nextHandle.Free();
            outHandle.Free();
            foreach (var o in overlays) o.Image.Dispose();
            intro?.Image.Dispose();
            try { if (!dec.HasExited) dec.Kill(); } catch { }
        }
        await enc.WaitForExitAsync(ct);
        if (enc.ExitCode != 0 || !File.Exists(tmpPath))
            throw new AgentCutException("Render failed: " + Media.Tail(encErr.ToString()));
        File.Move(tmpPath, outPath, true);
        progress(1);
        return outPath;
    }

    static SKRoundRect ContentClip(CanvasLayout layout)
    {
        var cr = layout.ContentRect;
        var rad = layout.ContentRadius;
        if (rad <= 0.5) return new SKRoundRect(cr, 0);
        var rr = new SKRoundRect();
        var r = Math.Min(rad, Math.Min(cr.Width, cr.Height) / 2 - 0.01f);
        var top = layout.SquareTop ? new SKPoint(0, 0) : new SKPoint(r, r);
        var bottom = new SKPoint(r, r);
        rr.SetRectRadii(cr, [top, top, bottom, bottom]);
        return rr;
    }

    static void DrawFaded(SKCanvas c, SKImage img, float x, float y, double alpha)
    {
        if (alpha <= 0.001) return;
        using var p = new SKPaint { Color = SKColors.White.WithAlpha((byte)Math.Round(255 * Math.Min(1, alpha))), IsAntialias = true };
        c.DrawImage(img, x, y, p);
    }
}

/// <summary>Annotated PNG per step (click ring at the step point).</summary>
public static class StepShots
{
    public static async Task<List<Step>> ExtractAsync(string id, List<Step> steps, string accent, double duration)
    {
        if (steps.Count == 0) return steps;
        var raw = ProjectStore.RawVideo(id);
        var folder = Path.Combine(ProjectStore.Dir(id), "steps");
        Directory.CreateDirectory(folder);
        var color = Art.Hex(accent);
        var output = steps.Select(s => s.Clone()).ToList();
        using var gate = new SemaphoreSlim(3);
        var tasks = output.Select(async (s, i) =>
        {
            await gate.WaitAsync();
            try
            {
                var t = Math.Max(0, Math.Min(duration - 0.05, s.T - 0.06));
                var name = $"step-{i + 1:00}.png";
                var path = Path.Combine(folder, name);
                await Media.RunAsync(["-ss", Media.F(t), "-i", raw, "-frames:v", "1",
                    "-vf", "scale='min(1800,iw)':'min(1800,ih)':force_original_aspect_ratio=decrease", path]);
                if (s.Point != null) Annotate(path, s.Point, color);
                s.Screenshot = $"steps/{name}";
            }
            catch
            {
                // A missing screenshot should not fail the take.
            }
            finally { gate.Release(); }
        });
        await Task.WhenAll(tasks);
        return output;
    }

    public static void Annotate(string path, NPoint p, SKColor accent)
    {
        using var bmp = SKBitmap.Decode(path);
        if (bmp == null) return;
        using var surface = Art.Surface(bmp.Width, bmp.Height);
        var c = surface.Canvas;
        c.DrawBitmap(bmp, 0, 0);
        float w = bmp.Width, h = bmp.Height;
        var center = new SKPoint((float)(p.X * w), (float)(p.Y * h));
        var r = Math.Max(14, w * 0.022f);
        using (var f = Art.Fill(accent.WithAlpha((byte)(0.22 * 255)))) c.DrawCircle(center, r, f);
        using (var s = Art.Stroke(accent, Math.Max(3, w * 0.004))) c.DrawCircle(center, r, s);
        using var img = surface.Snapshot();
        Art.SavePng(img, path);
    }
}

public static class GuideExporter
{
    /// Step titles come from on-screen UI Automation labels, so a web page can put markup in them.
    /// Escape Markdown/HTML syntax so guide.md stays plain text in any renderer.
    public static string MdEscape(string s)
    {
        var sb = new StringBuilder(s.Length + 8);
        foreach (var ch in s)
        {
            if ("\\`*_[]()<>#!|".IndexOf(ch) >= 0) sb.Append('\\').Append(ch);
            else if (ch == '\n' || ch == '\r') sb.Append(' ');
            else sb.Append(ch);
        }
        return sb.ToString();
    }

    public static (string Markdown, string Html) Export(ProjectMeta meta, List<Step> steps)
    {
        var dir = ProjectStore.Dir(meta.Id);
        var local = meta.CreatedAt.ToLocalTime();
        var date = local.ToString("MMMM d, yyyy", CultureInfo.InvariantCulture) + " at " + local.ToString("h:mm tt", CultureInfo.InvariantCulture);
        var md = new StringBuilder($"# {MdEscape(meta.Title)}\n\n_{steps.Count} steps · recorded {date} · {MdEscape(meta.SourceDescription)}_\n\n");
        for (var i = 0; i < steps.Count; i++)
        {
            var s = steps[i];
            md.Append($"## Step {i + 1}: {MdEscape(s.Title)}\n\n");
            if (s.Detail != null) md.Append($"{MdEscape(s.Detail)}\n\n");
            if (s.Screenshot != null) md.Append($"![Step {i + 1}]({s.Screenshot})\n\n");
        }
        var mdPath = Path.Combine(dir, "guide.md");
        ProjectStore.WriteAtomic(mdPath, md.ToString());

        static string Esc(string s) => s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
        var cards = new StringBuilder();
        for (var i = 0; i < steps.Count; i++)
        {
            var s = steps[i];
            var imgTag = "";
            if (s.Screenshot != null)
            {
                var f = Path.Combine(dir, s.Screenshot.Replace('/', Path.DirectorySeparatorChar));
                if (File.Exists(f)) imgTag = $"<img src=\"data:image/png;base64,{Convert.ToBase64String(File.ReadAllBytes(f))}\" alt=\"Step {i + 1}\">";
            }
            var detail = s.Detail != null ? $"<p>{Esc(s.Detail)}</p>" : "";
            cards.Append($"<section class=\"step\"><div class=\"num\">{i + 1}</div><div class=\"body\"><h2>{Esc(s.Title)}</h2>{detail}{imgTag}</div></section>\n");
        }
        var html = $$"""
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>{{Esc(meta.Title)}}</title>
        <style>
        body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;background:#f6f7f9;color:#111;margin:0}
        main{max-width:980px;margin:0 auto;padding:48px 24px}
        h1{font-size:34px;margin:0 0 6px}.meta{color:#667;margin:0 0 36px}
        .step{display:flex;gap:18px;background:#fff;border-radius:16px;padding:22px;margin-bottom:18px;box-shadow:0 1px 3px rgba(0,0,0,.06)}
        .num{flex:0 0 40px;height:40px;border-radius:20px;background:#2563eb;color:#fff;font-weight:700;display:flex;align-items:center;justify-content:center}
        .body{flex:1;min-width:0}h2{font-size:20px;margin:6px 0 10px}p{color:#444;margin:0 0 12px}
        img{width:100%;border-radius:10px;border:1px solid #e5e7eb}
        </style></head><body><main>
        <h1>{{Esc(meta.Title)}}</h1><p class="meta">{{steps.Count}} steps · {{Esc(date)}}</p>
        {{cards}}
        </main></body></html>
        """;
        var htmlPath = Path.Combine(dir, "guide.html");
        ProjectStore.WriteAtomic(htmlPath, html);
        return (mdPath, htmlPath);
    }
}

/// <summary>Samples the video every 0.2 s at 64x36 and reports where pixels changed (auto-focus input).</summary>
public static class ActivityAnalyzer
{
    public static async Task<List<ActivitySample>> AnalyzeAsync(string path, double duration, double step = 0.2)
    {
        const int gw = 64, gh = 36;
        var output = new List<ActivitySample>();
        try
        {
            var rate = (1 / step).ToString("0.###", CultureInfo.InvariantCulture);
            using var p = Process.Start(Media.Start(["-i", path, "-map", "0:v:0", "-vf", $"fps={rate},scale={gw}:{gh}:flags=area,format=gray",
                "-f", "rawvideo", "-pix_fmt", "gray", "pipe:1"], stdout: true))!;
            p.ErrorDataReceived += (_, _) => { };
            p.BeginErrorReadLine();
            var stream = p.StandardOutput.BaseStream;
            byte[]? prev = null;
            var cur = new byte[gw * gh];
            var t = 0.0;
            while (t < duration && await Media.ReadFrameAsync(stream, cur))
            {
                if (prev != null)
                {
                    double sx = 0, sy = 0;
                    var n = 0;
                    for (var j = 0; j < gh; j++)
                        for (var i = 0; i < gw; i++)
                            if (Math.Abs(cur[j * gw + i] - prev[j * gw + i]) > 16) { sx += i; sy += j; n++; }
                    var area = (double)n / (gw * gh);
                    output.Add(n > 0
                        ? new ActivitySample(t, (sx / n + 0.5) / gw, (sy / n + 0.5) / gh, area)
                        : new ActivitySample(t, 0.5, 0.5, 0));
                }
                prev ??= new byte[gw * gh];
                Buffer.BlockCopy(cur, 0, prev, 0, cur.Length);
                t += step;
            }
            try { if (!p.HasExited) p.Kill(); } catch { }
        }
        catch
        {
            // Activity is an optional input to the camera.
        }
        return output;
    }
}
