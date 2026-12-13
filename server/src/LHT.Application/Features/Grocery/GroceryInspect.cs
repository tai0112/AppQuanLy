using System.Xml;

namespace LHT.Application.Features.Grocery;

/// <summary>Gợi ý một trường: quy tắc (CSS / đường dẫn JSON) + giá trị mẫu trên nhiều mặt hàng + giá trị đã chuẩn hoá của mẫu đầu.</summary>
public sealed record FieldCandidate(string Field, string Rule, IReadOnlyList<string> Samples, string? Normalized, int Hits);

/// <summary>Vùng lặp (mỗi vùng = một mặt hàng) tìm thấy trong HTML + các trường gợi ý bên trong vùng.</summary>
public sealed record RegionCandidate(string Item, int Count, IReadOnlyList<FieldCandidate> Fields, int Score);

/// <summary>JSON công khai nhúng trong HTML (script application/json, __NEXT_DATA__…): đối tượng / mảng giống sản phẩm.</summary>
public sealed record JsonCandidate(string Script, string Root, int Count, IReadOnlyList<FieldCandidate> Fields);

public sealed record LinkGroup(string Prefix, int Count, IReadOnlyList<string> Samples, string? Rule);

/// <summary>Cây dữ liệu đã làm sạch: chỉ thẻ, lớp, chữ ngắn — đã bỏ script, style, form, iframe, nội dung chủ động và mọi yêu cầu mạng.</summary>
public sealed record TreeNode(string Tag, string? Cls, string? Text, string? Rule, IReadOnlyList<TreeNode> Children);

public sealed record InspectPage(string Url, int HttpStatus, string? ErrorCode, IReadOnlyList<string> Techniques, IReadOnlyList<FieldCandidate> JsonLd,
    IReadOnlyList<JsonCandidate> Embedded, IReadOnlyList<RegionCandidate> Regions, IReadOnlyList<LinkGroup> Links, IReadOnlyList<FieldCandidate> Pagination,
    TreeNode? Tree, IReadOnlyList<string> Notes);

public sealed record InspectReport(string Kind, IReadOnlyList<InspectPage> Pages, IReadOnlyList<string> Suggestions, DateTimeOffset StartedAt, DateTimeOffset FinishedAt);

/// <summary>Đọc HTML tĩnh (cài ở Infrastructure bằng AngleSharp, không chạy script, không tải tài nguyên phụ).</summary>
public interface IGroceryHtml
{
    /// <summary>Giá trị theo quy tắc "selector" / "selector@attr" (tối đa max).</summary>
    IReadOnlyList<string> Select(string html, string rule, int max);

    /// <summary>Dấu vân tay nội dung chữ của trang (phát hiện trang lặp / phân trang vòng).</summary>
    string Fingerprint(string html);

    /// <summary>Khảo sát một trang mẫu: kỹ thuật dữ liệu, vùng lặp, JSON-LD, JSON nhúng, liên kết, phân trang, cây đã làm sạch.</summary>
    InspectPage Inspect(string html, Uri url, string host, int httpStatus);
}

/// <summary>Đọc sitemap XML an toàn: cấm DTD / thực thể ngoài, giới hạn dung lượng và độ sâu.</summary>
public static class SitemapReader
{
    public const int MaxDepth = 8;

    public sealed record Result(IReadOnlyList<string> Locs, IReadOnlyList<string> Sitemaps, string? Error);

    public static Result Read(string xml, int maxLocs)
    {
        var locs = new List<string>();
        var maps = new List<string>();
        var settings = new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 10_000_000, MaxCharactersFromEntities = 0,
            IgnoreComments = true, IgnoreProcessingInstructions = true, IgnoreWhitespace = true,
        };
        try
        {
            using var r = XmlReader.Create(new StringReader(xml), settings);
            var inIndex = false;
            while (r.Read())
            {
                if (r.Depth > MaxDepth) return new Result(locs, maps, GroceryV3.Err.XmlTooDeep);
                if (r.NodeType != XmlNodeType.Element) continue;
                if (r.LocalName == "sitemapindex") inIndex = true;
                if (r.LocalName != "loc") continue;
                var v = r.ReadElementContentAsString().Trim();
                if (v.Length == 0 || v.Length > 2048) continue;
                if (inIndex) { if (maps.Count < 200) maps.Add(v); }
                else if (locs.Count < maxLocs) locs.Add(v);
            }
        }
        catch (XmlException) { return new Result(locs, maps, GroceryConst.Err.ParseError); }
        return new Result(locs, maps, null);
    }
}
