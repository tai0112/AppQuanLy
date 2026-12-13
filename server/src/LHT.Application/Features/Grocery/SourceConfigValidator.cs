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
    public const int MaxPaths = 200;
    public const int MaxStores = 20;
    public const int MaxSelectorLength = 200;
    public static readonly string[] CrawlAdapters = ["winmart-next", "jsonld", "css"];
    public static readonly string[] AllAdapters = [.. CrawlAdapters, "csv-manual"];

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

    public static Dictionary<string, string> Validate(string? adapterKey, SourceConfigDoc? doc, IReadOnlyCollection<string> approvedHosts, ICssSelectorChecker? css)
    {
        var e = new Dictionary<string, string>();
        if (adapterKey is null || !AllAdapters.Contains(adapterKey)) e["adapterKey"] = $"Bộ đọc phải là một trong: {string.Join(", ", AllAdapters)}";
        if (doc is null) { e["config"] = "Thiếu cấu hình hoặc JSON không hợp lệ"; return e; }
        if (doc.Schema != SourceConfigDoc.CurrentSchema) e["schema"] = $"Chỉ hỗ trợ schema {SourceConfigDoc.CurrentSchema}";
        var manual = adapterKey == "csv-manual";

        if (!manual)
        {
            if (string.IsNullOrWhiteSpace(doc.Host)) e["host"] = "Chọn miền đã duyệt";
            else if (!approvedHosts.Contains(doc.Host, StringComparer.OrdinalIgnoreCase))
                e["host"] = "Miền chưa có trong danh sách vận hành đã duyệt — cập nhật Grocery:ApprovedHosts ở máy chủ trước";
            if (doc.Paths.Count == 0) e["paths"] = "Cần ít nhất 1 đường dẫn";
            if (doc.Paths.Count > MaxPaths) e["paths"] = $"Tối đa {MaxPaths} đường dẫn";
            for (var i = 0; i < Math.Min(doc.Paths.Count, MaxPaths); i++)
                if (PathError(doc.Paths[i]) is { } pe) e[$"paths[{i}]"] = pe;
            if (doc.Paths.Distinct(StringComparer.Ordinal).Count() != doc.Paths.Count) e["paths"] = "Có đường dẫn trùng";
        }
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
        if (doc.MaxPages is < 1 or > MaxPaths) e["maxPages"] = $"Số trang mỗi lượt 1–{MaxPaths}";
        if (doc.MinDelaySeconds is < 5 or > 600) e["minDelaySeconds"] = "Giãn cách 5–600 giây (không thấp hơn 5)";
        if (doc.MaxItemsPerPage is < 1 or > 200) e["maxItemsPerPage"] = "Số mặt hàng mỗi trang 1–200";
        if (!TimeOnly.TryParseExact(doc.ScheduleTime ?? "", "HH:mm", out _)) e["scheduleTime"] = "Giờ chạy dạng HH:mm (giờ Việt Nam)";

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
        return e;
    }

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
