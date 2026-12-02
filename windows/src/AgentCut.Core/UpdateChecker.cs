using System.Text.Json;

namespace AgentCut.Core;

public sealed record AppRelease(string Version, string PageUrl, string? DownloadUrl);

/// <summary>
/// "Check for updates": asks GitHub for the newest AgentCut for Windows release (tag windows-vX.Y.Z)
/// and offers its installer. Only a plain request to api.github.com is made; nothing installs by itself.
/// </summary>
public static class UpdateChecker
{
    public const string ReleasesApi = "https://api.github.com/repos/AmirS2411/agentcut/releases?per_page=30";
    public const string ReleasesPage = "https://github.com/AmirS2411/agentcut/releases";
    public const string TagPrefix = "windows-v";
    public static readonly TimeSpan Interval = TimeSpan.FromHours(24);

    static readonly HttpClient Http = CreateClient();

    static HttpClient CreateClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("AgentCut-UpdateCheck");
        c.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        return c;
    }

    /// <summary>"0.1.2", "windows-v0.1.2" or "0.1.2-dev.7" → [0,1,2]; null when not X.Y.Z.</summary>
    public static int[]? Parse(string? s)
    {
        if (string.IsNullOrEmpty(s)) return null;
        if (s.StartsWith(TagPrefix, StringComparison.Ordinal)) s = s[TagPrefix.Length..];
        else if (s.StartsWith('v')) s = s[1..];
        var dash = s.IndexOfAny(['-', '+']);
        if (dash >= 0) s = s[..dash];
        var parts = s.Split('.');
        if (parts.Length != 3) return null;
        var n = new int[3];
        for (var i = 0; i < 3; i++)
            if (!int.TryParse(parts[i], System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out n[i])) return null;
        return n;
    }

    public static bool IsNewer(string candidate, string current)
    {
        if (Parse(candidate) is not { } a || Parse(current) is not { } b) return false;
        for (var i = 0; i < 3; i++)
            if (a[i] != b[i]) return a[i] > b[i];
        return false;
    }

    /// <summary>Only https://github.com links are ever opened.</summary>
    public static string? SafeUrl(string? s) =>
        Uri.TryCreate(s, UriKind.Absolute, out var u) && u.Scheme == "https" && u.Host == "github.com" ? u.ToString() : null;

    /// <summary>Picks the newest windows-vX.Y.Z release (prereleases count: Windows ships as preview) from the API JSON.</summary>
    public static AppRelease? Pick(string json)
    {
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return null;
        AppRelease? best = null;
        foreach (var r in doc.RootElement.EnumerateArray())
        {
            if (r.TryGetProperty("draft", out var d) && d.ValueKind == JsonValueKind.True) continue;
            var tag = r.TryGetProperty("tag_name", out var t) ? t.GetString() : null;
            if (tag == null || !tag.StartsWith(TagPrefix, StringComparison.Ordinal) || Parse(tag) == null) continue;
            var page = SafeUrl(r.TryGetProperty("html_url", out var h) ? h.GetString() : null);
            if (page == null) continue;
            var version = tag[TagPrefix.Length..];
            if (best != null && !IsNewer(version, best.Version)) continue;
            string? download = null;
            if (r.TryGetProperty("assets", out var assets) && assets.ValueKind == JsonValueKind.Array)
                foreach (var a in assets.EnumerateArray())
                {
                    var name = a.TryGetProperty("name", out var nm) ? nm.GetString() ?? "" : "";
                    if (name.StartsWith("AgentCut-Setup-", StringComparison.Ordinal) && name.EndsWith(".exe", StringComparison.Ordinal))
                    {
                        download = SafeUrl(a.TryGetProperty("browser_download_url", out var u) ? u.GetString() : null);
                        break;
                    }
                }
            best = new AppRelease(version, page, download);
        }
        return best;
    }

    public static async Task<AppRelease?> FetchLatestAsync(CancellationToken ct = default)
    {
        using var resp = await Http.GetAsync(ReleasesApi, ct);
        if (!resp.IsSuccessStatusCode)
            throw new AgentCutException($"GitHub answered {(int)resp.StatusCode}. Try again later.");
        return Pick(await resp.Content.ReadAsStringAsync(ct));
    }

    public static bool IsDue(Settings s) =>
        s.AutoCheckUpdates && (s.LastUpdateCheck is not { } last || DateTime.UtcNow - last >= Interval);
}
