using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using LHT.Application.Features.MarketPrices;

namespace LHT.Api.Services;

/// <summary>Một dòng bảng tỷ giá Vietcombank (thiếu cột nào thì null — không tự điền từ cột khác).</summary>
public sealed record VcbRow(string Code, string Name, decimal? BuyCash, decimal? BuyTransfer, decimal? Sell);

/// <summary>Ảnh chụp bảng Vietcombank. Thẻ DateTime trong XML là giờ TẠO TRANG (đổi mỗi lần gọi) nên không dùng làm giờ công bố.</summary>
public sealed record VcbSnapshot(IReadOnlyList<VcbRow> Rows, DateTimeOffset FetchedAt);

/// <summary>ExchangeRate-API: VND cho 1 đơn vị mỗi mã, kèm giờ nguồn cập nhật.</summary>
public sealed record ErSnapshot(IReadOnlyDictionary<string, decimal> VndPerUnit, DateTimeOffset? PublishedAt, long? Revision, DateTimeOffset FetchedAt);

/// <summary>
/// Lấy bảng tỷ giá từ hai nguồn CỐ ĐỊNH (không nhận URL từ client) — dùng chung cho job tỷ giá hạch toán và tiện ích Thị trường,
/// nên một lần gọi nguồn phục vụ cả hai, không gọi trùng.
/// - Vietcombank: tối đa 1 lần / 10 phút (nguồn yêu cầu ≥ 5 phút).
/// - ExchangeRate-API (open.er-api.com, gốc USD để đủ chữ số thập phân): đệm 6 giờ, nguồn cập nhật mỗi ngày.
/// An toàn: chỉ HTTPS tới đúng 2 địa chỉ, giới hạn 2 MB, cấm DTD trong XML, đọc Retry-After khi bị 429; lỗi chỉ mang mã ngắn.
/// </summary>
public sealed class FxFeedClient(HttpClient http, TimeProvider clock)
{
    public const string VcbUrl = "https://portal.vietcombank.com.vn/Usercontrols/TVPortal.TyGia/pXML.aspx";
    public const string ErApiUrl = "https://open.er-api.com/v6/latest/USD";
    public const int MaxBytes = 2 * 1024 * 1024;
    public static readonly TimeSpan VcbTtl = TimeSpan.FromMinutes(5), ErTtl = TimeSpan.FromHours(6);

    private static readonly SemaphoreSlim VcbGate = new(1, 1), ErGate = new(1, 1);
    private static VcbSnapshot? _vcb;
    private static ErSnapshot? _er;

    /// <summary>Bản lấy thành công gần nhất (có thể đã cũ) — chỉ để hiển thị/cảnh báo, người dùng phải tự kiểm tra tuổi.</summary>
    public static VcbSnapshot? LastVcb => _vcb;
    public static ErSnapshot? LastEr => _er;

    public async Task<VcbSnapshot> GetVcbAsync(CancellationToken ct)
    {
        if (_vcb is { } c && clock.GetUtcNow() - c.FetchedAt < VcbTtl) return c;
        await VcbGate.WaitAsync(ct);
        try
        {
            if (_vcb is { } c2 && clock.GetUtcNow() - c2.FetchedAt < VcbTtl) return c2; // yêu cầu khác vừa lấy xong
            var body = await GetAsync(VcbUrl, ct);
            var rows = ParseVcb(body);
            if (rows.Count == 0) throw new MarketSourceException("EMPTY");
            return _vcb = new VcbSnapshot(rows, clock.GetUtcNow());
        }
        finally
        {
            VcbGate.Release();
        }
    }

    public async Task<ErSnapshot> GetErAsync(CancellationToken ct)
    {
        if (_er is { } c && clock.GetUtcNow() - c.FetchedAt < ErTtl) return c;
        await ErGate.WaitAsync(ct);
        try
        {
            if (_er is { } c2 && clock.GetUtcNow() - c2.FetchedAt < ErTtl) return c2;
            var body = await GetAsync(ErApiUrl, ct);
            var snap = ParseErApi(body, clock.GetUtcNow());
            if (snap.VndPerUnit.Count == 0) throw new MarketSourceException("EMPTY");
            return _er = snap;
        }
        finally
        {
            ErGate.Release();
        }
    }

