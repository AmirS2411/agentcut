using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace AgentCut.Core;

[JsonConverter(typeof(JsonStringEnumConverter<MockupKind>))]
public enum MockupKind
{
    [JsonStringEnumMemberName("none")] None,
    [JsonStringEnumMemberName("window")] Window,
    [JsonStringEnumMemberName("browser")] Browser,
    [JsonStringEnumMemberName("laptop")] Laptop,
    [JsonStringEnumMemberName("iphone")] Iphone,
    [JsonStringEnumMemberName("ipad")] Ipad,
}

public static class MockupKinds
{
    public static readonly MockupKind[] All = Enum.GetValues<MockupKind>();
    public static string Raw(this MockupKind m) => m.ToString().ToLowerInvariant();
    public static string Label(this MockupKind m) => m switch
    {
        MockupKind.None => "No frame", MockupKind.Window => "Desktop window", MockupKind.Browser => "Browser",
        MockupKind.Laptop => "Laptop", MockupKind.Iphone => "Phone", _ => "Tablet",
    };
    public static MockupKind? Parse(string? s) =>
        All.Cast<MockupKind?>().FirstOrDefault(m => m!.Value.Raw() == s?.Trim().ToLowerInvariant());
}

[JsonConverter(typeof(AspectRatioConverter))]
public enum AspectRatio { Landscape, Portrait, Square, Classic, Source }

public static class AspectRatios
{
    public static readonly AspectRatio[] All = Enum.GetValues<AspectRatio>();
    public static string Raw(this AspectRatio a) => a switch
    {
        AspectRatio.Landscape => "16:9", AspectRatio.Portrait => "9:16", AspectRatio.Square => "1:1",
        AspectRatio.Classic => "4:3", _ => "source",
    };
    /// <summary>Accepts aliases (landscape, vertical, reel, square...). Unknown values mean source size.</summary>
    public static AspectRatio Parse(string? s) => s?.Trim().ToLowerInvariant() switch
    {
        "16:9" or "landscape" or "horizontal" or "wide" => AspectRatio.Landscape,
        "9:16" or "portrait" or "vertical" or "story" or "reel" => AspectRatio.Portrait,
        "1:1" or "square" => AspectRatio.Square,
        "4:3" or "classic" => AspectRatio.Classic,
        _ => AspectRatio.Source,
    };
}

public sealed class AspectRatioConverter : JsonConverter<AspectRatio>
{
    public override AspectRatio Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        AspectRatios.Parse(reader.GetString());
    public override void Write(Utf8JsonWriter writer, AspectRatio value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.Raw());
}

public sealed class Template
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string UseCase { get; set; } = "";
    public string Summary { get; set; } = "";
    public AspectRatio Aspect { get; set; }
    public MockupKind Mockup { get; set; }
    public List<string> Background { get; set; } = [];
    public double BackgroundAngle { get; set; }
    /// <summary>Fraction of min(canvas w, h).</summary>
    public double Padding { get; set; }
    /// <summary>Pixels at 1080p.</summary>
    public double CornerRadius { get; set; }
    public bool Shadow { get; set; }
    /// <summary>Aspect-fill content (crop) instead of fit.</summary>
    public bool Fill { get; set; }
    public bool AutoZoom { get; set; }
    public double ZoomScale { get; set; }
    public bool FollowCursor { get; set; }
    public bool ClickEffects { get; set; }
    public bool Captions { get; set; }
    public bool StepNumbers { get; set; }
    public bool KeystrokeOverlay { get; set; }
    public bool IntroCard { get; set; }
    public string Accent { get; set; } = "#FFFFFF";
    public bool ExportGuide { get; set; }
    public double Fps { get; set; }

    public override string ToString() => Name;
}

public static class TemplateLibrary
{
    static Template T(string id, string name, string useCase, string summary, AspectRatio aspect, MockupKind mockup,
        string[] bg, double angle, double padding, double radius, bool shadow, bool fill, bool autoZoom, double zoom,
        bool follow, bool clicks, bool captions, bool numbers, bool keys, bool intro, string accent, bool guide, double fps) => new()
    {
        Id = id, Name = name, UseCase = useCase, Summary = summary, Aspect = aspect, Mockup = mockup,
        Background = [.. bg], BackgroundAngle = angle, Padding = padding, CornerRadius = radius, Shadow = shadow,
        Fill = fill, AutoZoom = autoZoom, ZoomScale = zoom, FollowCursor = follow, ClickEffects = clicks,
        Captions = captions, StepNumbers = numbers, KeystrokeOverlay = keys, IntroCard = intro, Accent = accent,
        ExportGuide = guide, Fps = fps,
    };

