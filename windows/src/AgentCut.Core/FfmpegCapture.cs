using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace AgentCut.Core;

/// <summary>An audio track recorded next to the video (system loopback or microphone) as a WAV file.</summary>
public interface IAudioRecorder
{
    string WavPath { get; }
    /// <summary>Clock.Now of the first sample, once known.</summary>
    double? StartedAt { get; }
    void Stop();
}

/// <summary>
/// Records video with ffmpeg (any input device: gdigrab on Windows, lavfi in tests) into video.mkv, timestamps
/// frames with the wall clock so input events line up, then muxes video + audio tracks into raw.mp4 on stop.
/// </summary>
public sealed class FfmpegCapture : ICapture
{
    readonly List<string> _inputArgs;
    readonly string _dir;
    readonly double _fps;
    readonly List<IAudioRecorder> _audio;
    Process? _proc;
    readonly StringBuilder _log = new();
    readonly TaskCompletionSource _running = new(TaskCreationOptions.RunContinuationsAsynchronously);
    double? _parsedStart;
    double _launchedAt;

    public RectD CaptureRect { get; }
    public int PixelWidth { get; }
    public int PixelHeight { get; }
    public string Description { get; init; } = "";
    public bool IsMobile { get; init; }
    public string? PageUrl { get; init; }
    public double StartedAt => _parsedStart ?? _launchedAt;

    string VideoPath => Path.Combine(_dir, "video.mkv");
    string RawPath => Path.Combine(_dir, "raw.mp4");
    public string LogPath => Path.Combine(_dir, "capture.log");

    public FfmpegCapture(IEnumerable<string> inputArgs, RectD rect, int pixelWidth, int pixelHeight, double fps, string dir, IEnumerable<IAudioRecorder>? audio = null)
    {
        _inputArgs = inputArgs.ToList();
        CaptureRect = rect;
        PixelWidth = pixelWidth;
        PixelHeight = pixelHeight;
        _fps = fps;
        _dir = dir;
        _audio = audio?.ToList() ?? [];
    }

    public async Task StartAsync()
    {
        Directory.CreateDirectory(_dir);
        File.Delete(VideoPath);
        var args = new List<string> { "-loglevel", "info", "-thread_queue_size", "1024", "-use_wallclock_as_timestamps", "1" };
        args.AddRange(_inputArgs);
        args.AddRange(["-map", "0:v:0", "-fps_mode", "passthrough"]);
        args.AddRange(Media.H264Args(PixelWidth, PixelHeight, _fps, realtime: true));
        args.Add(VideoPath);
        _launchedAt = Clock.Now;
        _proc = Process.Start(Media.Start(args, stdin: true)) ?? throw new AgentCutException("Could not start ffmpeg");
        _proc.ErrorDataReceived += (_, e) =>
        {
            if (e.Data == null) return;
            lock (_log)
            {
                if (_log.Length < 200_000) _log.AppendLine(e.Data);
                if (_parsedStart == null && e.Data.Contains("start:", StringComparison.Ordinal) && e.Data.Contains("Duration", StringComparison.Ordinal))
                {
                    var m = Regex.Match(e.Data, @"start:\s*(-?\d+(?:\.\d+)?)");
                    if (m.Success && double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var st) && st > 1e9)
                        _parsedStart = st; // wall-clock seconds of the first frame
                }
            }
            if (e.Data.StartsWith("frame=", StringComparison.Ordinal) || e.Data.Contains("Press [q]", StringComparison.Ordinal))
                _running.TrySetResult();
        };
        _proc.EnableRaisingEvents = true;
        _proc.Exited += (_, _) => _running.TrySetResult();
        _proc.BeginErrorReadLine();

        var started = await Task.WhenAny(_running.Task, Task.Delay(TimeSpan.FromSeconds(15)));
        if (_proc.HasExited || started != _running.Task)
        {
            try { if (!_proc.HasExited) _proc.Kill(); } catch { }
            foreach (var a in _audio) try { a.Stop(); } catch { }
            string tail;
            lock (_log) tail = Media.Tail(_log.ToString());
            SaveLog();
            throw new AgentCutException("Screen capture failed to start: " + tail);
        }
    }

    void SaveLog()
    {
        try { lock (_log) File.WriteAllText(LogPath, _log.ToString()); } catch { }
    }

    public async Task StopAsync()
    {
        var p = _proc ?? throw new AgentCutException("Capture not started");
        try
        {
            if (!p.HasExited)
            {
                await p.StandardInput.WriteAsync("q");
                await p.StandardInput.FlushAsync();
                p.StandardInput.Close();
            }
        }
        catch { }
        using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20)))
        {
            try { await p.WaitForExitAsync(cts.Token); }
            catch (OperationCanceledException) { try { p.Kill(); } catch { } }
        }
        foreach (var a in _audio) try { a.Stop(); } catch { }
        SaveLog();
        if (!File.Exists(VideoPath) || new FileInfo(VideoPath).Length < 1024)
        {
            string tail;
            lock (_log) tail = Media.Tail(_log.ToString());
            throw new AgentCutException("Screen capture produced no video: " + tail);
        }

        var t0 = StartedAt;
        var tracks = _audio.Where(a => a.StartedAt != null && File.Exists(a.WavPath) && new FileInfo(a.WavPath).Length > 1024).ToList();
        var args = new List<string> { "-i", VideoPath };
        foreach (var a in tracks) args.AddRange(["-i", a.WavPath]);
        args.AddRange(["-map", "0:v:0", "-c:v", "copy"]);
        if (tracks.Count > 0)
        {
            var f = new StringBuilder();
            for (var i = 0; i < tracks.Count; i++)
            {
                var offset = tracks[i].StartedAt!.Value - t0;
                f.Append(offset >= 0
                    ? $"[{i + 1}:a]adelay=delays={(int)Math.Round(offset * 1000)}:all=1[a{i}];"
                    : $"[{i + 1}:a]atrim=start={Media.F(-offset)},asetpts=PTS-STARTPTS[a{i}];");
            }
            for (var i = 0; i < tracks.Count; i++) f.Append($"[a{i}]");
            f.Append(tracks.Count > 1 ? $"amix=inputs={tracks.Count}:normalize=0:duration=longest[aout]" : "anull[aout]");
            args.AddRange(["-filter_complex", f.ToString(), "-map", "[aout]", "-c:a", "aac", "-b:a", "192k", "-shortest"]);
        }
        args.AddRange(["-movflags", "+faststart", RawPath]);
        await Media.RunAsync(args);
        try
        {
            File.Delete(VideoPath);
            foreach (var a in _audio) File.Delete(a.WavPath);
            if (Environment.GetEnvironmentVariable("AGENTCUT_KEEP_LOGS") != "1") File.Delete(LogPath);
        }
        catch { }
    }
}
