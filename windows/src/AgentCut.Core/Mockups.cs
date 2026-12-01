using SkiaSharp;

namespace AgentCut.Core;

/// <summary>Static artwork for a render: background, device/window frame and the content slot (top-left origin).</summary>
public sealed class CanvasLayout : IDisposable
{
    public int Width, Height;
    public SKRect ContentRect;
    public float ContentRadius;
    /// <summary>Window-style frames: content meets the toolbar with square top corners.</summary>
    public bool SquareTop;
    public bool Fill;
    public SKImage Under = null!;
    public SKImage? Over;
    /// <summary>Device mockups keep their own framing (no crop zoom inside the screen); the camera moves the whole device.</summary>
    public bool Device;
    /// <summary>Content is fitted to the screen width and pinned under the status bar.</summary>
    public bool TopAlign;
    /// <summary>Where captions go when they sit beside a device. Null = bottom center.</summary>
    public SKRect? CaptionArea;

    public void Dispose()
    {
        Under.Dispose();
        Over?.Dispose();
    }
}

public static class MockupRenderer
{
    public static (int W, int H) CanvasSize(AspectRatio aspect, int srcW, int srcH)
    {
        switch (aspect)
        {
            case AspectRatio.Landscape: return (1920, 1080);
            case AspectRatio.Portrait: return (1080, 1920);
            case AspectRatio.Square: return (1080, 1080);
            case AspectRatio.Classic: return (1440, 1080);
            default:
                var m = Math.Max(srcW, srcH);
                var k = m > 3840 ? 3840.0 / m : 1;
                static int Even(double v) => Math.Max(2, (int)Math.Round(v) & ~1);
                return (Even(srcW * k), Even(srcH * k));
        }
    }

    /// <summary>Frame insets as fractions of content width: (left, right, top, bottom), plus a forced screen aspect.</summary>
    static (double L, double R, double T, double B, double? Forced) Geometry(MockupKind m, double contentAspect) => m switch
    {
        MockupKind.None => (0, 0, 0, 0, null),
        MockupKind.Window => (0, 0, 0.034, 0, null),
        MockupKind.Browser => (0, 0, 0.058, 0, null),
        MockupKind.Laptop => (0.03, 0.03, 0.035, 0.095, null),
        MockupKind.Iphone => contentAspect > 1 ? (0.025, 0.025, 0.055, 0.055, 19.5 / 9) : (0.055, 0.055, 0.055, 0.055, 9 / 19.5),
        _ => contentAspect > 1 ? (0.04, 0.04, 0.055, 0.055, 4.0 / 3) : (0.055, 0.055, 0.04, 0.04, 3.0 / 4),
    };

    static SKRect Integral(SKRect r) => new(MathF.Floor(r.Left), MathF.Floor(r.Top), MathF.Ceiling(r.Right), MathF.Ceiling(r.Bottom));

