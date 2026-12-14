using System.Text.Json;
using AngleSharp.Dom;
using LHT.Application.Features.Grocery;

namespace LHT.Infrastructure.Grocery;

/// <summary>
/// Bọc MỌI bộ đọc (WinMart, JSON-LD, CSS, generic) để đọc URL ảnh theo mục "Hình ảnh" của cấu hình nguồn — không viết lại bộ đọc nào.
/// Quy tắc cấp trang chỉ áp dụng khi trang ra ĐÚNG MỘT mặt hàng: ảnh luôn thuộc chính SKU / biến thể đó, không bao giờ gán cho mặt hàng khác.
/// Bộ đọc đã tự đọc được ảnh theo từng mặt hàng (trường "image" của extract.fields) thì giữ nguyên.
/// </summary>
public sealed class ImageFieldAdapter(IGrocerySourceAdapter inner) : IGrocerySourceAdapter
{
    public IGrocerySourceAdapter Inner => inner;
    public string AdapterKey => inner.AdapterKey;
    public string ParserVersion => inner.ParserVersion;
    public bool IsProductUrl(Uri url, SourceConfigDoc cfg) => inner.IsProductUrl(url, cfg);

    public ParseOutcome Parse(string html, Uri url, SourceConfigDoc cfg)
    {
        var po = inner.Parse(html, url, cfg);
        if (cfg.Images?.Field is not { Length: > 0 } rule || po.Listings.Count != 1 || po.Listings[0].ImageUrl is not null) return po;
        string? img;
        try { img = GroceryImages.NormalizeUrl(PageImage.Read(html, rule), url); }
        catch (Exception ex) when (ex is JsonException or DomException or ArgumentException or InvalidOperationException) { img = null; }
        return img is null ? po : po with { Listings = [po.Listings[0] with { ImageUrl = img }] };
    }
}

/// <summary>Đọc URL ảnh cấp trang theo quy tắc images.field (jsonld / meta:… / css:… / json:…).</summary>
public static class PageImage
{
    public static string? Read(string html, string rule)
    {
        if (rule == "jsonld") return HtmlBits.JsonLd(html).Select(JsonLdImage).FirstOrDefault(v => v is not null);
        var doc = HtmlRules.Parse(html);
        if (rule.StartsWith("meta:", StringComparison.Ordinal))
        {
            var name = rule[5..];
            return doc.QuerySelectorAll("meta").FirstOrDefault(m => m.GetAttribute("property") == name || m.GetAttribute("name") == name)?.GetAttribute("content");
        }
        if (rule.StartsWith("css:", StringComparison.Ordinal)) return doc.DocumentElement is { } root ? HtmlRules.Get(root, rule[4..]) : null;
        if (rule.StartsWith("json:", StringComparison.Ordinal))
        {
            var text = doc.QuerySelector("script#__NEXT_DATA__")?.TextContent;
            if (string.IsNullOrWhiteSpace(text) || text.Length > 5_000_000) return null;
            using var j = JsonDocument.Parse(text, new JsonDocumentOptions { MaxDepth = 64 });
            return JsonPathLite.Text(j.RootElement, rule[5..]);
        }
        return null;
    }

    /// <summary>image của Product JSON-LD: chuỗi, mảng (lấy phần tử đầu) hoặc ImageObject {url / contentUrl}. Không phải Product → null.</summary>
    public static string? JsonLdImage(JsonElement p)
    {
        if (p.ValueKind != JsonValueKind.Object || !IsProduct(p) || !p.TryGetProperty("image", out var im)) return null;
        return Img(im);

        static string? Img(JsonElement e) => e.ValueKind switch
        {
            JsonValueKind.String => e.GetString(),
            JsonValueKind.Array => e.EnumerateArray().Select(Img).FirstOrDefault(v => v is not null),
            JsonValueKind.Object => HtmlBits.Str(e, "url") ?? HtmlBits.Str(e, "contentUrl"),
            _ => null,
        };
    }

    private static bool IsProduct(JsonElement e) => HtmlBits.Str(e, "@type") is "Product"
        || (e.TryGetProperty("@type", out var t) && t.ValueKind == JsonValueKind.Array && t.EnumerateArray().Any(v => v.ValueKind == JsonValueKind.String && v.GetString() == "Product"));
}
