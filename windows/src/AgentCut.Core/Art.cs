using System.Globalization;
using SkiaSharp;

namespace AgentCut.Core;

/// <summary>Drawing helpers (Skia, top-left origin). Mirrors Art in the macOS Mockups.swift.</summary>
public static class Art
{
    public static SKColor Hex(string s, double alpha = 1)
    {
        var str = s.Trim().TrimStart('#');
        if (!uint.TryParse(str, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var v)) v = 0;
        return new SKColor((byte)((v >> 16) & 0xff), (byte)((v >> 8) & 0xff), (byte)(v & 0xff), (byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255));
    }

    public static SKColor Gray(double g, double a = 1) =>
        new((byte)Math.Round(g * 255), (byte)Math.Round(g * 255), (byte)Math.Round(g * 255), (byte)Math.Round(a * 255));

    public static SKColor Rgb(double r, double g, double b, double a = 1) =>
        new((byte)Math.Round(r * 255), (byte)Math.Round(g * 255), (byte)Math.Round(b * 255), (byte)Math.Round(a * 255));

    public static double Luminance(SKColor c) => 0.2126 * c.Red / 255.0 + 0.7152 * c.Green / 255.0 + 0.0722 * c.Blue / 255.0;

    static readonly Dictionary<bool, SKTypeface> Faces = [];

    public static SKTypeface Face(bool bold)
    {
        lock (Faces)
        {
            if (Faces.TryGetValue(bold, out var f)) return f;
            var style = bold ? SKFontStyle.Bold : SKFontStyle.Normal;
            f = new[] { "Segoe UI", "Segoe UI Variable Text", "Arial", "DejaVu Sans", "Liberation Sans" }
                    .Select(n => SKTypeface.FromFamilyName(n, style))
                    .FirstOrDefault(t => t != null && t.FamilyName != SKTypeface.Default.FamilyName)
                ?? SKTypeface.FromFamilyName(null, style) ?? SKTypeface.Default;
            Faces[bold] = f;
            return f;
        }
    }

    public static SKFont Font(double size, bool bold) => new(Face(bold), (float)size) { Subpixel = true, Edging = SKFontEdging.Antialias };

    public static SKPaint Fill(SKColor c) => new() { Color = c, IsAntialias = true, Style = SKPaintStyle.Fill };

    public static SKPaint Stroke(SKColor c, double width) => new() { Color = c, IsAntialias = true, Style = SKPaintStyle.Stroke, StrokeWidth = (float)width };

    public static SKRoundRect Rounded(SKRect r, double radius)
    {
        var rad = (float)Math.Max(0, Math.Min(radius, Math.Min(r.Width, r.Height) / 2 - 0.01));
        return new SKRoundRect(r, rad, rad);
    }

    public static SKRect Rect(double x, double y, double w, double h) => SKRect.Create((float)x, (float)y, (float)w, (float)h);

    /// <summary>Greedy word wrap. Long words are split by characters.</summary>
    public static List<string> Wrap(string text, SKFont font, double maxWidth)
    {
        var lines = new List<string>();
        foreach (var para in text.Replace("\r", "").Split('\n'))
        {
            var current = "";
            foreach (var word in para.Split(' ', StringSplitOptions.RemoveEmptyEntries))
            {
                var candidate = current.Length == 0 ? word : current + " " + word;
                if (font.MeasureText(candidate) <= maxWidth) { current = candidate; continue; }
                if (current.Length > 0) lines.Add(current);
                current = word;
                while (current.Length > 1 && font.MeasureText(current) > maxWidth)
                {
                    var cut = current.Length - 1;
                    while (cut > 1 && font.MeasureText(current[..cut]) > maxWidth) cut--;
                    lines.Add(current[..cut]);
                    current = current[cut..];
                }
            }
            lines.Add(current);
        }
        return lines;
    }

    public sealed record TextBlock(List<string> Lines, SKFont Font, float Width, float Height, float LineHeight);

    public static TextBlock Measure(string text, double size, bool bold, double maxWidth)
    {
        var font = Font(size, bold);
        var lines = Wrap(text, font, maxWidth);
        var lh = font.Spacing;
        var w = lines.Count == 0 ? 0 : lines.Max(l => font.MeasureText(l));
        return new TextBlock(lines, font, (float)Math.Ceiling(w), (float)Math.Ceiling(lh * Math.Max(1, lines.Count)), lh);
    }

    /// <summary>Draws a measured block with its top-left at (x, y); center aligns each line inside width.</summary>
    public static void Draw(SKCanvas c, TextBlock b, double x, double y, SKColor color, bool center = false, double width = 0)
    {
        using var paint = Fill(color);
        var asc = -b.Font.Metrics.Ascent;
        for (var i = 0; i < b.Lines.Count; i++)
        {
            var line = b.Lines[i];
            var lx = (float)x;
            if (center) lx = (float)(x + (width - b.Font.MeasureText(line)) / 2);
            c.DrawText(line, lx, (float)(y + i * b.LineHeight + asc + (b.LineHeight - (asc + b.Font.Metrics.Descent)) / 2), b.Font, paint);
        }
    }

    public static void DrawLineCentered(SKCanvas c, string s, double size, bool bold, SKColor color, double cx, double cy)
    {
        using var font = Font(size, bold);
        using var paint = Fill(color);
        var w = font.MeasureText(s);
        var m = font.Metrics;
        // Visual center of cap height: baseline sits half the (ascent + descent) span below the center.
        var baseline = cy + (-m.Ascent - m.Descent) / 2;
        c.DrawText(s, (float)(cx - w / 2), (float)baseline, font, paint);
    }

    public static void Gradient(SKCanvas c, IReadOnlyList<string> hexes, double angle, SKRect rect)
    {
        var colors = (hexes.Count == 0 ? ["#111111"] : hexes).Select(h => Hex(h)).ToArray();
        if (colors.Length == 1)
        {
            using var p = Fill(colors[0]);
            c.DrawRect(rect, p);
            return;
        }
        var a = angle * Math.PI / 180;
        double dx = Math.Cos(a), dy = Math.Sin(a); // degrees clockwise from left-to-right, top-left space
        var half = (Math.Abs(rect.Width * dx) + Math.Abs(rect.Height * dy)) / 2;
        double mx = rect.MidX, my = rect.MidY;
        var pos = Enumerable.Range(0, colors.Length).Select(i => (float)i / (colors.Length - 1)).ToArray();
        using var shader = SKShader.CreateLinearGradient(
            new SKPoint((float)(mx - dx * half), (float)(my - dy * half)),
            new SKPoint((float)(mx + dx * half), (float)(my + dy * half)),
            colors, pos, SKShaderTileMode.Clamp);
        using var paint = new SKPaint { Shader = shader, IsAntialias = true };
        c.DrawRect(rect, paint);
    }

    public static SKSurface Surface(int w, int h) =>
        SKSurface.Create(new SKImageInfo(Math.Max(1, w), Math.Max(1, h), SKColorType.Rgba8888, SKAlphaType.Premul))
        ?? throw new AgentCutException("Could not create drawing surface");

    public static SKImage Snapshot(Action<SKCanvas> draw, int w, int h)
    {
        using var s = Surface(w, h);
        s.Canvas.Clear(SKColors.Transparent);
        draw(s.Canvas);
        return s.Snapshot();
    }

    public static void SavePng(SKImage img, string path)
    {
        using var data = img.Encode(SKEncodedImageFormat.Png, 100);
        using var f = File.Create(path);
        data.SaveTo(f);
    }
}
