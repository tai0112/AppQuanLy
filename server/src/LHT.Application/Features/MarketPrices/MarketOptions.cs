using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.MarketPrices;

/// <summary>
/// Cấu hình TẬP TRUNG của tiện ích Thị trường (mục "MarketPrices" trong appsettings / biến môi trường MarketPrices__...).
/// Máy chủ quyết định mã nào được công bố, thứ tự, nguồn, loại giá, khối trang chủ — app chỉ đọc qua GET /api/v1/market/config.
/// Đổi cấu hình rồi khởi động lại (hoặc sửa appsettings khi máy chủ bật reloadOnChange) là app thấy, không cần phát hành app mới.
/// </summary>
public sealed class MarketPricesOptions
{
    public bool Enabled { get; set; } = true;

    /// <summary>Tự lấy lại giá sau bấy nhiêu phút kể từ lần lấy gần nhất. Vietcombank yêu cầu tối đa 1 lần / 5 phút.</summary>
    public int IntervalMinutes { get; set; } = 30;

    /// <summary>Nút "Lấy giá ngay" trong app: mỗi nguồn cách lần thử trước tối thiểu bấy nhiêu phút (chặn bấm dồn làm nguồn chặn máy chủ).</summary>
    public int ManualCooldownMinutes { get; set; } = 5;

    /// <summary>Giữ lịch sử bao nhiêu ngày (giá mới nhất của mỗi chuỗi luôn được giữ).</summary>
    public int RetentionDays { get; set; } = 365;

    public FxOptions Fx { get; set; } = new();
    public GoodsOptions Gold { get; set; } = new() { DisplayUnit = "luong", PreferredSide = MarketSides.Sell, OfficialUrl = "https://sjc.com.vn/gia-vang-online" };
    public GoodsOptions Fuel { get; set; } = new() { DisplayUnit = "lit", PreferredSide = MarketSides.Retail, OfficialUrl = "https://www.petrolimex.com.vn", Regions = ["1", "2"] };
    public HomeOptions Home { get; set; } = new();
}

public sealed class FxOptions
{
    public bool Enabled { get; set; } = true;

    /// <summary>Đồng đối chiếu hiển thị. VND = giá gốc của nguồn; mã khác = tỷ giá tham chiếu tính chéo.</summary>
    public string BaseCode { get; set; } = "VND";

    /// <summary>Các mã công bố, đúng thứ tự hiển thị. Rỗng = không công bố mã nào (không hiểu là "tất cả").</summary>
    public List<string> Codes { get; set; } = [];

    /// <summary>Loại giá ưu tiên khi chỉ hiện một cột (trang chủ, dòng tóm tắt): sell, buyTransfer, buyCash, reference.</summary>
    public string PreferredSide { get; set; } = "sell";

    /// <summary>Nguồn theo thứ tự ưu tiên: mỗi mã lấy từ nguồn đầu tiên có niêm yết mã đó.</summary>
    public List<string> Sources { get; set; } = [];

    /// <summary>Quá thời gian này kể từ lần lấy thành công thì đánh dấu dữ liệu cũ.</summary>
    public int StaleAfterMinutes { get; set; } = 240;
}

public sealed class GoodsOptions
{
    /// <summary>Tắt mặc định cho tới khi có nguồn được xác minh quyền sử dụng và adapter.</summary>
    public bool Enabled { get; set; }

    public List<string> Sources { get; set; } = [];
    public string DisplayUnit { get; set; } = "";
    public List<string> ProductKeys { get; set; } = [];
    public List<string> Regions { get; set; } = [];

    /// <summary>Trang công bố chính thức — app hiện khi nhóm chưa có dữ liệu.</summary>
    public string? OfficialUrl { get; set; }

    public int StaleAfterMinutes { get; set; } = 360;

    /// <summary>Loại giá ưu tiên khi chỉ hiện một cột (trang chủ). Rỗng = vàng "sell", xăng dầu "retail".</summary>
    public string PreferredSide { get; set; } = "";

