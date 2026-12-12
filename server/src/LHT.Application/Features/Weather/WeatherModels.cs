namespace LHT.Application.Features.Weather;

/// <summary>
/// Cấu hình thời tiết (mục "Weather" trong appsettings, đọc nóng). Production để <see cref="Enabled"/> = false cho tới khi
/// người quản lý xác nhận điều kiện sử dụng của nhà cung cấp (gói Open-Meteo miễn phí chỉ dành cho phi thương mại).
/// </summary>
public sealed class WeatherOptions
{
    /// <summary>Tắt → API trả 503 WEATHER_DISABLED, không gọi nguồn (app hiện "Thời tiết đang tạm tắt").</summary>
    public bool Enabled { get; set; }

    /// <summary>Endpoint cố định theo môi trường (gói trả phí dùng endpoint khách hàng tương ứng). Không nhận từ client.</summary>
    public string BaseUrl { get; set; } = "https://api.open-meteo.com/v1/forecast";

    /// <summary>Khoá gói thương mại (chỉ trên máy chủ; để trống với gói miễn phí). Không bao giờ ghi log.</summary>
    public string? ApiKey { get; set; }

    /// <summary>Thời gian chờ mỗi lần gọi nguồn (giây).</summary>
    public double TimeoutSeconds { get; set; } = 5;

    /// <summary>Ngân sách tổng cho một lần lấy, gồm cả lần thử lại (giây).</summary>
    public double TotalBudgetSeconds { get; set; } = 8;

    /// <summary>Bản trong cache được dùng thẳng, không gọi nguồn (phút).</summary>
    public double CacheMinutes { get; set; } = 15;

    /// <summary>Tuổi tối đa của bản cũ dùng khi nguồn lỗi, tính từ lần lấy thành công (phút).</summary>
    public double StaleMaxMinutes { get; set; } = 60;

    /// <summary>Số ô tọa độ tối đa giữ trong RAM (mỗi ô vài chục KB).</summary>
    public int CacheMaxEntries { get; set; } = 500;

    /// <summary>Số yêu cầu tối đa mỗi người trong một cửa sổ (chặn lạm dụng, kể cả khi trúng cache).</summary>
    public int UserMaxRequests { get; set; } = 60;

    /// <summary>Độ dài cửa sổ giới hạn theo người (phút).</summary>
    public double UserWindowMinutes { get; set; } = 10;
}

/// <summary>Lỗi nguồn đã làm sạch: chỉ có mã ngắn (không URL, tọa độ, nội dung trả về), kèm Retry-After nếu nguồn yêu cầu.</summary>
public sealed class WeatherSourceException(string code, TimeSpan? retryAfter = null, bool transient = false) : Exception(code)
{
    public string Code { get; } = code;
    public TimeSpan? RetryAfter { get; } = retryAfter;

    /// <summary>Lỗi tạm thời (timeout, mạng, 5xx) — được thử lại một lần trong ngân sách.</summary>
    public bool Transient { get; } = transient;
}

/// <summary>Lỗi trả về app (503 nguồn lỗi / tắt, 429 quá lượt) kèm số giây nên chờ.</summary>
public sealed class WeatherException(string code, string message, int status, int? retryAfterSeconds = null) : LHT.Application.Common.AppException(code, message, status)
{
    public int? RetryAfterSeconds { get; } = retryAfterSeconds;
}

public static class WeatherErrorCodes
{
    public const string Disabled = "WEATHER_DISABLED";
    public const string Unavailable = "WEATHER_UNAVAILABLE";
    public const string RateLimited = "RATE_LIMITED";
}

// ───────────────────────── Dữ liệu nguồn đã chuẩn hoá (đủ 7 ngày, chưa cắt theo giờ đọc) ─────────────────────────

public sealed record RawCurrent(DateTimeOffset Time, double? TemperatureC, double? FeelsLikeC, double? HumidityPct, double? WindKmh, double? PrecipitationMm, int? Code, bool? IsDay);

public sealed record RawHour(DateTimeOffset Time, double? TemperatureC, double? RainChancePct, int? Code, bool? IsDay);

public sealed record RawDay(DateOnly Date, double? MinC, double? MaxC, double? RainChanceMaxPct, double? UvMax, DateTimeOffset? Sunrise, DateTimeOffset? Sunset, int? Code);

/// <summary>Một lần lấy từ nguồn. <see cref="UtcOffsetSeconds"/> là độ lệch giờ của ĐIỂM DỰ BÁO (không phải máy chủ / máy người dùng).</summary>
public sealed record RawForecast(string? Timezone, int UtcOffsetSeconds, RawCurrent? Current, IReadOnlyList<RawHour> Hourly, IReadOnlyList<RawDay> Daily);

/// <summary>Adapter nhà cung cấp (HTTP thật ở tầng Api; bản giả trong test). Chỉ nhận tọa độ đã làm tròn — không có thông tin tài khoản.</summary>
public interface IWeatherProvider
{
    /// <summary>Mã nhà cung cấp ổn định (một phần khoá cache).</summary>
    string Key { get; }

    /// <summary>Phiên bản schema chuẩn hoá (đổi cách ánh xạ → đổi phiên bản để không đọc nhầm cache cũ).</summary>
    string SchemaVersion { get; }

    string DisplayName { get; }
    string SourceUrl { get; }

    /// <summary>Một lần lấy, không thử lại (dịch vụ quyết định thử lại). Lỗi → <see cref="WeatherSourceException"/>.</summary>
    Task<RawForecast> FetchAsync(double latitude, double longitude, CancellationToken ct);
}

// ───────────────────────── Hợp đồng API (phần data trong envelope) ─────────────────────────

public sealed record WeatherSourceDto(string Name, string Url);

public sealed record WeatherCurrentDto(
    DateTime TimeUtc,
    double? TemperatureC,
    double? FeelsLikeC,
    int? HumidityPct,
    double? WindKmh,
    double? PrecipitationMm,
    string Condition,
    string DescriptionVi,
    bool? IsDay);

public sealed record WeatherHourDto(DateTime TimeUtc, double? TemperatureC, int? RainChancePct, string Condition, string DescriptionVi, bool? IsDay);

public sealed record WeatherDayDto(
    DateOnly DateLocal,
    double? MinC,
    double? MaxC,
    int? RainChanceMaxPct,
    double? UvMax,
    DateTime? SunriseUtc,
    DateTime? SunsetUtc,
    string Condition,
    string DescriptionVi);

/// <summary>
/// Dự báo trả về app. <see cref="UtcOffsetSeconds"/> (bổ sung ngoài mẫu trong kế hoạch) giúp app hiển thị theo giờ của điểm dự báo
/// mà không cần cơ sở dữ liệu múi giờ IANA trên máy.
/// </summary>
public sealed record WeatherForecastDto(
    string Timezone,
    int UtcOffsetSeconds,
    DateTime FetchedAtUtc,
    bool IsStale,
    WeatherSourceDto Source,
    WeatherCurrentDto? Current,
    List<WeatherHourDto> Hourly,
    List<WeatherDayDto> Daily);
