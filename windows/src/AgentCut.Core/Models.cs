using System.Text.Json.Serialization;

namespace AgentCut.Core;

public sealed class AgentCutException(string message) : Exception(message);

/// <summary>Normalized point inside the captured area. Origin top-left, 0..1 on both axes.</summary>
public sealed class NPoint
{
    public double X { get; set; }
    public double Y { get; set; }
    public NPoint() { }
    public NPoint(double x, double y) { X = x; Y = y; }
    public static NPoint Clamped(double x, double y) => new(Math.Clamp(x, 0, 1), Math.Clamp(y, 0, 1));
}

[JsonConverter(typeof(JsonStringEnumConverter<EventKind>))]
public enum EventKind
{
    [JsonStringEnumMemberName("click")] Click,
    [JsonStringEnumMemberName("rightClick")] RightClick,
    [JsonStringEnumMemberName("key")] Key,
    [JsonStringEnumMemberName("shortcut")] Shortcut,
    [JsonStringEnumMemberName("scroll")] Scroll,
    [JsonStringEnumMemberName("marker")] Marker,
    [JsonStringEnumMemberName("zoom")] Zoom,
}

public sealed class InputEvent
{
    public double T { get; set; }
    public EventKind Kind { get; set; }
    public NPoint? Point { get; set; }
    public string? Label { get; set; }
    public double? Scale { get; set; }
    public double? Duration { get; set; }

    public InputEvent Shifted(double dt) => new() { T = T + dt, Kind = Kind, Point = Point, Label = Label, Scale = Scale, Duration = Duration };
}

public sealed class CursorSample
{
    public double T { get; set; }
    public NPoint P { get; set; } = new();
}

public sealed class EventLog
{
    public List<InputEvent> Events { get; set; } = [];
    public List<CursorSample> Cursor { get; set; } = [];
}

public sealed class Step
{
    public int Id { get; set; }
    public double T { get; set; }
    public string Title { get; set; } = "";
    public string? Detail { get; set; }
    public NPoint? Point { get; set; }
    public string? Screenshot { get; set; }
    /// <summary>auto | agent | user</summary>
    public string Origin { get; set; } = "auto";

    public Step Clone() => (Step)MemberwiseClone();
}

[JsonConverter(typeof(JsonStringEnumConverter<SourceKind>))]
public enum SourceKind
{
    [JsonStringEnumMemberName("display")] Display,
    [JsonStringEnumMemberName("window")] Window,
    [JsonStringEnumMemberName("app")] App,
    [JsonStringEnumMemberName("region")] Region,
    [JsonStringEnumMemberName("iphone")] Iphone,
}

public static class SourceKinds
{
    public static string Raw(this SourceKind k) => k switch
    {
        SourceKind.Display => "display", SourceKind.Window => "window", SourceKind.App => "app",
        SourceKind.Region => "region", _ => "iphone",
    };
    public static string Label(this SourceKind k) => k switch
    {
        SourceKind.Display => "Full Screen", SourceKind.Window => "Window", SourceKind.App => "App",
        SourceKind.Region => "Region", _ => "iPhone / iPad",
    };
    public static SourceKind? Parse(string? s) => s?.Trim().ToLowerInvariant() switch
    {
        "display" => SourceKind.Display, "window" => SourceKind.Window, "app" => SourceKind.App,
        "region" => SourceKind.Region, "iphone" => SourceKind.Iphone, _ => null,
    };
}

public sealed class SourceSpec
{
    public SourceKind Kind { get; set; } = SourceKind.Display;
    /// <summary>Display id, window id (or window/app name), process name, or device id.</summary>
    public string? Id { get; set; }
    /// <summary>Region in screen pixels [x, y, w, h], top-left origin.</summary>
    public double[]? Rect { get; set; }
}

public sealed class SourceInfo
{
    public SourceKind Kind { get; set; }
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Detail { get; set; } = "";
    public int Width { get; set; }
    public int Height { get; set; }
    public override string ToString() => Name;
}

[JsonConverter(typeof(JsonStringEnumConverter<RecordMode>))]
public enum RecordMode
{
    [JsonStringEnumMemberName("video")] Video,
    [JsonStringEnumMemberName("steps")] Steps,
    [JsonStringEnumMemberName("both")] Both,
}

public static class RecordModes
{
    public static string Raw(this RecordMode m) => m switch { RecordMode.Video => "video", RecordMode.Steps => "steps", _ => "both" };
    public static string Label(this RecordMode m) => m switch
    {
        RecordMode.Video => "Video", RecordMode.Steps => "Step-by-step guide", _ => "Video + guide",
    };
}

public sealed class ProjectMeta
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    [JsonConverter(typeof(IsoDateConverter))]
    public DateTime CreatedAt { get; set; }
    public SourceSpec Source { get; set; } = new();
    public string SourceDescription { get; set; } = "";
    public RecordMode Mode { get; set; } = RecordMode.Both;
    public string Template { get; set; } = "onboarding";
    public bool SystemAudio { get; set; }
    public bool Microphone { get; set; }
    public double Duration { get; set; }
    public double CaptureWidth { get; set; }
    public double CaptureHeight { get; set; }
    public bool IsMobile { get; set; }
    public List<string> Renders { get; set; } = [];
    public string? GuideMarkdown { get; set; }
    public string? GuideHTML { get; set; }
    /// <summary>Page URL when a browser was recorded (shown in the browser mockup's address bar).</summary>
    public string? Url { get; set; }
}

/// <summary>Rectangle in screen pixels, top-left origin.</summary>
public readonly record struct RectD(double X, double Y, double W, double H)
{
    public double MaxX => X + W;
    public double MaxY => Y + H;
    public double MidX => X + W / 2;
    public double MidY => Y + H / 2;
    public bool Contains(double px, double py) => px >= X && px < MaxX && py >= Y && py < MaxY;
}

public static class Clock
{
    /// <summary>Wall-clock seconds since the Unix epoch, high resolution. All live event times use this clock.</summary>
    public static double Now => (DateTime.UtcNow - DateTime.UnixEpoch).TotalSeconds;
}

public static class Fmt
{
    public static string Duration(double s)
    {
        var total = (int)Math.Round(s);
        return $"{total / 60}:{total % 60:00}";
    }

    public static double Round(double v, int places) => Math.Round(v, places, MidpointRounding.AwayFromZero);
}
