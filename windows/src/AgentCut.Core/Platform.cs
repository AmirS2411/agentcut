namespace AgentCut.Core;

/// <summary>A running capture of one source (video + optional audio) into the project folder.</summary>
public interface ICapture
{
    /// <summary>Captured area in screen pixels (top-left origin). Normalized coordinates are relative to it.</summary>
    RectD CaptureRect { get; }
    int PixelWidth { get; }
    int PixelHeight { get; }
    string Description { get; }
    bool IsMobile { get; }
    string? PageUrl { get; }
    /// <summary>Clock.Now of the first video frame (refined after stop when the platform knows better).</summary>
    double StartedAt { get; }
    /// <summary>Stops capture and finalizes raw.mp4 (video + mixed audio).</summary>
    Task StopAsync();
}

/// <summary>OS-specific capture, input hooks and shell integration. Everything else lives in the core.</summary>
public interface IPlatform
{
    string OsName { get; }
    Task<List<SourceInfo>> ListSourcesAsync();
    Task<ICapture> StartCaptureAsync(SourceSpec spec, string projectDir, bool systemAudio, bool microphone);
    /// <summary>Starts global input hooks feeding the recorder. Dispose to stop.</summary>
    IDisposable StartInput(InputRecorder recorder);
    /// <summary>Title for a manual step at the current cursor position ("Click the “Save” button").</summary>
    string DescribeAtCursor(out double gx, out double gy);
    Dictionary<string, bool> Permissions { get; }
    void RequestPermissions();
    void Open(string path);
}
