using System.Text.Json;
using System.Text.RegularExpressions;
using AngleSharp.Dom;
using AngleSharp.Html.Parser;
using LHT.Application.Features.Grocery;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Infrastructure.Grocery;

/// <summary>Tiện ích đọc HTML công khai: __NEXT_DATA__, JSON-LD, dấu hiệu CAPTCHA / trang chỉ có JavaScript.</summary>
public static partial class HtmlBits
{
    public static JsonElement? NextData(string html)
    {
        var m = NextDataPattern().Match(html);
        if (!m.Success) return null;
        try { return JsonDocument.Parse(m.Groups[1].Value).RootElement.Clone(); }
        catch (JsonException) { return null; }
    }

    public static IEnumerable<JsonElement> JsonLd(string html)
    {
        foreach (Match m in JsonLdPattern().Matches(html))
        {
            JsonElement root;
            try { root = JsonDocument.Parse(m.Groups[1].Value).RootElement.Clone(); }
            catch (JsonException) { continue; }
            if (root.ValueKind == JsonValueKind.Array) foreach (var x in root.EnumerateArray()) yield return x;
            else if (root.TryGetProperty("@graph", out var g) && g.ValueKind == JsonValueKind.Array) foreach (var x in g.EnumerateArray()) yield return x;
            else yield return root;
        }
    }

    public static bool LooksCaptcha(string html)
    {
        var h = html.Length > 200_000 ? html[..200_000] : html;
        return h.Contains("g-recaptcha", StringComparison.OrdinalIgnoreCase) || h.Contains("cf-chl", StringComparison.OrdinalIgnoreCase)
            || h.Contains("hcaptcha", StringComparison.OrdinalIgnoreCase) || h.Contains("captcha-container", StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>Khung HTML gần như rỗng + nhiều script → giá được tải bằng JavaScript.</summary>
    public static bool LooksJsOnly(string html) => html.Length < 60_000 && ScriptPattern().Matches(html).Count >= 3 && !html.Contains("₫") && !html.Contains("ld+json");

    public static string? Str(JsonElement e, string name) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) ? v.ValueKind switch
        {
            JsonValueKind.String => v.GetString(),
            JsonValueKind.Number => v.GetRawText(),
            _ => null,
        } : null;

    public static decimal? Num(JsonElement e, string name)
    {
        if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(name, out var v)) return null;
        if (v.ValueKind == JsonValueKind.Number && v.TryGetDecimal(out var d)) return d;
        if (v.ValueKind == JsonValueKind.String && decimal.TryParse(v.GetString(), System.Globalization.NumberStyles.Number, System.Globalization.CultureInfo.InvariantCulture, out var d2)) return d2;
        return null;
    }

    [GeneratedRegex(@"<script[^>]*id=""__NEXT_DATA__""[^>]*>(.*?)</script>", RegexOptions.Singleline)] private static partial Regex NextDataPattern();
    [GeneratedRegex(@"<script[^>]*type=""application/ld\+json""[^>]*>(.*?)</script>", RegexOptions.Singleline | RegexOptions.IgnoreCase)] private static partial Regex JsonLdPattern();
    [GeneratedRegex(@"<script[^>]*\ssrc=", RegexOptions.IgnoreCase)] private static partial Regex ScriptPattern();
}

/// <summary>
/// Bộ đọc trang sản phẩm Next.js có dữ liệu SSR dạng WinMart (props.pageProps.product: sku, name, uom, price, salePrice, quantity).
/// Chỉ đọc HTML công khai của trang sản phẩm — không gọi API nội bộ. storeCode trên URL chỉ được ghi lại làm chứng cứ, KHÔNG coi là chi nhánh.
/// </summary>
public sealed partial class WinMartNextAdapter : IGrocerySourceAdapter
{
    public string AdapterKey => "winmart-next";
    public string ParserVersion => "winmart-next/1";

    public bool IsProductUrl(Uri url, SourceConfigDoc cfg) =>
        url.Scheme == "https" && url.Host.Equals(cfg.Host, StringComparison.OrdinalIgnoreCase) && ProductPath().IsMatch(url.AbsolutePath);

