namespace LHT.Application.Features.MarketPrices;

/// <summary>Một dòng giá đọc từ nguồn: giá đã quy về 1 đơn vị (vd 100 JPY → chia 100, ghi UnitFactor = 100).</summary>
public sealed record MarketRow(
    string ProductCode,
    string Side,
    decimal Value,
    string? Name = null,
    string? Region = null,
    decimal UnitFactor = 1,
    DateTimeOffset? EffectiveAt = null,
    string? Unit = null)
{
    /// <summary>Nguồn niêm yết theo lô (vd 17.000 VND cho 100 JPY) → giá 1 đơn vị (170), ghi lại số đơn vị gốc.</summary>
    public static MarketRow Listed(string code, string side, decimal listedValue, decimal listedUnits, string? name = null, string? region = null)
        => new(code, side, listedUnits > 0 ? listedValue / listedUnits : 0, name, region, listedUnits);
}

/// <summary>Một lần lấy giá thành công của một nguồn.</summary>
public sealed record MarketBatch(IReadOnlyList<MarketRow> Rows, DateTimeOffset? PublishedAt, string? Revision, DateTimeOffset FetchedAt);

/// <summary>Lỗi nguồn đã làm sạch: chỉ mang mã lỗi ngắn (không chứa nội dung trả về), kèm Retry-After nếu nguồn yêu cầu.</summary>
public sealed class MarketSourceException(string code, TimeSpan? retryAfter = null) : Exception(code)
{
    public string Code { get; } = code;
    public TimeSpan? RetryAfter { get; } = retryAfter;
}

/// <summary>
/// Adapter một nguồn giá đã được duyệt (HTTP thật ở tầng Api; bản giả trong test).
/// Chỉ đăng ký adapter khi nguồn có điều khoản cho phép — không có adapter thì nhóm hiện "chưa khả dụng".
/// </summary>
public interface IMarketQuoteProvider
{
    /// <summary>Mã nguồn ổn định: vcb, erapi…</summary>
    string SourceKey { get; }
    string Kind { get; }
    string DisplayName { get; }

    /// <summary>Trang công bố công khai (hiện trong app).</summary>
    string? SourceUrl { get; }

    /// <summary>Dòng ghi công bắt buộc theo điều khoản nguồn (nếu có).</summary>
    string? Attribution { get; }

    /// <summary>Nguồn tham chiếu (không phải giá giao dịch ngân hàng).</summary>
    bool IsReference { get; }

    /// <summary>Các loại giá nguồn này có thể có, theo thứ tự hiển thị.</summary>
    IReadOnlyList<string> Sides { get; }

    Task<MarketBatch> FetchAsync(CancellationToken ct);

    /// <summary>Nguồn không lấy tự động: giá do quản trị viên nhập theo bảng công bố (job nền bỏ qua).</summary>
    bool IsManual => false;
}

/// <summary>Nguồn vàng / xăng dầu nhập tay bởi quản trị viên (xem <see cref="ManualMarketSources"/>).</summary>
public sealed class ManualMarketProvider(ManualMarketSources.Source source) : IMarketQuoteProvider
{
    public string SourceKey => source.Key;
    public string Kind => source.Kind;
    public string DisplayName => source.Name;
    public string? SourceUrl => source.Url;
    public string? Attribution => $"Giá do quản trị viên LinTin nhập theo bảng công bố của {source.Name}";
    public bool IsReference => false;
    public IReadOnlyList<string> Sides => ManualMarketSources.SidesOf(source.Kind);
    public bool IsManual => true;
    public Task<MarketBatch> FetchAsync(CancellationToken ct) => throw new NotSupportedException("Nguồn nhập tay không lấy tự động");

    public static IEnumerable<ManualMarketProvider> CreateAll() => ManualMarketSources.All.Select(s => new ManualMarketProvider(s));
}

