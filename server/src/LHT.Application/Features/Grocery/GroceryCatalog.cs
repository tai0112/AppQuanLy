using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Grocery;

/// <summary>
/// Dữ liệu mặc định của Đi chợ: nguồn (kèm dẫn chứng kiểm tra ngày 13/12/2026) và nguyên liệu chuẩn.
/// Mặc định MỌI nguồn web tắt thu thập, tắt hiển thị, tắt lịch — quản trị bật từng nguồn sau pilot. Chỉ nguồn CSV (giá quản trị tự nhập) được hiển thị.
/// </summary>
public static class GroceryCatalog
{
    public static readonly DateTimeOffset CheckedOn = new(2026, 12, 13, 0, 0, 0, TimeSpan.Zero);

    public sealed record SourceSeed(string Key, string Name, string? Home, string? Hosts, string? Terms, string CollectStatus, string DisplayStatus, bool Display, string Evidence,
        string AdapterKey = "csv-manual");

    /// <summary>URL sản phẩm WinMart công khai đã kiểm tra thủ công (13/12/2026) cho pilot: trứng, đậu hũ, rau, thịt, gạo. Đường dẫn tương đối.</summary>
    public static readonly string[] WinMartPilotPaths =
    [
        "/products/dabaco-trung-ga-tuoi-hop-10-qua--s10006029",
        "/products/olala-trung-ga-sach-hop-10_tc--s10195014",
        "/products/dabaco-trung-ga-que-gio-10-qua--s10006067",
        "/products/729-ba-vi-trung-ga-ta-que-hop-10-qua--s10225937",
        "/products/lang-mo-dau-phu-tuoi-hop-400g--s10006085",
        "/products/ichiban-tau-hu-bo-duong-tafu-goi-300g--s10005169",
        "/products/abc-dau-phu-non-lang-mo-300g--s10184007",
        "/products/cai-ngong-500g--s10281707",
        "/products/cai-ngot-500g--s10281708",
        "/products/cai-xoan-300g--s10281809",
        "/products/rau-ma-250g--s10283515",
        "/products/bap-cai-trang--s10054020",
        "/products/meat-deli-thit-heo-xay--s10617947",
        "/products/meat-deli-nac-vai-heo-s--s10140279",
        "/products/meat-deli-suon-vai-heo--s10617948",
        "/products/thit-ba-roi-co-da_mh-giun-que--s10323947",
        "/products/ngoc-nuong-gao-st25-5kg_tv--s10141512",
        "/products/bao-minh-gao-giong-nhat-tui-5kg--s10009734",
        "/products/neptune-gao-japonica-tui-5kg--s10140936",
        "/products/bao-minh-gao-seng-cu-tui-5kg--s10009735",
    ];

    /// <summary>Cấu hình nháp v1 cho nguồn mặc định (chưa kích hoạt — quản trị chạy thử rồi mới kích hoạt).</summary>
    public static SourceConfigDoc? DefaultConfig(string key) => key switch
    {
        "winmart" => new SourceConfigDoc
        {
            Host = "winmart.vn", Paths = [.. WinMartPilotPaths], MaxPages = 20,
            Stores = [new StoreScopeDoc { Code = GroceryConst.WebDefaultScope, Name = "WinMart online (phạm vi web mặc định)", Region = "VN", Channel = "online" }],
        },
        "go" => new SourceConfigDoc
        {
            Host = "sieuthi-go.vn", Paths = ["/product/vi-10-trung-ga-tuoi-go-60g-qua-40231-i.1050440", "/product/trung-ga-ta-go-gio-10-qua-82402-i.2237770"], MaxPages = 10,
            Stores = [new StoreScopeDoc { Code = GroceryConst.WebDefaultScope, Name = "GO! online (cửa hàng mặc định của web)", Region = "VN", Channel = "online" }],
        },
        "bhx" => new SourceConfigDoc
        {
            Host = "www.bachhoaxanh.com", Paths = ["/trung/trung-ga-qlegg-hop-10-qua"], MaxPages = 10,
            Stores = [new StoreScopeDoc { Code = GroceryConst.WebDefaultScope, Name = "Bách Hóa Xanh online", Region = "VN", Channel = "online" }],
        },
        "thanhlong" or "csv" => new SourceConfigDoc { Stores = [new StoreScopeDoc { Code = "manual", Name = "Nhập tay", Region = "VN", Channel = "instore" }] },
        _ => null,
    };