    public ParseOutcome Parse(string html, Uri url, SourceConfigDoc cfg)
    {
        if (HtmlBits.LooksCaptcha(html)) return ParseOutcome.Fail(Err.Captcha);
        if (HtmlBits.NextData(html) is not { } nd) return ParseOutcome.Fail(HtmlBits.LooksJsOnly(html) ? Err.JsRequired : Err.NoProductData);
        if (!nd.TryGetProperty("props", out var props) || !props.TryGetProperty("pageProps", out var pp) || !pp.TryGetProperty("product", out var p) || p.ValueKind != JsonValueKind.Object)
            return ParseOutcome.Fail(Err.NoProductData, "Không có pageProps.product");
        var sku = HtmlBits.Str(p, "sku");
        if (string.IsNullOrWhiteSpace(sku)) return ParseOutcome.Fail(Err.SkuMissing);
        var name = HtmlBits.Str(p, "name")?.Trim();
        if (string.IsNullOrWhiteSpace(name)) return ParseOutcome.Fail(Err.NameMissing);
        var listRaw = HtmlBits.Num(p, "price");
        var saleRaw = HtmlBits.Num(p, "salePrice");
        if (listRaw is null && saleRaw is null) return ParseOutcome.Fail(Err.PriceMissing);
        var sale = GroceryText.VndFromNumber(saleRaw ?? listRaw);
        if (sale is null) return ParseOutcome.Fail(Err.PriceInvalid, $"Giá không hợp lệ: {saleRaw ?? listRaw}");
        var list = GroceryText.VndFromNumber(listRaw);
        var qty = HtmlBits.Num(p, "quantity");
        var avail = qty is null ? Avail.Unknown : qty > 0 ? Avail.InStock : Avail.OutOfStock;
        var uom = HtmlBits.Str(p, "uom") ?? "";
        string? storeEcho = pp.TryGetProperty("storeCode", out var sc) && sc.ValueKind == JsonValueKind.String ? sc.GetString() : null;
        return ParseOutcome.Ok(new ParsedListing(sku.Trim(), uom.Trim().ToUpperInvariant(), name, HtmlBits.Str(p, "brandName"), HtmlBits.Str(p, "barcode"),
            sale.Value, list is { } l && l > sale ? l : null, avail, GroceryText.ParsePack(name, uom), HtmlBits.Str(p, "categoryName"), storeEcho,
            storeEcho is null ? "pageProps.storeCode=null (phạm vi web mặc định)" : $"pageProps.storeCode={storeEcho} (chỉ là tham số trả lại, chưa xác minh chi nhánh)"));
    }

    [GeneratedRegex(@"^/products/[A-Za-z0-9._-]+--s\d+$")] private static partial Regex ProductPath();
}

/// <summary>
/// Bộ đọc JSON-LD schema.org Product/Offer (dùng chung cho nhiều website). Bắt buộc tiền VND, tên + SKU thật; JSON-LD giữ chỗ
/// (tên "Sản phẩm", SKU 0, giá 0 — gặp ở GO!) bị từ chối PLACEHOLDER_DATA. Không có Product → phân biệt JS_REQUIRED / NO_PRODUCT_DATA.
/// </summary>
public sealed class JsonLdAdapter : IGrocerySourceAdapter
{
    private static readonly string[] PlaceholderNames = ["san pham", "product", "undefined", "null"];
    public string AdapterKey => "jsonld";
    public string ParserVersion => "jsonld/1";

    public bool IsProductUrl(Uri url, SourceConfigDoc cfg) =>
        url.Scheme == "https" && url.Host.Equals(cfg.Host, StringComparison.OrdinalIgnoreCase) && url.AbsolutePath.Length > 1;

