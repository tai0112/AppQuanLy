using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace LHT.Application.Features.Grocery;

// ─────────────────────────────────────────────────────────────────────────────
// Schema 2 (V3): quy tắc tìm trang, đọc dữ liệu, chuẩn hoá, giới hạn, lịch, chất lượng — DỮ LIỆU THUẦN.
// Không có biểu thức thực thi, không regex do người dùng nhập, không JavaScript / SQL / lệnh shell.
// Các thuộc tính mới đều bỏ qua khi null → cấu hình schema 1 đã lưu giữ nguyên mã băm.
// ─────────────────────────────────────────────────────────────────────────────

public static class GroceryV3
{
    /// <summary>Bộ đọc chung theo cấu hình schema 2 (một bộ đọc cho mọi website dùng kỹ thuật đã hỗ trợ).</summary>
    public const string GenericAdapter = "generic";

    public static class Modes
    {
        public const string CatalogAndPrices = "catalog-and-prices";
        public const string CatalogOnly = "catalog-only";
        public static readonly string[] All = [CatalogAndPrices, CatalogOnly];
    }

    public static class Discovery
    {
        public const string List = "list";
        public const string Sitemap = "sitemap";
        public const string Category = "category";
        public static readonly string[] All = [List, Sitemap, Category];
    }

    public static class Paging
    {
        public const string None = "none";
        public const string NextLink = "next-link";
        public const string PageParam = "page-param";
        public static readonly string[] All = [None, NextLink, PageParam];
    }

    public static class ExtractFrom
    {
        public const string Detail = "detail";
        public const string List = "list";
        public static readonly string[] All = [Detail, List];
    }

    public static class ExtractType
    {
        public const string Css = "css";
        public const string JsonLd = "jsonld";
        public const string EmbeddedJson = "embedded-json";
        public static readonly string[] All = [Css, JsonLd, EmbeddedJson];
    }

    /// <summary>Trường dữ liệu được ánh xạ (khoá trong extract.fields).</summary>
    public static readonly string[] Fields = ["sku", "name", "brand", "gtin", "pack", "unit", "price", "listPrice", "stock", "link", "validUntil", "conditions", "image"];

    /// <summary>Kiểu lượt mới (độ dài ≤ 10 theo cột KieuLuot).</summary>
    public static class Kinds
    {
        public const string Crawl = "crawl";
        public const string Preview = "preview";
        public const string Inspect = "inspect";
        public const string Discover = "discover";
        public const string DiscoverPreview = "dpreview";
        public const string Refresh = "refresh";
        /// <summary>Tải ảnh sản phẩm (sau bước giá; lỗi không ảnh hưởng giá).</summary>
        public const string Images = "images";
        public static readonly string[] Network = [Crawl, Preview, Inspect, Discover, DiscoverPreview, Refresh, Images];
    }

    /// <summary>Khả năng của bản code này (worker ghi vào nhịp sống; API đối chiếu để báo thiếu bộ đọc / worker cũ).</summary>
    public static CapabilitiesDto Capabilities(IEnumerable<string> adapters) => new(
        [1, 2], [.. adapters], Discovery.All, Paging.All, ExtractFrom.All, ExtractType.All, Modes.All,
        ["trim", "vnd", "kg->g", "l->ml", "pack-count", "lốc/thùng"], false, false);

    public static class Err
    {
        public const string HostRevoked = "HOST_REVOKED";
        public const string HostPending = "HOST_NOT_APPROVED";
        public const string HostBlocked = "HOST_BLOCKED_SERVER";
        public const string PathOutOfScope = "PATH_OUT_OF_SCOPE";
        public const string DailyBudget = "DAILY_BUDGET_EXHAUSTED";
        public const string Canceled = "CANCELED";
        public const string SourcePaused = "SOURCE_PAUSED";
        public const string NoTargets = "NO_DUE_TARGETS";
        public const string LoopDetected = "PAGINATION_LOOP";
        public const string DuplicatePage = "DUPLICATE_PAGE";
        public const string OutOfScope = "URL_OUT_OF_SCOPE";
        public const string XmlTooDeep = "XML_TOO_DEEP";
        public const string SchemaUnsupported = "SCHEMA_UNSUPPORTED";
    }
}

