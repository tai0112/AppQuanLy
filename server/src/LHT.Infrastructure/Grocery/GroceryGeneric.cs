using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using AngleSharp.Dom;
using AngleSharp.Html.Parser;
using LHT.Application.Features.Grocery;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Infrastructure.Grocery;

/// <summary>Đọc giá trị theo quy tắc "selector" / "selector@attr" / "@attr" trong phạm vi một phần tử (không chạy script).</summary>
public static partial class HtmlRules
{
    public static IDocument Parse(string html) => new HtmlParser(new HtmlParserOptions { IsScripting = false }).ParseDocument(html);

    public static string? Get(IElement scope, string? rule)
    {
        if (string.IsNullOrWhiteSpace(rule)) return null;
        var (css, attr) = SourceConfigValidator.SplitSelector(rule);
        var el = css.Length == 0 ? scope : scope.QuerySelector(css);
        if (el is null) return null;
        var v = attr is null ? el.TextContent : el.GetAttribute(attr);
        return v is null ? null : Space().Replace(v, " ").Trim();
    }

    /// <summary>Phần tử khớp quy tắc nằm trong thẻ gạch ngang (del / s / strike) → có thể là giá niêm yết, không phải giá bán.</summary>
    public static bool InStrike(IElement scope, string? rule)
    {
        if (string.IsNullOrWhiteSpace(rule)) return false;
        var (css, _) = SourceConfigValidator.SplitSelector(rule);
        var el = css.Length == 0 ? scope : scope.QuerySelector(css);
        for (var e = el; e is not null && e != scope.ParentElement; e = e.ParentElement)
            if (e.LocalName is "del" or "s" or "strike") return true;
        return false;
    }

    [GeneratedRegex(@"\s+")] public static partial Regex Space();
}

/// <summary>
/// Bộ đọc CHUNG theo cấu hình schema 2 (adapterKey "generic"): CSS, JSON-LD Product/Offer, hoặc JSON công khai nhúng trong HTML;
/// đọc trang chi tiết (1 mặt hàng) hoặc trang danh sách (nhiều mặt hàng). Chuẩn hoá bằng phép có sẵn: tiền Việt, kg→g, l→ml, số gói / lốc.
/// Không chạy JavaScript, không tải tài nguyên phụ, không regex / biểu thức do người dùng nhập. Thiếu giá → vẫn trả mặt hàng (chỉ danh mục).
/// </summary>
public sealed partial class GenericRulesAdapter : IGrocerySourceAdapter
{
    private static readonly string[] PlaceholderNames = ["san pham", "product", "undefined", "null", "ten san pham"];
    public string AdapterKey => GroceryV3.GenericAdapter;
    public string ParserVersion => "generic/1";

    public bool IsProductUrl(Uri url, SourceConfigDoc cfg) => url.Scheme == "https" && url.Host.Equals(cfg.Host, StringComparison.OrdinalIgnoreCase);