    public ParseOutcome Parse(string html, Uri url, SourceConfigDoc cfg)
    {
        if (HtmlBits.LooksCaptcha(html)) return ParseOutcome.Fail(Err.Captcha);
        var products = HtmlBits.JsonLd(html).Where(e => HtmlBits.Str(e, "@type") is "Product").ToList();
        if (products.Count == 0) return ParseOutcome.Fail(HtmlBits.LooksJsOnly(html) ? Err.JsRequired : Err.NoProductData);
        var p = products[0];
        var name = HtmlBits.Str(p, "name")?.Trim();
        var sku = HtmlBits.Str(p, "sku")?.Trim();
        var offers = p.TryGetProperty("offers", out var o) ? (o.ValueKind == JsonValueKind.Array ? o.EnumerateArray().ToList() : [o]) : [];
        var offer = offers.FirstOrDefault();
        var priceRaw = offers.Count > 0 ? HtmlBits.Num(offer, "price") ?? HtmlBits.Num(offer, "lowPrice") : null;
        if (string.IsNullOrWhiteSpace(name) || PlaceholderNames.Contains(GroceryText.Fold(name)) || sku is null or "" or "0" || priceRaw is 0)
            return ParseOutcome.Fail(Err.Placeholder, "JSON-LD giữ chỗ (tên / SKU / giá không thật)");
        if (offers.Count == 0 || priceRaw is null) return ParseOutcome.Fail(Err.PriceMissing);
        var cur = HtmlBits.Str(offer, "priceCurrency");
        if (cur is not null && !cur.Equals("VND", StringComparison.OrdinalIgnoreCase)) return ParseOutcome.Fail(Err.Currency, cur);
        var price = GroceryText.VndFromNumber(priceRaw);
        if (price is null) return ParseOutcome.Fail(Err.PriceInvalid, $"Giá không hợp lệ: {priceRaw}");
        var av = HtmlBits.Str(offer, "availability") ?? "";
        var avail = av.EndsWith("InStock", StringComparison.OrdinalIgnoreCase) ? Avail.InStock
            : av.EndsWith("OutOfStock", StringComparison.OrdinalIgnoreCase) || av.EndsWith("SoldOut", StringComparison.OrdinalIgnoreCase) ? Avail.OutOfStock : Avail.Unknown;
        string? brand = p.TryGetProperty("brand", out var b) ? b.ValueKind == JsonValueKind.Object ? HtmlBits.Str(b, "name") : b.ValueKind == JsonValueKind.String ? b.GetString() : null : null;
        var gtin = HtmlBits.Str(p, "gtin13") ?? HtmlBits.Str(p, "gtin") ?? HtmlBits.Str(p, "gtin8");
        return ParseOutcome.Ok(new ParsedListing(sku, "", name, brand, gtin, price.Value, null, avail, GroceryText.ParsePack(name), null, null, "JSON-LD Product/Offer VND"));
    }
}

/// <summary>
/// Bộ đọc HTML TĨNH cấu hình bằng CSS selector (trang danh sách hoặc chi tiết). Không chạy JavaScript, không tải tài nguyên phụ.
/// "selector" lấy chữ, "selector@attr" lấy thuộc tính, "@attr" = thuộc tính của chính vùng sản phẩm. Thiếu trường bắt buộc → lỗi riêng mặt hàng.
/// </summary>
public sealed class CssSelectorAdapter : IGrocerySourceAdapter
{
    public string AdapterKey => "css";
    public string ParserVersion => "css/1";

    public bool IsProductUrl(Uri url, SourceConfigDoc cfg) => url.Scheme == "https" && url.Host.Equals(cfg.Host, StringComparison.OrdinalIgnoreCase);

