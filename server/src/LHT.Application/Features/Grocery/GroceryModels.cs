using System.Text.Json.Serialization;

namespace LHT.Application.Features.Grocery;

/// <summary>Hằng số dùng chung giữa API, worker và test.</summary>
public static class GroceryConst
{
    public const string WebDefaultScope = "web-default";
    public static readonly TimeSpan VietnamOffset = TimeSpan.FromHours(7); // Việt Nam không có giờ mùa hè

    public static class Avail
    {
        public const string InStock = "in_stock";
        public const string OutOfStock = "out_of_stock";
        public const string Unknown = "unknown";
    }

    public static class PriceTypes
    {
        public const string Regular = "regular";
        public const string Promo = "promo";
        public const string Member = "member";
        public const string Combo = "combo";

        /// <summary>Giá có điều kiện (mua kèm, số lượng, khung giờ…) chưa chứng minh được người mua thoả — không dùng cho giỏ.</summary>
        public const string Condition = "condition";
    }

    public static class Units
    {
        public const string Piece = "piece";
        public const string Gram = "g";
        public const string Ml = "ml";
        public const string Bunch = "bunch";
        public static readonly string[] All = [Piece, Gram, Ml, Bunch];
    }

    public static class JobStatus
    {
        public const string Queued = "queued";
        public const string Running = "running";
        public const string Succeeded = "succeeded";
        public const string Partial = "partial";
        public const string Failed = "failed";
        public const string Deferred = "deferred";
        public const string Canceled = "canceled";
        public static readonly string[] Active = [Queued, Running];
    }

    /// <summary>Mã lỗi đã làm sạch (không chứa nội dung trang).</summary>
    public static class Err
    {
        public const string JsRequired = "JS_REQUIRED";
        public const string Placeholder = "PLACEHOLDER_DATA";
        public const string NoProductData = "NO_PRODUCT_DATA";
        public const string PriceInvalid = "PRICE_INVALID";
        public const string PriceMissing = "PRICE_MISSING";
        public const string NameMissing = "NAME_MISSING";
        public const string SkuMissing = "SKU_MISSING";
        public const string Currency = "CURRENCY_MISMATCH";
        public const string ParseError = "PARSE_ERROR";
        public const string Captcha = "CAPTCHA";
        public const string Blocked = "HTTP_BLOCKED";
        public const string RateLimited = "HTTP_429";
        public const string NotFound = "HTTP_404";
        public const string Transient = "HTTP_TRANSIENT";
        public const string Http = "HTTP_ERROR";
        public const string TooLarge = "TOO_LARGE";
        public const string HostNotAllowed = "HOST_NOT_ALLOWED";
        public const string RobotsUnavailable = "ROBOTS_UNAVAILABLE";
        public const string RobotsDisallow = "ROBOTS_DISALLOW";
        public const string RedirectOut = "REDIRECT_OUT_OF_SCOPE";
        public const string PrivateAddress = "PRIVATE_ADDRESS";
        public const string Network = "NETWORK_ERROR";
        public const string Timeout = "TIMEOUT";
        public const string ParserBroken = "PARSER_BROKEN";
        public const string LeaseLost = "LEASE_LOST";
        public const string PriceAnomaly = "PRICE_ANOMALY";
        public const string NotProductUrl = "NOT_PRODUCT_URL";
        public const string AdapterMissing = "ADAPTER_MISSING";
        public const string ConfigMissing = "CONFIG_MISSING";
        public const string ConfigInvalid = "CONFIG_INVALID";
        public const string ConfigChanged = "CONFIG_CHANGED";
        public const string SourceDisabled = "SOURCE_DISABLED";
    }
}

/// <summary>Lượng tịnh đọc được từ tên / đơn vị bán.</summary>
public sealed record PackInfo(decimal? Pieces, decimal? Grams, decimal? Ml, int PackCount, bool IsWeighed, bool Bunch)
{
    public static readonly PackInfo None = new(null, null, null, 1, false, false);