    public ParseOutcome Parse(string html, Uri url, SourceConfigDoc cfg)
    {
        if (cfg.Extract is not { } x) return ParseOutcome.Fail(Err.ConfigInvalid, "Thiếu quy tắc đọc dữ liệu");
        if (HtmlBits.LooksCaptcha(html)) return ParseOutcome.Fail(Err.Captcha);
        IDocument doc;
        try { doc = HtmlRules.Parse(html); }
        catch (Exception ex) { return ParseOutcome.Fail(Err.ParseError, ex.GetType().Name); }
        var max = Math.Clamp(cfg.EffectiveItemsPerPage, 1, 200);
        var raws = new List<(Dictionary<string, string?> Raw, bool PriceStruck, bool PriceIsNumber)>();
        try
        {
            switch (x.Type)
            {
                case GroceryV3.ExtractType.JsonLd:
                    {
                        var products = HtmlBits.JsonLd(html).Where(IsProduct).ToList();
                        if (products.Count == 0) return ParseOutcome.Fail(HtmlBits.LooksJsOnly(html) ? Err.JsRequired : Err.NoProductData, "Không có JSON-LD Product");
                        var raw = FromJsonLd(products[0]);
                        // Trường JSON-LD không có (vd quy cách) có thể bổ sung bằng CSS
                        foreach (var (k, rule) in x.Fields) if (doc.DocumentElement is { } root && HtmlRules.Get(root, rule) is { Length: > 0 } v) raw[k] = v;
                        raws.Add((raw, false, raw.ContainsKey("$priceNumber")));
                        break;
                    }
                case GroceryV3.ExtractType.EmbeddedJson:
                    {
                        var script = doc.QuerySelector(x.Script ?? "script#__NEXT_DATA__");
                        if (script is null) return ParseOutcome.Fail(HtmlBits.LooksJsOnly(html) ? Err.JsRequired : Err.NoProductData, "Không thấy thẻ script JSON");
                        JsonElement root;
                        try { root = JsonDocument.Parse(script.TextContent, new JsonDocumentOptions { MaxDepth = 64 }).RootElement.Clone(); }
                        catch (JsonException) { return ParseOutcome.Fail(Err.ParseError, "JSON nhúng không đọc được"); }
                        var items = JsonPathLite.Select(root, x.Root).Where(e => e.ValueKind == JsonValueKind.Object).Take(x.From == GroceryV3.ExtractFrom.List ? max : 1).ToList();
                        if (items.Count == 0) return ParseOutcome.Fail(Err.NoProductData, $"Không có dữ liệu tại {x.Root}");
                        foreach (var it in items)
                        {
                            var raw = new Dictionary<string, string?>();
                            foreach (var (k, path) in x.Fields) raw[k] = JsonPathLite.Text(it, path);
                            var priceNode = x.Fields.TryGetValue("price", out var pp) ? JsonPathLite.Select(it, pp).FirstOrDefault() : default;
                            raws.Add((raw, false, priceNode.ValueKind == JsonValueKind.Number));
                        }
                        break;
                    }
                default:
                    {
                        IEnumerable<IElement> scopes = x.From == GroceryV3.ExtractFrom.List
                            ? doc.QuerySelectorAll(x.Item ?? "*").Take(max)
                            : [x.Item is { } it ? doc.QuerySelector(it) ?? doc.DocumentElement! : doc.DocumentElement!];
                        var list = scopes.ToList();
                        if (list.Count == 0) return ParseOutcome.Fail(HtmlBits.LooksJsOnly(html) ? Err.JsRequired : Err.NoProductData, "Không thấy vùng sản phẩm");
                        foreach (var sc in list)
                        {
                            var raw = new Dictionary<string, string?>();
                            foreach (var (k, rule) in x.Fields) raw[k] = HtmlRules.Get(sc, rule);
                            raws.Add((raw, HtmlRules.InStrike(sc, x.Fields.GetValueOrDefault("price")), false));
                        }
                        break;
                    }
            }
        }
        catch (DomException) { return ParseOutcome.Fail(Err.ConfigInvalid, "Selector sai"); }

        var listings = new List<ParsedListing>();
        var errors = new List<ItemError>();
        for (var i = 0; i < raws.Count; i++)
        {
            var (l, e) = Build(raws[i].Raw, raws[i].PriceStruck, raws[i].PriceIsNumber, url, cfg, i);
            if (l is not null) listings.Add(l);
            if (e is not null) errors.Add(e);
        }
        return ParseOutcome.Many(listings, errors);
    }

    private static bool IsProduct(JsonElement e) => HtmlBits.Str(e, "@type") is "Product"
        || (e.ValueKind == JsonValueKind.Object && e.TryGetProperty("@type", out var t) && t.ValueKind == JsonValueKind.Array && t.EnumerateArray().Any(v => v.GetString() == "Product"));

    private static Dictionary<string, string?> FromJsonLd(JsonElement p)
    {
        var raw = new Dictionary<string, string?>
        {
            ["name"] = HtmlBits.Str(p, "name"),
            ["sku"] = HtmlBits.Str(p, "sku") ?? HtmlBits.Str(p, "productID"),
            ["gtin"] = HtmlBits.Str(p, "gtin13") ?? HtmlBits.Str(p, "gtin") ?? HtmlBits.Str(p, "gtin8"),
            ["brand"] = p.TryGetProperty("brand", out var b) ? b.ValueKind == JsonValueKind.Object ? HtmlBits.Str(b, "name") : b.ValueKind == JsonValueKind.String ? b.GetString() : null : null,
            ["image"] = PageImage.JsonLdImage(p),
        };
        var offers = p.TryGetProperty("offers", out var o) ? (o.ValueKind == JsonValueKind.Array ? o.EnumerateArray().ToList() : [o]) : [];
        if (offers.FirstOrDefault() is { ValueKind: JsonValueKind.Object } of)
        {
            raw["price"] = HtmlBits.Str(of, "price") ?? HtmlBits.Str(of, "lowPrice");
            if (raw["price"] is not null) raw["$priceNumber"] = "1";
            raw["$currency"] = HtmlBits.Str(of, "priceCurrency");
            raw["stock"] = HtmlBits.Str(of, "availability");
            raw["validUntil"] = HtmlBits.Str(of, "priceValidUntil");
        }
        return raw;
    }

