using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace LHT.Application.Features.Grocery;

/// <summary>Kiểm tra cú pháp selector CSS (cài đặt ở Infrastructure bằng bộ phân tích HTML) — null = hợp lệ, ngược lại là thông báo lỗi.</summary>
public interface ICssSelectorChecker
{
    string? Check(string selector);
}

/// <summary>
/// Kiểm tra cấu hình nguồn ngay khi lưu, báo lỗi theo trường (vd "paths[2]", "css.price"). Giới hạn số trang, độ dài selector,
/// chỉ host trong danh sách đã duyệt, đường dẫn tương đối, không "..", tham số chi nhánh chỉ chữ / số. Không regex do người dùng nhập.
/// </summary>
public static partial class SourceConfigValidator
{
    public const int MaxPaths = 500;
    public const int MaxStores = 20;
    public const int MaxSelectorLength = 200;
    public static readonly string[] CrawlAdapters = ["winmart-next", "jsonld", "css"];
    public static readonly string[] AllAdapters = [.. CrawlAdapters, "csv-manual", GroceryV3.GenericAdapter];
    public const int MaxSeeds = 200;
    public const int MaxPathScopes = 20;

    public static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) { WriteIndented = false };

    public static SourceConfigDoc? Parse(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try { return JsonSerializer.Deserialize<SourceConfigDoc>(json, Json); }
        catch (JsonException) { return null; }
    }

    public static string Serialize(SourceConfigDoc doc) => JsonSerializer.Serialize(doc, Json);

    public static string Hash(string adapterKey, SourceConfigDoc doc) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(adapterKey + "\n" + Serialize(doc)))).ToLowerInvariant();

    public static Dictionary<string, string> Validate(string? adapterKey, SourceConfigDoc? doc, IReadOnlyCollection<string> approvedHosts, ICssSelectorChecker? css,
        IReadOnlyDictionary<string, IReadOnlyList<string>>? pathScopes = null)
    {
        var e = new Dictionary<string, string>();
        if (adapterKey is null || !AllAdapters.Contains(adapterKey)) e["adapterKey"] = $"Bộ đọc phải là một trong: {string.Join(", ", AllAdapters)}";
        if (doc is null) { e["config"] = "Thiếu cấu hình hoặc JSON không hợp lệ"; return e; }
        if (doc.Images is { } img && GroceryImages.FieldError(img.Field, css) is { } ie) e["images.field"] = ie;
        if (doc.Schema == SourceConfigDoc.Schema2)
        {
            if (adapterKey != GroceryV3.GenericAdapter) e["adapterKey"] = $"Schema 2 dùng bộ đọc '{GroceryV3.GenericAdapter}'";
            ValidateV2(e, doc, approvedHosts, css, pathScopes);
            return e;
        }
        if (adapterKey == GroceryV3.GenericAdapter) e["adapterKey"] = "Bộ đọc generic cần cấu hình schema 2";
        if (doc.Schema != SourceConfigDoc.CurrentSchema) e["schema"] = $"Chỉ hỗ trợ schema {SourceConfigDoc.CurrentSchema} hoặc {SourceConfigDoc.Schema2}";
        if (doc.Mode is not null || doc.Discovery is not null || doc.Extract is not null) e["schema"] = "Quy tắc tìm trang / đọc dữ liệu chỉ dùng với schema 2";
        var manual = adapterKey == "csv-manual";

        if (!manual)
        {
            if (string.IsNullOrWhiteSpace(doc.Host)) e["host"] = "Chọn miền đã duyệt";
            else if (!approvedHosts.Contains(doc.Host, StringComparer.OrdinalIgnoreCase))
                e["host"] = "Miền chưa được duyệt — gửi duyệt ở tab Miền trước";
            if (doc.Paths.Count == 0) e["paths"] = "Cần ít nhất 1 đường dẫn";
            if (doc.Paths.Count > MaxPaths) e["paths"] = $"Tối đa {MaxPaths} đường dẫn";
            for (var i = 0; i < Math.Min(doc.Paths.Count, MaxPaths); i++)
                if (PathError(doc.Paths[i]) is { } pe) e[$"paths[{i}]"] = pe;
            if (doc.Paths.Distinct(StringComparer.Ordinal).Count() != doc.Paths.Count) e["paths"] = "Có đường dẫn trùng";
        }
        ValidateStores(e, doc);
        if (doc.MaxPages is < 1 or > MaxPaths) e["maxPages"] = $"Số trang mỗi lượt 1–{MaxPaths}";
        if (doc.MinDelaySeconds is < 5 or > 600) e["minDelaySeconds"] = "Giãn cách 5–600 giây (không thấp hơn 5)";
        if (doc.MaxItemsPerPage is < 1 or > 200) e["maxItemsPerPage"] = "Số mặt hàng mỗi trang 1–200";
        if (!TimeOnly.TryParseExact(doc.ScheduleTime ?? "", "HH:mm", out _)) e["scheduleTime"] = "Giờ chạy dạng HH:mm (giờ Việt Nam)";
        ValidateCss(e, adapterKey, doc, css);
        return e;
    }

    private static void ValidateStores(Dictionary<string, string> e, SourceConfigDoc doc)
    {
        if (doc.Stores.Count is 0 or > MaxStores) e["stores"] = $"Cần 1–{MaxStores} phạm vi / chi nhánh";
        for (var i = 0; i < Math.Min(doc.Stores.Count, MaxStores); i++)
        {
            var st = doc.Stores[i];
            if (!CodePattern().IsMatch(st.Code ?? "")) e[$"stores[{i}].code"] = "Mã chi nhánh: chữ thường, số, . _ - (tối đa 60)";
            if (string.IsNullOrWhiteSpace(st.Name) || st.Name.Length > 200) e[$"stores[{i}].name"] = "Cần tên chi nhánh (≤ 200 ký tự)";
            if (st.Channel is not ("online" or "instore")) e[$"stores[{i}].channel"] = "Kênh: online hoặc instore";
            if (string.IsNullOrWhiteSpace(st.Region) || st.Region.Length > 20) e[$"stores[{i}].region"] = "Khu vực ≤ 20 ký tự";
            if (st.Query is { } q)
            {
                if (q.Count > 5) e[$"stores[{i}].query"] = "Tối đa 5 tham số";
                foreach (var (k, v) in q)
                    if (!ParamPattern().IsMatch(k) || !ParamPattern().IsMatch(v)) e[$"stores[{i}].query"] = "Tham số chỉ gồm chữ, số, _ - (≤ 40)";
            }
        }
        if (doc.Stores.Select(s => s.Code).Distinct().Count() != doc.Stores.Count) e["stores"] = "Mã chi nhánh bị trùng";
    }

    private static void ValidateCss(Dictionary<string, string> e, string? adapterKey, SourceConfigDoc doc, ICssSelectorChecker? css)
    {
        if (adapterKey == "css")
        {
            if (doc.Css is null) e["css"] = "Bộ đọc css cần quy tắc selector";
            else
            {
                Sel(e, "css.item", doc.Css.Item, true, css, allowAttr: false);
                Sel(e, "css.sku", doc.Css.Sku, true, css);
                Sel(e, "css.name", doc.Css.Name, true, css);
                Sel(e, "css.price", doc.Css.Price, true, css);
                Sel(e, "css.listPrice", doc.Css.ListPrice, false, css);
                Sel(e, "css.unit", doc.Css.Unit, false, css);
                Sel(e, "css.stock", doc.Css.Stock, false, css);
                Sel(e, "css.link", doc.Css.Link, false, css);
                if (doc.Css.InStockText is { Length: > 100 }) e["css.inStockText"] = "≤ 100 ký tự";
                if (doc.Css.OutOfStockText is { Length: > 100 }) e["css.outOfStockText"] = "≤ 100 ký tự";
                if (doc.Css.Stock is not null && doc.Css.InStockText is null && doc.Css.OutOfStockText is null)
                    e["css.stock"] = "Có selector tồn kho thì cần chữ nhận biết còn hàng / hết hàng";
            }
        }
        else if (doc.Css is not null) e["css"] = "Chỉ bộ đọc css dùng quy tắc selector";
    }

    /// <summary>Schema 2: kiểm tra từng nhóm quy tắc, báo lỗi đúng trường (discovery.seeds[0], extract.fields.price…).</summary>
    private static void ValidateV2(Dictionary<string, string> e, SourceConfigDoc doc, IReadOnlyCollection<string> approvedHosts, ICssSelectorChecker? css,
        IReadOnlyDictionary<string, IReadOnlyList<string>>? pathScopes)
    {
        if (string.IsNullOrWhiteSpace(doc.Host)) e["host"] = "Nhập tên miền";
        else if (!approvedHosts.Contains(doc.Host, StringComparer.OrdinalIgnoreCase))
            e["host"] = "Miền chưa được duyệt — gửi duyệt ở mục Miền (quyền duyệt miền) trước khi lưu cấu hình";
        if (doc.Mode is null || !GroceryV3.Modes.All.Contains(doc.Mode)) e["mode"] = "Chọn chế độ: chỉ danh mục hoặc danh mục + giá";
        if (doc.Paths.Count > 0) e["paths"] = "Schema 2 khai báo đường dẫn trong discovery.seeds";
        if (doc.Css is not null) e["css"] = "Schema 2 khai báo selector trong extract.fields";
        ValidateStores(e, doc);
        var scope = doc.Host is { Length: > 0 } h && pathScopes is not null && pathScopes.TryGetValue(h.ToLowerInvariant(), out var sc) ? sc : [];

        var d = doc.Discovery;
        if (d is null) e["discovery"] = "Chọn cách tìm sản phẩm";
        else
        {
            if (!GroceryV3.Discovery.All.Contains(d.Type)) e["discovery.type"] = "Cách tìm: list, sitemap hoặc category";
            if (d.Seeds.Count == 0) e["discovery.seeds"] = "Cần ít nhất 1 đường dẫn bắt đầu";
            if (d.Seeds.Count > MaxSeeds) e["discovery.seeds"] = $"Tối đa {MaxSeeds} đường dẫn bắt đầu (sản phẩm tìm được không giới hạn bởi số này)";
            for (var i = 0; i < Math.Min(d.Seeds.Count, MaxSeeds); i++)
            {
                if (PathError(d.Seeds[i]) is { } pe) e[$"discovery.seeds[{i}]"] = pe;
                else if (scope.Count > 0 && !scope.Any(p => d.Seeds[i].StartsWith(p, StringComparison.Ordinal))) e[$"discovery.seeds[{i}]"] = "Ngoài phạm vi đường dẫn đã duyệt của miền";
            }
            if (d.Seeds.Distinct(StringComparer.Ordinal).Count() != d.Seeds.Count) e["discovery.seeds"] = "Có đường dẫn trùng";
            Prefixes(e, "discovery.includePathPrefixes", d.IncludePathPrefixes);
            Prefixes(e, "discovery.excludePathPrefixes", d.ExcludePathPrefixes);
            if (d.DropParams.Count > 20 || d.DropParams.Any(p => !ParamPattern().IsMatch(p))) e["discovery.dropParams"] = "Tối đa 20 tên tham số (chữ, số, _ -)";
            if (d.MaxIndexPagesPerRun is < 1 or > 500) e["discovery.maxIndexPagesPerRun"] = "Số trang chỉ mục mỗi lượt 1–500";
            if (d.MaxTargets is < 1 or > 200_000) e["discovery.maxTargets"] = "Trần mục tiêu 1–200.000";
            if (d.Type == GroceryV3.Discovery.Category)
            {
                if (doc.Extract?.From != GroceryV3.ExtractFrom.List || d.ProductLink is not null)
                    Sel(e, "discovery.productLink", d.ProductLink, doc.Extract?.From != GroceryV3.ExtractFrom.List, css);
            }
            else if (d.ProductLink is not null) e["discovery.productLink"] = "Chỉ dùng khi tìm theo danh mục";
            if (d.Pagination is { } pg)
            {
                if (!GroceryV3.Paging.All.Contains(pg.Type)) e["discovery.pagination.type"] = "Phân trang: none, next-link, page-param";
                if (pg.Type == GroceryV3.Paging.NextLink) Sel(e, "discovery.pagination.selector", pg.Selector, true, css);
                if (pg.Type == GroceryV3.Paging.PageParam && !ParamPattern().IsMatch(pg.Param ?? "")) e["discovery.pagination.param"] = "Tên tham số số trang (chữ, số, _ -)";
                if (pg.Start is < 0 or > 1000) e["discovery.pagination.start"] = "Trang bắt đầu 0–1000";
                if (pg.Max is < 1 or > 500 || pg.Max < pg.Start) e["discovery.pagination.max"] = "Trang cuối 1–500 và không nhỏ hơn trang bắt đầu";
                if (pg.Type != GroceryV3.Paging.None && d.Type == GroceryV3.Discovery.Sitemap) e["discovery.pagination"] = "Sitemap không dùng phân trang";
            }
        }

        var x = doc.Extract;
        if (x is null) e["extract"] = "Chọn cách đọc dữ liệu";
        else
        {
            if (!GroceryV3.ExtractFrom.All.Contains(x.From)) e["extract.from"] = "Đọc từ trang chi tiết (detail) hoặc trang danh sách (list)";
            if (!GroceryV3.ExtractType.All.Contains(x.Type)) e["extract.type"] = "Kỹ thuật: css, jsonld hoặc embedded-json";
            foreach (var k in x.Fields.Keys.Where(k => !GroceryV3.Fields.Contains(k))) e[$"extract.fields.{k}"] = "Trường không hỗ trợ";
            if (x.Fields.Count > GroceryV3.Fields.Length) e["extract.fields"] = "Quá nhiều trường";
            switch (x.Type)
            {
                case GroceryV3.ExtractType.Css:
                    if (x.From == GroceryV3.ExtractFrom.List) Sel(e, "extract.item", x.Item, true, css, allowAttr: false);
                    else if (x.Item is not null) Sel(e, "extract.item", x.Item, false, css, allowAttr: false);
                    Sel(e, "extract.fields.name", x.Fields.GetValueOrDefault("name"), true, css);
                    Sel(e, "extract.fields.sku", x.Fields.GetValueOrDefault("sku"), doc.Normalize?.SkuFallback != "url", css);
                    Sel(e, "extract.fields.price", x.Fields.GetValueOrDefault("price"), doc.Mode != GroceryV3.Modes.CatalogOnly, css);
                    foreach (var f in GroceryV3.Fields.Where(f => f is not ("name" or "sku" or "price") && x.Fields.ContainsKey(f)))
                        Sel(e, $"extract.fields.{f}", x.Fields[f], false, css);
                    break;
                case GroceryV3.ExtractType.EmbeddedJson:
                    Sel(e, "extract.script", x.Script ?? "script#__NEXT_DATA__", true, css, allowAttr: false);
                    if (x.Root is not null && !UrlCanon.JsonPathPattern().IsMatch(x.Root)) e["extract.root"] = "Đường dẫn JSON dạng a.b[0].c (cho phép [*])";
                    if (x.From == GroceryV3.ExtractFrom.List && x.Root?.Contains("[*]") != true) e["extract.root"] = "Đọc danh sách cần đường dẫn tới mảng sản phẩm, vd props.items[*]";
                    foreach (var (k, v) in x.Fields.Where(f => GroceryV3.Fields.Contains(f.Key)))
                        if (string.IsNullOrWhiteSpace(v) || v.Length > MaxSelectorLength || !UrlCanon.JsonPathPattern().IsMatch(v) || v.Contains("[*]"))
                            e[$"extract.fields.{k}"] = "Đường dẫn JSON dạng a.b[0].c (không dùng [*])";
                    if (!x.Fields.ContainsKey("name")) e["extract.fields.name"] = "Bắt buộc";
                    if (!x.Fields.ContainsKey("sku") && doc.Normalize?.SkuFallback != "url") e["extract.fields.sku"] = "Bắt buộc (hoặc chọn dùng URL làm mã)";
                    if (!x.Fields.ContainsKey("price") && doc.Mode != GroceryV3.Modes.CatalogOnly) e["extract.fields.price"] = "Bắt buộc ở chế độ có giá";
                    break;
                case GroceryV3.ExtractType.JsonLd:
                    if (x.From != GroceryV3.ExtractFrom.Detail) e["extract.from"] = "JSON-LD Product/Offer đọc trên trang chi tiết";
                    foreach (var (k, v) in x.Fields) Sel(e, $"extract.fields.{k}", v, false, css); // bổ sung trường JSON-LD không có (vd quy cách) bằng CSS
                    break;
            }
            if (x.InStockText is { Length: > 100 }) e["extract.inStockText"] = "≤ 100 ký tự";
            if (x.OutOfStockText is { Length: > 100 }) e["extract.outOfStockText"] = "≤ 100 ký tự";
            if (x.Type == GroceryV3.ExtractType.Css && x.Fields.ContainsKey("stock") && x.InStockText is null && x.OutOfStockText is null)
                e["extract.fields.stock"] = "Có quy tắc tồn kho thì cần chữ nhận biết còn hàng / hết hàng";
            if (d is not null && x.From == GroceryV3.ExtractFrom.Detail && d.Type == GroceryV3.Discovery.Category && d.ProductLink is null)
                e["discovery.productLink"] = "Đọc trang chi tiết cần quy tắc lấy liên kết sản phẩm";
        }

        var n = doc.Normalize ?? new NormalizeDoc();
        if (n.Currency != "VND") e["normalize.currency"] = "Chỉ hỗ trợ VND";
        if (n.Locale != "vi-VN") e["normalize.locale"] = "Chỉ hỗ trợ vi-VN";
        if (n.MissingPrice is not ("catalog-only" or "reject")) e["normalize.missingPrice"] = "catalog-only hoặc reject";
        if (n.SkuFallback is not ("none" or "url")) e["normalize.skuFallback"] = "none hoặc url";

        var l = doc.Limits;
        if (l is null) e["limits"] = "Cần giới hạn tải";
        else
        {
            if (l.MinDelaySeconds is < 5 or > 600) e["limits.minDelaySeconds"] = "Giãn cách 5–600 giây (không thấp hơn 5)";
            if (l.MaxDetailPagesPerRun is < 1 or > 5000) e["limits.maxDetailPagesPerRun"] = "Số trang mỗi lượt 1–5.000";
            if (l.MaxRequestsPerDay is < 1 or > 50_000) e["limits.maxRequestsPerDay"] = "Ngân sách mỗi ngày 1–50.000";
            if (l.MaxItemsPerPage is < 1 or > 200) e["limits.maxItemsPerPage"] = "Số mặt hàng mỗi trang 1–200";
            if (l.MaxDetailPagesPerRun > l.MaxRequestsPerDay) e["limits.maxDetailPagesPerRun"] = "Không lớn hơn ngân sách yêu cầu mỗi ngày";
        }
        var sch = doc.Schedule;
        if (sch is null) e["schedule"] = "Cần lịch chạy";
        else
        {
            if (sch.TimeZone != "Asia/Ho_Chi_Minh") e["schedule.timeZone"] = "Chỉ hỗ trợ giờ Việt Nam (Asia/Ho_Chi_Minh)";
            if (!TimeOnly.TryParseExact(sch.DiscoverAt ?? "", "HH:mm", out _)) e["schedule.discoverAt"] = "Dạng HH:mm";
            if (!TimeOnly.TryParseExact(sch.RefreshAt ?? "", "HH:mm", out _)) e["schedule.refreshAt"] = "Dạng HH:mm";
            if (sch.RefreshRunsPerDay is < 1 or > 24) e["schedule.refreshRunsPerDay"] = "1–24 lượt mỗi ngày";
            if (sch.DiscoverEveryDays is < 1 or > 30) e["schedule.discoverEveryDays"] = "1–30 ngày";
        }
        var q = doc.Quality;
        if (q is null) e["quality"] = "Cần quy tắc chất lượng";
        else
        {
            if (q.MaxPriceAgeHours is < 1 or > 24 * 30) e["quality.maxPriceAgeHours"] = "Thời hạn giá 1–720 giờ";
            if (q.OnMissingRequiredField is not ("quarantine" or "skip")) e["quality.onMissingRequiredField"] = "quarantine hoặc skip";
            if (q.MinValidRatio is < 0.1 or > 1) e["quality.minValidRatio"] = "0,1–1";
        }
    }

    private static void Prefixes(Dictionary<string, string> e, string field, List<string> list)
    {
        if (list.Count > MaxPathScopes) { e[field] = $"Tối đa {MaxPathScopes} tiền tố"; return; }
        for (var i = 0; i < list.Count; i++)
            if (PathError(list[i]) is { } pe) e[$"{field}[{i}]"] = pe;
    }

    internal static void SelPublic(Dictionary<string, string> e, string field, string? sel, ICssSelectorChecker? checker) => Sel(e, field, sel, true, checker);

    private static void Sel(Dictionary<string, string> e, string field, string? sel, bool required, ICssSelectorChecker? checker, bool allowAttr = true)
    {
        if (string.IsNullOrWhiteSpace(sel)) { if (required) e[field] = "Bắt buộc"; return; }
        if (sel.Length > MaxSelectorLength) { e[field] = $"Selector ≤ {MaxSelectorLength} ký tự"; return; }
        var (css, attr) = SplitSelector(sel);
        if (attr is not null && (!allowAttr || !AttrPattern().IsMatch(attr))) { e[field] = allowAttr ? "Tên thuộc tính không hợp lệ" : "Vùng sản phẩm không dùng @thuộc tính"; return; }
        if (css.Length > 0 && css.Count(c => c == ' ' || c == '>') > 8) { e[field] = "Selector quá phức tạp (tối đa 8 cấp)"; return; }
        if (css.Length > 0 && checker?.Check(css) is { } err) e[field] = "Selector sai: " + err;
    }

    /// <summary>"a.title@href" → ("a.title", "href"); "@data-sku" → ("", "data-sku") = thuộc tính của chính mặt hàng.</summary>
    public static (string Css, string? Attr) SplitSelector(string sel)
    {
        var at = sel.LastIndexOf('@');
        return at < 0 || sel.IndexOf(']', at) >= 0 ? (sel.Trim(), null) : (sel[..at].Trim(), sel[(at + 1)..].Trim());
    }

    public static string? PathError(string? p)
    {
        if (string.IsNullOrWhiteSpace(p)) return "Đường dẫn trống";
        if (p.Length > 300) return "Tối đa 300 ký tự";
        if (!p.StartsWith('/') || p.StartsWith("//")) return "Phải là đường dẫn tương đối bắt đầu bằng /";
        if (p.Contains("://") || p.Contains('\\') || p.Contains("..") || p.Contains('#') || p.Any(char.IsWhiteSpace) || p.Any(char.IsControl)) return "Đường dẫn chứa ký tự không cho phép";
        return null;
    }

    [GeneratedRegex(@"^[a-z0-9][a-z0-9._-]{0,59}$")] private static partial Regex CodePattern();
    [GeneratedRegex(@"^[A-Za-z0-9_-]{1,40}$")] private static partial Regex ParamPattern();
    [GeneratedRegex(@"^[a-zA-Z][a-zA-Z0-9_:-]{0,40}$")] private static partial Regex AttrPattern();
}
