using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Text;
using LHT.Application.Features.Grocery;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Infrastructure.Grocery;

public sealed class GroceryFetchOptions
{
    public List<string> ApprovedHosts { get; set; } = [];
    public int TimeoutSeconds { get; set; } = 15;
    public int MaxBytes { get; set; } = 3 * 1024 * 1024;
    public string UserAgent { get; set; } = "LinTin-Grocery/1.0 (+personal price notebook; non-commercial)";
    public int MaxRedirects { get; set; } = 3;
    public bool RespectRobots { get; set; } = true;
    /// <summary>Danh sách cấm cấp máy chủ: luôn thắng mọi chính sách.</summary>
    public List<string> BlockedHosts { get; set; } = [];
    /// <summary>Chế độ SQL (worker): miền được cổng chính sách miền (GroceryHostGate) mở sau khi kiểm SQL. null → dùng ApprovedHosts (probe độc lập).</summary>
    public GroceryHostAllowList? AllowList { get; set; }
}

/// <summary>
/// Tải trang công khai có kiểm soát:
///  • chỉ https + hostname trong danh sách vận hành đã duyệt; chuyển hướng tự xử lý, ra ngoài danh sách → dừng;
///  • ConnectCallback phân giải DNS và từ chối địa chỉ loopback / nội bộ / link-local / multicast (kiểm cả đích kết nối thật);
///  • tôn trọng robots.txt (RFC 9309, nhóm khớp User-agent của mình hoặc *), không cookie, không phiên đăng nhập;
///  • timeout, giới hạn dung lượng SAU giải nén; ETag / Last-Modified → 304.
/// Robots không phải giấy phép: quyết định thu thập / hiển thị vẫn theo trạng thái nguồn do quản trị xác minh.
/// </summary>
public sealed class SafeGroceryFetcher(HttpClient http, GroceryFetchOptions options, TimeProvider clock) : IGroceryFetcher
{
    private readonly ConcurrentDictionary<string, (RobotsRules Rules, DateTimeOffset At)> _robots = new();

    public static SocketsHttpHandler CreateHandler() => new()
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        UseProxy = false,
        AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate | DecompressionMethods.Brotli,
        PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        ConnectTimeout = TimeSpan.FromSeconds(10),
        ConnectCallback = async (ctx, ct) =>
        {
            var addrs = await Dns.GetHostAddressesAsync(ctx.DnsEndPoint.Host, ct);
            var ok = addrs.Where(IsPublic).ToArray();
            if (ok.Length == 0) throw new HttpRequestException(Err.PrivateAddress);
            var socket = new Socket(SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            try
            {
                await socket.ConnectAsync(ok, ctx.DnsEndPoint.Port, ct);
                if (socket.RemoteEndPoint is IPEndPoint ep && !IsPublic(ep.Address)) throw new HttpRequestException(Err.PrivateAddress);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        },
    };

    /// <summary>Địa chỉ công cộng (không loopback, nội bộ RFC 1918, CGNAT, link-local, multicast, ULA, unspecified).</summary>
    public static bool IsPublic(IPAddress ip)
    {
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        if (IPAddress.IsLoopback(ip) || ip.Equals(IPAddress.Any) || ip.Equals(IPAddress.IPv6Any) || ip.Equals(IPAddress.None)) return false;
        if (ip.AddressFamily == AddressFamily.InterNetwork)
        {
            var b = ip.GetAddressBytes();
            return !(b[0] == 10 || b[0] == 127 || b[0] == 0 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168)
                || (b[0] == 169 && b[1] == 254) || (b[0] == 100 && b[1] >= 64 && b[1] <= 127) || b[0] >= 224 || (b[0] == 192 && b[1] == 0 && b[2] == 0)
                || (b[0] == 198 && (b[1] == 18 || b[1] == 19)));
        }
        if (ip.AddressFamily == AddressFamily.InterNetworkV6)
        {
            var b = ip.GetAddressBytes();
            return !(ip.IsIPv6LinkLocal || ip.IsIPv6SiteLocal || ip.IsIPv6Multicast || (b[0] & 0xFE) == 0xFC);
        }
        return false;
    }

    public bool HostAllowed(Uri url) => url.Scheme == "https" && url.IsDefaultPort
        && !options.BlockedHosts.Contains(url.Host, StringComparer.OrdinalIgnoreCase)
        && (options.AllowList is { } al ? al.Contains(url.Host) : options.ApprovedHosts.Contains(url.Host, StringComparer.OrdinalIgnoreCase));