public sealed record CapabilitiesDto(int[] Schemas, string[] Adapters, string[] DiscoveryTypes, string[] Pagination, string[] ExtractFrom, string[] ExtractTypes,
    string[] Modes, string[] Transforms, bool Browser, bool Ocr);

public sealed class PaginationDoc
{
    public string Type { get; set; } = GroceryV3.Paging.None;

    /// <summary>next-link: selector liên kết trang sau ("a.next@href").</summary>
    public string? Selector { get; set; }

    /// <summary>page-param: tên tham số số trang (vd page) — bắt đầu từ Start, dừng ở Max hoặc khi trang không có kết quả mới.</summary>
    public string? Param { get; set; }

    public int Start { get; set; } = 2;
    public int Max { get; set; } = 20;
}

public sealed class DiscoveryDoc
{
    public string Type { get; set; } = GroceryV3.Discovery.List;

    /// <summary>list: đường dẫn sản phẩm / trang danh sách cố định. sitemap: đường dẫn sitemap. category: trang danh mục bắt đầu.</summary>
    public List<string> Seeds { get; set; } = [];

    /// <summary>category: selector liên kết sản phẩm trên trang danh mục ("a.product@href").</summary>
    public string? ProductLink { get; set; }

    public List<string> IncludePathPrefixes { get; set; } = [];
    public List<string> ExcludePathPrefixes { get; set; } = [];

    /// <summary>Tham số bỏ thêm (ngoài danh sách theo dõi đã biết). Tham số khác — biến thể, chi nhánh — được giữ.</summary>
    public List<string> DropParams { get; set; } = [];

    public PaginationDoc? Pagination { get; set; }
    public int MaxIndexPagesPerRun { get; set; } = 30;

    /// <summary>Trần số mục tiêu của nguồn (không phải giới hạn mỗi lượt).</summary>
    public int MaxTargets { get; set; } = 20_000;
}

public sealed class ExtractDoc
{
    public string From { get; set; } = GroceryV3.ExtractFrom.Detail;
    public string Type { get; set; } = GroceryV3.ExtractType.JsonLd;

    /// <summary>css: vùng lặp của một mặt hàng (bắt buộc khi đọc trang danh sách).</summary>
    public string? Item { get; set; }

    /// <summary>Trường → quy tắc. css: "selector" / "selector@attr" / "@attr"; embedded-json: đường dẫn JSON giới hạn (a.b[0].c) tính từ Root.</summary>
    public Dictionary<string, string> Fields { get; set; } = [];

    public string? InStockText { get; set; }
    public string? OutOfStockText { get; set; }

    /// <summary>embedded-json: selector thẻ script chứa JSON công khai (mặc định script#__NEXT_DATA__).</summary>
    public string? Script { get; set; }

    /// <summary>embedded-json: đường dẫn tới đối tượng sản phẩm (chi tiết) hoặc mảng sản phẩm ([*]) khi đọc danh sách.</summary>
    public string? Root { get; set; }
}

public sealed class NormalizeDoc
{
    public string Currency { get; set; } = "VND";
    public string Locale { get; set; } = "vi-VN";

    /// <summary>Thiếu giá / "Liên hệ": catalog-only = vẫn lưu danh mục (không sinh giá); reject = bỏ mặt hàng.</summary>
    public string MissingPrice { get; set; } = "catalog-only";

    /// <summary>Không có mã sản phẩm: none = loại; url = dùng băm URL chi tiết làm mã ổn định.</summary>
    public string SkuFallback { get; set; } = "none";
}

public sealed class LimitsDoc
{
    public int MinDelaySeconds { get; set; } = 5;
    public int MaxDetailPagesPerRun { get; set; } = 200;
    public int MaxRequestsPerDay { get; set; } = 600;
    public int MaxItemsPerPage { get; set; } = 60;
}