    /// <summary>
    /// Danh mục sản phẩm công bố, đúng thứ tự hiển thị: thương hiệu (nguồn), mã, tên, vùng, đơn vị niêm yết, loại giá.
    /// Giá của các sản phẩm này do quản trị viên nhập theo bảng công bố chính thức (nguồn chưa có API được phép tích hợp).
    /// </summary>
    public List<MarketProductOptions> Products { get; set; } = [];

    /// <summary>Giá mới lệch quá % này so với giá gần nhất cùng chuỗi → quản trị viên phải xác nhận lại (chống gõ nhầm số).</summary>
    public decimal MaxDeviationPct { get; set; } = 15;

    /// <summary>Chỉ nhóm Vàng: cho phép người dùng định giá tài sản vàng (Tài sản ròng) theo giá mua vào — người dùng tự xác nhận từng lần.</summary>
    public bool ValuationEnabled { get; set; }
}

/// <summary>Một sản phẩm vàng / nhiên liệu được công bố.</summary>
public sealed class MarketProductOptions
{
    /// <summary>Mã nguồn / thương hiệu: sjc, doji, pnj, btmc (vàng) · petrolimex, pvoil (xăng dầu).</summary>
    public string Source { get; set; } = "";

    /// <summary>Mã ổn định (không đổi khi đổi tên hiển thị), vd SJC_1L, RON95_III. Đổi đơn vị niêm yết thì phải dùng mã mới.</summary>
    public string Code { get; set; } = "";

    public string Name { get; set; } = "";

    /// <summary>Vùng / khu vực giá theo bảng nguồn (vd "1","2" hoặc "HCM"). Rỗng = sản phẩm không chia vùng.</summary>
    public List<string> Regions { get; set; } = [];

    /// <summary>Đơn vị niêm yết: luong, chi, g (vàng) · lit, kg (nhiên liệu). Không tự quy đổi kg ↔ lít.</summary>
    public string Unit { get; set; } = "";

    /// <summary>Loại giá: vàng buy/sell; xăng dầu retail. Rỗng = mặc định theo nhóm.</summary>
    public List<string> Sides { get; set; } = [];

    /// <summary>false = ngừng niêm yết: vẫn hiện (đánh dấu) và giữ lịch sử, không nhận giá mới.</summary>
    public bool Active { get; set; } = true;

    /// <summary>
    /// Nguồn lấy tự động: tên sản phẩm đúng như trên bảng giá của nguồn (so không phân biệt hoa thường / dấu / khoảng trắng),
    /// vd "Vàng SJC 1L, 10L, 1KG". Rỗng = dùng Name. Nguồn đổi tên sản phẩm → sửa ở đây, không cần sửa code.
    /// </summary>
    public string? Match { get; set; }

    /// <summary>Nguồn lấy tự động: mã vùng → tên chi nhánh / khu vực trên bảng nguồn, vd { "HCM": "Hồ Chí Minh", "HN": "Miền Bắc" }.</summary>
    public Dictionary<string, string> RegionNames { get; set; } = [];
}

/// <summary>
/// Danh mục nguồn vàng / xăng dầu được phép khai báo trong cấu hình.
/// - Auto = true: máy chủ tự lấy từ trang công khai (robots.txt cho phép, không vượt chặn, không dùng khoá API của người khác):
///   SJC (bảng giá sjc.com.vn/GoldPrice — Cloudflare có thể chặn tuỳ máy chủ), Bảo Tín Minh Châu (bảng giá trang chủ btmc.vn),
///   Saigon Petro (bảng giá bán lẻ trên trang chủ).
/// - Còn lại: QUẢN TRỊ VIÊN NHẬP theo bảng công bố chính thức (DOJI/PNJ chỉ có API riêng cần khoá; Petrolimex đăng giá dạng ảnh,
///   PVOIL chặn truy cập tự động).
/// </summary>
public static class ManualMarketSources
{
    public sealed record Source(string Key, string Kind, string Name, string Url, bool Auto = false);