    public async Task<FetchResult> FetchAsync(Uri url, string? etag, string? lastModified, CancellationToken ct)
    {
        if (!HostAllowed(url)) return FetchResult.Error(FetchStatus.Failed, Err.HostNotAllowed);


        var current = url;
        for (var hop = 0; hop <= options.MaxRedirects; hop++)
        {
            if (options.RespectRobots && await RobotsErrorAsync(current, ct) is { } error)
                return FetchResult.Error(FetchStatus.Failed, error);
            using var req = new HttpRequestMessage(HttpMethod.Get, current);
            req.Headers.UserAgent.ParseAdd(options.UserAgent);
            req.Headers.Accept.ParseAdd("text/html,application/xhtml+xml");
            req.Headers.AcceptLanguage.ParseAdd("vi-VN,vi;q=0.9");
            if (hop == 0 && etag is not null) req.Headers.TryAddWithoutValidation("If-None-Match", etag);
            if (hop == 0 && lastModified is not null) req.Headers.TryAddWithoutValidation("If-Modified-Since", lastModified);
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(options.TimeoutSeconds));
            HttpResponseMessage resp;
            try { resp = await http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, cts.Token); }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return FetchResult.Error(FetchStatus.Transient, Err.Timeout); }
            catch (HttpRequestException ex) when (ex.Message.Contains(Err.PrivateAddress) || ex.InnerException?.Message.Contains(Err.PrivateAddress) == true)
            { return FetchResult.Error(FetchStatus.Failed, Err.PrivateAddress); }
            catch (HttpRequestException) { return FetchResult.Error(FetchStatus.Transient, Err.Network); }

            using (resp)
            {
                var code = (int)resp.StatusCode;
                if (code is >= 300 and < 400 && code != 304)
                {
                    if (resp.Headers.Location is not { } loc) return FetchResult.Error(FetchStatus.Failed, Err.Http, code);
                    var next = loc.IsAbsoluteUri ? loc : new Uri(current, loc);
                    if (!HostAllowed(next) || next.Host != url.Host) return FetchResult.Error(FetchStatus.Failed, Err.RedirectOut, code);
                    current = next;
                    continue;
                }
                if (code == 304) return new FetchResult(FetchStatus.NotModified, 304, null, etag, lastModified, null, null);
                if (code == 429) return FetchResult.Error(FetchStatus.RateLimited, Err.RateLimited, 429, RetryAfter(resp));
                if (code is 401 or 403) return FetchResult.Error(FetchStatus.Blocked, Err.Blocked, code);
                if (code is 404 or 410) return FetchResult.Error(FetchStatus.NotFound, Err.NotFound, code);
                if (code >= 500 || code == 408) return FetchResult.Error(FetchStatus.Transient, Err.Transient, code, RetryAfter(resp));
                if (code != 200) return FetchResult.Error(FetchStatus.Failed, Err.Http, code);
                if (resp.Content.Headers.ContentLength is { } len && len > options.MaxBytes) return FetchResult.Error(FetchStatus.Failed, Err.TooLarge, code);
                string body;
                try { body = await ReadLimitedAsync(resp.Content, options.MaxBytes, cts.Token); }
                catch (InvalidDataException) { return FetchResult.Error(FetchStatus.Failed, Err.TooLarge, code); }
                catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return FetchResult.Error(FetchStatus.Transient, Err.Timeout, code); }
                return new FetchResult(FetchStatus.Ok, code, body, resp.Headers.ETag?.ToString(), resp.Content.Headers.LastModified?.ToString("R"), null, null);
            }
        }
        return FetchResult.Error(FetchStatus.Failed, Err.RedirectOut);
    }

    /// <summary>
    /// Tải MỘT ảnh: cùng kiểm soát như trang (https, miền đã mở qua cổng chính sách, robots, chặn địa chỉ nội bộ, không cookie, timeout);
    /// chuyển hướng chỉ sang miền cũng đã được phép; Content-Type phải là image/*; giới hạn dung lượng cả khai báo lẫn thực đọc.
    /// Định dạng thật + kích thước giải mã do bộ xử lý ảnh kiểm tiếp.
    /// </summary>
    public async Task<ImageFetchResult> FetchImageAsync(Uri url, int maxBytes, CancellationToken ct)
    {
        if (!HostAllowed(url)) return ImageFetchResult.Error(FetchStatus.Failed, Err.HostNotAllowed);
        var current = url;
        for (var hop = 0; hop <= options.MaxRedirects; hop++)
        {
            if (options.RespectRobots && await RobotsErrorAsync(current, ct) is { } error) return ImageFetchResult.Error(FetchStatus.Failed, error);
            using var req = new HttpRequestMessage(HttpMethod.Get, current);
            req.Headers.UserAgent.ParseAdd(options.UserAgent);
            req.Headers.Accept.ParseAdd("image/webp,image/png,image/jpeg,image/gif;q=0.8");
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(options.TimeoutSeconds));
            HttpResponseMessage resp;
            try { resp = await http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, cts.Token); }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return ImageFetchResult.Error(FetchStatus.Transient, Err.Timeout); }
            catch (HttpRequestException ex) when (ex.Message.Contains(Err.PrivateAddress) || ex.InnerException?.Message.Contains(Err.PrivateAddress) == true)
            { return ImageFetchResult.Error(FetchStatus.Failed, Err.PrivateAddress); }
            catch (HttpRequestException) { return ImageFetchResult.Error(FetchStatus.Transient, Err.Network); }
            using (resp)
            {
                var code = (int)resp.StatusCode;
                if (code is >= 300 and < 400)
                {
                    if (resp.Headers.Location is not { } loc) return ImageFetchResult.Error(FetchStatus.Failed, Err.Http);
                    var next = loc.IsAbsoluteUri ? loc : new Uri(current, loc);
                    if (!HostAllowed(next)) return ImageFetchResult.Error(FetchStatus.Failed, Err.RedirectOut);
                    current = next;
                    continue;
                }
                if (code == 429) return ImageFetchResult.Error(FetchStatus.RateLimited, Err.RateLimited);
                if (code is 401 or 403) return ImageFetchResult.Error(FetchStatus.Blocked, Err.Blocked);
                if (code is 404 or 410) return ImageFetchResult.Error(FetchStatus.NotFound, Err.NotFound);
                if (code != 200) return ImageFetchResult.Error(code >= 500 ? FetchStatus.Transient : FetchStatus.Failed, Err.Http);
                var type = resp.Content.Headers.ContentType?.MediaType;
                if (type is not null && !type.StartsWith("image/", StringComparison.OrdinalIgnoreCase)) return ImageFetchResult.Error(FetchStatus.Failed, GroceryImages.Err.NotImage);
                if (type is "image/svg+xml") return ImageFetchResult.Error(FetchStatus.Failed, GroceryImages.Err.BadFormat); // SVG có thể chứa mã → không nhận
                if (resp.Content.Headers.ContentLength is { } len && len > maxBytes) return ImageFetchResult.Error(FetchStatus.Failed, GroceryImages.Err.TooLarge);
                try
                {
                    await using var st = await resp.Content.ReadAsStreamAsync(cts.Token);
                    using var ms = new MemoryStream();
                    var buf = new byte[81920];
                    int n;
                    while ((n = await st.ReadAsync(buf, cts.Token)) > 0)
                    {
                        if (ms.Length + n > maxBytes) return ImageFetchResult.Error(FetchStatus.Failed, GroceryImages.Err.TooLarge);
                        ms.Write(buf, 0, n);
                    }
                    return new ImageFetchResult(FetchStatus.Ok, ms.ToArray(), type, null);
                }
                catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return ImageFetchResult.Error(FetchStatus.Transient, Err.Timeout); }
            }
        }
        return ImageFetchResult.Error(FetchStatus.Failed, Err.RedirectOut);
    }

    private TimeSpan? RetryAfter(HttpResponseMessage resp)
    {
        var ra = resp.Headers.RetryAfter;
        if (ra?.Delta is { } d) return d;
        if (ra?.Date is { } at) return at - clock.GetUtcNow();
        return null;
    }

    private static async Task<string> ReadLimitedAsync(HttpContent content, int max, CancellationToken ct)
    {
        await using var s = await content.ReadAsStreamAsync(ct);
        using var ms = new MemoryStream();
        var buf = new byte[81920];
        int n;
        while ((n = await s.ReadAsync(buf, ct)) > 0)
        {
            if (ms.Length + n > max) throw new InvalidDataException();
            ms.Write(buf, 0, n);
        }
        var charset = content.Headers.ContentType?.CharSet;
        Encoding enc;
        try { enc = string.IsNullOrEmpty(charset) ? Encoding.UTF8 : Encoding.GetEncoding(charset.Trim('"')); }
        catch (ArgumentException) { enc = Encoding.UTF8; }
        return enc.GetString(ms.GetBuffer(), 0, (int)ms.Length);
    }

    private async Task<string?> RobotsErrorAsync(Uri url, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        if (!_robots.TryGetValue(url.Host, out var cached) || now - cached.At > TimeSpan.FromHours(24))
        {
            var rules = RobotsRules.AllowAll;
            try
            {
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                cts.CancelAfter(TimeSpan.FromSeconds(options.TimeoutSeconds));
                using var req = new HttpRequestMessage(HttpMethod.Get, new Uri($"https://{url.Host}/robots.txt"));
                req.Headers.UserAgent.ParseAdd(options.UserAgent);
                using var resp = await http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, cts.Token);
                var code = (int)resp.StatusCode;
                // Chỉ 404/410 xác nhận không có tệp. Lỗi mạng không lưu thành lệnh cấm 24 giờ.
                if (code == 200) rules = RobotsRules.Parse(await ReadLimitedAsync(resp.Content, 500_000, cts.Token), "LinTin-Grocery");
                else if (code is not (404 or 410)) return Err.RobotsUnavailable;
            }
            catch (Exception ex) when ((ex is HttpRequestException or OperationCanceledException or InvalidDataException) && !ct.IsCancellationRequested)
            {
                return Err.RobotsUnavailable;
            }
            cached = (rules, now);
            _robots[url.Host] = cached;
        }
        return cached.Rules.IsAllowed(url.PathAndQuery) ? null : Err.RobotsDisallow;
    }
}