public sealed class ScheduleDoc
{
    public string TimeZone { get; set; } = "Asia/Ho_Chi_Minh";
    public string DiscoverAt { get; set; } = "02:00";
    public string RefreshAt { get; set; } = "05:30";

    /// <summary>Số lượt cập nhật giá mỗi ngày, rải đều từ RefreshAt (1–24).</summary>
    public int RefreshRunsPerDay { get; set; } = 1;

    /// <summary>Tìm sản phẩm mỗi N ngày (1–30).</summary>
    public int DiscoverEveryDays { get; set; } = 1;
}

public sealed class QualityDoc
{
    public int MaxPriceAgeHours { get; set; } = 36;

    /// <summary>quarantine: mặt hàng thiếu trường bắt buộc bị giữ lại (báo lỗi, không ghi); skip: bỏ qua im lặng (vẫn đếm).</summary>
    public string OnMissingRequiredField { get; set; } = "quarantine";

    /// <summary>Tỷ lệ mẫu có giá hợp lệ tối thiểu để chạy thử chế độ giá được tính là đạt.</summary>
    public double MinValidRatio { get; set; } = 0.5;
}

/// <summary>Chuẩn hoá URL tìm được: https, đúng miền, bỏ fragment và tham số theo dõi đã biết, sắp tham số → băm ổn định.</summary>
public static partial class UrlCanon
{
    public static readonly string[] TrackingParams =
        ["fbclid", "gclid", "gclsrc", "dclid", "msclkid", "yclid", "_ga", "_gl", "mc_cid", "mc_eid", "igshid", "ref", "ref_src", "spm", "zarsrc", "zalo_source", "srsltid", "_hsenc", "_hsmi"];

    public const int MaxLength = 1000;