    public ParseOutcome Parse(string html, Uri url, SourceConfigDoc cfg)
    {
        if (cfg.Css is not { } r) return ParseOutcome.Fail(Err.ConfigInvalid, "Thiếu quy tắc css");
        if (HtmlBits.LooksCaptcha(html)) return ParseOutcome.Fail(Err.Captcha);
        IDocument doc;
        try { doc = new HtmlParser(new HtmlParserOptions { IsScripting = false }).ParseDocument(html); }
        catch (Exception ex) { return ParseOutcome.Fail(Err.ParseError, ex.GetType().Name); }
        IHtmlCollection<IElement> nodes;
        try { nodes = doc.QuerySelectorAll(r.Item); }
        catch (DomException) { return ParseOutcome.Fail(Err.ConfigInvalid, "Selector vùng sản phẩm sai"); }
        if (nodes.Length == 0) return ParseOutcome.Fail(HtmlBits.LooksJsOnly(html) ? Err.JsRequired : Err.NoProductData, "Không thấy vùng sản phẩm");

        var list = new List<ParsedListing>();
        var errors = new List<ItemError>();
        var max = Math.Clamp(cfg.MaxItemsPerPage, 1, 200);
        for (var i = 0; i < Math.Min(nodes.Length, max); i++)
        {
            var n = nodes[i];
            try
            {
                var sku = Get(n, r.Sku);
                var name = Get(n, r.Name);
                var priceText = Get(n, r.Price);
                if (string.IsNullOrWhiteSpace(sku)) { errors.Add(new ItemError(i, Err.SkuMissing, null)); continue; }
                if (string.IsNullOrWhiteSpace(name)) { errors.Add(new ItemError(i, Err.NameMissing, sku)); continue; }
                if (string.IsNullOrWhiteSpace(priceText)) { errors.Add(new ItemError(i, Err.PriceMissing, sku)); continue; }
                var price = GroceryText.ParseVnd(priceText);
                if (price is null) { errors.Add(new ItemError(i, Err.PriceInvalid, Trunc(priceText))); continue; }
                var list0 = r.ListPrice is null ? null : GroceryText.ParseVnd(Get(n, r.ListPrice));
                var unit = r.Unit is null ? null : Get(n, r.Unit);
                var stockText = r.Stock is null ? null : GroceryText.Fold(Get(n, r.Stock));
                var avail = stockText is null ? Avail.Unknown
                    : r.OutOfStockText is { } oos && stockText.Contains(GroceryText.Fold(oos)) ? Avail.OutOfStock
                    : r.InStockText is { } ins && stockText.Contains(GroceryText.Fold(ins)) ? Avail.InStock : Avail.Unknown;
                var uom = unit is not null && GroceryText.Fold(unit).Trim('/', ' ') is "kg" or "g" or "gam" ? GroceryText.Fold(unit).Trim('/', ' ') : null;
                var pack = GroceryText.ParsePack(name + (unit is null || uom is not null ? "" : " " + unit), uom);
                string? link = null;
                if (r.Link is not null && Get(n, r.Link) is { Length: > 0 } href && Uri.TryCreate(url, href, out var abs) && abs.Scheme == "https" && abs.Host.Equals(cfg.Host, StringComparison.OrdinalIgnoreCase))
                    link = abs.ToString();
                list.Add(new ParsedListing(sku.Trim(), uom?.ToUpperInvariant() ?? "", name.Trim(), null, null, price.Value, list0 is { } lp && lp > price ? lp : null, avail, pack, null, null,
                    link is null ? "css" : "css · " + link));
            }
            catch (DomException) { errors.Add(new ItemError(i, Err.ConfigInvalid, "Selector sai")); }
        }
        return ParseOutcome.Many(list, errors);
    }

    private static string? Get(IElement scope, string? sel)
    {
        if (string.IsNullOrWhiteSpace(sel)) return null;
        var (css, attr) = SourceConfigValidator.SplitSelector(sel);
        var el = css.Length == 0 ? scope : scope.QuerySelector(css);
        if (el is null) return null;
        var v = attr is null ? el.TextContent : el.GetAttribute(attr);
        return v is null ? null : Regex.Replace(v, @"\s+", " ").Trim();
    }

    private static string Trunc(string s) => s.Length > 40 ? s[..40] : s;
}

/// <summary>Kiểm tra cú pháp selector bằng bộ phân tích của AngleSharp trên tài liệu rỗng.</summary>
public sealed class AngleSharpSelectorChecker : ICssSelectorChecker
{
    public string? Check(string selector)
    {
        try { new HtmlParser().ParseDocument("<html><body></body></html>").QuerySelector(selector); return null; }
        catch (DomException ex) { return ex.Message.Length > 120 ? ex.Message[..120] : ex.Message; }
        catch (Exception ex) { return ex.GetType().Name; }
    }
}