    /// <summary>Chọn lượng theo đơn vị gốc của nguyên liệu; không tự đổi bó sang gram, không đổi quả sang gram.</summary>
    public (decimal? Qty, string? Unit) For(string? baseUnit) => baseUnit switch
    {
        GroceryConst.Units.Piece => Pieces is { } p ? (p * PackCount, GroceryConst.Units.Piece) : (null, null),
        GroceryConst.Units.Gram => Grams is { } g ? (g * PackCount, GroceryConst.Units.Gram) : (null, null),
        GroceryConst.Units.Ml => Ml is { } m ? (m * PackCount, GroceryConst.Units.Ml) : (null, null),
        GroceryConst.Units.Bunch => Bunch ? (PackCount, GroceryConst.Units.Bunch) : (null, null),
        _ => Grams is { } g2 ? (g2 * PackCount, GroceryConst.Units.Gram)
            : Ml is { } m2 ? (m2 * PackCount, GroceryConst.Units.Ml)
            : Pieces is { } p2 ? (p2 * PackCount, GroceryConst.Units.Piece)
            : Bunch ? (PackCount, GroceryConst.Units.Bunch) : (null, null),
    };
}

/// <summary>Một sản phẩm đọc được từ một trang (chưa ghi DB).</summary>
public sealed record ParsedListing(
    string Sku,
    string Variant,
    string Name,
    string? Brand,
    string? Gtin,
    long PriceVnd,
    long? ListPriceVnd,
    string Availability,
    PackInfo Pack,
    string? CategoryHint,
    string? StoreCodeEcho,
    string Evidence,
    string? PriceIssue = null,
    IReadOnlyDictionary<string, string?>? Raw = null,
    DateTimeOffset? ValidUntil = null,
    string? Conditions = null,
    string? DetailUrl = null,
    string? ImageUrl = null)
{
    /// <summary>Có giá mua hợp lệ (&gt; 0, không thiếu / "Liên hệ"). false = chỉ lưu danh mục, không sinh giá.</summary>
    public bool HasPrice => PriceIssue is null && PriceVnd > 0;
}

/// <summary>Lỗi của một mặt hàng trong trang danh sách (bộ đọc CSS).</summary>
public sealed record ItemError(int Index, string Code, string? Detail);

/// <summary>
/// Kết quả đọc một trang: 0..n sản phẩm (trang chi tiết = 1, trang danh sách đọc bằng selector = nhiều) + lỗi từng mặt hàng,
/// hoặc mã lỗi cả trang. <see cref="CriticalMissing"/> = trang thiếu trường trọng yếu (tính vào ngưỡng tạm dừng parser).
/// </summary>
public sealed record ParseOutcome(IReadOnlyList<ParsedListing> Listings, IReadOnlyList<ItemError> ItemErrors, string? ErrorCode, string? ErrorDetail, bool CriticalMissing)
{
    public ParsedListing? Listing => Listings.Count > 0 ? Listings[0] : null;
    public static ParseOutcome Ok(ParsedListing l) => new([l], [], null, null, false);
    public static ParseOutcome Many(IReadOnlyList<ParsedListing> l, IReadOnlyList<ItemError> errors) =>
        l.Count > 0 ? new(l, errors, null, null, false) : new([], errors, errors.FirstOrDefault()?.Code ?? GroceryConst.Err.NoProductData, null, true);
    public static ParseOutcome Fail(string code, string? detail = null, bool critical = true) => new([], [], code, detail, critical);
}

/// <summary>
/// Bộ đọc đã đăng ký trong code, tra theo <see cref="AdapterKey"/> (nhiều nguồn dùng chung một bộ đọc với cấu hình khác nhau).
/// Không gọi mạng; cấu hình chỉ là dữ liệu (selector, đường dẫn), không chạy script / nạp DLL.
/// </summary>
public interface IGrocerySourceAdapter
{
    string AdapterKey { get; }
    string ParserVersion { get; }
    bool IsProductUrl(Uri url, SourceConfigDoc cfg);
    ParseOutcome Parse(string html, Uri url, SourceConfigDoc cfg);
}

public enum FetchStatus { Ok, NotModified, RateLimited, Blocked, NotFound, Transient, Failed }

public sealed record FetchResult(FetchStatus Status, int HttpStatus, string? Body, string? Etag, string? LastModified, TimeSpan? RetryAfter, string? ErrorCode)
{
    public static FetchResult Error(FetchStatus s, string code, int http = 0, TimeSpan? retryAfter = null) => new(s, http, null, null, null, retryAfter, code);
}

