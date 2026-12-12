using System.Globalization;
using System.Net;
using System.Text.Json;
using LHT.Application.Features.Weather;
using Microsoft.Extensions.Options;

namespace LHT.Api.Services;

/// <summary>
/// Adapter Open-Meteo Forecast API (https://open-meteo.com/en/docs). Một lần gọi lấy đủ hiện tại + 7 ngày theo giờ + 7 ngày.
/// Chỉ gửi tọa độ ĐÃ làm tròn và các tham số cố định dưới đây (+ apikey nếu dùng gói thương mại). Không gửi JWT, IP người dùng,
/// cookie, userId, tên hay email: HttpClient riêng, không cookie, không chuyển hướng, User-Agent chung.
/// HttpClient "weather" đã tắt log mặc định (log mặc định ghi cả URL, tức tọa độ) — xem <see cref="WeatherSetup"/>.
/// </summary>
public sealed class OpenMeteoWeatherProvider(IHttpClientFactory http, IOptionsMonitor<WeatherOptions> options) : IWeatherProvider
{
    public const string HttpClientName = "weather";

    public const string CurrentVars = "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,precipitation,weather_code,is_day";
    public const string HourlyVars = "temperature_2m,precipitation_probability,weather_code,is_day";
    public const string DailyVars = "temperature_2m_min,temperature_2m_max,precipitation_probability_max,uv_index_max,sunrise,sunset,weather_code";

    public string Key => "open-meteo";
    public string SchemaVersion => "1";
    public string DisplayName => "Open-Meteo";
    public string SourceUrl => "https://open-meteo.com/";

    /// <summary>URL gọi nguồn (dấu chấm thập phân, tọa độ 2 chữ số). Tách riêng để kiểm thử tham số gửi đi.</summary>
    public static string BuildUrl(string baseUrl, double lat, double lon, string? apiKey)
    {
        var q = string.Create(
            CultureInfo.InvariantCulture,
            $"latitude={lat:0.00}&longitude={lon:0.00}&current={CurrentVars}&hourly={HourlyVars}&daily={DailyVars}")
            + "&timezone=auto&timeformat=unixtime&forecast_days=7&temperature_unit=celsius&wind_speed_unit=kmh&precipitation_unit=mm";
        if (!string.IsNullOrWhiteSpace(apiKey)) q += "&apikey=" + Uri.EscapeDataString(apiKey.Trim());
        return baseUrl.TrimEnd('?') + "?" + q;
    }

    public async Task<RawForecast> FetchAsync(double latitude, double longitude, CancellationToken ct)
    {
        var o = options.CurrentValue;
        var client = http.CreateClient(HttpClientName);
        using var req = new HttpRequestMessage(HttpMethod.Get, BuildUrl(o.BaseUrl, latitude, longitude, o.ApiKey));
        HttpResponseMessage res;
        try
        {
            res = await client.SendAsync(req, HttpCompletionOption.ResponseContentRead, ct);
        }
        catch (HttpRequestException)
        {
            // Không giữ exception gốc (có thể chứa URL) — chỉ mã ngắn.
            throw new WeatherSourceException("NETWORK", transient: true);
        }
        using (res)
        {
            if (res.StatusCode == HttpStatusCode.TooManyRequests)
                throw new WeatherSourceException("SOURCE_RATE_LIMITED", RetryAfterOf(res));
            if ((int)res.StatusCode >= 500)
                throw new WeatherSourceException($"SOURCE_HTTP_{(int)res.StatusCode}", RetryAfterOf(res), transient: true);
            if (!res.IsSuccessStatusCode)
                throw new WeatherSourceException($"SOURCE_HTTP_{(int)res.StatusCode}");
            string body;
            try
            {
                body = await res.Content.ReadAsStringAsync(ct);
            }
            catch (HttpRequestException)
            {
                throw new WeatherSourceException("NETWORK", transient: true);
            }
            return Parse(body);
        }
    }

    private static TimeSpan? RetryAfterOf(HttpResponseMessage res)
    {
        var ra = res.Headers.RetryAfter;
        if (ra?.Delta is { } d) return d;
        if (ra?.Date is { } at) return at - DateTimeOffset.UtcNow;
        return null;
    }

    /// <summary>
    /// Đọc phản hồi Open-Meteo (timeformat=unixtime). Mảng của một biến lệch độ dài so với mảng thời gian → bỏ CẢ biến đó (null), không ghép
    /// sai mốc; giá trị null giữ null (không thành 0). Thiếu hẳn một phần (vd không có daily) → phần đó rỗng, phần khác vẫn dùng.
    /// JSON hỏng / không phải object → SOURCE_SCHEMA.
    /// </summary>
    public static RawForecast Parse(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) throw new WeatherSourceException("SOURCE_SCHEMA");
            var offset = root.TryGetProperty("utc_offset_seconds", out var off) && off.ValueKind == JsonValueKind.Number && off.TryGetInt32(out var o) && Math.Abs(o) <= 18 * 3600 ? o : 0;
            var tz = root.TryGetProperty("timezone", out var t) && t.ValueKind == JsonValueKind.String ? t.GetString() : null;

