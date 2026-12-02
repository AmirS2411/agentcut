using System.Text;
using System.Text.Json;

namespace AgentCut.Core;

/// <summary>User settings stored in &lt;support&gt;/settings.json.</summary>
public sealed class Settings
{
    public string RecordingsFolder { get; set; } = "";
    public bool WebContentOnly { get; set; } = true;
    /// <summary>0 = automatic (60 fps, 30 fps above 1440p).</summary>
    public int CaptureFps { get; set; }
    /// <summary>Check GitHub for a newer AgentCut for Windows once a day.</summary>
    public bool AutoCheckUpdates { get; set; } = true;
    public DateTime? LastUpdateCheck { get; set; }

    static readonly object Gate = new();
    static Settings? _current;

    public static Settings Current
    {
        get
        {
            lock (Gate)
            {
                if (_current != null) return _current;
                try
                {
                    var f = Path.Combine(ProjectStore.Support, "settings.json");
                    _current = File.Exists(f) ? JsonSerializer.Deserialize<Settings>(File.ReadAllText(f), Json.Files) : null;
                }
                catch { _current = null; }
                return _current ??= new Settings();
            }
        }
    }

    public void Save()
    {
        lock (Gate)
        {
            _current = this;
            ProjectStore.WriteAtomic(Path.Combine(ProjectStore.Support, "settings.json"), Json.Pretty(this, Json.Files));
        }
    }
}

public static class ProjectStore
{
    /// <summary>%UserProfile%\Videos\AgentCut (override with AGENTCUT_RECORDINGS).</summary>
    public static string DefaultRoot =>
        Environment.GetEnvironmentVariable("AGENTCUT_RECORDINGS") is { Length: > 0 } env
            ? env
            : Path.Combine(VideosFolder, "AgentCut");

    static string VideosFolder
    {
        get
        {
            var v = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
            return string.IsNullOrEmpty(v)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Videos")
                : v;
        }
    }

    /// <summary>Recordings folder: settings "recordingsFolder", else the default.</summary>
    public static string Root
    {
        get
        {
            var custom = Settings.Current.RecordingsFolder.Trim();
            var root = custom.Length > 0 ? Environment.ExpandEnvironmentVariables(custom) : DefaultRoot;
            Directory.CreateDirectory(root);
            return root;
        }
    }

    /// <summary>%AppData%\AgentCut (override with AGENTCUT_SUPPORT). Holds api-token, settings and Templates.</summary>
    public static string Support
    {
        get
        {
            var d = Environment.GetEnvironmentVariable("AGENTCUT_SUPPORT") is { Length: > 0 } env
                ? env
                : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "AgentCut");
            Directory.CreateDirectory(d);
            return d;
        }
    }

    /// <summary>A project id is a single folder name inside the recordings root: no separators, no "." or "..", not rooted.</summary>
    public static bool IsValidId(string? id) =>
        !string.IsNullOrEmpty(id) && id.Length <= 120 && !id.StartsWith('.') && !id.EndsWith(' ') && !id.EndsWith('.')
        && id.IndexOfAny(['/', '\\', ':', '\0']) < 0 && id.IndexOfAny(Path.GetInvalidFileNameChars()) < 0;

    public static string Dir(string id) => Path.Combine(Root, id);

    /// <summary>raw.mp4 on Windows. A raw.mov copied over from a Mac still works.</summary>
    public static string RawVideo(string id)
    {
        var mp4 = Path.Combine(Dir(id), "raw.mp4");
        var mov = Path.Combine(Dir(id), "raw.mov");
        return !File.Exists(mp4) && File.Exists(mov) ? mov : mp4;
    }

    public static string File_(string id, string name) => Path.Combine(Dir(id), name);

    public static void WriteAtomic(string path, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, text, new UTF8Encoding(false));
        File.Move(tmp, path, true);
    }

    public static void Save<T>(T value, string id, string name) => WriteAtomic(File_(id, name), Json.Pretty(value, Json.Files));

    public static T Load<T>(string id, string name) =>
        JsonSerializer.Deserialize<T>(File.ReadAllText(File_(id, name)), Json.Files)
        ?? throw new AgentCutException($"Could not read {name}");

    public static T? TryLoad<T>(string id, string name) where T : class
    {
        try { return Load<T>(id, name); } catch { return null; }
    }

    public static string NewId(string title)
    {
        var stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss");
        var sb = new StringBuilder();
        foreach (var c in title.ToLowerInvariant())
        {
            var ch = char.IsLetterOrDigit(c) ? c : '-';
            if (ch == '-' && sb.Length > 0 && sb[^1] == '-') continue;
            sb.Append(ch);
        }
        var slug = sb.ToString().Trim('-');
        var shortSlug = slug.Length > 40 ? slug[..40] : slug;
        return shortSlug.Length == 0 ? stamp : $"{stamp}-{shortSlug}";
    }

    public static List<ProjectMeta> List()
    {
        try
        {
            return Directory.EnumerateDirectories(Root)
                .Select(d => Path.Combine(d, "meta.json"))
                .Where(File.Exists)
                .Select(f =>
                {
                    try { return JsonSerializer.Deserialize<ProjectMeta>(File.ReadAllText(f), Json.Files); }
                    catch { return null; }
                })
                .Where(m => m != null)
                .Select(m => m!)
                .OrderByDescending(m => m.CreatedAt)
                .ToList();
        }
        catch { return []; }
    }
}
