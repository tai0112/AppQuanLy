using System.Collections.Concurrent;
using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Api.Controllers;
using LHT.Api.Services;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Weather;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Thời tiết (POST /api/v1/weather/forecast): kiểm tra / làm tròn tọa độ, đọc Open-Meteo (null, mảng lệch, mã lạ), cắt mốc giờ theo
/// thời điểm đọc và múi giờ của điểm dự báo (23:50 Hà Nội, New York, Ấn Độ lệch 30 phút), cache nóng / lạnh, 20 yêu cầu cùng ô,
/// lỗi nguồn + bản cũ hết hạn, 429 của nguồn, tắt bằng cấu hình, giới hạn theo người, log không lộ tọa độ / khoá,
/// request ra ngoài chỉ mang tham số được phép. Toàn bộ dùng HTTP giả + đồng hồ giả — không gọi mạng thật, không vị trí thật.
/// </summary>
public sealed class WeatherTests
{
    private static readonly Guid Me = Guid.Parse("11111111-1111-1111-1111-111111111111");
    private const int Hanoi = 7 * 3600;

    // ───────────────────────── Dữ liệu nguồn giả ─────────────────────────

    /// <summary>
    /// JSON kiểu Open-Meteo (timeformat=unixtime): 7 ngày theo giờ bắt đầu 00:00 địa phương của <paramref name="firstLocalDay"/>.
    /// Nhiệt độ giờ = 20 + giờ địa phương + <paramref name="tempShift"/> (để phân biệt ô / lần lấy).
    /// </summary>
    private static string OpenMeteoJson(DateOnly firstLocalDay, int offset, double tempShift = 0, string tz = "Asia/Bangkok", int days = 7, int code = 2, Action<Dictionary<string, object?>>? tweak = null)
    {
        var start = new DateTimeOffset(firstLocalDay.ToDateTime(TimeOnly.MinValue), TimeSpan.Zero).ToUnixTimeSeconds() - offset;
        var hours = Enumerable.Range(0, days * 24).Select(i => start + i * 3600L).ToList();
        var dayStarts = Enumerable.Range(0, days).Select(i => start + i * 86400L).ToList();
        var root = new Dictionary<string, object?>
        {
            ["latitude"] = 21.0,
            ["longitude"] = 105.875,
            ["utc_offset_seconds"] = offset,
            ["timezone"] = tz,
            ["current"] = new Dictionary<string, object?>
            {
                ["time"] = start + 10 * 3600, ["interval"] = 900, ["temperature_2m"] = 26.44 + tempShift, ["apparent_temperature"] = 28.1,
                ["relative_humidity_2m"] = 75, ["wind_speed_10m"] = 11.0, ["precipitation"] = 0.2, ["weather_code"] = code, ["is_day"] = 1,
            },
            ["hourly"] = new Dictionary<string, object?>
            {
                ["time"] = hours,
                ["temperature_2m"] = hours.Select((_, i) => (object?)(20 + i % 24 + tempShift)).ToList(),
                ["precipitation_probability"] = hours.Select((_, i) => (object?)(i % 24 * 4)).ToList(),
                ["weather_code"] = hours.Select(_ => (object?)81).ToList(),
                ["is_day"] = hours.Select((_, i) => (object?)(i % 24 is >= 6 and < 18 ? 1 : 0)).ToList(),
            },
            ["daily"] = new Dictionary<string, object?>
            {
                ["time"] = dayStarts,
                ["temperature_2m_min"] = dayStarts.Select(_ => (object?)19.0).ToList(),
                ["temperature_2m_max"] = dayStarts.Select(_ => (object?)28.0).ToList(),
                ["precipitation_probability_max"] = dayStarts.Select(_ => (object?)70).ToList(),
                ["uv_index_max"] = dayStarts.Select(_ => (object?)5.25).ToList(),
                ["sunrise"] = dayStarts.Select(d => (object?)(d + 6 * 3600 + 20 * 60)).ToList(),
                ["sunset"] = dayStarts.Select(d => (object?)(d + 17 * 3600 + 15 * 60)).ToList(),
                ["weather_code"] = dayStarts.Select(_ => (object?)81).ToList(),
            },
        };
        tweak?.Invoke(root);
        return JsonSerializer.Serialize(root);
    }