    private static (ParsedListing? Listing, ItemError? Error) Build(Dictionary<string, string?> raw, bool priceStruck, bool priceIsNumber, Uri page, SourceConfigDoc cfg, int index)
    {
        var x = cfg.Extract!;
        var n = cfg.Normalize ?? new NormalizeDoc();
        var catalogOnly = cfg.CatalogOnly;
        string? Val(string k) => raw.TryGetValue(k, out var v) && !string.IsNullOrWhiteSpace(v) ? v.Trim() : null;
        var shown = raw.Where(kv => !kv.Key.StartsWith('$')).ToDictionary(kv => kv.Key, kv => kv.Value is { Length: > 120 } s ? s[..120] : kv.Value);

        var name = Val("name");
        if (name is null) return (null, new ItemError(index, Err.NameMissing, Val("sku")));
        string? detail = null;
        if (x.From == GroceryV3.ExtractFrom.List)
        {
            if (Val("link") is { } href) detail = UrlCanon.Normalize(page, href, cfg.Host, cfg.Discovery?.DropParams);
        }
        else detail = UrlCanon.Normalize(null, page.ToString(), cfg.Host, cfg.Discovery?.DropParams) ?? page.ToString();
        var sku = Val("sku");
        if (sku is null && n.SkuFallback == "url" && detail is not null) sku = "u" + UrlCanon.Hash(detail)[..15];
        if (sku is null) return (null, new ItemError(index, Err.SkuMissing, Trunc(name)));
        if (sku.Length > 60) sku = sku[..60];
        if (PlaceholderNames.Contains(GroceryText.Fold(name)) || sku == "0") return (null, new ItemError(index, Err.Placeholder, sku));
        if (raw.GetValueOrDefault("$currency") is { } cur && !cur.Equals("VND", StringComparison.OrdinalIgnoreCase)) return (null, new ItemError(index, Err.Currency, cur));

        // Giá: thiếu / "Liên hệ" / 0 / sai định dạng / đọc nhầm giá gạch ngang → KHÔNG sinh giá (chỉ danh mục hoặc loại theo cấu hình)
        var priceText = Val("price");
        long? price = priceText is null ? null : priceIsNumber && decimal.TryParse(priceText, NumberStyles.Number, CultureInfo.InvariantCulture, out var dn)
            ? GroceryText.VndFromNumber(dn) : GroceryText.ParseVnd(priceText);
        var listText = Val("listPrice");
        long? listPrice = listText is null ? null : decimal.TryParse(listText, NumberStyles.Number, CultureInfo.InvariantCulture, out var ln) && !listText.Contains('.') && !listText.Contains(',')
            ? GroceryText.VndFromNumber(ln) : GroceryText.ParseVnd(listText);
        string? priceIssue = null;
        if (priceText is null) priceIssue = Err.PriceMissing;
        else if (price is null) priceIssue = Err.PriceInvalid;
        else if (priceStruck) priceIssue = "PRICE_STRIKETHROUGH";
        else if (listPrice is { } lp0 && lp0 < price) priceIssue = "PRICE_ABOVE_LIST"; // giá bán > giá niêm yết: nghi đọc nhầm cột
        if (priceIssue is not null && !catalogOnly && n.MissingPrice == "reject")
            return (null, new ItemError(index, priceIssue, Trunc(priceText ?? sku)));

        var stockRaw = Val("stock");
        var avail = Availability(stockRaw, x);
        var unit = Val("unit");
        var uom = unit is not null && GroceryText.Fold(unit).Trim('/', ' ') is "kg" or "g" or "gam" ? GroceryText.Fold(unit).Trim('/', ' ') : null;
        var pack = GroceryText.ParsePack(name + (Val("pack") is { } pk ? " " + pk : "") + (unit is null || uom is not null ? "" : " " + unit), uom);
        var validUntil = ParseDate(Val("validUntil"));
        var conditions = Val("conditions") is { } c ? Trunc(c, 300) : null;
        var variant = (uom ?? (x.Type == GroceryV3.ExtractType.EmbeddedJson ? unit : null) ?? "").ToUpperInvariant();
        if (variant.Length > 30) variant = variant[..30];
        return (new ParsedListing(sku, variant, name.Length > 300 ? name[..300] : name, Val("brand"), Val("gtin") is { Length: <= 20 } g ? g : null,
            priceIssue is null ? price!.Value : 0, priceIssue is null && listPrice is { } lp && lp > price ? lp : null, avail, pack, null, null,
            $"generic:{x.Type}/{x.From}", priceIssue, shown, validUntil, conditions, detail,
            // Ảnh theo TỪNG mặt hàng (trường "image" của chính mục này) — URL tương đối tính theo trang
            GroceryImages.NormalizeUrl(Val("image"), page)), null);
    }

    private static string Availability(string? raw, ExtractDoc x)
    {
        if (raw is null) return Avail.Unknown;
        if (raw.EndsWith("InStock", StringComparison.OrdinalIgnoreCase) || raw.Equals("true", StringComparison.OrdinalIgnoreCase)) return Avail.InStock;
        if (raw.EndsWith("OutOfStock", StringComparison.OrdinalIgnoreCase) || raw.EndsWith("SoldOut", StringComparison.OrdinalIgnoreCase) || raw.Equals("false", StringComparison.OrdinalIgnoreCase))
            return Avail.OutOfStock;
        if (decimal.TryParse(raw, NumberStyles.Number, CultureInfo.InvariantCulture, out var q)) return q > 0 ? Avail.InStock : Avail.OutOfStock;
        var f = GroceryText.Fold(raw);
        if (x.OutOfStockText is { } o && f.Contains(GroceryText.Fold(o))) return Avail.OutOfStock;
        if (x.InStockText is { } i && f.Contains(GroceryText.Fold(i))) return Avail.InStock;
        return Avail.Unknown;
    }