            RawCurrent? current = null;
            if (root.TryGetProperty("current", out var c) && c.ValueKind == JsonValueKind.Object && Num(c, "time") is { } ct)
                current = new RawCurrent(Unix(ct), Num(c, "temperature_2m"), Num(c, "apparent_temperature"), Num(c, "relative_humidity_2m"),
                    Num(c, "wind_speed_10m"), Num(c, "precipitation"), Code(Num(c, "weather_code")), Day(Num(c, "is_day")));

            var hourly = new List<RawHour>();
            if (root.TryGetProperty("hourly", out var h) && h.ValueKind == JsonValueKind.Object)
            {
                var times = Arr(h, "time", -1);
                var temp = Arr(h, "temperature_2m", times.Length);
                var rain = Arr(h, "precipitation_probability", times.Length);
                var code = Arr(h, "weather_code", times.Length);
                var day = Arr(h, "is_day", times.Length);
                for (var i = 0; i < times.Length; i++)
                    if (times[i] is { } ts) hourly.Add(new RawHour(Unix(ts), At(temp, i), At(rain, i), Code(At(code, i)), Day(At(day, i))));
            }

            var daily = new List<RawDay>();
            if (root.TryGetProperty("daily", out var dl) && dl.ValueKind == JsonValueKind.Object)
            {
                var times = Arr(dl, "time", -1);
                var min = Arr(dl, "temperature_2m_min", times.Length);
                var max = Arr(dl, "temperature_2m_max", times.Length);
                var rain = Arr(dl, "precipitation_probability_max", times.Length);
                var uv = Arr(dl, "uv_index_max", times.Length);
                var rise = Arr(dl, "sunrise", times.Length);
                var set = Arr(dl, "sunset", times.Length);
                var code = Arr(dl, "weather_code", times.Length);
                for (var i = 0; i < times.Length; i++)
                {
                    if (times[i] is not { } ts) continue;
                    // "time" của ngày = 00:00 giờ địa phương của điểm dự báo → cộng độ lệch để ra ngày địa phương.
                    var date = DateOnly.FromDateTime(Unix(ts).UtcDateTime.AddSeconds(offset));
                    daily.Add(new RawDay(date, At(min, i), At(max, i), At(rain, i), At(uv, i),
                        At(rise, i) is { } r ? Unix(r) : null, At(set, i) is { } s ? Unix(s) : null, Code(At(code, i))));
                }
            }
            return new RawForecast(tz, offset, current, hourly, daily);
        }
        catch (JsonException)
        {
            throw new WeatherSourceException("SOURCE_SCHEMA");
        }
        catch (InvalidOperationException)
        {
            throw new WeatherSourceException("SOURCE_SCHEMA");
        }
    }

    private static double? Num(JsonElement obj, string name) =>
        obj.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) && double.IsFinite(d) ? d : null;

    /// <summary>Mảng số; <paramref name="expected"/> ≥ 0 mà độ dài khác → coi như không có biến này.</summary>
    private static double?[] Arr(JsonElement obj, string name, int expected)
    {
        if (!obj.TryGetProperty(name, out var a) || a.ValueKind != JsonValueKind.Array) return [];
        if (expected >= 0 && a.GetArrayLength() != expected) return [];
        return [.. a.EnumerateArray().Select(x => x.ValueKind == JsonValueKind.Number && x.TryGetDouble(out var d) && double.IsFinite(d) ? (double?)d : null)];
    }

    private static double? At(double?[] a, int i) => i < a.Length ? a[i] : null;

    private static DateTimeOffset Unix(double seconds) => DateTimeOffset.FromUnixTimeSeconds((long)seconds);

    private static int? Code(double? v) => v is { } x && x == Math.Floor(x) && x is >= 0 and <= 1000 ? (int)x : null;

    private static bool? Day(double? v) => v switch { 1 => true, 0 => false, _ => null };
}

/// <summary>Đăng kí thời tiết (dùng chung cho Program và kiểm thử).</summary>
public static class WeatherSetup
{
    public static IServiceCollection AddWeather(this IServiceCollection services, IConfiguration config)
    {
        services.Configure<WeatherOptions>(config.GetSection("Weather"));
        services.AddHttpClient(OpenMeteoWeatherProvider.HttpClientName, c =>
            {
                // Thời gian chờ từng lần do WeatherService quản lý (CancellationToken); đây chỉ là chốt chặn cuối.
                c.Timeout = TimeSpan.FromSeconds(30);
                c.MaxResponseContentBufferSize = 4 * 1024 * 1024;
                c.DefaultRequestHeaders.UserAgent.ParseAdd("LinTin-Server/1.0");
            })
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
            // Log mặc định của HttpClient ghi URL (có tọa độ, apikey) ở mức Information → tắt hẳn cho client này.
            .RemoveAllLoggers();
        services.AddSingleton<IWeatherProvider, OpenMeteoWeatherProvider>();
        services.AddSingleton<WeatherService>();
        return services;
    }
}