    public static readonly SourceSeed[] Sources =
    [
        new("winmart", "WinMart", "https://winmart.vn/", "winmart.vn", "https://winmart.vn/terms", "pilot", "unverified", false,
            "13/12/2026: robots.txt (winmart.vn) chỉ Disallow /_next/. Trang /terms hiển thị bằng JavaScript — HTML tĩnh không có nội dung điều khoản, " +
            "CHƯA xác minh quyền thu thập tự động / hiển thị lại → giữ chế độ thử, không hiển thị. Trang sản phẩm /products/…--sNNN có dữ liệu SSR " +
            "(tên, SKU, đơn vị, giá, giá bán, tồn). Thêm storeCode trên URL chỉ được trả lại nguyên giá trị, giá và tồn không đổi → không chứng minh được chi nhánh: " +
            "phạm vi 'web mặc định', giá tham khảo. Danh mục tải sản phẩm bằng API nội bộ → không dùng.", "winmart-next"),
        new("go", "GO!", "https://sieuthi-go.vn/", "sieuthi-go.vn", null, "js_required", "unverified", false,
            "13/12/2026: robots.txt cho phép /. Sitemap có URL sản phẩm theo danh mục. HTML tĩnh trang sản phẩm chỉ có JSON-LD giữ chỗ " +
            "(tên 'Sản phẩm', SKU 0, giá 0) và cửa hàng mặc định GO! An Lạc → không có giá thật khi không chạy JavaScript. Parser từ chối (PLACEHOLDER_DATA). Chưa dùng trình duyệt tự động.", "jsonld"),
        new("bhx", "Bách Hóa Xanh", "https://www.bachhoaxanh.com/", "www.bachhoaxanh.com", null, "js_required", "unverified", false,
            "13/12/2026: robots.txt chặn /sp/*, /tim-kiem?key=*, giỏ hàng, tài khoản… Trang sản phẩm /trung/… trả khung HTML ~16 KB, giá tải bằng JavaScript " +
            "(JS_REQUIRED). Không dùng API nội bộ / trình duyệt tự động.", "jsonld"),
        new("thanhlong", "Thành Long", null, null, null, "manual_only", "unverified", false,
            "Chưa xác định đúng đơn vị và tên miền. Không gán thành Big C Thăng Long. Chỉ nhận giá qua nhập CSV theo cửa hàng."),
        new("csv", "Nhập tay / CSV", null, null, null, "manual_only", "approved", true,
            "Giá do quản trị viên nhập (CSV có xem trước) theo quan sát tại cửa hàng. Tách khỏi dữ liệu thu thập tự động."),
    ];

    public sealed record ProductSeed(string Key, string Name, string Group, string BaseUnit, string Keywords, string? Exclude);