    public static readonly Source[] All =
    [
        new("sjc", MarketKinds.Gold, "SJC", "https://sjc.com.vn/gia-vang-online", Auto: true),
        new("saigonpetro", MarketKinds.Fuel, "Saigon Petro", "https://saigonpetro.com.vn", Auto: true),
        new("doji", MarketKinds.Gold, "DOJI", "https://giavang.doji.vn"),
        new("pnj", MarketKinds.Gold, "PNJ", "https://www.pnj.com.vn/site/gia-vang"),
        new("btmc", MarketKinds.Gold, "Bảo Tín Minh Châu", "https://btmc.vn", Auto: true),
        new("petrolimex", MarketKinds.Fuel, "Petrolimex", "https://www.petrolimex.com.vn"),
        new("pvoil", MarketKinds.Fuel, "PVOIL", "https://www.pvoil.com.vn"),
    ];

    public static Source? Find(string key) => All.FirstOrDefault(s => s.Key.Equals(key, StringComparison.OrdinalIgnoreCase));

    public static readonly string[] GoldUnitsAllowed = ["luong", "chi", "g"];
    public static readonly string[] FuelUnitsAllowed = ["lit", "kg"];
    public static readonly string[] GoldSides = [MarketSides.Buy, MarketSides.Sell];
    public static readonly string[] FuelSides = [MarketSides.Retail];

    public static string[] SidesOf(string kind) => kind == MarketKinds.Gold ? GoldSides : FuelSides;
    public static string[] UnitsOf(string kind) => kind == MarketKinds.Gold ? GoldUnitsAllowed : FuelUnitsAllowed;
    public static string DefaultSide(string kind) => kind == MarketKinds.Gold ? MarketSides.Sell : MarketSides.Retail;
}

public sealed class HomeOptions
{
    public bool FxEnabled { get; set; } = true;
    public bool GoldEnabled { get; set; }
    public bool FuelEnabled { get; set; }
    public int FxLimit { get; set; } = 4;
    public int GoldLimit { get; set; } = 2;
    public int FuelLimit { get; set; } = 3;

    /// <summary>Thứ tự các khối thị trường trên trang chủ.</summary>
    public List<string> Order { get; set; } = [];
}

/// <summary>Loại giá được hỗ trợ.</summary>
public static class MarketSides
{
    public const string Reference = "reference", BuyCash = "buyCash", BuyTransfer = "buyTransfer", Buy = "buy", Sell = "sell", Retail = "retail";
    public static readonly HashSet<string> All = [Reference, BuyCash, BuyTransfer, Buy, Sell, Retail];
}

public static class MarketKinds
{
    public const string Fx = "fx", Gold = "gold", Fuel = "fuel";
    public static readonly string[] All = [Fx, Gold, Fuel];
}

/// <summary>
/// Giữ cấu hình hợp lệ gần nhất. Cấu hình mới sai (mã trùng, mã lạ, giới hạn vượt khung, nguồn không có) → ghi log và
/// GIỮ bản hợp lệ trước đó; nếu ngay từ đầu đã sai thì tắt Thị trường thay vì đoán.
/// </summary>
public sealed partial class MarketConfig
{
    private readonly ILogger<MarketConfig>? _log;
    private readonly HashSet<string> _providers;

    /// <param name="providerKeys">Mã các nguồn có adapter đã đăng ký (vcb, erapi…).</param>
    public MarketConfig(IOptionsMonitor<MarketPricesOptions> monitor, IEnumerable<string> providerKeys, ILogger<MarketConfig> log)
        : this(monitor.CurrentValue, providerKeys, log)
    {
        monitor.OnChange(o => Apply(o));
    }

    /// <summary>Dùng trong test.</summary>
    public MarketConfig(MarketPricesOptions options, IEnumerable<string> providerKeys, ILogger<MarketConfig>? log = null)
    {
        _log = log;
        _providers = new(providerKeys, StringComparer.OrdinalIgnoreCase);
        Current = new MarketPricesOptions { Enabled = false };
        Version = "disabled";
        Apply(options);
    }

    public MarketPricesOptions Current { get; private set; }
    public string Version { get; private set; }
    public IReadOnlyList<string> LastErrors { get; private set; } = [];