    private Task<string> GetAsync(string url, CancellationToken ct) => FetchTextAsync(http, clock, url, ct);

    /// <summary>GET một địa chỉ cố định: chặn chuyển hướng (ở HttpClient), giới hạn 2 MB, 429 → Retry-After; lỗi chỉ mang mã ngắn.</summary>
    public static async Task<string> FetchTextAsync(HttpClient http, TimeProvider clock, string url, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.UserAgent.ParseAdd("Mozilla/5.0 (compatible; LinTin/1.0)");
        req.Headers.Accept.ParseAdd("application/json, text/xml, text/html;q=0.9, */*;q=0.8"); // header chuẩn của mọi HTTP client
        using var res = await http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
        if (res.StatusCode == HttpStatusCode.TooManyRequests)
        {
            var ra = res.Headers.RetryAfter;
            TimeSpan? wait = ra?.Delta ?? (ra?.Date is { } d ? d - clock.GetUtcNow() : null);
            throw new MarketSourceException("HTTP_429", wait is { } w && w > TimeSpan.Zero ? (w > TimeSpan.FromHours(24) ? TimeSpan.FromHours(24) : w) : TimeSpan.FromMinutes(30));
        }
        if (!res.IsSuccessStatusCode) throw new MarketSourceException($"HTTP_{(int)res.StatusCode}");
        if (res.Content.Headers.ContentLength > MaxBytes) throw new MarketSourceException("TOO_LARGE");
        await using var stream = await res.Content.ReadAsStreamAsync(ct);
        return await ReadLimitedAsync(stream, MaxBytes, ct);
    }

    public static async Task<string> ReadLimitedAsync(Stream stream, int maxBytes, CancellationToken ct)
    {
        using var ms = new MemoryStream();
        var buf = new byte[16 * 1024];
        int n;
        while ((n = await stream.ReadAsync(buf, ct)) > 0)
        {
            if (ms.Length + n > maxBytes) throw new MarketSourceException("TOO_LARGE");
            ms.Write(buf, 0, n);
        }
        return Encoding.UTF8.GetString(ms.GetBuffer(), 0, (int)ms.Length);
    }

    /// <summary>Đọc XML Vietcombank: &lt;Exrate CurrencyCode="USD" CurrencyName="US DOLLAR" Buy="25,870.00" Transfer="25,900.00" Sell="26,280.00"/&gt;. "-" = không niêm yết.</summary>
    public static List<VcbRow> ParseVcb(string xml)
    {
        var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = MaxBytes };
        using var reader = XmlReader.Create(new StringReader(xml), settings);
        var doc = XDocument.Load(reader);
        var list = new List<VcbRow>();
        foreach (var e in doc.Descendants("Exrate"))
        {
            var code = e.Attribute("CurrencyCode")?.Value.Trim().ToUpperInvariant();
            if (string.IsNullOrEmpty(code)) continue;
            var name = e.Attribute("CurrencyName")?.Value.Trim() ?? code;
            var row = new VcbRow(code, name, Num(e.Attribute("Buy")?.Value), Num(e.Attribute("Transfer")?.Value), Num(e.Attribute("Sell")?.Value));
            if (row.BuyCash is null && row.BuyTransfer is null && row.Sell is null) continue;
            list.Add(row);
        }
        return list;
    }

    private static decimal? Num(string? s)
    {
        if (string.IsNullOrWhiteSpace(s)) return null;
        s = s.Trim().Replace(",", "");
        return decimal.TryParse(s, NumberStyles.Number, CultureInfo.InvariantCulture, out var v) && v > 0 ? v : null;
    }

    /// <summary>
    /// open.er-api.com gốc USD: rates[X] = số X đổi được từ 1 USD → 1 X = rates[VND] / rates[X] VND.
    /// (Gốc VND chỉ trả ~2 chữ số có nghĩa, vd AUD 5.8e-5 → lệch ~2%; gốc USD đủ chính xác.)
    /// </summary>
    public static ErSnapshot ParseErApi(string json, DateTimeOffset fetchedAt)
    {
        var map = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        if (!root.TryGetProperty("result", out var result) || result.GetString() != "success") throw new MarketSourceException("SOURCE_ERROR");
        long? unix = root.TryGetProperty("time_last_update_unix", out var t) && t.TryGetInt64(out var u) ? u : null;
        var rates = root.GetProperty("rates");
        if (!rates.TryGetProperty("VND", out var vndEl) || !vndEl.TryGetDecimal(out var vndPerUsd) || vndPerUsd <= 0) throw new MarketSourceException("SCHEMA");
        foreach (var p in rates.EnumerateObject())
        {
            if (p.Name.Equals("VND", StringComparison.OrdinalIgnoreCase)) continue;
            if (p.Value.ValueKind == JsonValueKind.Number && p.Value.TryGetDecimal(out var perUsd) && perUsd > 0)
                map[p.Name.ToUpperInvariant()] = Math.Round(vndPerUsd / perUsd, 10);
        }
        return new ErSnapshot(map, unix is null ? null : DateTimeOffset.FromUnixTimeSeconds(unix.Value), unix, fetchedAt);
    }

    /// <summary>Chỉ dùng trong test.</summary>
    public static void ResetCacheForTests()
    {
        _vcb = null;
        _er = null;
    }
}