    public static readonly ProductSeed[] Products =
    [
        new("egg", "Trứng gà", "egg", GroceryConst.Units.Piece, "trung ga", "trung vit|trung cut|banh|kem|mi|sot|bot|xuc xich"),
        new("tofu", "Đậu hũ", "tofu", GroceryConst.Units.Gram, "dau hu|dau phu|tau hu", "chien|non|ky|sua|nuoc tuong|kho|xao|chao|mam"),
        new("leafy", "Rau lá", "veg", GroceryConst.Units.Gram,
            "cai ngot|cai ngong|cai xanh|cai thia|cai be|cai xoan|cai bo xoi|rau muong|rau ma|rau den|rau mong toi|mong toi|xa lach|bap cai|cai thao|rau cai",
            "kim chi|dua|muoi|say|chua|hat giong|nuoc ep|bot"),
        new("pork", "Thịt heo", "meat", GroceryConst.Units.Gram, "thit heo|nac vai|ba roi|ba chi|suon non|thit xay|nac dam|thit nac",
            "xong khoi|hun khoi|cha bong|xuc xich|lap xuong|dong hop|pate|kho|ruoc|vien|cha lua"),
        new("chicken", "Thịt gà", "meat", GroceryConst.Units.Gram, "thit ga|uc ga|dui ga|canh ga|ga ta|ga cong nghiep",
            "trung|xuc xich|vien|chien|nugget|bot|nuoc dung|hat nem"),
        new("rice", "Gạo", "rice", GroceryConst.Units.Gram, "gao", "banh|bot|giam|sua|ngu coc|nep cam|giay|ruou|mi"),
        new("tomato", "Cà chua", "veg", GroceryConst.Units.Gram, "ca chua", "sot|xot|tuong|nuoc|vi|hop|mi|ca moi|cat mieng"),
        new("cucumber", "Dưa chuột", "veg", GroceryConst.Units.Gram, "dua chuot|dua leo", "ngam|muoi|nuoc|vi|kim chi"),
        new("carrot", "Cà rốt", "veg", GroceryConst.Units.Gram, "ca rot", "nuoc|chao|bot|sua|say|ep"),
        new("potato", "Khoai tây", "veg", GroceryConst.Units.Gram, "khoai tay", "snack|bot|dong lanh|chien|que|soi|lat|vi|banh|say|lays"),
        new("mushroom", "Nấm kim châm", "veg", GroceryConst.Units.Gram, "nam kim cham", "soi|sot|say|lau"),
        new("beef", "Thịt bò", "meat", GroceryConst.Units.Gram, "thit bo|than bo|bap bo|ba chi bo|nam bo uc", "mi|pho|bun|vien|kho|chao|sot|xot|vi|xuc xich|hat nem|bot|banh|hop"),
        new("banana", "Chuối", "fruit", GroceryConst.Units.Gram, "chuoi", "banh|say|sua|nuoc|snack|kem|bot|vi|keo|hoa|la"),
        new("apple", "Táo", "fruit", GroceryConst.Units.Gram, "tao envy|tao gala|tao rockit|tao fuji|tao do my|tao xanh", "nuoc|ep|say|ruou|sua|vi|giam"),
        new("oil", "Dầu ăn", "pantry", GroceryConst.Units.Ml, "dau an|dau cooking|dau dau nanh|dau huong duong", "mi|sot|ca ngu"),
        new("fish-sauce", "Nước mắm", "pantry", GroceryConst.Units.Ml, "nuoc mam", "vi|snack|banh|sot|mi"),
        new("milk", "Sữa tươi", "dairy", GroceryConst.Units.Ml, "sua tuoi|sua thanh trung|sua tiet trung", "banh|sua chua|keo|kem|bot|vi|thach|tra"),
        new("noodles", "Bún khô", "pantry", GroceryConst.Units.Gram, "bun kho", "an lien|vi|goi gia vi"),
    ];

    public static IReadOnlyDictionary<string, ProductSeed> ProductByKey { get; } = Products.ToDictionary(p => p.Key);

    /// <summary>Ghép tự động theo từ khoá (đã bỏ dấu). Trả null khi không khớp hoặc khớp nhiều hơn một nguyên liệu (để quản trị duyệt).</summary>
    public static string? AutoMatch(string name, IEnumerable<(string Key, string? Keywords, string? Exclude)> products)
    {
        var f = GroceryText.Fold(name);
        var hits = products.Where(p => GroceryText.MatchesAny(f, p.Keywords) && !GroceryText.MatchesAny(f, p.Exclude)).Select(p => p.Key).Distinct().ToList();
        return hits.Count == 1 ? hits[0] : null;
    }
}

/// <summary>Thêm nguồn / nguyên liệu / phạm vi mặc định còn thiếu. Không ghi đè chỉnh sửa của quản trị viên. Chạy lại an toàn.</summary>
public sealed class GrocerySeeder(IAppDbContext db, Microsoft.Extensions.Options.IOptions<GroceryOptions>? options = null)
{
    /// <summary>Nguồn web được bật sẵn khi <see cref="GroceryOptions.AutoEnableDefaults"/>: chỉ nguồn đọc được HTML tĩnh (GO! / BHX cần JavaScript → không có giá).</summary>
    public static readonly string[] AutoEnableKeys = ["winmart"];

