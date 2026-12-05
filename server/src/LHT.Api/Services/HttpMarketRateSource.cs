using System.Globalization;
using System.Text.Json;
using System.Xml.Linq;
using LHT.Application.Features.ExchangeRates;

namespace LHT.Api.Services;

/// <summary>
/// Lấy tỷ giá thị trường quy ra VND:
/// 1. Vietcombank (bảng tỷ giá chính thức, ~20 ngoại tệ) — dùng giá CHUYỂN KHOẢN, thiếu thì lấy trung bình mua/bán;
/// 2. open.er-api.com (miễn phí, ~160 loại tiền, cập nhật mỗi ngày) cho mã Vietcombank không niêm yết.
/// Có bộ nhớ đệm (Vietcombank yêu cầu tối đa 1 lần / 5 phút) — một nguồn lỗi thì vẫn dùng nguồn còn lại.
/// </summary>
public sealed class HttpMarketRateSource(HttpClient http, ILogger<HttpMarketRateSource> logger) : IMarketRateSource
{
    public const string VcbUrl = "https://portal.vietcombank.com.vn/Usercontrols/TVPortal.TyGia/pXML.aspx";
    public const string ErApiUrl = "https://open.er-api.com/v6/latest/VND";

    private static readonly SemaphoreSlim Gate = new(1, 1);
    private static (DateTimeOffset At, Dictionary<string, decimal> Rates)? _vcb, _er;

    public async Task<IReadOnlyDictionary<string, VndQuote>> GetVndQuotesAsync(IReadOnlyCollection<string> codes, CancellationToken ct)
    {
        var result = new Dictionary<string, VndQuote>(StringComparer.OrdinalIgnoreCase);
        await Gate.WaitAsync(ct);
        try
        {
            var vcb = await CachedAsync(() => _vcb, v => _vcb = v, TimeSpan.FromMinutes(10), FetchVcbAsync, "Vietcombank", ct);
            foreach (var c in codes)
                if (vcb.TryGetValue(c, out var v)) result[c] = new(v, "Vietcombank");

            var rest = codes.Where(c => !result.ContainsKey(c)).ToList();
            if (rest.Count > 0)
            {
                var er = await CachedAsync(() => _er, v => _er = v, TimeSpan.FromHours(6), FetchErApiAsync, "open.er-api.com", ct);
                foreach (var c in rest)
                    if (er.TryGetValue(c, out var v)) result[c] = new(v, "open.er-api.com");
            }
        }
        finally
        {
            Gate.Release();
        }
        return result;
    }

    private async Task<Dictionary<string, decimal>> CachedAsync(
        Func<(DateTimeOffset At, Dictionary<string, decimal> Rates)?> get,
        Action<(DateTimeOffset, Dictionary<string, decimal>)> set,
        TimeSpan ttl,
        Func<CancellationToken, Task<Dictionary<string, decimal>>> fetch,
        string name,
        CancellationToken ct)
    {
        var cached = get();
        if (cached is { } c && DateTimeOffset.UtcNow - c.At < ttl) return c.Rates;
        try
        {
            var rates = await fetch(ct);
            if (rates.Count > 0) set((DateTimeOffset.UtcNow, rates));
            return rates.Count > 0 ? rates : cached?.Rates ?? [];
        }
        catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested)
        {
            logger.LogWarning(ex, "Không lấy được tỷ giá từ {Source}", name);
            return cached?.Rates ?? []; // dùng tạm bản cũ nếu có
        }
    }

    private async Task<Dictionary<string, decimal>> FetchVcbAsync(CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, VcbUrl);
        req.Headers.UserAgent.ParseAdd("Mozilla/5.0 (compatible; LinTin/1.0)");
        using var res = await http.SendAsync(req, ct);
        res.EnsureSuccessStatusCode();
        return ParseVcb(await res.Content.ReadAsStringAsync(ct));
    }

    /// <summary>Đọc XML Vietcombank: &lt;Exrate CurrencyCode="USD" Buy="25,1" Transfer="25,2" Sell="25,5"/&gt;.</summary>
    public static Dictionary<string, decimal> ParseVcb(string xml)
    {
        var map = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
        var doc = XDocument.Parse(xml);
        foreach (var e in doc.Descendants("Exrate"))
        {
            var code = e.Attribute("CurrencyCode")?.Value.Trim().ToUpperInvariant();
            if (string.IsNullOrEmpty(code)) continue;
            var transfer = Num(e.Attribute("Transfer")?.Value);
            var buy = Num(e.Attribute("Buy")?.Value);
            var sell = Num(e.Attribute("Sell")?.Value);
            var v = transfer ?? (buy is not null && sell is not null ? (buy + sell) / 2 : sell ?? buy);
            if (v is > 0) map[code] = v.Value;
        }
        return map;
    }

    private static decimal? Num(string? s)
    {
        if (string.IsNullOrWhiteSpace(s)) return null;
        s = s.Trim().Replace(",", "");
        return decimal.TryParse(s, NumberStyles.Number, CultureInfo.InvariantCulture, out var v) && v > 0 ? v : null;
    }

    private async Task<Dictionary<string, decimal>> FetchErApiAsync(CancellationToken ct)
    {
        using var res = await http.GetAsync(ErApiUrl, ct);
        res.EnsureSuccessStatusCode();
        return ParseErApi(await res.Content.ReadAsStringAsync(ct));
    }

    /// <summary>open.er-api.com với gốc VND: rates[X] = số X đổi được từ 1 VND → 1 X = 1 / rates[X] VND.</summary>
    public static Dictionary<string, decimal> ParseErApi(string json)
    {
        var map = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.GetProperty("result").GetString() != "success") return map;
        foreach (var p in doc.RootElement.GetProperty("rates").EnumerateObject())
        {
            if (p.Value.TryGetDecimal(out var perVnd) && perVnd > 0)
                map[p.Name.ToUpperInvariant()] = Math.Round(1m / perVnd, 10);
        }
        return map;
    }
}
