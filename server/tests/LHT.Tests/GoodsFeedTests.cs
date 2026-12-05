using System.Net;
using System.Text;
using LHT.Api.Services;
using LHT.Application.Features.MarketPrices;
using Microsoft.Extensions.Configuration;
using Xunit;

namespace LHT.Tests;

/// <summary>Lấy giá vàng (SJC) / xăng dầu (Saigon Petro) tự động: đọc bảng nguồn, ghép danh mục cấu hình, cấu hình mặc định hợp lệ.</summary>
public class GoodsFeedTests
{
    private const string SjcJson = """
        {"success":true,"latestDate":"13:50 05/12/2026","data":[
         {"Id":1,"TypeName":"Vàng SJC 1L, 10L, 1KG","BranchName":"Hồ Chí Minh","Buy":"134,000","BuyValue":134000000.0000,"Sell":"138,000","SellValue":138000000.0000},
         {"Id":2,"TypeName":"Vàng nhẫn SJC 99,99% 1 chỉ, 2 chỉ, 5 chỉ","BranchName":"Hồ Chí Minh","BuyValue":133800000.0,"SellValue":137800000.0},
         {"Id":3,"TypeName":"Nữ trang 99%","BranchName":"Hồ Chí Minh","BuyValue":128940594.0594,"SellValue":135940594.0594},
         {"Id":4,"TypeName":"Vàng SJC 1L, 10L, 1KG","BranchName":"Miền Bắc","BuyValue":134100000.0,"SellValue":138100000.0},
         {"Id":5,"TypeName":"Vàng SJC 1L, 10L, 1KG","BranchName":"Cà Mau","BuyValue":0,"SellValue":138000000.0}
        ]}
        """;

    private const string SaigonPetroHtml = """
        <div class="marquee-box"><marquee class="marquee">
         <span class="tt">Giá bán lẻ xăng, dầu: </span>
            <a class="item" href="/ban-le-xang-dau">
         <span>Xăng E10 RON 95 mức 3</span>
         <span>18.580 đ</span>
         </a>
          <a class="item" href="/ban-le-xang-dau">
         <span>Dầu Điêzen 0.05S mức 2</span>
         <span>24.780 đ</span>
         </a>
         <span class="tt">Giá bán lẻ gas: </span>
            <a class="item" href="/ban-le-gas">
         <span>Chai gas SP loại 12 kg</span>
         <span>601.500 đ</span>
         </a>
        </marquee></div>
        """;

    private const string BtmcHtml = """
        <div>Cập nhật lúc 05/12/2026 10:00 ĐVT 1 = 1.000 VNĐ</div>
        <table class="bd_price_home"><tbody>
        <tr><th>Thương phẩm</th><th>Loại vàng</th><th>Hàm lượng</th><th>Mua vào</th><th>Bán ra</th></tr>
        <tr><td rowspan="3"><img src="/UserFiles/files/Logo.png" /></td>
            <td> VÀNG MIẾNG VRTL BẢO TÍN <br/>MINH CHÂU </td><td><b> 999.9 </b><br /> (24k)</td><td><b> 13320 </b></td><td><b> 13770 </b></td></tr>
        <tr><td> NHẪN TRÒN TRƠN BẢO TÍN<br/> MINH CHÂU </td><td><b>999.9</b><br />(24k)</td><td><b>13320</b></td><td><b>13770</b></td></tr>
        <tr><td> VÀNG HỆ THỐNG </td><td><b>999.9</b><br />(24k)</td><td><b>11700</b></td><td>Liên hệ&nbsp;&nbsp;</td></tr>
        <tr><td><img src="/sjc.png" /></td><td> VÀNG MIẾNG SJC </td><td><b>999.9</b><br />(24k)</td><td><b>13320</b></td><td><b>13800</b></td></tr>
        <tr><td rowspan="2"><img src="/v.png" /></td><td> TRANG SỨC VÀNG RỒNG THĂNG LONG </br>999.9 </td><td><b>999.9</b><br />(24k)</td><td><b>13170</b></td><td><b>13670</b></td></tr>
        <tr><td> TRANG SỨC VÀNG RỒNG THĂNG LONG </td><td><b>99.9</b></td><td><b>13150</b></td><td><b>13650</b></td></tr>
        </tbody></table>
        <table class="bd_price_home"><tr><td>BẠC MIẾNG</td><td>Ag 999</td><td>1579</td><td>1659</td></tr></table>
        """;

