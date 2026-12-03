using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;

namespace AgentCut.Core;

/// <summary>Random token in &lt;support&gt;/api-token. Defends the localhost API against browser CSRF.</summary>
public static class ApiToken
{
    public static string FilePath => Path.Combine(ProjectStore.Support, "api-token");

    static string? _value;
    public static string Value
    {
        get
        {
            if (_value != null) return _value;
            try
            {
                if (File.Exists(FilePath) && File.ReadAllText(FilePath).Trim() is { Length: > 0 } s) return _value = s;
            }
            catch { }
            var t = Guid.NewGuid().ToString("N");
            File.WriteAllText(FilePath, t);
            if (!OperatingSystem.IsWindows())
            {
                try { File.SetUnixFileMode(FilePath, UnixFileMode.UserRead | UnixFileMode.UserWrite); } catch { }
            }
            return _value = t;
        }
    }

    /// Constant-time comparison so response timing does not leak how much of a guessed token matched.
    public static bool Matches(string? candidate)
    {
        if (candidate == null) return false;
        return System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(
            System.Text.Encoding.UTF8.GetBytes(candidate), System.Text.Encoding.UTF8.GetBytes(Value));
    }
}

public sealed class HttpRequest
{
    public string Method = "GET";
    public string Path = "/";
    public Dictionary<string, string> Query = [];
    public Dictionary<string, string> Headers = new(StringComparer.OrdinalIgnoreCase);
    public byte[] Body = [];

    /// <summary>Parses a complete HTTP/1.1 request. Null when more bytes are needed.</summary>
    public static HttpRequest? Parse(byte[] data, int length)
    {
        var end = -1;
        for (var i = 0; i + 3 < length; i++)
            if (data[i] == '\r' && data[i + 1] == '\n' && data[i + 2] == '\r' && data[i + 3] == '\n') { end = i; break; }
        if (end < 0) return null;
        var head = Encoding.UTF8.GetString(data, 0, end);
        var lines = head.Split("\r\n");
        var first = lines[0].Split(' ');
        if (first.Length < 2) return null;
        var req = new HttpRequest { Method = first[0].ToUpperInvariant() };
        foreach (var l in lines.Skip(1))
        {
            var i = l.IndexOf(':');
            if (i > 0) req.Headers[l[..i].Trim()] = l[(i + 1)..].Trim();
        }
        var len = int.TryParse(req.Headers.GetValueOrDefault("content-length"), out var n) ? n : 0;
        if (len < 0 || len > 10_000_000) throw new FormatException("Invalid Content-Length");
        var bodyStart = end + 4;
        if (length - bodyStart < len) return null;
        req.Body = data[bodyStart..(bodyStart + len)];
        var target = first[1];
        var q = target.IndexOf('?');
        if (q >= 0)
        {
            foreach (var pair in target[(q + 1)..].Split('&', StringSplitOptions.RemoveEmptyEntries))
            {
                var kv = pair.Split('=', 2);
                req.Query[Uri.UnescapeDataString(kv[0])] = kv.Length > 1 ? Uri.UnescapeDataString(kv[1].Replace('+', ' ')) : "";
            }
            target = target[..q];
        }
        req.Path = Uri.UnescapeDataString(target);
        return req;
    }
}

public sealed class HttpResponse(int status, string body)
{
    public int Status { get; } = status;
    public string Body { get; } = body;

    public static HttpResponse Json(JsonNode? node, int status = 200) => new(status, Core.Json.Pretty(node));

    public byte[] Bytes()
    {
        var reason = Status switch
        {
            200 => "OK", 400 => "Bad Request", 401 => "Unauthorized", 404 => "Not Found", 409 => "Conflict",
            500 => "Internal Server Error", _ => "OK",
        };
        var body = Encoding.UTF8.GetBytes(Body);
        var head = Encoding.ASCII.GetBytes(
            $"HTTP/1.1 {Status} {reason}\r\nContent-Type: application/json\r\nContent-Length: {body.Length}\r\nConnection: close\r\n\r\n");
        return [.. head, .. body];
    }
}

/// <summary>Local control API on 127.0.0.1:7878 (AGENTCUT_PORT overrides). Loopback only, no CORS.</summary>
public sealed class ControlServer
{
    public static int Port => int.TryParse(Environment.GetEnvironmentVariable("AGENTCUT_PORT"), out var p) ? p : 7878;

    TcpListener? _listener;
    readonly ApiRouter _router;

    public ControlServer(ApiRouter router) => _router = router;

    public bool Start()
    {
        _ = ApiToken.Value;
        try
        {
            _listener = new TcpListener(IPAddress.Loopback, Port);
            _listener.Server.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, false);
            _listener.Start();
        }
        catch (SocketException)
        {
            return false;
        }
        _ = AcceptLoop(_listener);
        return true;
    }

    public void Stop()
    {
        try { _listener?.Stop(); } catch { }
    }

    async Task AcceptLoop(TcpListener l)
    {
        while (true)
        {
            TcpClient client;
            try { client = await l.AcceptTcpClientAsync(); }
            catch { return; }
            _ = Task.Run(() => Handle(client));
        }
    }

    async Task Handle(TcpClient client)
    {
        using (client)
        {
            try
            {
                if (client.Client.RemoteEndPoint is not IPEndPoint ep || !IPAddress.IsLoopback(ep.Address)) return;
                var stream = client.GetStream();
                var buf = new byte[64 * 1024];
                var len = 0;
                HttpRequest? req = null;
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(30));
                while (req == null)
                {
                    if (len == buf.Length)
                    {
                        if (buf.Length >= 10_000_000) return;
                        Array.Resize(ref buf, buf.Length * 2);
                    }
                    var n = await stream.ReadAsync(buf.AsMemory(len), cts.Token);
                    if (n == 0) return;
                    len += n;
                    req = HttpRequest.Parse(buf, len);
                }
                HttpResponse resp;
                try { resp = await _router.HandleAsync(req); }
                catch (Exception e) { resp = HttpResponse.Json(new JsonObject { ["error"] = e.Message }, 500); }
                await stream.WriteAsync(resp.Bytes());
            }
            catch
            {
                // Client went away.
            }
        }
    }
}
