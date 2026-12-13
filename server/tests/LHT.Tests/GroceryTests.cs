using System.Net;
using System.Text;
using LHT.Application.Features.Grocery;
using LHT.Application.Features.Permissions;
using LHT.Infrastructure.Grocery;
using Xunit;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Tests;

/// <summary>Tải trang giả: URL → hàm trả kết quả. Hỗ trợ ETag (304), đếm lượt tải, móc trước khi tải (đổi trạng thái giữa lượt).</summary>
internal sealed class FakeFetcher : IGroceryFetcher
{
    public readonly Dictionary<string, Func<FetchResult>> Pages = new();
    public readonly List<string> Calls = [];
    public Action<string, int>? BeforeFetch;
    public bool UseEtag = true;

    public void Html(string url, string html) => Pages[url] = () => Ok(html);
    public void Status(string url, int code) => Pages[url] = () => code switch
    {
        429 => FetchResult.Error(FetchStatus.RateLimited, Err.RateLimited, 429, TimeSpan.FromMinutes(45)),
        401 or 403 => FetchResult.Error(FetchStatus.Blocked, Err.Blocked, code),
        >= 500 => FetchResult.Error(FetchStatus.Transient, Err.Transient, code),
        _ => FetchResult.Error(FetchStatus.Failed, Err.Http, code),
    };

    private static FetchResult Ok(string html) => new(FetchStatus.Ok, 200, html, "\"h" + html.GetHashCode().ToString("x") + "\"", null, null, null);

    public Task<FetchResult> FetchAsync(Uri url, string? etag, string? lastModified, CancellationToken ct)
    {
        var key = url.ToString();
        BeforeFetch?.Invoke(key, Calls.Count);
        Calls.Add(key);
        if (!Pages.TryGetValue(key, out var f)) return Task.FromResult(FetchResult.Error(FetchStatus.NotFound, Err.NotFound, 404));
        var r = f();
        if (UseEtag && r.Status == FetchStatus.Ok && etag is not null && etag == r.Etag) return Task.FromResult(new FetchResult(FetchStatus.NotModified, 304, null, etag, null, null, null));
        return Task.FromResult(r);
    }

    /// <summary>Nạp toàn bộ manifest fixture (tests/LHT.Tests/Fixtures/Grocery/manifest.json).</summary>
    public static FakeFetcher FromFixtures()
    {
        var f = new FakeFetcher();
        var dir = GroceryFixtures.Dir;
        var map = System.Text.Json.JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(Path.Combine(dir, "manifest.json")))!;
        foreach (var (url, file) in map)
            if (file.StartsWith("status:")) f.Status(url, int.Parse(file[7..]));
            else f.Html(url, File.ReadAllText(Path.Combine(dir, file), Encoding.UTF8));
        return f;
    }
}

internal static class GroceryFixtures
{
    public static string Dir => Path.Combine(AppContext.BaseDirectory, "Fixtures", "Grocery");
    public static string Read(string rel) => File.ReadAllText(Path.Combine(Dir, rel), Encoding.UTF8);

    public static readonly string[] Hosts = ["winmart.vn", "sieuthi-go.vn", "www.bachhoaxanh.com", "fixture-a.lintin.test", "fixture-b.lintin.test"];

    /// <summary>Cấu hình nguồn A (danh sách thẻ sản phẩm, 2 chi nhánh qua tham số branch).</summary>
    public static SourceConfigDoc ConfigA(string priceSelector = ".price-now", params string[] paths) => new()
    {
        Host = "fixture-a.lintin.test",
        Paths = paths.Length > 0 ? [.. paths] : ["/danh-muc/di-cho"],
        Stores =
        [
            new StoreScopeDoc { Code = "q1", Name = "Chi nhánh Quận 1", Region = "HCM", Channel = "online", Query = new() { ["branch"] = "q1" }, BranchVerified = true },
            new StoreScopeDoc { Code = "q3", Name = "Chi nhánh Quận 3", Region = "HCM", Channel = "online", Query = new() { ["branch"] = "q3" }, BranchVerified = true },
        ],
        MaxPages = 5,
        MinDelaySeconds = 5,
        Css = new CssRulesDoc
        {
            Item = "li.product-card", Sku = "@data-sku", Name = ".product-name", Price = priceSelector, ListPrice = ".price-old", Stock = ".stock",
            InStockText = "còn hàng", OutOfStockText = "hết hàng", Link = "a.product-link@href",
        },
    };