    [Fact]
    public void Btmc_Parse_ThousandsPerChi_NamePlusPurity_ContactMeansUnlisted()
    {
        var (rows, published) = GoodsFeedClient.ParseBtmc(BtmcHtml);
        Assert.Equal(new DateTimeOffset(2026, 12, 5, 10, 0, 0, TimeSpan.FromHours(7)), published);
        Assert.Contains(rows, r => r.Name == "VÀNG MIẾNG VRTL BẢO TÍN MINH CHÂU 999.9" && r.Side == "sell" && r.Value == 13_770_000m);
        Assert.Contains(rows, r => r.Name == "VÀNG MIẾNG SJC 999.9" && r.Side == "buy" && r.Value == 13_320_000m);
        Assert.Contains(rows, r => r.Name == "TRANG SỨC VÀNG RỒNG THĂNG LONG 99.9");
        Assert.Contains(rows, r => r.Name == "VÀNG HỆ THỐNG 999.9" && r.Side == "buy");
        Assert.DoesNotContain(rows, r => r.Name == "VÀNG HỆ THỐNG 999.9" && r.Side == "sell"); // "Liên hệ"
        Assert.DoesNotContain(rows, r => r.Name.Contains("BẠC"));                                // chỉ bảng vàng đầu tiên
        Assert.Empty(GoodsFeedClient.ParseBtmc("<html>bảo trì</html>").Rows);
    }

    private static GoodsOptions Gold() => new()
    {
        Enabled = true, Sources = ["sjc"],
        Products =
        [
            new() { Source = "sjc", Code = "SJC_1L", Name = "Vàng miếng SJC", Match = "vang sjc 1l,  10l, 1kg", Unit = "luong", Regions = ["HCM", "HN", "MT"],
                RegionNames = new() { ["HCM"] = "Hồ Chí Minh", ["HN"] = "Miền Bắc", ["MT"] = "Miền Trung" }, Sides = ["buy", "sell"] },
            new() { Source = "sjc", Code = "NHAN", Name = "Vàng nhẫn SJC 99,99% 1 chỉ, 2 chỉ, 5 chỉ", Unit = "luong", Regions = ["HCM"],
                RegionNames = new() { ["HCM"] = "Hồ Chí Minh" }, Sides = ["buy", "sell"] },
            new() { Source = "sjc", Code = "CU", Name = "Nữ trang 99%", Unit = "luong", Active = false, Sides = ["buy", "sell"] },
            new() { Source = "doji", Code = "D", Name = "Vàng SJC 1L, 10L, 1KG", Unit = "luong", Sides = ["buy", "sell"] },
        ],
    };

    [Fact]
    public void Sjc_Parse_PricesPerLuong_PublishedInVietnamTime()
    {
        var (rows, published) = GoodsFeedClient.ParseSjc(SjcJson);
        Assert.Equal(new DateTimeOffset(2026, 12, 5, 13, 50, 0, TimeSpan.FromHours(7)), published);
        Assert.Contains(rows, r => r.Name == "Vàng SJC 1L, 10L, 1KG" && r.Region == "Hồ Chí Minh" && r.Side == "sell" && r.Value == 138_000_000m);
        Assert.Contains(rows, r => r.Name == "Nữ trang 99%" && r.Side == "buy" && r.Value == 128_940_594m); // làm tròn đồng
        Assert.DoesNotContain(rows, r => r.Region == "Cà Mau" && r.Side == "buy"); // giá 0 = không niêm yết
        Assert.Throws<MarketSourceException>(() => GoodsFeedClient.ParseSjc("""{"success":false}"""));
    }

    [Fact]
    public void Catalog_MapsByNameAndRegion_IgnoresInactiveOtherSourceAndMissingRegions()
    {
        var (raws, _) = GoodsFeedClient.ParseSjc(SjcJson);
        var rows = GoodsCatalog.Map("sjc", raws, Gold());
        Assert.Equal(6, rows.Count); // SJC_1L × (HCM, HN) × 2 + NHAN HCM × 2; MT không có trong bảng nguồn
        var hn = Assert.Single(rows, r => r.ProductCode == "SJC_1L" && r.Region == "HN" && r.Side == "sell");
        Assert.Equal(138_100_000m, hn.Value);
        Assert.Equal("luong", hn.Unit);
        Assert.Equal("Vàng miếng SJC", hn.Name);
        Assert.DoesNotContain(rows, r => r.ProductCode is "CU" or "D");
    }

    [Fact]
    public void SaigonPetro_Parse_OnlyFuelItems_SingleRegionAssigned()
    {
        var raws = GoodsFeedClient.ParseSaigonPetro(SaigonPetroHtml);
        Assert.Equal(2, raws.Count); // bỏ dòng gas
        Assert.Contains(raws, r => r.Name == "Xăng E10 RON 95 mức 3" && r.Value == 18_580m && r.Side == "retail" && r.Region is null);

        var fuel = new GoodsOptions
        {
            Enabled = true, Sources = ["saigonpetro"],
            Products =
            [
                new() { Source = "saigonpetro", Code = "E10", Name = "Xăng E10 RON 95-III", Match = "Xăng E10 RON 95 mức 3", Unit = "lit", Regions = ["1"], Sides = ["retail"] },
                new() { Source = "saigonpetro", Code = "RON95V", Name = "Xăng RON 95-V", Unit = "lit", Regions = ["1"], Sides = ["retail"] }, // nguồn không có
                new() { Source = "saigonpetro", Code = "DO", Name = "DO", Match = "Dau Diezen 0.05S muc 2", Unit = "lit", Regions = ["1", "2"], Sides = ["retail"] }, // 2 vùng: không đoán vùng
            ],
        };
        var row = Assert.Single(GoodsCatalog.Map("saigonpetro", raws, fuel));
        Assert.Equal(("E10", "1", 18_580m), (row.ProductCode, row.Region, row.Value));
        Assert.Empty(GoodsFeedClient.ParseSaigonPetro("<html><body>Bảo trì</body></html>"));
    }