    public static readonly IReadOnlyList<Template> BuiltIn =
    [
        T("onboarding", "Onboarding", "Onboarding",
          "Welcome flows and first-run walkthroughs. Browser frame, numbered captions, intro card.",
          AspectRatio.Landscape, MockupKind.Browser, ["#4F7CFF", "#7B5CFF"], 135, 0.07, 14, true, false, true, 1.55,
          true, true, true, true, false, true, "#FFD24D", true, 60),
        T("training", "Training", "Training",
          "Internal training and SOPs. Desktop window frame, captions, shortcut overlay.",
          AspectRatio.Landscape, MockupKind.Window, ["#0F172A", "#1E3A5F"], 160, 0.06, 12, true, false, true, 1.7,
          true, true, true, true, true, true, "#38BDF8", true, 60),
        T("troubleshooting", "Troubleshooting", "Troubleshooting",
          "Support fixes and how-to-resolve videos. Tight zoom, shortcut overlay, guide export.",
          AspectRatio.Landscape, MockupKind.None, ["#1F2937", "#111827"], 180, 0.04, 10, true, false, true, 1.85,
          true, true, true, true, true, false, "#F97316", true, 60),
        T("feature-demo", "Feature Demo", "Marketing",
          "Product launches and feature highlights. Vibrant gradient, smooth zoom, no captions.",
          AspectRatio.Landscape, MockupKind.Browser, ["#FF7A59", "#FF3D7F", "#7B2FF7"], 120, 0.08, 16, true, false, true, 1.6,
          true, true, false, false, false, true, "#FFFFFF", false, 60),
        T("laptop-showcase", "Laptop Showcase", "Marketing",
          "Desktop app or website inside a laptop frame on a soft background.",
          AspectRatio.Landscape, MockupKind.Laptop, ["#F5F7FA", "#DDE3EC"], 180, 0.07, 4, true, false, true, 1.6,
          true, true, false, false, false, false, "#2563EB", false, 60),
        T("bug-report", "Bug Report", "QA / Bug report",
          "Raw, unzoomed capture at source size with clicks, keys and a step log for engineers.",
          AspectRatio.Source, MockupKind.None, ["#111111"], 0, 0, 0, false, false, false, 1.0,
          false, true, true, true, true, false, "#EF4444", true, 30),
        T("mobile-app", "Mobile App", "Mobile",
          "Vertical phone frame for app walkthroughs (Simulator window or a connected iPhone).",
          AspectRatio.Portrait, MockupKind.Iphone, ["#E0EAFC", "#CFDEF3"], 180, 0.07, 0, true, true, true, 1.5,
          true, true, true, true, false, false, "#2563EB", true, 60),
        T("mobile-showcase", "Mobile Showcase", "Mobile",
          "Phone frame centered on a wide gradient for websites, decks and YouTube.",
          AspectRatio.Landscape, MockupKind.Iphone, ["#141E30", "#243B55"], 135, 0.06, 0, true, true, true, 1.4,
          true, true, true, true, false, true, "#60A5FA", false, 60),
        T("social-vertical", "Social Vertical", "Social",
          "Turns a desktop recording into a 9:16 reel that pans and zooms with the cursor.",
          AspectRatio.Portrait, MockupKind.None, ["#000000"], 0, 0, 0, false, true, true, 1.5,
          true, true, true, false, false, true, "#FACC15", false, 60),
        T("square-tutorial", "Square Tutorial", "Social",
          "1:1 tutorial for LinkedIn and feeds with captions.",
          AspectRatio.Square, MockupKind.Window, ["#0EA5E9", "#6366F1"], 135, 0.06, 12, true, false, true, 1.6,
          true, true, true, true, false, true, "#FDE047", false, 60),
    ];

    public static string CustomFolder
    {
        get
        {
            var d = Path.Combine(ProjectStore.Support, "Templates");
            Directory.CreateDirectory(d);
            return d;
        }
    }

    /// <summary>
    /// Built-ins plus custom JSON templates from the support folder and &lt;recordings folder&gt;/Templates.
    /// A custom file may set "base" to a built-in id and override only the fields it needs.
    /// </summary>
    public static List<Template> All()
    {
        var output = BuiltIn.ToList();
        var folders = new[] { CustomFolder, Path.Combine(ProjectStore.Root, "Templates") };
        var files = folders.Where(Directory.Exists)
            .SelectMany(f => Directory.EnumerateFiles(f, "*.json"))
            .OrderBy(f => f, StringComparer.OrdinalIgnoreCase);
        foreach (var file in files)
        {
            try
            {
                if (JsonNode.Parse(File.ReadAllText(file)) is not JsonObject overrides) continue;
                var baseId = overrides["base"]?.GetValue<string>() ?? "onboarding";
                var baseTpl = BuiltIn.FirstOrDefault(t => t.Id == baseId) ?? BuiltIn[0];
                if (Json.Node(baseTpl, Json.Files) is not JsonObject dict) continue;
                foreach (var (k, v) in overrides)
                {
                    if (k == "base") continue;
                    dict[k] = v?.DeepClone();
                }
                if (overrides["id"] is null) dict["id"] = Path.GetFileNameWithoutExtension(file);
                var tpl = dict.Deserialize<Template>(Json.Files);
                if (tpl is null || string.IsNullOrWhiteSpace(tpl.Id)) continue;
                output.RemoveAll(t => t.Id == tpl.Id);
                output.Add(tpl);
            }
            catch
            {
                // Ignore broken custom templates, like the macOS app.
            }
        }
        return output;
    }
}