    public static CanvasLayout Layout(int canvasW, int canvasH, MockupKind mockup, int contentW, int contentH, Template template, string title)
    {
        double W = canvasW, H = canvasH;
        var unit = Math.Min(W, H) / 1080;
        var isDevice = mockup is MockupKind.Iphone or MockupKind.Ipad;
        var fill = template.Fill || isDevice;
        var pad = template.Padding * Math.Min(W, H);
        var avail = Art.Rect(pad, pad, W - 2 * pad, H - 2 * pad);
        SKRect? captionArea = null;
        if (isDevice && W > H * 1.2)
        {
            // Landscape canvas: device on the left, step captions in the open space on the right.
            avail = Art.Rect(pad, pad, W * 0.54 - pad, H - 2 * pad);
            captionArea = Art.Rect(W * 0.55, pad, W * 0.4, H - 2 * pad);
        }
        var contentAspect = contentW / Math.Max(1.0, contentH);
        var (l, r, t, b, forced) = Geometry(mockup, contentAspect);
        var aspect = forced ?? contentAspect;

        SKRect content, frame;
        if (mockup == MockupKind.None && fill)
        {
            content = avail;
            frame = avail;
        }
        else
        {
            var w = Math.Min(avail.Width / (1 + l + r), avail.Height / (1 / aspect + t + b));
            var h = w / aspect;
            double fw = w * (1 + l + r), fh = h + w * (t + b);
            frame = Art.Rect(avail.MidX - fw / 2, avail.MidY - fh / 2, fw, fh);
            content = Art.Rect(frame.Left + w * l, frame.Top + w * t, w, h);
        }
        content = Integral(content);
        var screen = content;
        double cw = content.Width;
        double shortSide = Math.Min(content.Width, content.Height);
        // A phone browser capture is wider than a real phone screen: show it full-width under a status bar
        // instead of cropping its sides. Captures that already have phone proportions fill the screen.
        var topAlign = false;
        double statusH = 0;
        if (mockup == MockupKind.Iphone && content.Height > content.Width && contentAspect > 0.52)
        {
            statusH = Math.Round(screen.Width * 0.13);
            content = Art.Rect(screen.Left, screen.Top + statusH, screen.Width, screen.Height - statusH);
            topAlign = true;
            fill = false;
        }

        var radius = template.CornerRadius * unit;
        var squareTop = false;
        switch (mockup)
        {
            case MockupKind.Window or MockupKind.Browser: squareTop = true; break;
            case MockupKind.Laptop: radius = 3 * unit; break;
            case MockupKind.Iphone: radius = shortSide * 0.12; break;
            case MockupKind.Ipad: radius = shortSide * 0.035; break;
        }

        using var surface = Art.Surface(canvasW, canvasH);
        var c = surface.Canvas;
        c.Clear(SKColors.Transparent);
        Art.Gradient(c, template.Background, template.BackgroundAngle, Art.Rect(0, 0, W, H));

        void Shadowed(SKRoundRect rr, SKColor color)
        {
            using var paint = Art.Fill(color);
            if (template.Shadow)
                paint.ImageFilter = SKImageFilter.CreateDropShadow(0, (float)(22 * unit), (float)(30 * unit), (float)(30 * unit), Art.Gray(0, 0.38));
            c.DrawRoundRect(rr, paint);
        }

        SKImage? over = null;
        switch (mockup)
        {
            case MockupKind.None:
                if (template.Shadow && pad > 0) Shadowed(Art.Rounded(content, radius), Art.Gray(0));
                break;

            case MockupKind.Window or MockupKind.Browser:
            {
                var barH = content.Top - frame.Top;
                Shadowed(Art.Rounded(frame, radius), Art.Hex(mockup == MockupKind.Browser ? "#E9E9EC" : "#F2F2F4"));
                var bar = Art.Rect(frame.Left, frame.Top, frame.Width, barH);
                var dotR = barH * (mockup == MockupKind.Browser ? 0.12 : 0.17);
                string[] dots = ["#FF5F57", "#FEBC2E", "#28C840"];
                for (var i = 0; i < dots.Length; i++)
                {
                    var dcx = bar.Left + barH * 0.55 + i * dotR * 3.3;
                    using var p = Art.Fill(Art.Hex(dots[i]));
                    c.DrawCircle((float)dcx, bar.MidY, (float)dotR, p);
                }
                if (mockup == MockupKind.Browser)
                {
                    var pw = Math.Min(cw * 0.48, cw - barH * 4);
                    var ph = barH * 0.5;
                    var pill = Art.Rect(bar.MidX - pw / 2, bar.MidY - ph / 2, pw, ph);
                    using (var p = Art.Fill(Art.Gray(1, 0.95))) c.DrawRoundRect(Art.Rounded(pill, ph / 2), p);
                    if (title.Length > 0)
                        Art.DrawLineCentered(c, Trunc(title, 60), ph * 0.48, false, Art.Gray(0.35), pill.MidX, pill.MidY);
                }
                else if (title.Length > 0)
                {
                    Art.DrawLineCentered(c, Trunc(title, 70), barH * 0.36, true, Art.Gray(0.3), bar.MidX, bar.MidY);
                }
                using (var p = Art.Fill(Art.Gray(0, 0.12)))
                    c.DrawRect(Art.Rect(bar.Left, bar.Bottom - Math.Max(1, unit), bar.Width, Math.Max(1, unit)), p);
                break;
            }

            case MockupKind.Laptop:
            {
                var baseH = cw * 0.06;
                var lid = Art.Rect(frame.Left, frame.Top, frame.Width, frame.Height - baseH);
                Shadowed(Art.Rounded(lid, cw * 0.028), Art.Hex("#0E0E10"));
                var inner = lid; inner.Inflate((float)-unit, (float)-unit);
                using (var p = Art.Stroke(Art.Hex("#34343A"), 2 * unit)) c.DrawRoundRect(Art.Rounded(inner, cw * 0.027), p);
                double bw = frame.Width * 1.14, bh = baseH * 0.55;
                var baseRect = Art.Rect(frame.MidX - bw / 2, lid.Bottom, bw, bh);
                c.Save();
                c.ClipRoundRect(Art.Rounded(baseRect, bh * 0.45), antialias: true);
                Art.Gradient(c, ["#E4E4E8", "#A7A7AD"], 90, baseRect);
                c.Restore();
                var notch = Art.Rect(baseRect.MidX - bw * 0.07, baseRect.Top, bw * 0.14, bh * 0.32);
                using (var p = Art.Fill(Art.Hex("#8E8E94"))) c.DrawRoundRect(Art.Rounded(notch, bh * 0.16), p);
                break;
            }

            default:
            {
                var isPhone = mockup == MockupKind.Iphone;
                var bodyR = isPhone ? shortSide * 0.165 + (frame.Width - cw) / 2 : shortSide * 0.05 + (frame.Width - cw) / 2;
                Shadowed(Art.Rounded(frame, bodyR), Art.Hex(isPhone ? "#0B0B0C" : "#121214"));
                using (var p = Art.Fill(Art.Gray(1))) c.DrawRoundRect(Art.Rounded(screen, radius), p);
                if (statusH > 0)
                {
                    var sb = Art.Rect(screen.Left, screen.Top, screen.Width, statusH);
                    var ink = Art.Gray(0.08);
                    Art.DrawLineCentered(c, "9:41", statusH * 0.36, true, ink, sb.Left + screen.Width * 0.17, sb.MidY + statusH * 0.04);
                    double bw = screen.Width * 0.07, bh = statusH * 0.26;
                    double bx = sb.Right - screen.Width * 0.1 - bw / 2, by = sb.MidY + statusH * 0.04 - bh / 2;
                    using (var p = Art.Stroke(ink, Math.Max(1, bh * 0.12))) c.DrawRoundRect(Art.Rounded(Art.Rect(bx, by, bw, bh), bh * 0.3), p);
                    using var inkFill = Art.Fill(ink);
                    c.DrawRoundRect(Art.Rounded(Art.Rect(bx + bh * 0.18, by + bh * 0.18, bw * 0.7, bh * 0.64), bh * 0.2), inkFill);
                    for (var k = 0; k < 4; k++)
                    {
                        var sigH = bh * (0.35 + 0.22 * k);
                        c.DrawRect(Art.Rect(bx - screen.Width * 0.11 + k * bh * 0.42, by + bh - sigH, bh * 0.26, sigH), inkFill);
                    }
                }
                var bezel = frame; bezel.Inflate((float)(-shortSide * 0.006), (float)(-shortSide * 0.006));
                using (var p = Art.Stroke(Art.Hex("#3A3A3F"), shortSide * 0.01))
                    c.DrawRoundRect(Art.Rounded(bezel, bodyR - shortSide * 0.006), p);
                if (!isPhone)
                {
                    var camR = shortSide * 0.008;
                    var landscape = content.Width > content.Height;
                    var (camX, camY) = landscape
                        ? ((frame.Left + content.Left) / 2.0, (double)frame.MidY)
                        : (frame.MidX, (frame.Top + content.Top) / 2.0);
                    using var p = Art.Fill(Art.Hex("#2A2A2E"));
                    c.DrawCircle((float)camX, (float)camY, (float)camR, p);
                }
                else
                {
                    // Dynamic-island style pill drawn above the content.
                    var landscape = screen.Width > screen.Height;
                    double pillLong = shortSide * 0.3, pillShort = shortSide * 0.088;
                    var pill = landscape
                        ? Art.Rect(screen.Left + shortSide * 0.035, screen.MidY - pillLong / 2, pillShort, pillLong)
                        : Art.Rect(screen.MidX - pillLong / 2, screen.Top + shortSide * 0.03, pillLong, pillShort);
                    over = Art.Snapshot(oc =>
                    {
                        using var p = Art.Fill(Art.Gray(0));
                        oc.DrawRoundRect(Art.Rounded(pill, pillShort / 2), p);
                    }, canvasW, canvasH);
                }
                break;
            }
        }

        if (topAlign) squareTop = true;
        return new CanvasLayout
        {
            Width = canvasW, Height = canvasH, ContentRect = content, ContentRadius = (float)radius, SquareTop = squareTop,
            Fill = fill, Under = surface.Snapshot(), Over = over, Device = isDevice, TopAlign = topAlign, CaptionArea = captionArea,
        };
    }