    /// <summary>Áp cấu hình mới; trả về false nếu bị từ chối (giữ bản cũ).</summary>
    public bool Apply(MarketPricesOptions o)
    {
        var errors = Validate(o, _providers);
        LastErrors = errors;
        if (errors.Count > 0)
        {
            _log?.LogError("Cấu hình MarketPrices không hợp lệ, giữ cấu hình trước đó: {Errors}", string.Join("; ", errors));
            return false;
        }
        var clean = Normalize(o);
        Current = clean;
        Version = Hash(clean);
        foreach (var w in Warnings(clean, _providers)) _log?.LogWarning("MarketPrices: {Warning}", w);
        return true;
    }

    [GeneratedRegex("^[A-Z]{3}$")]
    private static partial Regex IsoCode();

    public static List<string> Validate(MarketPricesOptions o, ISet<string> providers)
    {
        var e = new List<string>();
        if (o.IntervalMinutes is < 15 or > 1440) e.Add("IntervalMinutes phải trong 15..1440");
        if (o.RetentionDays is < 7 or > 3650) e.Add("RetentionDays phải trong 7..3650");
        if (o.ManualCooldownMinutes is < 5 or > 1440) e.Add("ManualCooldownMinutes phải trong 5..1440");
        var fx = o.Fx ?? new FxOptions();
        var codes = (fx.Codes ?? []).Select(c => c?.Trim().ToUpperInvariant() ?? "").ToList();
        if (codes.Count > 200) e.Add("Fx.Codes tối đa 200 mã");
        foreach (var c in codes.Where(c => !IsoCode().IsMatch(c))) e.Add($"Fx.Codes có mã không hợp lệ: '{c}'");
        foreach (var d in codes.GroupBy(c => c).Where(g => g.Count() > 1)) e.Add($"Fx.Codes trùng mã {d.Key}");
        var bc = fx.BaseCode?.Trim().ToUpperInvariant() ?? "";
        if (!IsoCode().IsMatch(bc)) e.Add($"Fx.BaseCode không hợp lệ: '{fx.BaseCode}'");
        if (codes.Contains(bc)) e.Add($"Fx.Codes không được chứa đồng đối chiếu {bc}");
        if (!MarketSides.All.Contains(fx.PreferredSide ?? "")) e.Add($"Fx.PreferredSide không hỗ trợ: '{fx.PreferredSide}'");
        foreach (var s in (fx.Sources ?? []).Where(s => !providers.Contains(s ?? ""))) e.Add($"Fx.Sources có nguồn chưa được tích hợp: '{s}'");
        foreach (var d in (fx.Sources ?? []).GroupBy(s => s, StringComparer.OrdinalIgnoreCase).Where(g => g.Count() > 1)) e.Add($"Fx.Sources trùng {d.Key}");
        if (fx.StaleAfterMinutes is < 15 or > 10080) e.Add("Fx.StaleAfterMinutes phải trong 15..10080");
        var h = o.Home ?? new HomeOptions();
        if (h.FxLimit is < 0 or > 20 || h.GoldLimit is < 0 or > 20 || h.FuelLimit is < 0 or > 20) e.Add("Home.*Limit phải trong 0..20");
        foreach (var k in (h.Order ?? []).Where(k => !MarketKinds.All.Contains(k))) e.Add($"Home.Order có nhóm lạ: '{k}'");
        foreach (var (name, kind, g) in new[] { ("Gold", MarketKinds.Gold, o.Gold), ("Fuel", MarketKinds.Fuel, o.Fuel) })
        {
            if (g is null) continue;
            ValidateGoods(name, kind, g, providers, e);
            if (g.StaleAfterMinutes is < 15 or > 10080) e.Add($"{name}.StaleAfterMinutes phải trong 15..10080");
            if (g.OfficialUrl is { Length: > 0 } u && !(Uri.TryCreate(u, UriKind.Absolute, out var uri) && uri.Scheme == Uri.UriSchemeHttps))
                e.Add($"{name}.OfficialUrl phải là địa chỉ https");
        }
        return e;
    }

    [GeneratedRegex("^[A-Za-z0-9_.-]{1,60}$")]
    private static partial Regex ProductCodeRe();