/// <summary>Thị trường — Vietcombank: giữ đúng 3 loại giá mua tiền mặt / mua chuyển khoản / bán.</summary>
public sealed class VcbMarketProvider(FxFeedClient feed) : IMarketQuoteProvider
{
    public string SourceKey => "vcb";
    public string Kind => MarketKinds.Fx;
    public string DisplayName => "Vietcombank";
    public string? SourceUrl => "https://www.vietcombank.com.vn/vi-VN/KHCN/Cong-cu-Tien-ich/Ty-gia";
    public string? Attribution => "Tỷ giá tham khảo do Vietcombank công bố";
    public bool IsReference => false;
    public IReadOnlyList<string> Sides { get; } = [MarketSides.BuyCash, MarketSides.BuyTransfer, MarketSides.Sell];

    public async Task<MarketBatch> FetchAsync(CancellationToken ct)
    {
        var s = await feed.GetVcbAsync(ct);
        return new MarketBatch(ToRows(s.Rows), null, null, s.FetchedAt);
    }

    public static List<MarketRow> ToRows(IEnumerable<VcbRow> rows)
    {
        var list = new List<MarketRow>();
        foreach (var r in rows)
        {
            if (r.BuyCash is { } b) list.Add(new(r.Code, MarketSides.BuyCash, b, r.Name));
            if (r.BuyTransfer is { } t) list.Add(new(r.Code, MarketSides.BuyTransfer, t, r.Name));
            if (r.Sell is { } s) list.Add(new(r.Code, MarketSides.Sell, s, r.Name));
        }
        return list;
    }
}

/// <summary>Thị trường — ExchangeRate-API: tỷ giá THAM CHIẾU (không phải giá giao dịch ngân hàng), bắt buộc ghi công nguồn.</summary>
public sealed class ErApiMarketProvider(FxFeedClient feed) : IMarketQuoteProvider
{
    public string SourceKey => "erapi";
    public string Kind => MarketKinds.Fx;
    public string DisplayName => "ExchangeRate-API (tham chiếu)";
    public string? SourceUrl => "https://www.exchangerate-api.com";
    public string? Attribution => "Rates By Exchange Rate API";
    public bool IsReference => true;
    public IReadOnlyList<string> Sides { get; } = [MarketSides.Reference];

    public async Task<MarketBatch> FetchAsync(CancellationToken ct)
    {
        var s = await feed.GetErAsync(ct);
        var rows = s.VndPerUnit.Select(kv => new MarketRow(kv.Key, MarketSides.Reference, kv.Value)).ToList();
        return new MarketBatch(rows, s.PublishedAt, s.Revision?.ToString(CultureInfo.InvariantCulture), s.FetchedAt);
    }
}