/// <summary>Tải một trang công khai có kiểm soát (host cho phép, robots, chặn địa chỉ nội bộ, giới hạn dung lượng, không cookie).</summary>
public interface IGroceryFetcher
{
    Task<FetchResult> FetchAsync(Uri url, string? etag, string? lastModified, CancellationToken ct);

    /// <summary>Tải MỘT ảnh công khai với cùng kiểm soát (https, miền đã duyệt, robots, chặn địa chỉ nội bộ, chuyển hướng chỉ sang miền đã duyệt,
    /// giới hạn dung lượng). Bộ tải không hỗ trợ (test cũ) → lỗi, không ảnh hưởng lượt giá.</summary>
    Task<ImageFetchResult> FetchImageAsync(Uri url, int maxBytes, CancellationToken ct) => Task.FromResult(ImageFetchResult.Error(FetchStatus.Failed, GroceryImages.Err.Unsupported));
}

public sealed record ImageFetchResult(FetchStatus Status, byte[]? Bytes, string? ContentType, string? ErrorCode)
{
    public static ImageFetchResult Error(FetchStatus s, string code) => new(s, null, null, code);
}

/// <summary>Một phạm vi bán (chi nhánh / web) trong cấu hình nguồn. Query = tham số thêm vào URL để chọn chi nhánh (chỉ chữ/số).</summary>
public sealed class StoreScopeDoc
{
    public string Code { get; set; } = GroceryConst.WebDefaultScope;
    public string Name { get; set; } = "";
    public string Region { get; set; } = "VN";
    public string Channel { get; set; } = "online";
    public Dictionary<string, string>? Query { get; set; }
    public bool BranchVerified { get; set; }
}

/// <summary>Quy tắc bộ đọc HTML tĩnh: "selector" lấy chữ, "selector@attr" lấy thuộc tính. Tồn kho so khớp chữ thường (không regex).</summary>
public sealed class CssRulesDoc
{
    public string Item { get; set; } = "";
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public string Price { get; set; } = "";
    public string? ListPrice { get; set; }
    public string? Unit { get; set; }
    public string? Stock { get; set; }
    public string? InStockText { get; set; }
    public string? OutOfStockText { get; set; }
    public string? Link { get; set; }
}

/// <summary>Cấu hình nguồn (schema 1) — dữ liệu thuần, lưu trong GrocerySourceVersion.ConfigJson hoặc cấu hình cục bộ của worker (probe).</summary>
public sealed class SourceConfigDoc
{
    public const int CurrentSchema = 1;
    public const int Schema2 = 2;
    public int Schema { get; set; } = CurrentSchema;