    static string Trunc(string s, int n) => s.Length > n ? s[..n] : s;
}

/// <summary>Captions, key pills and the intro card.</summary>
public static class OverlayArt
{
    public static SKImage Caption(int? number, string text, int canvasW, int canvasH, SKColor accent, double? maxWidth = null, double scale = 1)
    {
        var unit = Math.Min(canvasW, canvasH) / 1080.0 * scale;
        var fontSize = 34 * unit;
        double padH = 26 * unit, padV = 18 * unit;
        var badge = number == null ? 0 : fontSize * 1.5;
        var gap = number == null ? 0 : padH * 0.6;
        var maxText = (maxWidth ?? canvasW * 0.82) - badge - gap - padH * 2;
        var tb = Art.Measure(text, fontSize, true, maxText);
        var w = padH * 2 + badge + gap + tb.Width;
        var h = Math.Max(badge, tb.Height) + padV * 2;
        return Art.Snapshot(c =>
        {
            using (var p = Art.Fill(Art.Rgb(0.06, 0.06, 0.08, 0.84)))
                c.DrawRoundRect(Art.Rounded(Art.Rect(0, 0, w, h), Math.Min(h / 2, 30 * unit)), p);
            if (number is { } n)
            {
                double cx = padH + badge / 2, cy = h / 2;
                using (var p = Art.Fill(accent)) c.DrawCircle((float)cx, (float)cy, (float)(badge / 2), p);
                var numColor = Art.Luminance(accent) > 0.6 ? Art.Gray(0.08) : Art.Gray(1);
                Art.DrawLineCentered(c, n.ToString(), fontSize * 0.9, true, numColor, cx, cy);
            }
            Art.Draw(c, tb, padH + badge + gap, (h - tb.Height) / 2, Art.Gray(1));
        }, (int)Math.Ceiling(w), (int)Math.Ceiling(h));
    }