    private static void ValidateGoods(string name, string kind, GoodsOptions g, ISet<string> providers, List<string> e)
    {
        var sides = ManualMarketSources.SidesOf(kind);
        if (!string.IsNullOrWhiteSpace(g.PreferredSide) && !sides.Contains(g.PreferredSide)) e.Add($"{name}.PreferredSide không hỗ trợ: '{g.PreferredSide}'");
        if (kind == MarketKinds.Gold && !string.IsNullOrWhiteSpace(g.DisplayUnit) && !ManualMarketSources.GoldUnitsAllowed.Contains(g.DisplayUnit.Trim()))
            e.Add($"Gold.DisplayUnit không hỗ trợ: '{g.DisplayUnit}' (luong, chi, g)");
        if (g.MaxDeviationPct is < 1 or > 100) e.Add($"{name}.MaxDeviationPct phải trong 1..100");
        foreach (var s in (g.Sources ?? []).Where(s => !providers.Contains(s ?? ""))) e.Add($"{name}.Sources có nguồn chưa được tích hợp: '{s}'");
        var products = g.Products ?? [];
        if (products.Count > 200) e.Add($"{name}.Products tối đa 200 sản phẩm");
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var p in products)
        {
            var label = $"{name}.Products[{p.Source}:{p.Code}]";
            if (!ProductCodeRe().IsMatch(p.Code ?? "")) e.Add($"{label}: mã không hợp lệ");
            if (string.IsNullOrWhiteSpace(p.Name)) e.Add($"{label}: thiếu tên");
            var src = ManualMarketSources.Find(p.Source ?? "");
            if (src is null || src.Kind != kind) e.Add($"{label}: nguồn '{p.Source}' không thuộc nhóm {name}");
            if (!ManualMarketSources.UnitsOf(kind).Contains(p.Unit?.Trim() ?? "")) e.Add($"{label}: đơn vị '{p.Unit}' không hỗ trợ ({string.Join(", ", ManualMarketSources.UnitsOf(kind))})");
            foreach (var sd in (p.Sides ?? []).Where(sd => !sides.Contains(sd))) e.Add($"{label}: loại giá '{sd}' không hỗ trợ");
            var regions = (p.Regions ?? []).Select(r => r?.Trim() ?? "").ToList();
            foreach (var r in regions.Where(r => r.Length is 0 or > 30)) e.Add($"{label}: vùng không hợp lệ");
            foreach (var d in regions.GroupBy(r => r).Where(x => x.Count() > 1)) e.Add($"{label}: trùng vùng {d.Key}");
            if (!seen.Add($"{p.Source}:{p.Code}")) e.Add($"{label}: trùng sản phẩm");
        }
    }

    /// <summary>Cảnh báo không chặn: nhóm bật nhưng chưa có nguồn đã duyệt → app báo "chưa khả dụng".</summary>
    public static List<string> Warnings(MarketPricesOptions o, ISet<string> providers)
    {
        var w = new List<string>();
        if (o.Fx.Enabled && o.Fx.Codes.Count == 0) w.Add("Fx bật nhưng Fx.Codes rỗng → không công bố mã nào");
        if (o.Fx.Enabled && o.Fx.Sources.Count == 0) w.Add("Fx bật nhưng chưa chọn nguồn");
        foreach (var (name, g) in new[] { ("Gold", o.Gold), ("Fuel", o.Fuel) })
            if (g.Enabled && !g.Sources.Any(providers.Contains))
                w.Add($"{name} bật nhưng chưa có nguồn đã duyệt quyền sử dụng → hiện 'chưa khả dụng'");
        foreach (var (name, g) in new[] { ("Gold", o.Gold), ("Fuel", o.Fuel) })
            foreach (var src in g.Products.Select(p => p.Source).Distinct().Where(s => !g.Sources.Contains(s)))
                w.Add($"{name}.Products có sản phẩm nguồn '{src}' nhưng nguồn chưa bật trong {name}.Sources → tạm ẩn");
        return w;
    }

    private static MarketPricesOptions Normalize(MarketPricesOptions o)
    {
        static List<string> Up(IEnumerable<string>? l) => (l ?? []).Select(c => c.Trim().ToUpperInvariant()).ToList();
        static List<string> Low(IEnumerable<string>? l) => (l ?? []).Select(c => c.Trim().ToLowerInvariant()).Distinct().ToList();
        GoodsOptions G(GoodsOptions? g, GoodsOptions d, string kind) => g is null ? d : new()
        {
            Enabled = g.Enabled,
            Sources = Low(g.Sources),
            DisplayUnit = string.IsNullOrWhiteSpace(g.DisplayUnit) ? d.DisplayUnit : g.DisplayUnit.Trim(),
            ProductKeys = (g.ProductKeys ?? []).Select(k => k.Trim()).Where(k => k.Length > 0).Distinct().ToList(),
            Regions = (g.Regions ?? []).Select(k => k.Trim()).Where(k => k.Length > 0).Distinct().ToList(),
            OfficialUrl = string.IsNullOrWhiteSpace(g.OfficialUrl) ? d.OfficialUrl : g.OfficialUrl.Trim(),
            StaleAfterMinutes = g.StaleAfterMinutes,
            PreferredSide = string.IsNullOrWhiteSpace(g.PreferredSide) ? ManualMarketSources.DefaultSide(kind) : g.PreferredSide.Trim(),
            MaxDeviationPct = g.MaxDeviationPct,
            ValuationEnabled = g.ValuationEnabled,
            Products = (g.Products ?? []).Select(p => new MarketProductOptions
            {
                Source = p.Source.Trim().ToLowerInvariant(),
                Code = p.Code.Trim().ToUpperInvariant(),
                Name = p.Name.Trim(),
                Regions = (p.Regions ?? []).Select(r => r.Trim()).ToList(),
                Unit = p.Unit.Trim(),
                Sides = (p.Sides ?? []).Count > 0 ? p.Sides!.ToList() : [.. ManualMarketSources.SidesOf(kind)],
                Active = p.Active,
                Match = string.IsNullOrWhiteSpace(p.Match) ? null : p.Match.Trim(),
                RegionNames = (p.RegionNames ?? []).Where(kv => !string.IsNullOrWhiteSpace(kv.Value)).ToDictionary(kv => kv.Key.Trim(), kv => kv.Value.Trim()),
            }).ToList(),
        };
        var d = new MarketPricesOptions();
        var order = (o.Home?.Order ?? []).Distinct().ToList();
        foreach (var k in MarketKinds.All) if (!order.Contains(k)) order.Add(k);
        return new MarketPricesOptions
        {
            Enabled = o.Enabled,
            IntervalMinutes = o.IntervalMinutes,
            ManualCooldownMinutes = o.ManualCooldownMinutes,
            RetentionDays = o.RetentionDays,
            Fx = new FxOptions
            {
                Enabled = o.Fx?.Enabled ?? true,
                BaseCode = (o.Fx?.BaseCode ?? "VND").Trim().ToUpperInvariant(),
                Codes = Up(o.Fx?.Codes),
                PreferredSide = o.Fx?.PreferredSide ?? MarketSides.Sell,
                Sources = Low(o.Fx?.Sources),
                StaleAfterMinutes = o.Fx?.StaleAfterMinutes ?? 240,
            },
            Gold = G(o.Gold, d.Gold, MarketKinds.Gold),
            Fuel = G(o.Fuel, d.Fuel, MarketKinds.Fuel),
            Home = new HomeOptions
            {
                FxEnabled = o.Home?.FxEnabled ?? true,
                GoldEnabled = o.Home?.GoldEnabled ?? false,
                FuelEnabled = o.Home?.FuelEnabled ?? false,
                FxLimit = o.Home?.FxLimit ?? 4,
                GoldLimit = o.Home?.GoldLimit ?? 2,
                FuelLimit = o.Home?.FuelLimit ?? 3,
                Order = order,
            },
        };
    }

    private static string Hash(MarketPricesOptions o)
        => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(o))))[..16].ToLowerInvariant();
}
