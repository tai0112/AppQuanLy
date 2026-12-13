namespace LHT.Application.Features.Grocery;

public sealed record SourceTemplateDto(string Key, string Name, string Description, SourceConfigDoc Config);

/// <summary>
/// Mẫu cấu hình lưu sẵn cho quy trình thêm nguồn. Mẫu mang tên siêu thị CHỈ là cấu hình dữ liệu (không có nhánh code theo tên siêu thị):
/// chọn mẫu → điền miền / đường dẫn → khảo sát → chỉnh trường → chạy thử.
/// </summary>
public static class GroceryTemplates
{
    public static SourceConfigDoc Base(string host = "") => new()
    {
        Schema = SourceConfigDoc.Schema2,
        Host = host,
        Mode = GroceryV3.Modes.CatalogAndPrices,
        Stores = [new StoreScopeDoc { Code = GroceryConst.WebDefaultScope, Name = "Online", Region = "VN", Channel = "online", BranchVerified = false }],
        Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.List, Seeds = ["/"] },
        Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.Detail, Type = GroceryV3.ExtractType.JsonLd },
        Normalize = new NormalizeDoc(),
        Limits = new LimitsDoc(),
        Schedule = new ScheduleDoc(),
        Quality = new QualityDoc(),
    };

    public static IReadOnlyList<SourceTemplateDto> All() =>
    [
        new("jsonld-sitemap", "Sitemap + trang chi tiết JSON-LD", "Website công bố sitemap XML và trang sản phẩm có JSON-LD Product/Offer (phổ biến nhất).",
            With(Base(), c => { c.Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.Sitemap, Seeds = ["/sitemap.xml"], MaxIndexPagesPerRun = 20 }; })),
        new("category-jsonld", "Danh mục HTML → chi tiết JSON-LD", "Trang danh mục liệt kê liên kết sản phẩm, có phân trang; giá đọc ở trang chi tiết bằng JSON-LD.",
            With(Base(), c => c.Discovery = new DiscoveryDoc
            {
                Type = GroceryV3.Discovery.Category, Seeds = ["/danh-muc"], ProductLink = "a@href", IncludePathPrefixes = ["/san-pham/"],
                Pagination = new PaginationDoc { Type = GroceryV3.Paging.NextLink, Selector = "a[rel=next]@href" }, MaxIndexPagesPerRun = 30,
            })),
        new("category-css", "Đọc trực tiếp thẻ sản phẩm trên trang danh mục (CSS)", "Trang danh mục HTML tĩnh có tên, giá trong từng thẻ — không cần mở trang chi tiết.",
            With(Base(), c =>
            {
                c.Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.Category, Seeds = ["/danh-muc"], Pagination = new PaginationDoc { Type = GroceryV3.Paging.PageParam, Param = "page", Start = 2, Max = 20 } };
                c.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.List, Type = GroceryV3.ExtractType.Css, Item = ".product-item", Fields = new() { ["name"] = ".product-name", ["price"] = ".price", ["sku"] = "@data-sku" } };
            })),
        new("nextjs-detail", "Trang chi tiết Next.js (__NEXT_DATA__) — mẫu kiểu WinMart", "JSON công khai nhúng trong HTML: props.pageProps.product (sku, name, uom, price, salePrice, quantity). Chỉ là cấu hình lưu sẵn.",
            With(Base(), c =>
            {
                c.Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.List, Seeds = ["/products/vi-du--s10000000"] };
                c.Extract = new ExtractDoc
                {
                    From = GroceryV3.ExtractFrom.Detail, Type = GroceryV3.ExtractType.EmbeddedJson, Script = "script#__NEXT_DATA__", Root = "props.pageProps.product",
                    Fields = new() { ["sku"] = "sku", ["name"] = "name", ["unit"] = "uom", ["price"] = "salePrice", ["listPrice"] = "price", ["stock"] = "quantity", ["brand"] = "brandName" },
                };
            })),
        new("catalog-only", "Chỉ lấy danh mục (chưa thu giá)", "Website có tên / mã sản phẩm nhưng giá trống hoặc 'Liên hệ' (kiểu FujiMart): lưu danh mục, không sinh giá.",
            With(Base(), c => { c.Mode = GroceryV3.Modes.CatalogOnly; c.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.List, Type = GroceryV3.ExtractType.Css, Item = ".product", Fields = new() { ["name"] = ".name", ["sku"] = "@data-sku", ["price"] = ".price" } }; })),
    ];

    private static SourceConfigDoc With(SourceConfigDoc c, Action<SourceConfigDoc> f) { f(c); return c; }
}