    public async Task SeedAsync(CancellationToken ct = default)
    {
        var sources = await db.Set<GrocerySource>().ToListAsync(ct);
        foreach (var s in GroceryCatalog.Sources)
        {
            var existing = sources.FirstOrDefault(x => x.Key == s.Key);
            if (existing is not null)
            {
                // Tương thích dòng cũ: nguồn mặc định chưa có bộ đọc / phiên bản → gán theo adapter đang dùng. Nguồn lạ: giữ nguyên (cần cấu hình).
                if (existing.AdapterKey != s.AdapterKey && !await db.Set<GrocerySourceVersion>().AnyAsync(v => v.SourceId == existing.Id, ct))
                    existing.AdapterKey = s.AdapterKey;
                continue;
            }
            var src = new GrocerySource
            {
                Id = Guid.CreateVersion7(), Key = s.Key, Name = s.Name, AdapterKey = s.AdapterKey, HomeUrl = s.Home, AllowedHosts = s.Hosts, TermsUrl = s.Terms,
                CollectStatus = s.CollectStatus, DisplayStatus = s.DisplayStatus, DisplayEnabled = s.Display, CollectEnabled = false,
                ScheduleEnabled = false, ScheduleTime = "05:30", MinDelaySeconds = 5, EvidenceNote = s.Evidence, CheckedAt = GroceryCatalog.CheckedOn,
            };
            db.Set<GrocerySource>().Add(src);
            sources.Add(src);
        }
        var products = await db.Set<GroceryProduct>().ToListAsync(ct);
        var order = 0;
        foreach (var p in GroceryCatalog.Products)
        {
            order++;
            if (products.Any(x => x.Key == p.Key)) continue;
            db.Set<GroceryProduct>().Add(new GroceryProduct
            {
                Id = Guid.CreateVersion7(), Key = p.Key, Name = p.Name, Group = p.Group, BaseUnit = p.BaseUnit, Keywords = p.Keywords, ExcludeKeywords = p.Exclude, SortOrder = order,
            });
        }
        await db.SaveChangesAsync(ct);

        // Cấu hình nháp v1 cho nguồn mặc định chưa có phiên bản nào. Nguồn CSV / Thành Long (nhập tay) được kích hoạt luôn vì không thu thập.
        var withVersion = await db.Set<GrocerySourceVersion>().Select(v => v.SourceId).Distinct().ToListAsync(ct);
        foreach (var src in sources.Where(x => !withVersion.Contains(x.Id)))
        {
            if (GroceryCatalog.DefaultConfig(src.Key) is not { } cfg) continue;
            var manual = src.AdapterKey == "csv-manual";
            db.Set<GrocerySourceVersion>().Add(new GrocerySourceVersion
            {
                Id = Guid.CreateVersion7(), SourceId = src.Id, Version = 1, AdapterKey = src.AdapterKey, ConfigJson = SourceConfigValidator.Serialize(cfg),
                ConfigHash = SourceConfigValidator.Hash(src.AdapterKey, cfg), Status = manual ? "active" : "draft", ChangeNote = "Cấu hình mặc định",
                ActivatedAt = manual ? CheckedOnNow() : null,
            });
            if (manual) src.ActiveConfigVersion = 1;
        }
        await db.SaveChangesAsync(ct);

        var winmart = sources.First(s => s.Key == "winmart");
        if (!await db.Set<GroceryStore>().AnyAsync(s => s.SourceId == winmart.Id && s.Code == GroceryConst.WebDefaultScope, ct))
        {
            db.Set<GroceryStore>().Add(new GroceryStore
            {
                Id = Guid.CreateVersion7(), SourceId = winmart.Id, Code = GroceryConst.WebDefaultScope, Name = "WinMart online (phạm vi web mặc định)",
                Region = "VN", Channel = "online", BranchVerified = false,
            });
            await db.SaveChangesAsync(ct);
        }

        if (options?.Value.AutoEnableDefaults == true) await AutoEnableAsync(sources, ct);
    }

    /// <summary>Bật sẵn nguồn mặc định chưa được quản trị chỉnh (chỉ có v1 nháp "Cấu hình mặc định", chưa từng kích hoạt). Lịch 05:30 VN đã qua → bộ lập lịch xếp lượt ngay.</summary>
    private async Task AutoEnableAsync(List<GrocerySource> sources, CancellationToken ct)
    {
        var now = DateTimeOffset.UtcNow;
        foreach (var src in sources.Where(s => AutoEnableKeys.Contains(s.Key) && s.ActiveConfigVersion == null))
        {
            var versions = await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == src.Id).ToListAsync(ct);
            // Chỉ có v1 mặc định, chưa từng kích hoạt (đã chạy thử — đạt / lỗi — vẫn tính là chưa chỉnh)
            if (versions is not [{ Version: 1, ChangeNote: "Cấu hình mặc định", ActivatedAt: null } v] || v.Status is "active" or "retired") continue;
            v.Status = "active";
            v.ActivatedAt = now;
            src.ActiveConfigVersion = 1;
            src.AdapterKey = v.AdapterKey;
            src.CollectEnabled = true;
            src.ScheduleEnabled = true;
            src.DisplayStatus = "approved";
            src.DisplayEnabled = true;
            GroceryAudit.Add(db, now, null, "source.auto-enable", src.Id, 1, "Bật sẵn khi khởi động (Grocery:AutoEnableDefaults)",
                new { collect = true, schedule = true, display = true, src.ScheduleTime });
        }
        await db.SaveChangesAsync(ct);
    }

    private static DateTimeOffset CheckedOnNow() => DateTimeOffset.UtcNow;
}