    /// <summary>Hạn ưu đãi: ISO-8601 hoặc dd/MM/yyyy → cuối ngày giờ VN. Không đọc được → null (không bịa hạn).</summary>
    public static DateTimeOffset? ParseDate(string? s)
    {
        if (string.IsNullOrWhiteSpace(s)) return null;
        s = s.Trim();
        if (DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var iso) && s.Contains('-'))
            return s.Length <= 10 ? new DateTimeOffset(iso.Year, iso.Month, iso.Day, 23, 59, 59, VietnamOffset) : iso;
        var m = DatePattern().Match(s);
        if (m.Success && int.TryParse(m.Groups[1].Value, out var d) && int.TryParse(m.Groups[2].Value, out var mo) && int.TryParse(m.Groups[3].Value, out var y)
            && mo is >= 1 and <= 12 && d >= 1 && d <= DateTime.DaysInMonth(y, mo))
            return new DateTimeOffset(y, mo, d, 23, 59, 59, VietnamOffset);
        return null;
    }

    private static string Trunc(string s, int n = 40) => s.Length > n ? s[..n] : s;

    [GeneratedRegex(@"(\d{1,2})/(\d{1,2})/(\d{4})")] private static partial Regex DatePattern();
}

/// <summary>Đọc HTML tĩnh cho khám phá / khảo sát (AngleSharp, không chạy script, không tải tài nguyên phụ).</summary>
public sealed partial class AngleSharpGroceryHtml : IGroceryHtml
{
    private static readonly HashSet<string> Dropped = ["script", "style", "noscript", "iframe", "frame", "form", "input", "button", "select", "textarea", "svg", "template",
        "object", "embed", "link", "meta", "head", "video", "audio", "canvas", "img", "picture", "source"];

    public IReadOnlyList<string> Select(string html, string rule, int max)
    {
        var doc = HtmlRules.Parse(html);
        var (css, attr) = SourceConfigValidator.SplitSelector(rule);
        var list = new List<string>();
        try
        {
            foreach (var el in css.Length == 0 ? new[] { doc.DocumentElement! } : doc.QuerySelectorAll(css).AsEnumerable())
            {
                var v = attr is null ? el.TextContent : el.GetAttribute(attr);
                if (!string.IsNullOrWhiteSpace(v)) list.Add(HtmlRules.Space().Replace(v, " ").Trim());
                if (list.Count >= max) break;
            }
        }
        catch (DomException) { }
        return list;
    }

