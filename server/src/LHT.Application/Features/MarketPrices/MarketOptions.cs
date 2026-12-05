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

    /// <summary>Chu kỳ job lấy giá (phút). Vietcombank yêu cầu tối đa 1 lần / 5 phút.</summary>
    public int IntervalMinutes { get; set; } = 60;

    /// <summary>Giữ lịch sử bao nhiêu ngày (giá mới nhất của mỗi chuỗi luôn được giữ).</summary>
    public int RetentionDays { get; set; } = 365;

    public FxOptions Fx { get; set; } = new();
    public GoodsOptions Gold { get; set; } = new() { DisplayUnit = "luong", OfficialUrl = "https://sjc.com.vn/gia-vang-online" };
    public GoodsOptions Fuel { get; set; } = new() { DisplayUnit = "lit", OfficialUrl = "https://www.petrolimex.com.vn", Regions = ["1", "2"] };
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
        foreach (var (name, g) in new[] { ("Gold", o.Gold), ("Fuel", o.Fuel) })
        {
            if (g is null) continue;
            if (g.StaleAfterMinutes is < 15 or > 10080) e.Add($"{name}.StaleAfterMinutes phải trong 15..10080");
            if (g.OfficialUrl is { Length: > 0 } u && !(Uri.TryCreate(u, UriKind.Absolute, out var uri) && uri.Scheme == Uri.UriSchemeHttps))
                e.Add($"{name}.OfficialUrl phải là địa chỉ https");
        }
        return e;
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
        return w;
    }

    private static MarketPricesOptions Normalize(MarketPricesOptions o)
    {
        static List<string> Up(IEnumerable<string>? l) => (l ?? []).Select(c => c.Trim().ToUpperInvariant()).ToList();
        static List<string> Low(IEnumerable<string>? l) => (l ?? []).Select(c => c.Trim().ToLowerInvariant()).Distinct().ToList();
        GoodsOptions G(GoodsOptions? g, GoodsOptions d) => g is null ? d : new()
        {
            Enabled = g.Enabled,
            Sources = Low(g.Sources),
            DisplayUnit = string.IsNullOrWhiteSpace(g.DisplayUnit) ? d.DisplayUnit : g.DisplayUnit.Trim(),
            ProductKeys = (g.ProductKeys ?? []).Select(k => k.Trim()).Where(k => k.Length > 0).Distinct().ToList(),
            Regions = (g.Regions ?? []).Select(k => k.Trim()).Where(k => k.Length > 0).Distinct().ToList(),
            OfficialUrl = string.IsNullOrWhiteSpace(g.OfficialUrl) ? d.OfficialUrl : g.OfficialUrl.Trim(),
            StaleAfterMinutes = g.StaleAfterMinutes,
        };
        var d = new MarketPricesOptions();
        var order = (o.Home?.Order ?? []).Distinct().ToList();
        foreach (var k in MarketKinds.All) if (!order.Contains(k)) order.Add(k);
        return new MarketPricesOptions
        {
            Enabled = o.Enabled,
            IntervalMinutes = o.IntervalMinutes,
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
            Gold = G(o.Gold, d.Gold),
            Fuel = G(o.Fuel, d.Fuel),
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