    /// <summary>Cấu hình nguồn B (bảng giá, markup khác hẳn A) — cùng bộ đọc "css".</summary>
    public static SourceConfigDoc ConfigB(params string[] paths) => new()
    {
        Host = "fixture-b.lintin.test",
        Paths = paths.Length > 0 ? [.. paths] : ["/bang-gia.html"],
        Stores = [new StoreScopeDoc { Code = "web-default", Name = "Chợ mẫu B", Region = "HCM", Channel = "instore", BranchVerified = true }],
        MaxPages = 5,
        MinDelaySeconds = 5,
        Css = new CssRulesDoc { Item = "#bang-gia tr[itemtype=product]", Sku = "@data-code", Name = "td.ten", Price = "td.gia@data-vnd", Stock = "td.tinh-trang", InStockText = "có sẵn", OutOfStockText = "tạm hết" },
    };

    /// <summary>Trang danh sách kiểu A dựng trong test (để đổi giá giữa các lượt).</summary>
    public static string PageA(params (string Sku, string Name, string Price)[] rows) =>
        "<html><body><ul>" + string.Concat(rows.Select(r =>
            $"<li class=\"product-card\" data-sku=\"{r.Sku}\"><a class=\"product-link\" href=\"/sp/{r.Sku}\"><h3 class=\"product-name\">{r.Name}</h3></a><span class=\"price-now\">{r.Price}</span><span class=\"stock\">Còn hàng</span></li>"))
        + "</ul></body></html>";

    public const string UrlAq1 = "https://fixture-a.lintin.test/danh-muc/di-cho?branch=q1";
    public const string UrlAq3 = "https://fixture-a.lintin.test/danh-muc/di-cho?branch=q3";
    public const string UrlB = "https://fixture-b.lintin.test/bang-gia.html";
}