/// <summary>Bộ đọc robots.txt tối giản theo RFC 9309: nhóm User-agent khớp nhất, Allow / Disallow với * và $, quy tắc dài nhất thắng, Allow thắng khi hoà.</summary>
public sealed class RobotsRules
{
    private readonly List<(bool Allow, string Pattern)> _rules;
    private RobotsRules(List<(bool, string)> rules) => _rules = rules;
    public static readonly RobotsRules AllowAll = new([]);
    public static readonly RobotsRules DisallowAll = new([(false, "/")]);

    public static RobotsRules Parse(string text, string product)
    {
        var groups = new List<(List<string> Agents, List<(bool, string)> Rules)>();
        List<string>? agents = null;
        List<(bool, string)>? rules = null;
        var lastWasAgent = false;
        foreach (var raw in text.Split('\n'))
        {
            var line = raw.Split('#')[0].Trim();
            var colon = line.IndexOf(':');
            if (colon <= 0) continue;
            var key = line[..colon].Trim().ToLowerInvariant();
            var val = line[(colon + 1)..].Trim();
            if (key == "user-agent")
            {
                if (!lastWasAgent) { agents = []; rules = []; groups.Add((agents, rules)); }
                agents!.Add(val.ToLowerInvariant());
                lastWasAgent = true;
            }
            else if (key is "allow" or "disallow")
            {
                lastWasAgent = false;
                if (rules is null || val.Length == 0) continue;
                rules.Add((key == "allow", val));
            }
            else lastWasAgent = false;
        }
        var p = product.ToLowerInvariant();
        var mine = groups.Where(g => g.Agents.Any(a => a != "*" && p.StartsWith(a, StringComparison.Ordinal))).SelectMany(g => g.Rules).ToList();
        if (mine.Count == 0 && !groups.Any(g => g.Agents.Any(a => a != "*" && p.StartsWith(a, StringComparison.Ordinal))))
            mine = groups.Where(g => g.Agents.Contains("*")).SelectMany(g => g.Rules).ToList();
        return new RobotsRules(mine);
    }