/// <summary>Tên tiếng Việt + từ khoá tìm kiếm cho mã ISO 4217 phổ biến. Mã khác dùng tên nguồn hoặc chính mã.</summary>
public static class CurrencyNames
{
    private static readonly Dictionary<string, (string Name, string Aliases)> Map = new(StringComparer.OrdinalIgnoreCase)
    {
        ["VND"] = ("Đồng Việt Nam", "vnd dong"),
        ["USD"] = ("Đô la Mỹ", "do la my dollar us"),
        ["EUR"] = ("Euro", "euro chau au"),
        ["JPY"] = ("Yên Nhật", "yen nhat yen"),
        ["KRW"] = ("Won Hàn Quốc", "won han quoc korea"),
        ["CNY"] = ("Nhân dân tệ", "nhan dan te trung quoc yuan renminbi"),
        ["GBP"] = ("Bảng Anh", "bang anh pound sterling"),
        ["AUD"] = ("Đô la Úc", "do la uc australia"),
        ["CAD"] = ("Đô la Canada", "do la canada"),
        ["SGD"] = ("Đô la Singapore", "do la singapore sing"),
        ["HKD"] = ("Đô la Hồng Kông", "do la hong kong"),
        ["THB"] = ("Baht Thái", "baht bat thai lan"),
        ["CHF"] = ("Franc Thụy Sĩ", "franc thuy si swiss"),
        ["NZD"] = ("Đô la New Zealand", "do la new zealand"),
        ["TWD"] = ("Đài tệ", "dai te dai loan taiwan"),
        ["INR"] = ("Rupee Ấn Độ", "rupee an do india"),
        ["MYR"] = ("Ringgit Malaysia", "ringgit malaysia"),
        ["RUB"] = ("Rúp Nga", "rup nga ruble"),
        ["SEK"] = ("Krona Thụy Điển", "krona thuy dien"),
        ["NOK"] = ("Krone Na Uy", "krone na uy"),
        ["DKK"] = ("Krone Đan Mạch", "krone dan mach"),
        ["KWD"] = ("Dinar Kuwait", "dinar kuwait"),
        ["SAR"] = ("Riyal Ả Rập Xê Út", "riyal a rap xe ut saudi"),
        ["AED"] = ("Dirham UAE", "dirham uae dubai"),
        ["LAK"] = ("Kíp Lào", "kip lao"),
        ["KHR"] = ("Riel Campuchia", "riel campuchia"),
        ["PHP"] = ("Peso Philippines", "peso philippines"),
        ["IDR"] = ("Rupiah Indonesia", "rupiah indonesia"),
    };

    public static string NameOf(string code, string? sourceName = null)
        => Map.TryGetValue(code, out var v) ? v.Name : string.IsNullOrWhiteSpace(sourceName) ? code : sourceName.Trim();

    public static string AliasesOf(string code) => Map.TryGetValue(code, out var v) ? v.Aliases : "";
}

/// <summary>Quy đổi đơn vị vàng. 1 lượng = 10 chỉ = 37,5 g; 1 troy ounce = 31,1034768 g.</summary>
public static class GoldUnits
{
    public const decimal GramPerLuong = 37.5m, GramPerChi = 3.75m, GramPerTroyOunce = 31.1034768m;

    public static decimal GramsOf(string unit) => unit.ToLowerInvariant() switch
    {
        "luong" or "cay" => GramPerLuong,
        "chi" => GramPerChi,
        "g" or "gram" => 1m,
        "ozt" or "troy_ounce" => GramPerTroyOunce,
        _ => throw new ArgumentException($"Đơn vị vàng không hỗ trợ: {unit}"),
    };

    /// <summary>Đổi giá trên 1 <paramref name="from"/> sang giá trên 1 <paramref name="to"/>.</summary>
    public static decimal ConvertPrice(decimal pricePerFrom, string from, string to) => pricePerFrom * GramsOf(to) / GramsOf(from);
}