    private sealed class FakeProvider : IWeatherProvider
    {
        public Func<double, double, RawForecast> Make = (_, _) => throw new InvalidOperationException();
        public readonly ConcurrentQueue<Exception> Errors = new();
        public TaskCompletionSource? Gate;
        public int Calls;
        public readonly ConcurrentBag<(double, double)> Seen = [];

        public string Key => "fake";
        public string SchemaVersion => "1";
        public string DisplayName => "Open-Meteo";
        public string SourceUrl => "https://open-meteo.com/";

        public async Task<RawForecast> FetchAsync(double latitude, double longitude, CancellationToken ct)
        {
            Interlocked.Increment(ref Calls);
            Seen.Add((latitude, longitude));
            if (Gate is { } g) await g.Task.WaitAsync(ct);
            if (Errors.TryDequeue(out var e)) throw e;
            return Make(latitude, longitude);
        }
    }

    private sealed class ListLogger : ILoggerProvider, ILogger
    {
        public readonly ConcurrentQueue<string> Lines = new();
        public ILogger CreateLogger(string categoryName) => this;
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
            => Lines.Enqueue(formatter(state, exception) + " " + exception);

        public void Dispose() { }
    }

    private static (WeatherService Svc, FakeProvider Src, FakeClock Clock, WeatherOptions Opt, ListLogger Log) Make(DateTimeOffset now, Action<WeatherOptions>? cfg = null)
    {
        var opt = new WeatherOptions { Enabled = true };
        cfg?.Invoke(opt);
        var src = new FakeProvider();
        var clock = new FakeClock(now);
        var log = new ListLogger();
        var svc = new WeatherService(src, new StaticOptions(opt), clock, new LoggerFactory([log]).CreateLogger<WeatherService>());
        return (svc, src, clock, opt, log);
    }

    private sealed class StaticOptions(WeatherOptions o) : IOptionsMonitor<WeatherOptions>
    {
        public WeatherOptions CurrentValue => o;
        public WeatherOptions Get(string? name) => o;
        public IDisposable? OnChange(Action<WeatherOptions, string?> listener) => null;
    }

    /// <summary>Giờ VN → UTC.</summary>
    private static DateTimeOffset Vn(int y, int mo, int d, int h, int mi) => new DateTimeOffset(y, mo, d, h, mi, 0, TimeSpan.FromHours(7)).ToUniversalTime();

    // ───────────────────────── Tọa độ ─────────────────────────

    [Theory]
    [InlineData(90, 180, 90, 180)]
    [InlineData(-90, -180, -90, -180)]
    [InlineData(0, 0, 0, 0)]
    [InlineData(21.0349, 105.8512, 21.03, 105.85)]
    [InlineData(21.035, 105.855, 21.04, 105.86)]
    [InlineData(-0.001, -0.004, 0, 0)]
    public void W01_Normalize_InRange_RoundsTo2(double lat, double lon, double elat, double elon)
    {
        var (a, b) = WeatherService.Normalize(lat, lon);
        Assert.Equal(elat, a);
        Assert.Equal(elon, b);
        Assert.False(double.IsNegative(a) && a == 0, "-0 phải thành 0");
    }

    [Theory]
    [InlineData(90.0001, 0)]
    [InlineData(-90.01, 0)]
    [InlineData(0, 180.001)]
    [InlineData(0, -181)]
    [InlineData(double.NaN, 0)]
    [InlineData(0, double.PositiveInfinity)]
    public void W01_Normalize_OutOfRange_400(double lat, double lon)
    {
        var ex = Assert.Throws<AppException>(() => WeatherService.Normalize(lat, lon));
        Assert.Equal(400, ex.StatusCode);
        Assert.Equal(ErrorCodes.Validation, ex.Code);
    }

    [Fact]
    public void W01_Normalize_Missing_400()
    {
        Assert.Equal(400, Assert.Throws<AppException>(() => WeatherService.Normalize(null, 105.85)).StatusCode);
        Assert.Equal(400, Assert.Throws<AppException>(() => WeatherService.Normalize(21.03, null)).StatusCode);
    }

