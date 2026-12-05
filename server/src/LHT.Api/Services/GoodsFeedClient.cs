using System.Globalization;
using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;
using LHT.Application.Features.MarketPrices;

namespace LHT.Api.Services;

/// <summary>
/// Lấy bảng giá vàng / xăng dầu từ trang CÔNG KHAI, địa chỉ CỐ ĐỊNH (không nhận URL từ client), đã kiểm tra robots.txt:
/// - SJC: sjc.com.vn/GoldPrice/Services/PriceService.ashx — chính trang bảng giá của SJC dùng; robots.txt "Allow: /GoldPrice/",
///   Content-Signal cho phép dùng tham chiếu (use=reference). Không vượt chặn: nếu nguồn bật trang thử thách → báo lỗi, giữ giá cũ.
/// - Bảo Tín Minh Châu: bảng giá vàng trên trang chủ btmc.vn (HTML máy chủ trả sẵn, không có Cloudflare); robots.txt cho phép "/".
///   Có cả giá vàng miếng SJC → dùng khi máy chủ bị Cloudflare của SJC chặn.
/// - Saigon Petro: dải "Giá bán lẻ xăng, dầu" trên trang chủ saigonpetro.com.vn (HTML do máy chủ trả sẵn); robots.txt không cấm.
/// Gọi tối đa 1 lần / IntervalMinutes (mặc định 30 phút) mỗi nguồn, cùng cơ chế lùi khi lỗi / 429 như nguồn tỷ giá.
/// </summary>
public sealed partial class GoodsFeedClient(HttpClient http, TimeProvider clock)
{
    public const string SjcUrl = "https://sjc.com.vn/GoldPrice/Services/PriceService.ashx";
    public const string SaigonPetroUrl = "https://saigonpetro.com.vn/";
    public const string BtmcUrl = "https://btmc.vn/";
    private static readonly TimeZoneInfo Vn = FindVn();

    public Task<string> GetAsync(string url, CancellationToken ct) => FxFeedClient.FetchTextAsync(http, clock, url, ct);

    public DateTimeOffset Now => clock.GetUtcNow();

    private static TimeZoneInfo FindVn()
    {
        foreach (var id in new[] { "Asia/Ho_Chi_Minh", "SE Asia Standard Time" })
            try { return TimeZoneInfo.FindSystemTimeZoneById(id); } catch (TimeZoneNotFoundException) { }
        return TimeZoneInfo.CreateCustomTimeZone("VN", TimeSpan.FromHours(7), "VN", "VN");
    }