    public static SKImage KeyPill(string text, int canvasW, int canvasH)
    {
        var unit = Math.Min(canvasW, canvasH) / 1080.0;
        var tb = Art.Measure(text, 46 * unit, true, canvasW * 0.6);
        double w = tb.Width + 56 * unit, h = tb.Height + 30 * unit;
        return Art.Snapshot(c =>
        {
            using (var p = Art.Fill(Art.Rgb(0.1, 0.1, 0.12, 0.88)))
                c.DrawRoundRect(Art.Rounded(Art.Rect(0, 0, w, h), 18 * unit), p);
            Art.Draw(c, tb, 28 * unit, 15 * unit, Art.Gray(1));
        }, (int)Math.Ceiling(w), (int)Math.Ceiling(h));
    }

    public static SKImage Intro(string title, string subtitle, int canvasW, int canvasH, SKColor accent, bool light)
    {
        var unit = Math.Min(canvasW, canvasH) / 1080.0;
        return Art.Snapshot(c =>
        {
            using (var p = Art.Fill(light ? Art.Gray(1, 0.94) : Art.Rgb(0.03, 0.03, 0.05, 0.72)))
                c.DrawRect(Art.Rect(0, 0, canvasW, canvasH), p);
            var maxW = canvasW * 0.8;
            var ink = light ? Art.Rgb(0.16, 0.16, 0.2) : Art.Gray(1);
            var tb = Art.Measure(title, 78 * unit, true, maxW);
            var sb = Art.Measure(subtitle, 32 * unit, false, maxW);
            double gap = 28 * unit, bar = 8 * unit;
            var total = tb.Height + gap + bar + gap + sb.Height;
            var y = (canvasH - total) / 2;
            var x = (canvasW - maxW) / 2;
            Art.Draw(c, tb, x, y, ink, center: true, width: maxW);
            y += tb.Height + gap;
            using (var p = Art.Fill(accent))
                c.DrawRoundRect(Art.Rounded(Art.Rect(canvasW / 2.0 - 60 * unit, y, 120 * unit, bar), bar / 2), p);
            y += bar + gap;
            Art.Draw(c, sb, x, y, ink.WithAlpha((byte)(255 * 0.7)), center: true, width: maxW);
        }, canvasW, canvasH);
    }
}