    // ───────────────────────── Controller ─────────────────────────

    private sealed class Caller : ICurrentUser
    {
        public Guid? UserId => Me;
        public bool IsAuthenticated => true;
        public Guid RequireUserId() => Me;
    }

    private static WeatherController Controller(WeatherService svc)
    {
        var sp = new ServiceCollection().AddSingleton<ICurrentUser, Caller>().BuildServiceProvider();
        return new WeatherController(svc) { ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext { RequestServices = sp } } };
    }

    [Theory]
    [InlineData("""{"latitude":"21.03","longitude":105.85}""")]
    [InlineData("""{"latitude":null,"longitude":105.85}""")]
    [InlineData("""{"longitude":105.85}""")]
    [InlineData("""[21.03,105.85]""")]
    [InlineData("""{"latitude":91,"longitude":105.85}""")]
    public async Task W02_Controller_BadBody_400_NoSourceCall(string body)
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 0));
        var c = Controller(svc);
        var ex = await Assert.ThrowsAsync<AppException>(() => c.Forecast(JsonDocument.Parse(body).RootElement, default));
        Assert.Equal(400, ex.StatusCode);
        Assert.Equal(0, src.Calls);
    }

    [Fact]
    public async Task W02_Controller_NoStore_RoundsAgain_LoginOnlyNoAdminPermission()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 0));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        var c = Controller(svc);
        var res = await c.Forecast(JsonDocument.Parse("""{"latitude":21.0349876,"longitude":105.8512345,"url":"http://evil","provider":"x"}""").RootElement, default);
        var ok = Assert.IsType<OkObjectResult>(res.Result);
        Assert.True(Assert.IsType<ApiResponse<WeatherForecastDto>>(ok.Value).Success);
        Assert.Equal("private, no-store", c.Response.Headers.CacheControl.ToString());
        Assert.Equal((21.03, 105.85), Assert.Single(src.Seen));

        var m = typeof(WeatherController).GetMethod(nameof(WeatherController.Forecast))!;
        Assert.Equal("forecast", Assert.Single(m.GetCustomAttributes(typeof(HttpPostAttribute), true).Cast<HttpPostAttribute>()).Template);
        Assert.Equal("api/v1/weather", Assert.Single(typeof(WeatherController).GetCustomAttributes(typeof(RouteAttribute), false).Cast<RouteAttribute>()).Template);
        Assert.NotEmpty(typeof(WeatherController).GetCustomAttributes(typeof(AuthorizeAttribute), true)); // đăng nhập (BaseApiController)
        Assert.Empty(typeof(WeatherController).GetCustomAttributes(typeof(HasPermissionAttribute), true));
        Assert.Empty(m.GetCustomAttributes(typeof(HasPermissionAttribute), true));
    }

    // ───────────────────────── Đọc Open-Meteo ─────────────────────────

    [Fact]
    public void W03_Parse_NullStaysNull_MismatchedArrayDropped_UnknownCode()
    {
        var json = OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi, tweak: r =>
        {
            var cur = (Dictionary<string, object?>)r["current"]!;
            cur["temperature_2m"] = null;
            cur["weather_code"] = 1234;
            var h = (Dictionary<string, object?>)r["hourly"]!;
            var temps = (List<object?>)h["temperature_2m"]!;
            temps[5] = null;
            h["precipitation_probability"] = new List<object?> { 1, 2, 3 }; // lệch độ dài → bỏ cả biến
            var d = (Dictionary<string, object?>)r["daily"]!;
            ((List<object?>)d["uv_index_max"]!)[0] = null;
        });
        var raw = OpenMeteoWeatherProvider.Parse(json);
        Assert.Null(raw.Current!.TemperatureC);
        Assert.Equal(("unknown", "Chưa rõ"), WeatherCodes.Map(raw.Current.Code));
        Assert.Equal(168, raw.Hourly.Count);
        Assert.Null(raw.Hourly[5].TemperatureC);
        Assert.Equal(25, raw.Hourly[5 + 24].TemperatureC);
        Assert.All(raw.Hourly, h => Assert.Null(h.RainChancePct));
        Assert.Null(raw.Daily[0].UvMax);
        Assert.Equal(new DateOnly(2026, 12, 12), raw.Daily[0].Date);
        Assert.Equal(new DateTimeOffset(2026, 12, 11, 23, 20, 0, TimeSpan.Zero), raw.Daily[0].Sunrise); // 06:20 giờ VN
    }

    [Theory]
    [InlineData("not json")]
    [InlineData("[1,2]")]
    [InlineData("")]
    public void W03_Parse_Garbage_SchemaError(string body)
        => Assert.Equal("SOURCE_SCHEMA", Assert.Throws<WeatherSourceException>(() => OpenMeteoWeatherProvider.Parse(body)).Code);

    [Fact]
    public void W03_WmoGroups_FullTable()
    {
        int[] known = [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99];
        Assert.All(known, c => Assert.NotEqual("unknown", WeatherCodes.Map(c).Condition));
        Assert.Equal("unknown", WeatherCodes.Map(null).Condition);
        Assert.Equal("unknown", WeatherCodes.Map(4).Condition);
        Assert.Equal(("showers", "Mưa rào"), WeatherCodes.Map(81));
        Assert.Equal("thunderstorm", WeatherCodes.Map(95).Condition);
    }

    // ───────────────────────── Cắt mốc theo thời điểm đọc / múi giờ ─────────────────────────

    [Fact]
    public async Task W04_2350_Hanoi_FirstHourIsMidnightNextDay_24Hours_7Days()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 23, 50));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi, days: 8));
        var f = await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.Equal(24, f.Hourly.Count);
        Assert.Equal(Vn(2026, 12, 13, 0, 0).UtcDateTime, f.Hourly[0].TimeUtc);
        Assert.Equal(DateTimeKind.Utc, f.Hourly[0].TimeUtc.Kind);
        Assert.Equal(Vn(2026, 12, 13, 23, 0).UtcDateTime, f.Hourly[^1].TimeUtc);
        Assert.Equal(20, f.Hourly[0].TemperatureC); // 00 giờ địa phương, không phải phần tử đầu mảng
        Assert.Equal(7, f.Daily.Count);
        Assert.Equal(new DateOnly(2026, 12, 12), f.Daily[0].DateLocal);
        Assert.Equal(new DateOnly(2026, 12, 18), f.Daily[^1].DateLocal);
        Assert.Equal(Hanoi, f.UtcOffsetSeconds);
        Assert.Equal(("showers", "Mưa rào"), (f.Hourly[0].Condition, f.Hourly[0].DescriptionVi));
        Assert.False(f.Hourly[0].IsDay);
    }

    [Fact]
    public async Task W04_ServerUtc_PointInNewYork_UsesPointTimezone()
    {
        // 03:30Z ngày 13 = 22:30 ngày 12 ở New York (UTC-5): hôm nay của điểm dự báo vẫn là ngày 12.
        var now = new DateTimeOffset(2026, 12, 13, 3, 30, 0, TimeSpan.Zero);
        var (svc, src, _, _, _) = Make(now);
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), -5 * 3600, tz: "America/New_York"));
        var f = await svc.GetAsync(Me, 40.71, -74.01, default);
        Assert.Equal("America/New_York", f.Timezone);
        Assert.Equal(new DateOnly(2026, 12, 12), f.Daily[0].DateLocal);
        Assert.Equal(new DateTime(2026, 12, 13, 4, 0, 0, DateTimeKind.Utc), f.Hourly[0].TimeUtc); // 23:00 địa phương
        Assert.Equal(43, f.Hourly[0].TemperatureC); // 20 + 23
        Assert.Equal(24, f.Hourly.Count);
    }

    [Fact]
    public async Task W04_HalfHourOffset_India_RoundLocalHours()
    {
        var now = new DateTimeOffset(2026, 12, 12, 10, 10, 0, TimeSpan.Zero); // 15:40 Ấn Độ
        var (svc, src, _, _, _) = Make(now);
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), 19800, tz: "Asia/Kolkata"));
        var f = await svc.GetAsync(Me, 28.61, 77.21, default);
        Assert.Equal(new DateTime(2026, 12, 12, 10, 30, 0, DateTimeKind.Utc), f.Hourly[0].TimeUtc); // 16:00 địa phương
    }

    [Fact]
    public async Task W04_MissingHours_NotShifted()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 9, 10));
        src.Make = (_, _) =>
        {
            var raw = OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
            var gap = Vn(2026, 12, 12, 12, 0);
            return raw with { Hourly = [.. raw.Hourly.Where(h => h.Time != gap)] };
        };
        var f = await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.Equal(23, f.Hourly.Count); // thiếu 12 giờ → không kéo giờ ngày mai vào thay
        Assert.DoesNotContain(f.Hourly, h => h.TimeUtc == Vn(2026, 12, 12, 12, 0).UtcDateTime);
        Assert.Equal(Vn(2026, 12, 13, 9, 0).UtcDateTime, f.Hourly[^1].TimeUtc);
        Assert.Equal(13 + 20, f.Hourly.Single(h => h.TimeUtc == Vn(2026, 12, 12, 13, 0).UtcDateTime).TemperatureC);
    }

    // ───────────────────────── Cache ─────────────────────────

    [Fact]
    public async Task W05_Cache_HotWithin15Min_ColdAfter_SlicesAgainOnRead()
    {
        var (svc, src, clock, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        var a = await svc.GetAsync(Me, 21.03, 105.85, default);
        clock.Now = Vn(2026, 12, 12, 10, 19);
        var b = await svc.GetAsync(Me, 21.034, 105.8549, default); // cùng ô sau làm tròn
        Assert.Equal(1, src.Calls);
        Assert.Equal(a.FetchedAtUtc, b.FetchedAtUtc);
        clock.Now = Vn(2026, 12, 12, 11, 1); // 56 phút: quá 15 phút → lấy lại
        var c = await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.Equal(2, src.Calls);
        Assert.False(c.IsStale);
        Assert.Equal(Vn(2026, 12, 12, 12, 0).UtcDateTime, c.Hourly[0].TimeUtc);
    }

    [Fact]
    public async Task W05_CacheKey_HitAcrossUsers_NoUserInKey_ButCellsNotMixed()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (lat, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi, tempShift: lat));
        var a = await svc.GetAsync(Me, 21.03, 105.85, default);
        var other = await svc.GetAsync(Guid.NewGuid(), 21.03, 105.85, default);
        var b = await svc.GetAsync(Me, 10.78, 106.70, default);
        Assert.Equal(2, src.Calls);
        Assert.Equal(a.Current!.TemperatureC, other.Current!.TemperatureC);
        Assert.NotEqual(a.Current.TemperatureC, b.Current!.TemperatureC);
    }

    [Fact]
    public async Task W06_TwentyConcurrentSameCell_OneSourceCall()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        src.Gate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var tasks = Enumerable.Range(0, 20).Select(i => Task.Run(() => svc.GetAsync(Guid.NewGuid(), 21.03 + i * 0.0001, 105.85, default))).ToList();
        await Task.Delay(200);
        src.Gate.SetResult();
        var all = await Task.WhenAll(tasks);
        Assert.Equal(1, src.Calls);
        Assert.All(all, f => Assert.Equal(all[0].FetchedAtUtc, f.FetchedAtUtc));
    }

    [Fact]
    public async Task W06_ConcurrentFailure_KeyCleared_NextCallTriesAgain()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        src.Errors.Enqueue(new WeatherSourceException("SOURCE_HTTP_400"));
        var ex = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal(503, ex.StatusCode);
        Assert.Equal(WeatherErrorCodes.Unavailable, ex.Code);
        Assert.Equal(1, src.Calls); // 4xx không thử lại
        var ok = await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.Equal(2, src.Calls);
        Assert.NotNull(ok.Current);
    }

    // ───────────────────────── Lỗi nguồn / bản cũ ─────────────────────────

    [Fact]
    public async Task W07_SourceDown_StaleSameCellWithin60_ThenExpires()
    {
        var t0 = Vn(2026, 12, 12, 10, 5);
        var (svc, src, clock, _, _) = Make(t0);
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        await svc.GetAsync(Me, 21.03, 105.85, default);

        src.Make = (_, _) => throw new WeatherSourceException("SOURCE_HTTP_400");
        clock.Now = t0.AddMinutes(30);
        var stale = await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.True(stale.IsStale);
        Assert.Equal(t0.UtcDateTime, stale.FetchedAtUtc); // giữ nguyên thời điểm lấy
        Assert.Equal(Vn(2026, 12, 12, 11, 0).UtcDateTime, stale.Hourly[0].TimeUtc); // vẫn cắt theo giờ đọc

        // Ô khác không mượn bản cũ của ô này
        await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.04, 105.85, default));

        clock.Now = t0.AddMinutes(61);
        var gone = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal(503, gone.StatusCode);
    }

    [Fact]
    public async Task W07_StaleAcrossMidnight_WithoutToday_NotUsed()
    {
        var t0 = Vn(2026, 12, 12, 23, 30);
        var (svc, src, clock, _, _) = Make(t0);
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi, days: 1)); // chỉ có ngày 12
        await svc.GetAsync(Me, 21.03, 105.85, default);
        src.Make = (_, _) => throw new WeatherSourceException("SOURCE_HTTP_400");
        clock.Now = Vn(2026, 12, 13, 0, 10); // 40 phút sau, đã sang ngày 13
        await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
    }

    [Fact]
    public async Task W08_TransientRetriedOnce_ThenOk()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        src.Errors.Enqueue(new WeatherSourceException("SOURCE_HTTP_502", transient: true));
        var f = await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.Equal(2, src.Calls);
        Assert.NotNull(f.Current);
    }

    [Fact]
    public async Task W08_TwoTransient_GivesUp_MaxTwoCalls()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => throw new WeatherSourceException("TIMEOUT", transient: true);
        await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal(2, src.Calls);
    }

    [Fact]
    public async Task W08_Timeout_PerAttempt_WithinBudget()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5), o => { o.TimeoutSeconds = 1; o.TotalBudgetSeconds = 3; });
        src.Gate = new TaskCompletionSource(); // nguồn treo
        var sw = System.Diagnostics.Stopwatch.StartNew();
        var ex = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal(503, ex.StatusCode);
        Assert.Equal(2, src.Calls);
        Assert.True(sw.Elapsed < TimeSpan.FromSeconds(3.5), sw.Elapsed.ToString());
    }

    [Fact]
    public async Task W08_Source429_NoImmediateRetry_HonoursRetryAfter()
    {
        var (svc, src, clock, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        src.Errors.Enqueue(new WeatherSourceException("SOURCE_RATE_LIMITED", TimeSpan.FromSeconds(120)));
        var ex = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal(1, src.Calls);
        Assert.Equal(120, ex.RetryAfterSeconds);
        clock.Now = clock.Now.AddSeconds(60);
        var again = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 10.78, 106.70, default));
        Assert.Equal(1, src.Calls); // còn trong Retry-After → không gọi nguồn
        Assert.Equal(60, again.RetryAfterSeconds);
        clock.Now = clock.Now.AddSeconds(61);
        await svc.GetAsync(Me, 21.03, 105.85, default);
        Assert.Equal(2, src.Calls);
    }

    [Fact]
    public async Task W09_AllNull_IsSourceError_PartialKept()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => new RawForecast("Asia/Bangkok", Hanoi, null, [], []);
        await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));

        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi, tweak: r => r.Remove("current")));
        var f = await svc.GetAsync(Me, 21.04, 105.85, default);
        Assert.Null(f.Current);
        Assert.Equal(24, f.Hourly.Count);
        Assert.Equal(7, f.Daily.Count);
    }

    // ───────────────────────── Bật / tắt, giới hạn ─────────────────────────

    [Fact]
    public async Task W10_Disabled_503_NoSourceCall()
    {
        var (svc, src, _, _, _) = Make(Vn(2026, 12, 12, 10, 5), o => o.Enabled = false);
        var ex = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal((503, WeatherErrorCodes.Disabled), (ex.StatusCode, ex.Code));
        Assert.Equal(0, src.Calls);
    }

    [Fact]
    public async Task W10_PerUserLimit_429_OtherUsersUnaffected_WindowResets()
    {
        var (svc, src, clock, _, _) = Make(Vn(2026, 12, 12, 10, 5), o => { o.UserMaxRequests = 3; o.UserWindowMinutes = 10; });
        src.Make = (_, _) => OpenMeteoWeatherProvider.Parse(OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi));
        for (var i = 0; i < 3; i++) await svc.GetAsync(Me, 21.03, 105.85, default);
        var ex = await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.03, 105.85, default));
        Assert.Equal((429, WeatherErrorCodes.RateLimited), (ex.StatusCode, ex.Code));
        Assert.True(ex.RetryAfterSeconds > 0);
        await svc.GetAsync(Guid.NewGuid(), 21.03, 105.85, default);
        clock.Now = clock.Now.AddMinutes(10);
        await svc.GetAsync(Me, 21.03, 105.85, default);
    }

    [Fact]
    public void W10_DefaultConfig_EmptySecret_DevelopmentOn()
    {
        var root = Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "src", "LHT.Api");
        var prod = new ConfigurationBuilder().AddJsonFile(Path.Combine(root, "appsettings.json")).Build();
        var o = prod.GetSection("Weather").Get<WeatherOptions>()!; // Enabled do người quản lý bật / tắt — không khẳng định ở đây
        Assert.True(string.IsNullOrEmpty(o.ApiKey)); // secret mẫu rỗng
        Assert.Equal("https://api.open-meteo.com/v1/forecast", o.BaseUrl);
        var dev = new ConfigurationBuilder().AddJsonFile(Path.Combine(root, "appsettings.json")).AddJsonFile(Path.Combine(root, "appsettings.Development.json")).Build();
        Assert.True(dev.GetSection("Weather").Get<WeatherOptions>()!.Enabled);
        // Nhật ký API không lưu body thời tiết, kể cả khi máy chủ cấu hình NoBodyPaths khác
        var logs = new ApiLogOptions { NoBodyPaths = ["/api/v1/auth"] };
        Assert.True(logs.IsNoBody("/api/v1/weather/forecast"));
        Assert.True(new ApiLogOptions().IsNoBody("/api/v1/weather/forecast"));
        Assert.Contains("/api/v1/weather", prod.GetSection("ApiLogs:NoBodyPaths").Get<string[]>()!);
    }

    // ───────────────────────── Log / request ra ngoài ─────────────────────────

    [Fact]
    public async Task W11_ServiceLogs_NeverContainCoordinates()
    {
        var (svc, src, _, _, log) = Make(Vn(2026, 12, 12, 10, 5));
        src.Make = (_, _) => throw new WeatherSourceException("SOURCE_HTTP_502", transient: true);
        await Assert.ThrowsAsync<WeatherException>(() => svc.GetAsync(Me, 21.0349, 105.8512, default));
        Assert.NotEmpty(log.Lines);
        Assert.All(log.Lines, l =>
        {
            Assert.DoesNotContain("21.03", l);
            Assert.DoesNotContain("105.85", l);
            Assert.DoesNotContain("21,03", l);
            Assert.DoesNotContain(Me.ToString(), l);
        });
    }

    private sealed class CaptureHandler(Func<HttpRequestMessage, HttpResponseMessage> reply) : HttpMessageHandler
    {
        public readonly List<HttpRequestMessage> Requests = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Requests.Add(request);
            return Task.FromResult(reply(request));
        }
    }

    private static (IWeatherProvider Provider, CaptureHandler Handler, ListLogger Log) RealAdapter(Func<HttpRequestMessage, HttpResponseMessage> reply, string? apiKey = null)
    {
        var cfg = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["Weather:Enabled"] = "true",
            ["Weather:BaseUrl"] = "https://weather.test/v1/forecast",
            ["Weather:ApiKey"] = apiKey,
        }).Build();
        var log = new ListLogger();
        var handler = new CaptureHandler(reply);
        var services = new ServiceCollection();
        services.AddLogging(b => b.SetMinimumLevel(LogLevel.Trace).AddProvider(log));
        services.AddWeather(cfg);
        services.AddHttpClient(OpenMeteoWeatherProvider.HttpClientName).ConfigurePrimaryHttpMessageHandler(() => handler);
        var sp = services.BuildServiceProvider();
        return (sp.GetRequiredService<IWeatherProvider>(), handler, log);
    }

    [Fact]
    public async Task W11_OutboundRequest_OnlyAllowedParams_NoAccountData_NoUrlInLogs()
    {
        var json = OpenMeteoJson(new DateOnly(2026, 12, 12), Hanoi);
        var (provider, handler, log) = RealAdapter(_ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") });
        var culture = CultureInfo.CurrentCulture;
        CultureInfo.CurrentCulture = new CultureInfo("vi-VN"); // dấu thập phân của máy chủ không được lọt vào URL
        RawForecast raw;
        try
        {
            raw = await provider.FetchAsync(21.03, 105.85, default);
        }
        finally
        {
            CultureInfo.CurrentCulture = culture;
        }
        Assert.Equal(168, raw.Hourly.Count);

        var req = Assert.Single(handler.Requests);
        Assert.Equal(HttpMethod.Get, req.Method);
        Assert.Equal("weather.test", req.RequestUri!.Host);
        var q = System.Web.HttpUtility.ParseQueryString(req.RequestUri.Query);
        Assert.Equal(
            new[] { "current", "daily", "forecast_days", "hourly", "latitude", "longitude", "precipitation_unit", "temperature_unit", "timeformat", "timezone", "wind_speed_unit" },
            q.AllKeys.OrderBy(k => k, StringComparer.Ordinal).ToArray());
        Assert.Equal("21.03", q["latitude"]);
        Assert.Equal("105.85", q["longitude"]);
        Assert.Equal("auto", q["timezone"]);
        Assert.Equal("unixtime", q["timeformat"]);
        Assert.Equal("7", q["forecast_days"]);
        Assert.Equal(OpenMeteoWeatherProvider.HourlyVars, q["hourly"]);
        Assert.Null(req.Headers.Authorization);
        Assert.False(req.Headers.Contains("Cookie"));
        Assert.False(req.Headers.Contains("X-Forwarded-For"));
        Assert.All(log.Lines, l => Assert.DoesNotContain("weather.test", l));
        Assert.All(log.Lines, l => Assert.DoesNotContain("105.85", l));
    }

    [Fact]
    public async Task W11_ApiKey_OnlyOnServerRequest_NeverLogged_429Mapped()
    {
        var (provider, handler, log) = RealAdapter(_ =>
        {
            var r = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
            r.Headers.RetryAfter = new System.Net.Http.Headers.RetryConditionHeaderValue(TimeSpan.FromSeconds(30));
            return r;
        }, apiKey: "SECRET-KEY-123");
        var ex = await Assert.ThrowsAsync<WeatherSourceException>(() => provider.FetchAsync(21.03, 105.85, default));
        Assert.Equal("SOURCE_RATE_LIMITED", ex.Code);
        Assert.Equal(TimeSpan.FromSeconds(30), ex.RetryAfter);
        Assert.False(ex.Transient);
        Assert.Contains("apikey=SECRET-KEY-123", handler.Requests[0].RequestUri!.Query);
        Assert.DoesNotContain("SECRET", ex.Message);
        Assert.All(log.Lines, l => Assert.DoesNotContain("SECRET-KEY-123", l));
    }

    [Theory]
    [InlineData(HttpStatusCode.InternalServerError, true)]
    [InlineData(HttpStatusCode.BadGateway, true)]
    [InlineData(HttpStatusCode.BadRequest, false)]
    [InlineData(HttpStatusCode.Unauthorized, false)]
    public async Task W11_StatusMapping(HttpStatusCode status, bool transient)
    {
        var (provider, _, _) = RealAdapter(_ => new HttpResponseMessage(status) { Content = new StringContent("""{"error":true,"reason":"Latitude 21.03"}""") });
        var ex = await Assert.ThrowsAsync<WeatherSourceException>(() => provider.FetchAsync(21.03, 105.85, default));
        Assert.Equal(transient, ex.Transient);
        Assert.DoesNotContain("21.03", ex.Message); // không mang nội dung nguồn trả về
    }
}