    public bool IsAllowed(string pathAndQuery)
    {
        if (pathAndQuery == "/robots.txt") return true;
        (bool Allow, int Len)? best = null;
        foreach (var (allow, pattern) in _rules)
        {
            if (!Matches(pattern, pathAndQuery)) continue;
            var len = pattern.Length;
            if (best is null || len > best.Value.Len || (len == best.Value.Len && allow)) best = (allow, len);
        }
        return best?.Allow ?? true;
    }

    private static bool Matches(string pattern, string path)
    {
        var anchored = pattern.EndsWith('$');
        var pat = anchored ? pattern[..^1] : pattern;
        var parts = pat.Split('*');
        var pos = 0;
        for (var i = 0; i < parts.Length; i++)
        {
            var part = parts[i];
            if (i == 0)
            {
                if (!path.StartsWith(part, StringComparison.Ordinal)) return false;
                pos = part.Length;
                continue;
            }
            var idx = path.IndexOf(part, pos, StringComparison.Ordinal);
            if (idx < 0) return false;
            pos = idx + part.Length;
        }
        if (!anchored) return true;
        if (parts.Length > 1 && parts[^1].Length > 0) return path.EndsWith(parts[^1], StringComparison.Ordinal);
        return pos == path.Length || (parts.Length > 1 && parts[^1].Length == 0);
    }
}