/// <summary>Đi chợ — quy tắc thuần: đọc giá / quy cách, bộ đọc HTML, kiểm tra cấu hình, robots, địa chỉ nội bộ, bộ tối ưu giỏ, lịch giờ VN.</summary>
public sealed class GroceryRulesTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 13, 3, 0, 0, TimeSpan.Zero); // 10:00 VN

    // ───────────── Giá & quy cách

    [Theory]
    [InlineData("39.000₫", 39000L)]
    [InlineData("39,000 đ", 39000L)]
    [InlineData("1.234.567 VND", 1234567L)]
    [InlineData("24000", 24000L)]
    [InlineData("0", null)]
    [InlineData("0đ", null)]
    [InlineData("-5.000", null)]
    [InlineData("Liên hệ", null)]
    [InlineData("18.990,5", null)]
    [InlineData("", null)]
    public void G01_ParseVnd_rejects_zero_negative_and_fraction(string text, long? expected) => Assert.Equal(expected, GroceryText.ParseVnd(text));

    [Fact]
    public void G02_ParsePack_pieces_grams_weighed_and_no_guessing()
    {
        Assert.Equal(10m, GroceryText.ParsePack("Trứng gà tươi Dabaco hộp 10 quả").Pieces);
        Assert.Equal(6m, GroceryText.ParsePack("Trứng gà hộp 6 quả").Pieces);
        var tofu = GroceryText.ParsePack("Tàu hũ bổ dưỡng Tafu gói 300g");
        Assert.Equal(300m, tofu.Grams);
        Assert.Null(tofu.Pieces); // "gói 300 g" không phải 300 quả
        Assert.Equal(5000m, GroceryText.ParsePack("Gạo ST25 túi 5Kg").Grams);
        var eggsWithWeight = GroceryText.ParsePack("Vỉ 10 trứng gà tươi GO 60g/quả");
        Assert.Equal(10m, eggsWithWeight.Pieces); // 60g/quả là khối lượng mỗi quả, không phải quy cách gói
        var pork = GroceryText.ParsePack("MEATDELI Thịt heo xay", "KG");
        Assert.True(pork.IsWeighed);
        Assert.Null(GroceryText.ParsePack("Bắp cải trắng").Grams); // không suy đoán khối lượng
        Assert.Equal((10m, Units.Piece), GroceryText.ParsePack("Trứng gà hộp 10 quả").For(Units.Piece));
        Assert.Equal((null, null), GroceryText.ParsePack("Trứng gà hộp 10 quả").For(Units.Gram)); // không đổi quả ↔ gram
    }

    // ───────────── Bộ đọc HTML (fixture)

    private static ParseOutcome ParseWinMart(string file, string slug)
    {
        var cfg = GroceryCatalog.DefaultConfig("winmart")!;
        return new WinMartNextAdapter().Parse(GroceryFixtures.Read(file), new Uri("https://winmart.vn/products/" + slug), cfg);
    }

    [Fact]
    public void G03_WinMart_next_data_fields_sale_stock_weighed()
    {
        var egg = Assert.Single(ParseWinMart("winmart/egg10.html", "x--s1").Listings);
        Assert.Equal("90000001", egg.Sku);
        Assert.Equal(39000, egg.PriceVnd);
        Assert.Equal(10m, egg.Pack.Pieces);
        Assert.Equal(Avail.InStock, egg.Availability);
        Assert.Contains("storeCode=null", egg.Evidence);

        var tofu = Assert.Single(ParseWinMart("winmart/tofu.html", "x--s3").Listings);
        Assert.Equal(11000, tofu.PriceVnd); // giá bán
        Assert.Equal(12000, tofu.ListPriceVnd); // giá gốc cao hơn → giữ để hiển thị

        Assert.Equal(Avail.OutOfStock, Assert.Single(ParseWinMart("winmart/oos.html", "x--s7").Listings).Availability);
        Assert.True(Assert.Single(ParseWinMart("winmart/pork.html", "x--s5").Listings).Pack.IsWeighed);
    }

    [Theory]
    [InlineData("winmart/noname.html", Err.NameMissing)]
    [InlineData("winmart/zero.html", Err.PriceInvalid)]
    [InlineData("winmart/decimal.html", Err.PriceInvalid)]
    [InlineData("winmart/captcha.html", Err.Captcha)]
    [InlineData("winmart/jsonly.html", Err.JsRequired)]
    [InlineData("winmart/changed.html", Err.NoProductData)]
    public void G04_WinMart_bad_pages_never_produce_price(string file, string code)
    {
        var r = ParseWinMart(file, "x--s9");
        Assert.Empty(r.Listings);
        Assert.Equal(code, r.ErrorCode);
    }

    [Fact]
    public void G05_JsonLd_rejects_GO_placeholder_and_BHX_shell_accepts_real_offer()
    {
        var a = new JsonLdAdapter();
        var go = new SourceConfigDoc { Host = "sieuthi-go.vn" };
        Assert.Equal(Err.Placeholder, a.Parse(GroceryFixtures.Read("other/go-placeholder.html"), new Uri("https://sieuthi-go.vn/product/x"), go).ErrorCode);
        Assert.Equal(Err.JsRequired, a.Parse(GroceryFixtures.Read("other/bhx-shell.html"), new Uri("https://www.bachhoaxanh.com/trung/x"), new SourceConfigDoc { Host = "www.bachhoaxanh.com" }).ErrorCode);
        var ok = Assert.Single(a.Parse(GroceryFixtures.Read("other/jsonld-ok.html"), new Uri("https://sieuthi-go.vn/product/y"), go).Listings);
        Assert.Equal(38500, ok.PriceVnd);
        Assert.Equal(10m, ok.Pack.Pieces);
    }

    [Fact]
    public void G06_Css_reader_same_adapter_two_markups_item_errors_kept_separate()
    {
        var css = new CssSelectorAdapter();
        var a = css.Parse(GroceryFixtures.Read("css/a-q1.html"), new Uri(GroceryFixtures.UrlAq1), GroceryFixtures.ConfigA());
        Assert.Equal(7, a.Listings.Count);
        Assert.Equal(Err.PriceInvalid, Assert.Single(a.ItemErrors).Code); // "Liên hệ" → lỗi riêng mặt hàng, không 0đ
        Assert.Equal(Avail.OutOfStock, a.Listings.Single(l => l.Sku == "A-MUONG").Availability);
        Assert.Equal(13500, a.Listings.Single(l => l.Sku == "A-TOFU").ListPriceVnd);
        Assert.Contains("https://fixture-a.lintin.test/sp/A-EGG10", a.Listings.Single(l => l.Sku == "A-EGG10").Evidence);

        var b = css.Parse(GroceryFixtures.Read("css/b.html"), new Uri(GroceryFixtures.UrlB), GroceryFixtures.ConfigB());
        Assert.Equal(5, b.Listings.Count);
        Assert.Equal(Err.NameMissing, Assert.Single(b.ItemErrors).Code);
        Assert.Equal(45000, b.Listings.Single(l => l.Sku == "B-701").PriceVnd); // giá từ thuộc tính data-vnd
        Assert.Equal(Avail.OutOfStock, b.Listings.Single(l => l.Sku == "B-705").Availability);

        // Quy tắc của A áp lên trang B → không thấy vùng sản phẩm, không bịa dữ liệu
        Assert.Equal(Err.NoProductData, css.Parse(GroceryFixtures.Read("css/b.html"), new Uri(GroceryFixtures.UrlB), GroceryFixtures.ConfigA()).ErrorCode);
    }

    // ───────────── Kiểm tra cấu hình (V2.1)

    [Fact]
    public void G07_Validator_unapproved_host_bad_selector_bad_path_low_delay()
    {
        var checker = new AngleSharpSelectorChecker();
        Assert.Empty(SourceConfigValidator.Validate("css", GroceryFixtures.ConfigA(), GroceryFixtures.Hosts, checker));

        var evil = GroceryFixtures.ConfigA();
        evil.Host = "evil.example.com";
        Assert.Contains("host", SourceConfigValidator.Validate("css", evil, GroceryFixtures.Hosts, checker).Keys);

        var badSel = GroceryFixtures.ConfigA(priceSelector: "span[");
        var e = SourceConfigValidator.Validate("css", badSel, GroceryFixtures.Hosts, checker);
        Assert.Contains(e.Keys, k => k.Contains("price", StringComparison.OrdinalIgnoreCase));

        var badPath = GroceryFixtures.ConfigA(".price-now", "https://other.example/x");
        Assert.NotEmpty(SourceConfigValidator.Validate("css", badPath, GroceryFixtures.Hosts, checker));
        Assert.NotEmpty(SourceConfigValidator.Validate("css", GroceryFixtures.ConfigA(".price-now", "/a/../b"), GroceryFixtures.Hosts, checker));

        var fast = GroceryFixtures.ConfigA();
        fast.MinDelaySeconds = 1;
        Assert.NotEmpty(SourceConfigValidator.Validate("css", fast, GroceryFixtures.Hosts, checker));

        Assert.NotEmpty(SourceConfigValidator.Validate("dll:custom", GroceryFixtures.ConfigA(), GroceryFixtures.Hosts, checker)); // không nạp bộ đọc lạ
        var noCss = GroceryFixtures.ConfigA();
        noCss.Css = null;
        Assert.NotEmpty(SourceConfigValidator.Validate("css", noCss, GroceryFixtures.Hosts, checker));
    }

    [Fact]
    public void G08_Config_hash_changes_with_rules_and_adapter()
    {
        var h1 = SourceConfigValidator.Hash("css", GroceryFixtures.ConfigA());
        Assert.Equal(h1, SourceConfigValidator.Hash("css", SourceConfigValidator.Parse(SourceConfigValidator.Serialize(GroceryFixtures.ConfigA()))!));
        Assert.NotEqual(h1, SourceConfigValidator.Hash("css", GroceryFixtures.ConfigA(".price-old")));
        Assert.NotEqual(h1, SourceConfigValidator.Hash("jsonld", GroceryFixtures.ConfigA()));
    }

    // ───────────── An toàn tải trang

    [Theory]
    [InlineData("127.0.0.1", false)]
    [InlineData("10.1.2.3", false)]
    [InlineData("172.16.0.1", false)]
    [InlineData("192.168.1.10", false)]
    [InlineData("169.254.169.254", false)]
    [InlineData("100.64.0.1", false)]
    [InlineData("0.0.0.0", false)]
    [InlineData("::1", false)]
    [InlineData("fc00::1", false)]
    [InlineData("fe80::1", false)]
    [InlineData("::ffff:127.0.0.1", false)]
    [InlineData("8.8.8.8", true)]
    [InlineData("2606:4700::1111", true)]
    public void G09_IsPublic_blocks_internal_addresses(string ip, bool expected) => Assert.Equal(expected, SafeGroceryFetcher.IsPublic(IPAddress.Parse(ip)));

    [Fact]
    public void G10_Robots_rules()
    {
        var wm = RobotsRules.Parse("User-agent: *\nDisallow: /_next/\n", "LinTin-Grocery");
        Assert.True(wm.IsAllowed("/products/dabaco-trung-ga-tuoi-hop-10-qua--s10006029"));
        Assert.False(wm.IsAllowed("/_next/data/x.json"));
        var bhx = RobotsRules.Parse("User-agent: *\nDisallow: /sp/*\nAllow: /sp/ok\n\nUser-agent: LinTin-Grocery\nDisallow: /private\n", "LinTin-Grocery");
        Assert.False(bhx.IsAllowed("/private/a"));
        Assert.True(bhx.IsAllowed("/sp/abc")); // nhóm riêng khớp tên → chỉ áp nhóm đó
        var all = RobotsRules.Parse("User-agent: *\nDisallow: /\n", "LinTin-Grocery");
        Assert.False(all.IsAllowed("/products/x"));
    }

    [Fact]
    public async Task G11_Fetcher_refuses_unapproved_host_and_http()
    {
        using var http = new HttpClient(new ThrowingHandler());
        var f = new SafeGroceryFetcher(http, new GroceryFetchOptions { ApprovedHosts = ["winmart.vn"] }, TimeProvider.System);
        Assert.Equal(Err.HostNotAllowed, (await f.FetchAsync(new Uri("https://evil.example.com/x"), null, null, default)).ErrorCode);
        Assert.Equal(Err.HostNotAllowed, (await f.FetchAsync(new Uri("http://winmart.vn/x"), null, null, default)).ErrorCode);
    }

    private sealed class ThrowingHandler : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct) => throw new InvalidOperationException("Không được gọi mạng");
    }

    // ───────────── Bộ chạy lượt (không SQL)

    private static GroceryRunner Runner(FakeFetcher f, IEnumerable<IGrocerySourceAdapter>? adapters = null) =>
        new(f, adapters ?? GroceryRegistration.Adapters, new ManualClock(Now), (_, _) => Task.CompletedTask);

    private static RunRequest Req(string adapter, SourceConfigDoc cfg, params string[] urls) =>
        new("t", adapter, cfg, urls.Select(u => new Uri(u)).ToList(), 0, null, TimeSpan.Zero, "fixture", "test");

    [Fact]
    public async Task G12_Runner_missing_adapter_is_source_error_not_crash()
    {
        var r = await Runner(FakeFetcher.FromFixtures()).RunAsync(Req("khong-co", GroceryFixtures.ConfigA(), GroceryFixtures.UrlAq1), new MemoryRunSink(), default);
        Assert.Equal("failed", r.Outcome);
        Assert.Equal(Err.AdapterMissing, r.StopCode);
    }

    [Fact]
    public async Task G13_Runner_429_defers_403_blocks_and_parser_broken_pauses()
    {
        var f = FakeFetcher.FromFixtures();
        var cfg = GroceryCatalog.DefaultConfig("winmart")!;
        var r429 = await Runner(f).RunAsync(Req("winmart-next", cfg, "https://winmart.vn/products/fx-qua-tai--s90000015", "https://winmart.vn/products/fx-trung-ga-hop-10-qua--s90000001"), new MemoryRunSink(), default);
        Assert.Equal("deferred", r429.Outcome);
        Assert.True(r429.PauseUntil >= Now.AddMinutes(30));
        Assert.Equal(1, f.Calls.Count(c => c.Contains("qua-tai"))); // không thử lại dồn dập khi bị giới hạn
        Assert.DoesNotContain(f.Calls, c => c.Contains("s90000001")); // dừng lượt

        var r403 = await Runner(f).RunAsync(Req("winmart-next", cfg, "https://winmart.vn/products/fx-bi-chan--s90000014"), new MemoryRunSink(), default);
        Assert.Equal("blocked", r403.Outcome);
        Assert.True(r403.PauseUntil >= Now.AddDays(29));

        var broken = new FakeFetcher();
        var urls = Enumerable.Range(1, 6).Select(i => $"https://winmart.vn/products/doi-cau-truc-{i}--s{i}").ToArray();
        foreach (var u in urls) broken.Html(u, GroceryFixtures.Read("winmart/changed.html"));
        var rb = await Runner(broken).RunAsync(Req("winmart-next", cfg, urls), new MemoryRunSink(), default);
        Assert.Equal("parser_broken", rb.Outcome);
        Assert.Equal(5, broken.Calls.Count);

        var r5xx = await Runner(f).RunAsync(Req("winmart-next", cfg, "https://winmart.vn/products/fx-loi-may-chu--s90000016", "https://winmart.vn/products/fx-trung-ga-hop-10-qua--s90000001"), new MemoryRunSink(), default);
        Assert.Equal(3, f.Calls.Count(c => c.Contains("loi-may-chu"))); // 1 + 2 lần thử lại
        Assert.Equal(1, r5xx.Ok); // lỗi một trang không chặn trang khác, không bị hiểu là hết hàng
        Assert.Equal("partial", r5xx.Outcome);
    }

    // ───────────── Bộ tối ưu giỏ

    private static readonly StoreInfo S1 = new(Guid.NewGuid(), "Cửa hàng 1", "a", "A", "online", true, "HCM");
    private static readonly StoreInfo S2 = new(Guid.NewGuid(), "Cửa hàng 2", "a", "A", "online", true, "HCM");

    private static OfferCandidate Offer(StoreInfo s, string product, string name, decimal? qty, string unit, long price, string avail = Avail.InStock,
        bool weighed = false, DateTimeOffset? validUntil = null, string priceType = PriceTypes.Regular, DateTimeOffset? confirmed = null) =>
        new(Guid.NewGuid(), Guid.NewGuid(), s.StoreId, product, name, qty, unit, weighed, price, null, avail, priceType, confirmed ?? Now.AddHours(-1), validUntil, null, null, "crawl");

    private static BasketRequest Need(long budget, params NeedLine[] needs) => new(budget, 10, needs, Now, TimeSpan.FromHours(24));

    [Fact]
    public void G14_Egg_test_10_eggs_picks_box_of_10_at_39000_not_two_boxes_of_6()
    {
        var offers = new[] { Offer(S1, "egg", "Trứng gà hộp 6 quả", 6, Units.Piece, 24000), Offer(S1, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 39000) };
        var r = BasketOptimizer.Suggest(Need(150000, new NeedLine("egg", "Trứng gà", 10, Units.Piece, true)), [S1], offers);
        var line = Assert.Single(Assert.Single(r.Stores).Lines);
        var pick = Assert.Single(line.Picks);
        Assert.Equal("Trứng gà hộp 10 quả", pick.ListingName);
        Assert.Equal(1, pick.Packs);
        Assert.Equal(39000, line.CostVnd);
        Assert.Equal(0m, line.Leftover);
    }

    [Fact]
    public void G15_Incomplete_basket_never_ranked_cheapest_and_branches_never_mixed()
    {
        var offers = new[]
        {
            Offer(S1, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 30000), // S1 rẻ nhưng thiếu rau
            Offer(S2, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 45000),
            Offer(S2, "leafy", "Cải ngọt 500g", 500, Units.Gram, 15000),
        };
        var r = BasketOptimizer.Suggest(Need(150000, new NeedLine("egg", "Trứng", 10, Units.Piece, true), new NeedLine("leafy", "Rau", 400, Units.Gram, true)), [S1, S2], offers);
        Assert.Equal(S2.StoreId, r.Stores[0].Store.StoreId);
        Assert.True(r.Stores[0].Complete);
        Assert.False(r.Stores[1].Complete);
        Assert.Equal(1, r.Stores[1].RequiredMissing);
        Assert.True(r.Stores[1].EstimateTotalVnd < r.Stores[0].EstimateTotalVnd); // rẻ hơn nhưng vẫn xếp sau
        foreach (var b in r.Stores)
            Assert.All(b.Lines.SelectMany(l => l.Picks), p => Assert.Contains(offers, o => o.OfferId == p.OfferId && o.StoreId == b.Store.StoreId));
    }

    [Fact]
    public void G16_Reserve_over_budget_and_budget_ladder()
    {
        Assert.Equal(15000, BasketOptimizer.ReserveOf(150000, 10));
        Assert.Equal(15556, BasketOptimizer.ReserveOf(155555, 10)); // làm tròn lên — không để thiếu dự phòng
        Assert.Equal(0, BasketOptimizer.ReserveOf(150000, 0));
        var offers = new[]
        {
            Offer(S1, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 39000), Offer(S1, "leafy", "Cải ngọt 500g", 500, Units.Gram, 15000),
            Offer(S1, "tofu", "Đậu hũ 300g", 300, Units.Gram, 12000),
        };
        NeedLine[] Needs(int meals) =>
        [
            new("egg", "Trứng", 4 * meals, Units.Piece, true), new("leafy", "Rau", 400 * meals, Units.Gram, true), new("tofu", "Đậu", 300 * meals, Units.Gram, true),
        ];
        var lastMeals = 0;
        foreach (var budget in new long[] { 50000, 100000, 150000, 200000, 500000 })
        {
            var b = Assert.Single(BasketOptimizer.Suggest(Need(budget, Needs(1)), [S1], offers).Stores);
            Assert.Equal(66000, b.EstimateTotalVnd); // 1 bữa: 39.000 + 15.000 + 12.000
            Assert.Equal(budget - BasketOptimizer.ReserveOf(budget, 10) >= 66000, b.WithinBudget);
            Assert.Equal(budget - BasketOptimizer.ReserveOf(budget, 10) - 66000, b.RemainingVnd); // âm = vượt, cảnh báo
            var meals = BasketOptimizer.MaxMealsAffordable(m => Need(budget, Needs(m)), S1, offers);
            Assert.True(meals >= lastMeals);
            lastMeals = meals;
        }
        Assert.Equal(0, BasketOptimizer.MaxMealsAffordable(m => Need(50000, Needs(m)), S1, offers));
        Assert.True(lastMeals >= 5);
    }

    [Fact]
    public void G17_Weighed_items_estimate_only_and_excluded_from_certain_total()
    {
        var offers = new[] { Offer(S1, "pork", "Thịt heo xay", 1000, Units.Gram, 156900, weighed: true), Offer(S1, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 39000) };
        var b = Assert.Single(BasketOptimizer.Suggest(Need(500000, new NeedLine("pork", "Thịt", 300, Units.Gram, true), new NeedLine("egg", "Trứng", 10, Units.Piece, true)), [S1], offers).Stores);
        var pork = b.Lines.Single(l => l.ProductKey == "pork");
        Assert.Equal("estimate", pork.Status);
        Assert.Equal(39000, b.CertainTotalVnd);
        Assert.True(b.EstimateTotalVnd > b.CertainTotalVnd);
    }

    [Fact]
    public void G18_Out_of_stock_expired_promo_at_VN_midnight_and_member_price_rejected()
    {
        // Ưu đãi hết hạn 23:59:59 ngày 13/12 giờ VN = 16:59:59Z
        var until = new DateTimeOffset(2026, 12, 13, 23, 59, 59, TimeSpan.FromHours(7));
        var promo = Offer(S1, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 30000, validUntil: until, priceType: PriceTypes.Promo);
        Assert.Null(BasketOptimizer.Reject(promo, Units.Piece, new DateTimeOffset(2026, 12, 13, 23, 0, 0, TimeSpan.FromHours(7)), null));
        Assert.NotNull(BasketOptimizer.Reject(promo, Units.Piece, new DateTimeOffset(2026, 12, 14, 0, 0, 0, TimeSpan.FromHours(7)), null));
        Assert.NotNull(BasketOptimizer.Reject(Offer(S1, "egg", "x hộp 10 quả", 10, Units.Piece, 30000, Avail.OutOfStock), Units.Piece, Now, null));
        Assert.NotNull(BasketOptimizer.Reject(Offer(S1, "egg", "x", null, Units.Piece, 30000), Units.Piece, Now, null)); // thiếu quy cách
        Assert.NotNull(BasketOptimizer.Reject(Offer(S1, "leafy", "Rau bó", 1, Units.Bunch, 5000), Units.Gram, Now, null)); // không đổi bó ↔ gram
    }

    [Fact]
    public void G19_Stale_price_marks_basket_reference()
    {
        var old = Offer(S1, "egg", "Trứng gà hộp 10 quả", 10, Units.Piece, 39000, confirmed: Now.AddHours(-30));
        var b = Assert.Single(BasketOptimizer.Suggest(Need(150000, new NeedLine("egg", "Trứng", 10, Units.Piece, true)), [S1], [old]).Stores);
        Assert.True(b.IsReference);
        Assert.NotEmpty(b.ReferenceReasons);
    }

    // ───────────── Lịch giờ VN

    [Fact]
    public void G20_Schedule_0530_VN_is_2230_UTC_previous_day()
    {
        var next = GroceryJobQueue.NextScheduledUtc("05:30", new DateTimeOffset(2026, 12, 13, 12, 0, 0, TimeSpan.Zero)); // 19:00 VN
        Assert.Equal(new DateTimeOffset(2026, 12, 13, 22, 30, 0, TimeSpan.Zero), next);
        var justAfter = GroceryJobQueue.NextScheduledUtc("05:30", new DateTimeOffset(2026, 12, 13, 22, 30, 0, TimeSpan.Zero));
        Assert.Equal(new DateTimeOffset(2026, 12, 14, 22, 30, 0, TimeSpan.Zero), justAfter);
    }

    // ───────────── Quyền

    [Fact]
    public void G21_Admin_api_requires_admin_permission_not_granted_to_users()
    {
        var policy = (Microsoft.AspNetCore.Authorization.AuthorizeAttribute)typeof(LHT.Api.Controllers.GroceryAdminController).GetCustomAttributes(true)
            .Single(a => a.GetType().Name == "HasPermissionAttribute");
        Assert.EndsWith(Perm.QuanTriDiCho, policy.Policy);
        var ops = PermissionCatalog.Modules.SelectMany(m => m.Operations).ToList();
        Assert.False(ops.Single(o => o.Code == Perm.QuanTriDiCho).ForUser);
        Assert.True(ops.Single(o => o.Code == Perm.DiCho).ForUser);
        // Không action quản trị nào gỡ quyền bằng [AllowAnonymous]
        Assert.DoesNotContain(typeof(LHT.Api.Controllers.GroceryAdminController).GetMethods(), m => m.GetCustomAttributes(true).Any(a => a.GetType().Name == "AllowAnonymousAttribute"));
    }
}