    /// <summary>null = không hợp lệ / ngoài miền. Giữ tham số biến thể và chi nhánh (mọi tham số không phải theo dõi).</summary>
    public static string? Normalize(Uri? baseUri, string? href, string host, IReadOnlyCollection<string>? dropParams = null)
    {
        if (string.IsNullOrWhiteSpace(href) || href.Length > 2048) return null;
        href = href.Trim();
        if (href.StartsWith("javascript:", StringComparison.OrdinalIgnoreCase) || href.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase)
            || href.StartsWith("tel:", StringComparison.OrdinalIgnoreCase) || href.StartsWith("data:", StringComparison.OrdinalIgnoreCase)) return null;
        Uri? u;
        if (baseUri is null) { if (!Uri.TryCreate(href, UriKind.Absolute, out u)) return null; }
        else if (!Uri.TryCreate(baseUri, href, out u)) return null;
        if (u.Scheme != Uri.UriSchemeHttps || !u.IsDefaultPort || u.UserInfo.Length != 0) return null;
        if (!u.Host.Equals(host, StringComparison.OrdinalIgnoreCase)) return null;
        var path = u.AbsolutePath;
        if (path.Contains("..") || path.Contains('\\') || path.Any(char.IsControl)) return null;
        var pairs = new List<(string K, string V)>();
        foreach (var part in u.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var eq = part.IndexOf('=');
            var k = Uri.UnescapeDataString(eq < 0 ? part : part[..eq]);
            var v = eq < 0 ? "" : Uri.UnescapeDataString(part[(eq + 1)..].Replace('+', ' '));
            if (k.Length == 0 || IsTracking(k) || (dropParams?.Contains(k, StringComparer.OrdinalIgnoreCase) ?? false)) continue;
            pairs.Add((k, v));
        }
        var q = string.Join('&', pairs.OrderBy(p => p.K, StringComparer.Ordinal).ThenBy(p => p.V, StringComparer.Ordinal)
            .Select(p => Uri.EscapeDataString(p.K) + (p.V.Length > 0 ? "=" + Uri.EscapeDataString(p.V) : "")));
        var s = $"https://{u.Host.ToLowerInvariant()}{(path.Length == 0 ? "/" : path)}{(q.Length > 0 ? "?" + q : "")}";
        return s.Length <= MaxLength ? s : null;
    }

    public static bool IsTracking(string key) =>
        key.StartsWith("utm_", StringComparison.OrdinalIgnoreCase) || TrackingParams.Contains(key, StringComparer.OrdinalIgnoreCase);

    public static string Hash(string canonical) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical))).ToLowerInvariant();

    /// <summary>Đường dẫn nằm trong phạm vi tiền tố (rỗng = mọi đường dẫn). So khớp theo tiền tố đường dẫn, không regex.</summary>
    public static bool InPrefixes(string pathAndQuery, IReadOnlyCollection<string> include, IReadOnlyCollection<string> exclude)
    {
        if (exclude.Any(p => p.Length > 0 && pathAndQuery.StartsWith(p, StringComparison.Ordinal))) return false;
        return include.Count == 0 || include.Any(p => pathAndQuery.StartsWith(p, StringComparison.Ordinal));
    }

    /// <summary>Thêm tham số chi nhánh / số trang vào URL chuẩn (ghi đè cùng tên) rồi chuẩn hoá lại.</summary>
    public static string WithParams(string canonical, IEnumerable<KeyValuePair<string, string>> extra, string host)
    {
        var u = new Uri(canonical);
        var dict = new SortedDictionary<string, string>(StringComparer.Ordinal);
        foreach (var part in u.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var eq = part.IndexOf('=');
            dict[Uri.UnescapeDataString(eq < 0 ? part : part[..eq])] = eq < 0 ? "" : Uri.UnescapeDataString(part[(eq + 1)..]);
        }
        foreach (var (k, v) in extra) dict[k] = v;
        var q = string.Join('&', dict.Select(p => Uri.EscapeDataString(p.Key) + (p.Value.Length > 0 ? "=" + Uri.EscapeDataString(p.Value) : "")));
        return Normalize(null, $"https://{host}{u.AbsolutePath}{(q.Length > 0 ? "?" + q : "")}", host) ?? canonical;
    }

    /// <summary>Đường dẫn JSON giới hạn: a.b[0].c, cho phép [*] (mảng) — không biểu thức.</summary>
    [GeneratedRegex(@"^[A-Za-z0-9_$@-]{1,60}(\[(\d{1,4}|\*)\])?(\.[A-Za-z0-9_$@-]{1,60}(\[(\d{1,4}|\*)\])?){0,15}$")]
    public static partial Regex JsonPathPattern();
}

/// <summary>Đọc đường dẫn JSON giới hạn trên JsonElement (không thực thi gì).</summary>
public static class JsonPathLite
{
    public static IEnumerable<JsonElement> Select(JsonElement root, string? path)
    {
        if (string.IsNullOrEmpty(path)) { yield return root; yield break; }
        IEnumerable<JsonElement> cur = [root];
        foreach (var seg in path.Split('.'))
        {
            var name = seg;
            string? idx = null;
            var b = seg.IndexOf('[');
            if (b >= 0) { name = seg[..b]; idx = seg[(b + 1)..^1]; }
            var next = new List<JsonElement>();
            foreach (var e in cur)
            {
                if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(name, out var v)) continue;
                if (idx is null) next.Add(v);
                else if (v.ValueKind == JsonValueKind.Array)
                {
                    if (idx == "*") next.AddRange(v.EnumerateArray());
                    else if (int.TryParse(idx, out var i) && i < v.GetArrayLength()) next.Add(v[i]);
                }
            }
            cur = next;
        }
        foreach (var e in cur) yield return e;
    }

    public static string? Text(JsonElement root, string? path)
    {
        if (string.IsNullOrEmpty(path)) return null;
        foreach (var e in Select(root, path))
            return e.ValueKind switch
            {
                JsonValueKind.String => e.GetString(),
                JsonValueKind.Number => e.GetRawText(),
                JsonValueKind.True => "true",
                JsonValueKind.False => "false",
                _ => null,
            };
        return null;
    }
}