    public string Fingerprint(string html)
    {
        var doc = HtmlRules.Parse(html);
        foreach (var s in doc.QuerySelectorAll("script,style,noscript").ToList()) s.Remove();
        var text = HtmlRules.Space().Replace(doc.Body?.TextContent ?? "", " ").Trim();
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text)))[..32];
    }

    public InspectPage Inspect(string html, Uri url, string host, int httpStatus)
    {
        var notes = new List<string>();
        var techniques = new List<string>();
        if (HtmlBits.LooksCaptcha(html)) return new InspectPage(url.ToString(), httpStatus, Err.Captcha, [], [], [], [], [], [], null, ["Trang CAPTCHA — dừng, không vượt"]);
        var doc = HtmlRules.Parse(html);

        // JSON-LD Product/Offer
        var ld = new List<FieldCandidate>();
        var lds = HtmlBits.JsonLd(html).Where(e => HtmlBits.Str(e, "@type") is "Product").ToList();
        if (lds.Count > 0)
        {
            techniques.Add("jsonld");
            var p = lds[0];
            var offers = p.TryGetProperty("offers", out var o) ? (o.ValueKind == JsonValueKind.Array ? o.EnumerateArray().FirstOrDefault() : o) : default;
            void Add(string f, string? v, string rule) { if (!string.IsNullOrWhiteSpace(v)) ld.Add(new FieldCandidate(f, rule, [Cut(v)], Norm(f, v), lds.Count)); }
            Add("name", HtmlBits.Str(p, "name"), "jsonld:name");
            Add("sku", HtmlBits.Str(p, "sku"), "jsonld:sku");
            if (offers.ValueKind == JsonValueKind.Object)
            {
                Add("price", HtmlBits.Str(offers, "price") ?? HtmlBits.Str(offers, "lowPrice"), "jsonld:offers.price");
                Add("stock", HtmlBits.Str(offers, "availability"), "jsonld:offers.availability");
                Add("validUntil", HtmlBits.Str(offers, "priceValidUntil"), "jsonld:offers.priceValidUntil");
            }
        }

        // JSON công khai nhúng
        var embedded = new List<JsonCandidate>();
        foreach (var script in doc.QuerySelectorAll("script").Where(s => s.Id == "__NEXT_DATA__" || (s.GetAttribute("type") ?? "").Contains("json", StringComparison.OrdinalIgnoreCase))
                     .Where(s => !(s.GetAttribute("type") ?? "").Contains("ld+json", StringComparison.OrdinalIgnoreCase)).Take(5))
        {
            if (script.TextContent.Length > 3_000_000) continue;
            JsonElement root;
            try { root = JsonDocument.Parse(script.TextContent, new JsonDocumentOptions { MaxDepth = 64 }).RootElement.Clone(); }
            catch (JsonException) { continue; }
            var sel = script.Id is { Length: > 0 } id && IdPattern().IsMatch(id) ? $"script#{id}" : "script[type='application/json']";
            var found = new List<JsonCandidate>();
            var budget = 30_000;
            FindProducts(root, "", sel, found, 0, ref budget);
            embedded.AddRange(found.OrderByDescending(c => c.Count).ThenByDescending(c => c.Fields.Count).Take(4));
        }
        if (embedded.Count > 0) techniques.Add("embedded-json");

        // Vùng lặp giống thẻ sản phẩm
        var regions = FindRegions(doc);
        if (regions.Count > 0) techniques.Add("css");

        // Liên kết cùng miền theo tiền tố đường dẫn + phân trang
        var links = new Dictionary<string, List<string>>(StringComparer.Ordinal);
        var pagination = new List<FieldCandidate>();
        foreach (var a in doc.QuerySelectorAll("a[href]").Take(5000))
        {
            var u = UrlCanon.Normalize(url, a.GetAttribute("href"), host);
            if (u is null) continue;
            var path = new Uri(u).AbsolutePath;
            var seg = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
            var prefix = seg.Length switch { 0 => "/", 1 => "/" + seg[0], _ => "/" + seg[0] + "/" };
            if (!links.TryGetValue(prefix, out var l)) links[prefix] = l = [];
            if (!l.Contains(u)) l.Add(u);
            var text = GroceryText.Fold(a.TextContent).Trim();
            if (a.GetAttribute("rel") == "next") pagination.Add(new FieldCandidate("next-link", "a[rel=next]@href", [u], null, 1));
            else if (text is "sau" or "tiep" or "tiep theo" or "next" or "»" or "›" or ">" && SelectorFor(a) is { } ns)
                pagination.Add(new FieldCandidate("next-link", ns + "@href", [u], null, 1));
            var q = new Uri(u).Query;
            foreach (var pname in new[] { "page", "p", "trang", "pageIndex", "pg" })
                if (q.Contains(pname + "=", StringComparison.OrdinalIgnoreCase) && pagination.All(x => x.Rule != "page-param:" + pname))
                    pagination.Add(new FieldCandidate("page-param", "page-param:" + pname, [u], null, 1));
        }
        var productRule = regions.FirstOrDefault() is { } top && top.Fields.FirstOrDefault(f => f.Field == "link") is { } lk ? $"{top.Item} {lk.Rule}".Trim() : null;
        var linkGroups = links.OrderByDescending(k => k.Value.Count).Take(12)
            .Select(k => new LinkGroup(k.Key, k.Value.Count, k.Value.Take(3).ToList(), k.Value.Count >= 3 ? $"a[href^='{k.Key}']@href" : null)).ToList();
        if (productRule is not null) linkGroups.Insert(0, new LinkGroup("(vùng sản phẩm)", regions[0].Count, regions[0].Fields.First(f => f.Field == "link").Samples, productRule.Replace(" @href", "@href")));

        var visible = HtmlRules.Space().Replace(string.Concat((doc.Body?.Descendants<IText>() ?? []).Where(t => t.ParentElement?.LocalName is not ("script" or "style" or "noscript" or "template"))
            .Select(t => t.Data)), " ").Trim();
        var jsOnly = HtmlBits.LooksJsOnly(html) || (visible.Length < 80 && doc.QuerySelector("script") is not null);
        if (jsOnly) notes.Add(Err.JsRequired + ": khung HTML gần rỗng, dữ liệu tải bằng JavaScript — chưa hỗ trợ trình duyệt cô lập");
        if (techniques.Count == 0) notes.Add("Không thấy JSON-LD, JSON nhúng hay vùng lặp có giá trong HTML tĩnh");
        var nodes = 0;
        var tree = doc.Body is { } body ? Tree(body, 0, ref nodes) : null;
        return new InspectPage(url.ToString(), httpStatus, techniques.Count == 0 && jsOnly ? Err.JsRequired : null, techniques, ld, embedded, regions,
            linkGroups, pagination.DistinctBy(p => p.Rule).Take(6).ToList(), tree, notes);
    }

    // ── JSON nhúng: tìm đối tượng / mảng đối tượng có khoá giống tên + giá ──
    private static readonly string[] NameKeys = ["name", "title", "productName", "product_name", "displayName"];
    private static readonly string[] PriceKeys = ["salePrice", "finalPrice", "sellPrice", "price", "regularPrice", "currentPrice", "priceSale"];
    private static readonly (string Field, string[] Keys)[] FieldKeys =
    [
        ("sku", ["sku", "productCode", "code", "itemCode", "barcode", "productId", "id"]),
        ("name", NameKeys),
        ("price", ["salePrice", "finalPrice", "sellPrice", "priceSale", "currentPrice", "price"]),
        ("listPrice", ["listPrice", "originalPrice", "regularPrice", "oldPrice", "price"]),
        ("unit", ["uom", "unit", "unitName"]),
        ("pack", ["packSize", "size", "weight", "specification"]),
        ("stock", ["quantity", "stock", "inStock", "available", "stockStatus"]),
        ("brand", ["brandName", "brand"]),
    ];

    private static bool ProductLike(JsonElement e) => e.ValueKind == JsonValueKind.Object
        && NameKeys.Any(k => e.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String)
        && PriceKeys.Any(k => e.TryGetProperty(k, out var v) && v.ValueKind is JsonValueKind.Number or JsonValueKind.String);

    private static void FindProducts(JsonElement e, string path, string script, List<JsonCandidate> found, int depth, ref int budget)
    {
        if (--budget < 0 || depth > 14 || found.Count > 20) return;
        if (e.ValueKind == JsonValueKind.Array)
        {
            var items = e.EnumerateArray().Take(200).ToList();
            var like = items.Where(ProductLike).ToList();
            if (like.Count >= 2) { found.Add(new JsonCandidate(script, path + "[*]", like.Count, JsonFields(like))); return; }
            for (var i = 0; i < Math.Min(items.Count, 5); i++) FindProducts(items[i], $"{path}[{i}]", script, found, depth + 1, ref budget);
            return;
        }
        if (e.ValueKind != JsonValueKind.Object) return;
        if (ProductLike(e) && path.Length > 0) { found.Add(new JsonCandidate(script, path, 1, JsonFields([e]))); return; }
        foreach (var p in e.EnumerateObject())
        {
            if (!SafeKey().IsMatch(p.Name)) continue;
            FindProducts(p.Value, path.Length == 0 ? p.Name : path + "." + p.Name, script, found, depth + 1, ref budget);
        }
    }

    private static List<FieldCandidate> JsonFields(List<JsonElement> items)
    {
        var res = new List<FieldCandidate>();
        var used = new HashSet<string>();
        foreach (var (field, keys) in FieldKeys)
            foreach (var k in keys)
            {
                if (used.Contains(k) && field != "listPrice") continue;
                var vals = items.Select(i => JsonPathLite.Text(i, k)).Where(v => !string.IsNullOrWhiteSpace(v)).Take(5).ToList();
                if (vals.Count == 0) continue;
                if (field == "listPrice" && res.FirstOrDefault(r => r.Field == "price")?.Rule == k) continue;
                res.Add(new FieldCandidate(field, k, vals.Select(v => Cut(v!)).ToList(), Norm(field, vals[0]), items.Count(i => JsonPathLite.Text(i, k) is not null)));
                used.Add(k);
                break;
            }
        return res;
    }

    // ── Vùng lặp ──
    private static List<RegionCandidate> FindRegions(IDocument doc)
    {
        var groups = new Dictionary<string, List<IElement>>(StringComparer.Ordinal);
        foreach (var el in (doc.Body?.QuerySelectorAll("*") ?? Enumerable.Empty<IElement>()).Take(8000))
        {
            if (Dropped.Contains(el.LocalName) || el.ClassList.Length == 0) continue;
            var sig = SelectorFor(el);
            if (sig is null) continue;
            if (!groups.TryGetValue(sig, out var l)) groups[sig] = l = [];
            l.Add(el);
        }
        var cands = new List<RegionCandidate>();
        foreach (var (sig, els) in groups.Where(g => g.Value.Count >= 2))
        {
            var withPrice = els.Count(e => MoneyPattern().IsMatch(e.TextContent));
            var withLink = els.Count(e => e.LocalName == "a" || e.QuerySelector("a[href]") is not null);
            // Vùng lặp: ≥ 2 phần tử cùng dạng, đa số có số tiền (thẻ "Liên hệ" / hết giá vẫn thuộc vùng)
            if (withPrice < 2 || withPrice * 2 < els.Count) continue;
            // Ưu tiên vùng nhỏ nhất vẫn chứa đủ tên + giá (không lấy cả danh sách bao ngoài)
            var avgLen = els.Average(e => e.TextContent.Length);
            if (avgLen > 2000) continue;
            var score = withPrice * 3 + withLink * 2 - (int)(avgLen / 200);
            cands.Add(new RegionCandidate(sig, els.Count, RegionFields(els.Take(8).ToList()), score));
        }
        // Danh mục không có giá (kiểu chỉ danh mục): ≥ 3 phần tử anh em cùng dạng, mỗi phần tử có mã (data-*) hoặc liên kết + chữ
        if (cands.Count == 0)
            foreach (var (sig, els) in groups.Where(g => g.Value.Count >= 3))
            {
                var siblings = els.GroupBy(e => e.ParentElement).OrderByDescending(g => g.Count()).First().ToList();
                if (siblings.Count < 3 || siblings.Average(e => e.TextContent.Length) > 400) continue;
                var keyed = siblings.Count(e => e.Attributes.Any(a => a.Name.StartsWith("data-") && a.Name is "data-sku" or "data-id" or "data-product-id" or "data-code")
                    || e.QuerySelector("a[href]") is not null);
                if (keyed * 2 < siblings.Count) continue;
                var fields = RegionFields(siblings.Take(8).ToList());
                if (fields.Any(f => f.Field == "name")) cands.Add(new RegionCandidate(sig, siblings.Count, fields, siblings.Count));
            }
        // Trang chi tiết (1 mặt hàng): không có vùng lặp → gợi ý trường trên toàn trang (Item rỗng = cả trang)
        if (cands.Count == 0 && doc.Body is { } body)
        {
            var fields = new List<FieldCandidate>();
            var root = body.QuerySelectorAll("[data-sku],[data-product-id],[data-id]").FirstOrDefault();
            if (root is not null)
                foreach (var attr in new[] { "data-sku", "data-product-id", "data-id" })
                    if (root.GetAttribute(attr) is { Length: > 0 } v) { fields.Add(new FieldCandidate("sku", (SelectorFor(root) ?? root.LocalName) + "@" + attr, [Cut(v)], v, 1)); break; }
            if (body.QuerySelector("h1") is { } h1 && h1.TextContent.Trim().Length >= 3)
                fields.Add(new FieldCandidate("name", SelectorFor(h1) ?? "h1", [Cut(h1.TextContent.Trim())], Norm("name", h1.TextContent), 1));
            var money = body.QuerySelectorAll("*").Where(e => !Dropped.Contains(e.LocalName) && e.Children.Length == 0 && MoneyPattern().IsMatch(e.TextContent) && e.TextContent.Trim().Length < 40).Take(4).ToList();
            foreach (var m in money)
            {
                var rule = SelectorFor(m);
                if (rule is null) continue;
                var struck = m.LocalName is "del" or "s" or "strike" || m.ParentElement?.LocalName is "del" or "s" or "strike";
                var field = struck || OldPriceClass().IsMatch(rule) ? "listPrice" : fields.Any(f => f.Field == "price") ? "listPrice" : "price";
                if (fields.Any(f => f.Field == field)) continue;
                fields.Add(new FieldCandidate(field, rule, [Cut(m.TextContent.Trim())], Norm(field, m.TextContent.Trim()), 1));
            }
            var stock = body.QuerySelectorAll("*").FirstOrDefault(e => e.Children.Length == 0 && GroceryText.Fold(e.TextContent) is var t && (t.Contains("con hang") || t.Contains("het hang")));
            if (stock is not null && SelectorFor(stock) is { } sr) fields.Add(new FieldCandidate("stock", sr, [Cut(stock.TextContent.Trim())], null, 1));
            if (fields.Any(f => f.Field == "price") && fields.Any(f => f.Field == "name"))
            {
                var scope = root is not null && SelectorFor(root) is { } rs ? rs : "";
                cands.Add(new RegionCandidate(scope, 1, fields.Select(f => scope.Length > 0 && f.Rule.StartsWith(scope + "@") ? f with { Rule = f.Rule[scope.Length..] } : f).ToList(), 1));
            }
        }
        return cands.OrderByDescending(c => c.Score).ThenByDescending(c => c.Fields.Count).Take(5).ToList();
    }

    private static List<FieldCandidate> RegionFields(List<IElement> items)
    {
        var res = new List<FieldCandidate>();
        var first = items[0];
        // mã sản phẩm qua thuộc tính data-*
        foreach (var attr in new[] { "data-sku", "data-id", "data-product-id", "data-code", "data-productid", "data-item-id" })
        {
            var vals = items.Select(i => i.GetAttribute(attr) ?? i.QuerySelector($"[{attr}]")?.GetAttribute(attr)).Where(v => !string.IsNullOrWhiteSpace(v)).ToList();
            if (vals.Count >= Math.Min(3, items.Count))
            {
                var rule = first.HasAttribute(attr) ? "@" + attr : $"[{attr}]@{attr}";
                res.Add(new FieldCandidate("sku", rule, vals.Take(5).Select(v => Cut(v!)).ToList(), vals[0], vals.Count));
                break;
            }
        }
        // các phần tử con có chữ: gom theo selector tương đối
        var seen = new Dictionary<string, List<string>>(StringComparer.Ordinal);
        var struck = new HashSet<string>(StringComparer.Ordinal);
        foreach (var it in items)
            foreach (var el in it.QuerySelectorAll("*").Take(200))
            {
                if (Dropped.Contains(el.LocalName)) continue;
                var own = HtmlRules.Space().Replace(string.Concat(el.ChildNodes.Where(n => n.NodeType == NodeType.Text).Select(n => n.TextContent)), " ").Trim();
                var rel = SelectorFor(el);
                if (rel is null) continue;
                if (own.Length > 0)
                {
                    if (!seen.TryGetValue(rel, out var l)) seen[rel] = l = [];
                    if (l.Count < 8) l.Add(own);
                    if (el.LocalName is "del" or "s" or "strike" || el.ParentElement?.LocalName is "del" or "s" or "strike") struck.Add(rel);
                }
                if (el.LocalName == "a" && el.GetAttribute("href") is { Length: > 0 } href && !seen.ContainsKey(rel + "@href"))
                    seen[rel + "@href"] = [href];
            }
        string? nameRule = null;
        foreach (var (rule, vals) in seen.OrderByDescending(k => k.Value.Count))
        {
            if (rule.EndsWith("@href")) continue;
            var v0 = vals[0];
            var folded = GroceryText.Fold(v0);
            string? field = null;
            if (MoneyPattern().IsMatch(v0) && v0.Length < 40)
                field = struck.Contains(rule) || OldPriceClass().IsMatch(rule) ? "listPrice" : res.Any(r => r.Field == "price") ? "listPrice" : "price";
            else if (folded.Contains("con hang") || folded.Contains("het hang") || folded.Contains("tam het")) field = "stock";
            else if (v0.Length >= 6 && v0.Length <= 200 && !MoneyPattern().IsMatch(v0) && nameRule is null && LetterCount(v0) >= 5
                     && !(PackPattern().IsMatch(folded) && v0.Length <= 12)) { field = "name"; nameRule = rule; }
            else if (PackPattern().IsMatch(folded) && v0.Length < 30) field = "pack";
            if (field is null || res.Any(r => r.Field == field)) continue;
            res.Add(new FieldCandidate(field, rule, vals.Take(5).Select(v => Cut(v)).ToList(), Norm(field, v0), vals.Count));
        }
        if (seen.Keys.FirstOrDefault(k => k.EndsWith("@href")) is { } link)
            res.Add(new FieldCandidate("link", link, seen[link].Take(3).Select(v => Cut(v)).ToList(), null, seen[link].Count));
        else if (first.LocalName == "a") res.Add(new FieldCandidate("link", "@href", items.Select(i => i.GetAttribute("href") ?? "").Take(3).ToList(), null, items.Count));
        return res;
    }

    private static TreeNode? Tree(IElement el, int depth, ref int nodes)
    {
        if (Dropped.Contains(el.LocalName) || nodes > 250) return null;
        nodes++;
        var own = HtmlRules.Space().Replace(string.Concat(el.ChildNodes.Where(n => n.NodeType == NodeType.Text).Select(n => n.TextContent)), " ").Trim();
        var kids = new List<TreeNode>();
        if (depth < 7)
            foreach (var c in el.Children.Take(12))
                if (Tree(c, depth + 1, ref nodes) is { } t) kids.Add(t);
        // Bỏ nút rỗng không có con: cây gọn, không chứa nội dung chủ động
        if (own.Length == 0 && kids.Count == 0) return null;
        if (own.Length == 0 && kids.Count == 1 && el.ClassList.Length == 0) return kids[0];
        return new TreeNode(el.LocalName, el.ClassList.Length == 0 ? null : string.Join(' ', el.ClassList.Take(3)), own.Length == 0 ? null : Cut(own, 80), SelectorFor(el), kids);
    }

    /// <summary>Selector ổn định cho phần tử: thẻ + tối đa 2 lớp hợp lệ (bỏ lớp có số / quá dài — thường sinh tự động).</summary>
    private static string? SelectorFor(IElement el)
    {
        var classes = el.ClassList.Where(c => ClassPattern().IsMatch(c) && !c.Any(char.IsDigit)).Take(2).ToList();
        if (classes.Count == 0 && el.Id is { Length: > 0 } id && ClassPattern().IsMatch(id) && !id.Any(char.IsDigit)) return el.LocalName + "#" + id;
        if (classes.Count == 0) return el.LocalName is "h1" or "h2" or "h3" or "h4" or "a" or "del" or "s" or "strong" or "span" ? el.LocalName : null;
        return el.LocalName + string.Concat(classes.Select(c => "." + c));
    }

    private static string? Norm(string field, string v) => field switch
    {
        "price" or "listPrice" => GroceryText.ParseVnd(v) is { } p ? GroceryText.Vnd(p)
            : decimal.TryParse(v, NumberStyles.Number, CultureInfo.InvariantCulture, out var d) && GroceryText.VndFromNumber(d) is { } p2 ? GroceryText.Vnd(p2) : "không đọc được giá",
        "pack" or "name" => GroceryText.ParsePack(v) is var pk && (pk.Grams ?? pk.Ml ?? pk.Pieces) is { } q
            ? $"{q * pk.PackCount:0.##} {(pk.Grams is not null ? "g" : pk.Ml is not null ? "ml" : "cái")}" : null,
        "validUntil" => GenericRulesAdapter.ParseDate(v)?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
        _ => null,
    };

    private static int LetterCount(string s) => s.Count(char.IsLetter);
    private static string Cut(string s) => Cut(s, 120);
    private static string Cut(string s, int n) => s.Length > n ? s[..n] : s;

    [GeneratedRegex(@"\d{1,3}([.,]\d{3})+\s*(đ|₫|vnd|d)?|\d{4,9}\s*(đ|₫|vnd)", RegexOptions.IgnoreCase)] private static partial Regex MoneyPattern();
    [GeneratedRegex(@"old|origin|regular|list|strike|before|compare|cu", RegexOptions.IgnoreCase)] private static partial Regex OldPriceClass();
    [GeneratedRegex(@"\b\d+([.,]\d+)?\s*(g|gr|gram|kg|ml|l|lit|qua|trung|goi|hop|chai|lon)\b")] private static partial Regex PackPattern();
    [GeneratedRegex(@"^[A-Za-z_][A-Za-z0-9_-]{0,40}$")] private static partial Regex ClassPattern();
    [GeneratedRegex(@"^[A-Za-z_][A-Za-z0-9_-]{0,60}$")] private static partial Regex IdPattern();
    [GeneratedRegex(@"^[A-Za-z0-9_$@-]{1,60}$")] private static partial Regex SafeKey();
}
