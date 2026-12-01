using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace AgentCut.Core;

public sealed record MediaInfo(double Duration, int Width, int Height, bool HasAudio);

/// <summary>Thin wrapper around the bundled ffmpeg.exe (capture, decode, encode, probe).</summary>
public static partial class Media
{
    static string? _ffmpeg;

    /// <summary>AGENTCUT_FFMPEG, then ffmpeg next to the app (or in ./ffmpeg/), then PATH.</summary>
    public static string FFmpeg
    {
        get
        {
            if (_ffmpeg != null) return _ffmpeg;
            var exe = OperatingSystem.IsWindows() ? "ffmpeg.exe" : "ffmpeg";
            var candidates = new List<string>();
            if (Environment.GetEnvironmentVariable("AGENTCUT_FFMPEG") is { Length: > 0 } env) candidates.Add(env);
            candidates.Add(Path.Combine(AppContext.BaseDirectory, exe));
            candidates.Add(Path.Combine(AppContext.BaseDirectory, "ffmpeg", exe));
            foreach (var dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
                if (dir.Length > 0) candidates.Add(Path.Combine(dir.Trim('"'), exe));
            _ffmpeg = candidates.FirstOrDefault(File.Exists)
                ?? throw new AgentCutException("ffmpeg not found. Reinstall AgentCut (it ships ffmpeg.exe next to AgentCut.exe) or set AGENTCUT_FFMPEG.");
            return _ffmpeg;
        }
    }

    public static ProcessStartInfo Start(IEnumerable<string> args, bool stdin = false, bool stdout = false)
    {
        var psi = new ProcessStartInfo(FFmpeg)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = stdin,
            RedirectStandardOutput = stdout,
            RedirectStandardError = true,
            StandardErrorEncoding = Encoding.UTF8,
        };
        psi.ArgumentList.Add("-hide_banner");
        psi.ArgumentList.Add("-y");
        if (!stdin) psi.ArgumentList.Add("-nostdin");
        foreach (var a in args) psi.ArgumentList.Add(a);
        return psi;
    }

    /// <summary>Runs ffmpeg to completion. Throws with the tail of stderr on failure.</summary>
    public static async Task<string> RunAsync(IEnumerable<string> args, CancellationToken ct = default)
    {
        using var p = Process.Start(Start(args)) ?? throw new AgentCutException("Could not start ffmpeg");
        var err = p.StandardError.ReadToEndAsync(ct);
        await p.WaitForExitAsync(ct);
        var text = await err;
        if (p.ExitCode != 0) throw new AgentCutException("ffmpeg failed: " + Tail(text));
        return text;
    }

    public static string Tail(string s, int lines = 6) =>
        string.Join(" | ", s.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).TakeLast(lines));

    [GeneratedRegex(@"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)")]
    private static partial Regex DurationRx();

    [GeneratedRegex(@"Stream #\d+:\d+.*?: Video: .*?(\d{2,5})x(\d{2,5})")]
    private static partial Regex VideoRx();

    /// <summary>Duration and video size via "ffmpeg -i" (no ffprobe needed).</summary>
    public static async Task<MediaInfo> ProbeAsync(string path)
    {
        if (!File.Exists(path)) throw new AgentCutException($"File not found: {path}");
        using var p = Process.Start(Start(["-i", path])) ?? throw new AgentCutException("Could not start ffmpeg");
        var text = await p.StandardError.ReadToEndAsync();
        await p.WaitForExitAsync();
        double dur = 0;
        var d = DurationRx().Match(text);
        if (d.Success)
            dur = int.Parse(d.Groups[1].Value) * 3600 + int.Parse(d.Groups[2].Value) * 60 +
                  double.Parse(d.Groups[3].Value, CultureInfo.InvariantCulture);
        var v = VideoRx().Match(text);
        if (!v.Success) throw new AgentCutException("No video track in recording");
        var hasAudio = text.Contains(": Audio:", StringComparison.Ordinal);
        return new MediaInfo(dur, int.Parse(v.Groups[1].Value), int.Parse(v.Groups[2].Value), hasAudio);
    }

    /// <summary>Exact duration by decoding (for files whose container has no duration, e.g. live MKV).</summary>
    public static async Task<double> DecodedDurationAsync(string path)
    {
        var text = await RunAsync(["-i", path, "-map", "0:v:0", "-f", "null", "-"]);
        var m = TimeRx().Matches(text);
        if (m.Count == 0) return 0;
        var g = m[^1].Groups;
        return int.Parse(g[1].Value) * 3600 + int.Parse(g[2].Value) * 60 + double.Parse(g[3].Value, CultureInfo.InvariantCulture);
    }

    [GeneratedRegex(@"time=(\d+):(\d+):(\d+(?:\.\d+)?)")]
    private static partial Regex TimeRx();

    static string[]? _h264;

    /// <summary>Encoder arguments for an H.264 MP4: libx264 when the build has it, else Media Foundation, else MPEG-4.</summary>
    public static string[] H264Args(int width, int height, double fps, bool realtime)
    {
        if (_h264 == null)
        {
            string encoders = "";
            try
            {
                using var p = Process.Start(Start(["-encoders"], stdout: true))!;
                var err = p.StandardError.ReadToEndAsync();
                encoders = p.StandardOutput.ReadToEnd();
                p.WaitForExit();
                _ = err.Result;
            }
            catch { }
            _h264 = encoders.Contains(" libx264 ") ? ["libx264"] : encoders.Contains(" h264_mf ") ? ["h264_mf"] : ["mpeg4"];
        }
        var bitrate = ((long)(width * (double)height * fps * (realtime ? 0.2 : 0.12))).ToString(CultureInfo.InvariantCulture);
        var gop = ((int)Math.Round(fps * 2)).ToString(CultureInfo.InvariantCulture);
        return _h264[0] switch
        {
            "libx264" => realtime
                ? ["-c:v", "libx264", "-preset", "ultrafast", "-tune", "zerolatency", "-crf", "18", "-pix_fmt", "yuv420p", "-g", gop]
                : ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-profile:v", "high", "-pix_fmt", "yuv420p", "-g", gop],
            "h264_mf" => ["-c:v", "h264_mf", "-b:v", bitrate, "-pix_fmt", "nv12", "-g", gop],
            _ => ["-c:v", "mpeg4", "-q:v", "2", "-pix_fmt", "yuv420p", "-g", gop],
        };
    }

    public static string F(double v) => v.ToString("0.######", CultureInfo.InvariantCulture);

    /// <summary>Reads exactly buffer.Length bytes; false at end of stream.</summary>
    public static async Task<bool> ReadFrameAsync(Stream s, byte[] buffer, CancellationToken ct = default)
    {
        var off = 0;
        while (off < buffer.Length)
        {
            var n = await s.ReadAsync(buffer.AsMemory(off), ct);
            if (n == 0) return false;
            off += n;
        }
        return true;
    }
}