    // ── Schema 2 (V3) — bỏ qua khi null để cấu hình schema 1 đã lưu giữ nguyên mã băm ──
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public string? Mode { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public DiscoveryDoc? Discovery { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public ExtractDoc? Extract { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public NormalizeDoc? Normalize { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public LimitsDoc? Limits { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public ScheduleDoc? Schedule { get; set; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public QualityDoc? Quality { get; set; }

    /// <summary>Mục "Hình ảnh" (mọi schema): quy tắc lấy URL ảnh. null = không đọc ảnh (cấu hình cũ giữ nguyên mã băm).</summary>
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public ImagesDoc? Images { get; set; }

    [JsonIgnore] public bool IsV2 => Schema == Schema2;
    [JsonIgnore] public bool CatalogOnly => Mode == GroceryV3.Modes.CatalogOnly;
    [JsonIgnore] public int EffectiveDelaySeconds => IsV2 ? Limits?.MinDelaySeconds ?? 5 : MinDelaySeconds;
    [JsonIgnore] public int EffectiveItemsPerPage => IsV2 ? Limits?.MaxItemsPerPage ?? 60 : MaxItemsPerPage;

    /// <summary>Hostname — phải là miền đã duyệt trong chính sách miền (SQL, tab Miền).</summary>
    public string Host { get; set; } = "";

    /// <summary>Đường dẫn tương đối bắt đầu bằng "/" (trang sản phẩm hoặc trang danh sách tĩnh).</summary>
    public List<string> Paths { get; set; } = [];

    public List<StoreScopeDoc> Stores { get; set; } = [];
    public int MaxPages { get; set; } = 20;
    public int MinDelaySeconds { get; set; } = 5;
    public int MaxItemsPerPage { get; set; } = 50;
    public string ScheduleTime { get; set; } = "05:30";
    public CssRulesDoc? Css { get; set; }

    public Uri UrlFor(string path, StoreScopeDoc? store)
    {
        var b = new UriBuilder("https", Host) { Path = path.Split('?')[0] };
        var q = new List<string>();
        if (path.Contains('?')) q.Add(path[(path.IndexOf('?') + 1)..]);
        if (store?.Query is { Count: > 0 } sq) q.AddRange(sq.OrderBy(k => k.Key, StringComparer.Ordinal).Select(k => $"{Uri.EscapeDataString(k.Key)}={Uri.EscapeDataString(k.Value)}"));
        b.Query = string.Join('&', q.Where(x => x.Length > 0));
        return b.Uri;
    }

    public StoreScopeDoc StoreOrDefault(string? code) =>
        Stores.FirstOrDefault(s => s.Code == code) ?? Stores.FirstOrDefault() ?? new StoreScopeDoc { Code = GroceryConst.WebDefaultScope, Name = Host };
}

public sealed class GroceryOptions
{
    /// <summary>Hiện dữ liệu thử (fixture) qua API — chỉ bật ở Development.</summary>
    public bool ShowTestData { get; set; }

    /// <summary>
    /// Khi khởi động: nguồn mặc định có cấu hình sẵn (WinMart) mà quản trị CHƯA đụng tới (chỉ có bản nháp v1 mặc định, chưa kích hoạt)
    /// → kích hoạt v1, bật thu thập + lịch + hiển thị. Làm một lần: quản trị tắt sau đó thì không bật lại.
    /// </summary>
    public bool AutoEnableDefaults { get; set; }

    /// <summary>Giá cũ hơn số giờ này = tham khảo.</summary>
    public double StaleHours { get; set; } = 24;

    /// <summary>Worker không gửi nhịp sống quá số phút này = offline.</summary>
    public double WorkerOfflineMinutes { get; set; } = 3;

    /// <summary>Giá mới lệch quá % này so với giá đã xác minh → chờ duyệt, giữ giá cũ.</summary>
    public double MaxChangePercent { get; set; } = 50;

    public List<MealTemplate> Templates { get; set; } = [];

    /// <summary>Danh sách hostname vận hành đã duyệt — miền mới phải được thêm ở máy chủ trước khi admin chọn được.</summary>
    public List<string> ApprovedHosts { get; set; } = [];

    /// <summary>Danh sách CẤM cấp máy chủ — luôn thắng chính sách miền trong SQL (quản trị app không mở được).</summary>
    public List<string> BlockedHosts { get; set; } = [];
}

/// <summary>Mẫu bữa ăn đã công bố khẩu phần (người dùng xem và sửa được).</summary>
public sealed class MealTemplate
{
    public string Key { get; set; } = "";
    public string Name { get; set; } = "";
    public string? Note { get; set; }
    public List<MealTemplateItem> Items { get; set; } = [];
    public List<string> AssumedPantry { get; set; } = [];

    public static MealTemplate Default => new()
    {
        Key = "com-nha",
        Name = "Bữa cơm nhà đơn giản",
        Note = "Mẫu thử: mỗi người mỗi bữa 2 quả trứng, 200 g rau lá, 150 g đậu hũ. Giả định đã có gạo và gia vị. Sửa được.",
        Items =
        [
            new() { ProductKey = "egg", PerPersonMeal = 2, Unit = GroceryConst.Units.Piece },
            new() { ProductKey = "leafy", PerPersonMeal = 200, Unit = GroceryConst.Units.Gram },
            new() { ProductKey = "tofu", PerPersonMeal = 150, Unit = GroceryConst.Units.Gram },
        ],
        AssumedPantry = ["rice"],
    };
}

public sealed class MealTemplateItem
{
    public string ProductKey { get; set; } = "";
    public decimal PerPersonMeal { get; set; }
    public string Unit { get; set; } = GroceryConst.Units.Gram;
    public bool Optional { get; set; }
}