    [Fact]
    public void Fold_IgnoresCaseDiacriticsAndSpaces()
        => Assert.Equal(GoodsCatalog.Fold("  Dầu   Điêzen 0.05S MỨC 2 "), GoodsCatalog.Fold("dau diezen 0.05s muc 2"));

    [Fact]
    public void DefaultAppSettings_GoldAndFuelAreAutomatic_AndValid()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "src", "LHT.Api", "appsettings.json");
        var o = new ConfigurationBuilder().AddJsonFile(Path.GetFullPath(path)).Build().GetSection("MarketPrices").Get<MarketPricesOptions>()!;
        var keys = new HashSet<string>(["vcb", "erapi", .. ManualMarketSources.All.Select(s => s.Key)], StringComparer.OrdinalIgnoreCase);
        Assert.Empty(MarketConfig.Validate(o, keys));
        o = new MarketConfig(o, keys).Current; // bản đã chuẩn hoá (loại giá mặc định theo nhóm) như máy chủ dùng
        Assert.All(o.Gold.Sources.Concat(o.Fuel.Sources), s => Assert.True(ManualMarketSources.Find(s)!.Auto, $"{s} phải là nguồn tự động"));
        // Mỗi sản phẩm tự động ánh xạ được ít nhất từ bảng mẫu (tên nguồn ghi đúng)
        var (gold, _) = GoodsFeedClient.ParseSjc(SjcJson);
        Assert.Contains(GoodsCatalog.Map("sjc", gold, o.Gold), r => r.ProductCode == "SJC_1L" && r.Region == "HCM");
        var btmc = GoodsCatalog.Map("btmc", GoodsFeedClient.ParseBtmc(BtmcHtml).Rows, o.Gold);
        Assert.Contains(btmc, r => r.ProductCode == "BTMC_SJC" && r.Side == "sell" && r.Value == 13_800_000m && r.Unit == "chi");
        Assert.Contains(btmc, r => r.ProductCode == "BTMC_NHAN" && r.Side == "buy");
        Assert.Contains(btmc, r => r.ProductCode == "BTMC_TS_9999" && r.Value == 13_670_000m); // tên nguồn đã kèm "999.9" → không ghép lặp
        Assert.Contains(GoodsCatalog.Map("saigonpetro", GoodsFeedClient.ParseSaigonPetro(SaigonPetroHtml), o.Fuel), r => r.ProductCode == "E10_RON95_III");
    }

    [Fact]
    public async Task Providers_FetchFixedUrls_BlockedPageIsAnError()
    {
        var handler = new StubHandler(req => req.RequestUri!.Host switch
        {
            "sjc.com.vn" => SjcJson,
            _ => SaigonPetroHtml,
        });
        var feed = new GoodsFeedClient(new HttpClient(handler), TimeProvider.System);
        var gold = Gold();
        gold.Products.RemoveAll(p => p.Source != "sjc");
        var cfg = new MarketConfig(new MarketPricesOptions { Gold = gold, Fuel = new GoodsOptions { Enabled = true, Sources = ["saigonpetro"],
            Products = [new() { Source = "saigonpetro", Code = "E10", Name = "Xăng E10 RON 95 mức 3", Unit = "lit", Regions = ["1"] }] } },
            ["sjc", "doji", "saigonpetro"]);

        var g = await new SjcMarketProvider(feed, cfg).FetchAsync(default);
        Assert.Equal(6, g.Rows.Count);
        Assert.NotNull(g.PublishedAt);
        var f = await new SaigonPetroMarketProvider(feed, cfg).FetchAsync(default);
        Assert.Equal("E10", Assert.Single(f.Rows).ProductCode);
        Assert.Equal([GoodsFeedClient.SjcUrl, GoodsFeedClient.SaigonPetroUrl], handler.Urls);

        var blocked = new GoodsFeedClient(new HttpClient(new StubHandler(_ => "<!DOCTYPE html><title>Just a moment...</title>")), TimeProvider.System);
        var ex = await Assert.ThrowsAsync<MarketSourceException>(() => new SjcMarketProvider(blocked, cfg).FetchAsync(default));
        Assert.Equal("BLOCKED", ex.Code);
    }

    private sealed class StubHandler(Func<HttpRequestMessage, string> body) : HttpMessageHandler
    {
        public List<string> Urls { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Urls.Add(request.RequestUri!.ToString());
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body(request), Encoding.UTF8) });
        }
    }
}