    /// <summary>
    /// JSON SJC: { success, latestDate: "13:50 05/12/2026", data: [{ TypeName, BranchName, BuyValue, SellValue }] } — giá VND / lượng.
    /// </summary>
    public static (List<GoodsRawRow> Rows, DateTimeOffset? PublishedAt) ParseSjc(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        if (!root.TryGetProperty("success", out var ok) || ok.ValueKind != JsonValueKind.True) throw new MarketSourceException("SOURCE_ERROR");
        if (!root.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array) throw new MarketSourceException("SCHEMA");
        DateTimeOffset? published = null;
        if (root.TryGetProperty("latestDate", out var ld) && ld.ValueKind == JsonValueKind.String
            && DateTime.TryParseExact(ld.GetString()?.Trim(), ["HH:mm dd/MM/yyyy", "H:mm dd/MM/yyyy"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var local))
            published = new DateTimeOffset(local, Vn.GetUtcOffset(local));
        var rows = new List<GoodsRawRow>();
        foreach (var e in data.EnumerateArray())
        {
            var name = Str(e, "TypeName");
            if (string.IsNullOrWhiteSpace(name)) continue;
            var branch = Str(e, "BranchName");
            if (Dec(e, "BuyValue") is { } b) rows.Add(new(name, branch, MarketSides.Buy, b));
            if (Dec(e, "SellValue") is { } s) rows.Add(new(name, branch, MarketSides.Sell, s));
        }
        return (rows, published);

        static string? Str(JsonElement e, string p) => e.TryGetProperty(p, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()?.Trim() : null;
        static decimal? Dec(JsonElement e, string p) => e.TryGetProperty(p, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDecimal(out var d) && d > 0 ? Math.Round(d, 0) : null;
    }

    [GeneratedRegex("""<a[^>]*href="/ban-le-xang-dau"[^>]*>\s*<span>(?<name>[^<]{1,120})</span>\s*<span>(?<price>[0-9.,\s]{1,20})(?:đ|&#273;|VNĐ|vnđ)?\s*</span>""", RegexOptions.IgnoreCase)]
    private static partial Regex SaigonPetroItem();

    /// <summary>Trang chủ Saigon Petro: &lt;a class="item" href="/ban-le-xang-dau"&gt;&lt;span&gt;Xăng E5 RON 92 mức 2&lt;/span&gt;&lt;span&gt;17.840 đ&lt;/span&gt;&lt;/a&gt; — VND / lít, vùng 1.</summary>
    public static List<GoodsRawRow> ParseSaigonPetro(string html)
    {
        var rows = new List<GoodsRawRow>();
        foreach (Match m in SaigonPetroItem().Matches(html))
        {
            var name = WebUtility.HtmlDecode(m.Groups["name"].Value).Trim();
            var digits = new string(m.Groups["price"].Value.Where(char.IsDigit).ToArray());
            if (name.Length == 0 || digits.Length is 0 or > 9 || !decimal.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var v) || v <= 0) continue;
            rows.Add(new(name, null, MarketSides.Retail, v));
        }
        return rows;
    }

    [GeneratedRegex("""<table[^>]*class="bd_price_home"[^>]*>(?<t>.*?)</table>""", RegexOptions.IgnoreCase | RegexOptions.Singleline)]
    private static partial Regex BtmcTable();

    [GeneratedRegex("""<tr[^>]*>(?<r>.*?)</tr>""", RegexOptions.IgnoreCase | RegexOptions.Singleline)]
    private static partial Regex HtmlRow();

    [GeneratedRegex("""<td[^>]*>(?<c>.*?)</td>""", RegexOptions.IgnoreCase | RegexOptions.Singleline)]
    private static partial Regex HtmlCell();

    [GeneratedRegex("""Cập nhật lúc\s*(?<d>\d{1,2}/\d{1,2}/\d{4}\s+\d{1,2}:\d{2})""", RegexOptions.IgnoreCase)]
    private static partial Regex BtmcUpdated();

    private static string CellText(string html)
        => Regex.Replace(WebUtility.HtmlDecode(Regex.Replace(html, "<[^>]+>", " ")), @"\s+", " ").Trim();

    /// <summary>
    /// Trang chủ Bảo Tín Minh Châu, bảng "bd_price_home" (vàng): mỗi dòng [logo] | tên | hàm lượng | mua | bán; "ĐVT 1 = 1.000 VNĐ", giá theo CHỈ.
    /// Tên thô = "tên hàm lượng" (vd "VÀNG MIẾNG SJC 999.9") vì cùng tên có thể có nhiều hàm lượng. Ô "Liên hệ" = không niêm yết.
    /// </summary>
    public static (List<GoodsRawRow> Rows, DateTimeOffset? PublishedAt) ParseBtmc(string html)
    {
        var rows = new List<GoodsRawRow>();
        var table = BtmcTable().Match(html);
        if (!table.Success) return (rows, null);
        foreach (Match tr in HtmlRow().Matches(table.Groups["t"].Value))
        {
            var cells = HtmlCell().Matches(tr.Groups["r"].Value).Select(c => CellText(c.Groups["c"].Value)).Where(c => c.Length > 0).ToList();
            if (cells.Count < 4) continue;
            var purity = cells[^3].Split(' ')[0];
            var name = cells[^4].EndsWith(" " + purity, StringComparison.Ordinal) ? cells[^4] : $"{cells[^4]} {purity}"; // tên đã kèm hàm lượng thì không ghép lặp
            if (Price(cells[^2]) is { } b) rows.Add(new(name, null, MarketSides.Buy, b));
            if (Price(cells[^1]) is { } s) rows.Add(new(name, null, MarketSides.Sell, s));
        }
        DateTimeOffset? published = null;
        if (BtmcUpdated().Match(html) is { Success: true } m
            && DateTime.TryParseExact(Regex.Replace(m.Groups["d"].Value, @"\s+", " "), ["dd/MM/yyyy HH:mm", "d/M/yyyy H:mm"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var local))
            published = new DateTimeOffset(local, Vn.GetUtcOffset(local));
        return (rows, published);

        // "13320" (nghìn đồng) → 13.320.000 VND / chỉ; chữ ("Liên hệ") → không niêm yết
        static decimal? Price(string s)
            => s.Length is > 0 and <= 12 && s.All(c => char.IsDigit(c) || c is '.' or ',') && decimal.TryParse(s.Replace(",", ""), NumberStyles.Number, CultureInfo.InvariantCulture, out var v) && v > 0
                ? v * 1000m
                : null;
    }
}

/// <summary>Vàng — Bảo Tín Minh Châu (tự động, trang chủ btmc.vn). Giá theo chỉ; chỉ lưu sản phẩm có trong Gold.Products.</summary>
public sealed class BtmcMarketProvider(GoodsFeedClient feed, MarketConfig config) : IMarketQuoteProvider
{
    public string SourceKey => "btmc";
    public string Kind => MarketKinds.Gold;
    public string DisplayName => "Bảo Tín Minh Châu";
    public string? SourceUrl => "https://btmc.vn";
    public string? Attribution => "Giá vàng do Bảo Tín Minh Châu công bố tại btmc.vn";
    public bool IsReference => false;
    public IReadOnlyList<string> Sides { get; } = ManualMarketSources.GoldSides;

    public async Task<MarketBatch> FetchAsync(CancellationToken ct)
    {
        var (raws, published) = GoodsFeedClient.ParseBtmc(await feed.GetAsync(GoodsFeedClient.BtmcUrl, ct));
        if (raws.Count == 0) throw new MarketSourceException("SCHEMA"); // trang đổi giao diện → báo lỗi, giữ giá cũ
        var rows = GoodsCatalog.Map(SourceKey, raws, config.Current.Gold);
        if (rows.Count == 0) throw new MarketSourceException("NO_MATCH");
        return new MarketBatch(rows, published, null, feed.Now);
    }
}

/// <summary>Vàng — SJC (tự động). Chỉ lưu các sản phẩm / chi nhánh có trong danh mục cấu hình Gold.Products.</summary>
public sealed class SjcMarketProvider(GoodsFeedClient feed, MarketConfig config) : IMarketQuoteProvider
{
    public string SourceKey => "sjc";
    public string Kind => MarketKinds.Gold;
    public string DisplayName => "SJC";
    public string? SourceUrl => "https://sjc.com.vn/gia-vang-online";
    public string? Attribution => "Giá vàng do Công ty Vàng bạc Đá quý Sài Gòn (SJC) công bố tại sjc.com.vn";
    public bool IsReference => false;
    public IReadOnlyList<string> Sides { get; } = ManualMarketSources.GoldSides;

    public async Task<MarketBatch> FetchAsync(CancellationToken ct)
    {
        var body = await feed.GetAsync(GoodsFeedClient.SjcUrl, ct);
        if (body.TrimStart().StartsWith('<')) throw new MarketSourceException("BLOCKED"); // trang thử thách / lỗi HTML — không vượt
        var (raws, published) = GoodsFeedClient.ParseSjc(body);
        if (raws.Count == 0) throw new MarketSourceException("EMPTY");
        var rows = GoodsCatalog.Map(SourceKey, raws, config.Current.Gold);
        if (rows.Count == 0) throw new MarketSourceException("NO_MATCH"); // nguồn đổi tên sản phẩm → sửa Match trong cấu hình
        return new MarketBatch(rows, published, null, feed.Now);
    }
}

/// <summary>Xăng dầu — Saigon Petro (tự động, giá bán lẻ vùng 1). Chỉ lưu sản phẩm có trong Fuel.Products.</summary>
public sealed class SaigonPetroMarketProvider(GoodsFeedClient feed, MarketConfig config) : IMarketQuoteProvider
{
    public string SourceKey => "saigonpetro";
    public string Kind => MarketKinds.Fuel;
    public string DisplayName => "Saigon Petro";
    public string? SourceUrl => "https://saigonpetro.com.vn";
    public string? Attribution => "Giá bán lẻ xăng dầu do Saigon Petro công bố (vùng 1) tại saigonpetro.com.vn";
    public bool IsReference => false;
    public IReadOnlyList<string> Sides { get; } = ManualMarketSources.FuelSides;

    public async Task<MarketBatch> FetchAsync(CancellationToken ct)
    {
        var raws = GoodsFeedClient.ParseSaigonPetro(await feed.GetAsync(GoodsFeedClient.SaigonPetroUrl, ct));
        if (raws.Count == 0) throw new MarketSourceException("SCHEMA"); // trang đổi giao diện → báo lỗi, giữ giá cũ
        var rows = GoodsCatalog.Map(SourceKey, raws, config.Current.Fuel);
        if (rows.Count == 0) throw new MarketSourceException("NO_MATCH");
        return new MarketBatch(rows, null, null, feed.Now);
    }
}
