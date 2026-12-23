using System.Collections.Concurrent;
using System.Globalization;
using LHT.Application.Common;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Weather;

/// <summary>
/// Dự báo thời tiết theo ô tọa độ 0,01° — truy vấn CHỈ ĐỌC, không ghi CSDL, không lưu lịch sử vị trí, không vào outbox.
/// <list type="bullet">
/// <item>Cache RAM riêng có giới hạn số ô; khoá = nhà cung cấp + phiên bản schema + tọa độ đã chuẩn hoá (không có định danh người dùng).</item>
/// <item>Bản trong <see cref="WeatherOptions.CacheMinutes"/> dùng thẳng; quá hạn thì lấy lại, nguồn lỗi → dùng bản cũ CÙNG Ô nếu còn trong
/// <see cref="WeatherOptions.StaleMaxMinutes"/> và còn dự báo hôm nay (isStale = true, giữ nguyên fetchedAtUtc).</item>
/// <item>Gộp yêu cầu đồng thời cùng ô (một lần gọi nguồn); dọn khoá khi xong, kể cả khi lỗi.</item>
/// <item>Mỗi lần lấy: timeout từng lần + tối đa một lần thử lại cho lỗi tạm thời trong ngân sách tổng; 429 của nguồn → không thử lại,
/// tạm dừng gọi nguồn theo Retry-After.</item>
/// <item>Cắt mốc giờ / ngày theo thời điểm ĐỌC (đọc cache lúc 23:50 vẫn bắt đầu từ 00:00 hôm sau).</item>
/// <item>Log chỉ mang mã lỗi — không tọa độ, URL, khoá.</item>
/// </list>
/// </summary>
public sealed class WeatherService : IDisposable
{
    private readonly IWeatherProvider _provider;
    private readonly IOptionsMonitor<WeatherOptions> _options;
    private readonly TimeProvider _clock;
    private readonly ILogger<WeatherService> _log;
    private readonly MemoryCache _cache;
    private readonly ConcurrentDictionary<string, Lazy<Task<Entry>>> _inflight = new();
    private readonly ConcurrentDictionary<Guid, UserWindow> _users = new();
    private long _blockedUntilTicks;
    private int _sourceCalls;

    private sealed record Entry(RawForecast Data, DateTimeOffset FetchedAt);

    private sealed class UserWindow
    {
        public DateTimeOffset Start;
        public int Count;
    }

    public WeatherService(IWeatherProvider provider, IOptionsMonitor<WeatherOptions> options, TimeProvider clock, ILogger<WeatherService> log)
    {
        _provider = provider;
        _options = options;
        _clock = clock;
        _log = log;
        Breaker = new CircuitBreaker("weather", clock);
        _cache = new MemoryCache(new MemoryCacheOptions { SizeLimit = Math.Clamp(options.CurrentValue.CacheMaxEntries, 10, 100_000) });
    }

    /// <summary>Số lần đã gọi nguồn (kể cả thử lại) — cho kiểm thử / giám sát.</summary>
    public int SourceCalls => Volatile.Read(ref _sourceCalls);

    /// <summary>Kiểm tra miền giá trị và làm tròn về 2 chữ số thập phân (0 hợp lệ; -0 → 0). Sai → 400.</summary>
    public static (double Latitude, double Longitude) Normalize(double? latitude, double? longitude)
    {
        if (latitude is not { } lat || longitude is not { } lon) throw Invalid("Thiếu vĩ độ hoặc kinh độ");
        if (!double.IsFinite(lat) || !double.IsFinite(lon)) throw Invalid("Tọa độ không hợp lệ");
        if (lat is < -90 or > 90) throw Invalid("Vĩ độ phải trong khoảng -90 đến 90");
        if (lon is < -180 or > 180) throw Invalid("Kinh độ phải trong khoảng -180 đến 180");
        return (Round2(lat), Round2(lon));

        static double Round2(double v) => Math.Round(v, 2, MidpointRounding.AwayFromZero) + 0.0; // + 0.0: -0 → 0
        static AppException Invalid(string m) => new(ErrorCodes.Validation, m, 400);
    }

    public async Task<WeatherForecastDto> GetAsync(Guid userId, double? latitude, double? longitude, CancellationToken ct)
    {
        var o = _options.CurrentValue;
        if (!o.Enabled) throw new WeatherException(WeatherErrorCodes.Disabled, "Thời tiết đang tạm tắt trên máy chủ", 503);
        var (lat, lon) = Normalize(latitude, longitude);
        CheckUserRate(userId, o);

        var key = string.Create(CultureInfo.InvariantCulture, $"{_provider.Key}|{_provider.SchemaVersion}|{lat:F2}|{lon:F2}");
        var cached = _cache.Get<Entry>(key);
        var now = _clock.GetUtcNow();
        if (cached is not null && now - cached.FetchedAt < TimeSpan.FromMinutes(o.CacheMinutes) && Build(cached, now, stale: false) is { } hot) return hot;

        WeatherSourceException failure;
        try
        {
            var fresh = await FetchSharedAsync(key, lat, lon).WaitAsync(ct);
            if (Build(fresh, _clock.GetUtcNow(), stale: false) is { } dto) return dto;
            failure = new WeatherSourceException("SOURCE_NO_TODAY");
        }
        catch (WeatherSourceException ex)
        {
            failure = ex;
        }

        // Nguồn lỗi: chỉ dùng bản cũ của CHÍNH ô này, còn trong hạn và còn dự báo hôm nay.
        now = _clock.GetUtcNow();
        var old = _cache.Get<Entry>(key) ?? cached;
        if (old is not null && now - old.FetchedAt <= TimeSpan.FromMinutes(o.StaleMaxMinutes) && Build(old, now, stale: true) is { } stale) return stale;
        var retry = failure.RetryAfter is { } ra ? (int?)Math.Clamp((int)Math.Ceiling(ra.TotalSeconds), 1, 3600) : null;
        throw new WeatherException(WeatherErrorCodes.Unavailable, "Chưa tải được thời tiết, vui lòng thử lại sau", 503, retry);
    }

    private void CheckUserRate(Guid userId, WeatherOptions o)
    {
        var now = _clock.GetUtcNow();
        var window = TimeSpan.FromMinutes(Math.Max(o.UserWindowMinutes, 0.1));
        if (_users.Count > 10_000)
            foreach (var (id, w) in _users)
                if (now - w.Start >= window) _users.TryRemove(id, out _);
        var win = _users.GetOrAdd(userId, _ => new UserWindow { Start = now });
        lock (win)
        {
            if (now - win.Start >= window)
            {
                win.Start = now;
                win.Count = 0;
            }
            if (win.Count >= Math.Max(o.UserMaxRequests, 1))
            {
                var wait = (int)Math.Ceiling((win.Start + window - now).TotalSeconds);
                throw new WeatherException(WeatherErrorCodes.RateLimited, "Bạn xem thời tiết quá nhiều lần, vui lòng thử lại sau ít phút", 429, Math.Max(wait, 1));
            }
            win.Count++;
        }
    }

    /// <summary>Một lần gọi nguồn cho mỗi ô tại một thời điểm; người đến sau chờ chung kết quả. Khoá được dọn khi xong (thành công hay lỗi).</summary>
    private Task<Entry> FetchSharedAsync(string key, double lat, double lon)
    {
        Lazy<Task<Entry>>? created = null;
        var lazy = _inflight.GetOrAdd(key, _ => created = new Lazy<Task<Entry>>(() => FetchAndStoreAsync(key, lat, lon)));
        var task = lazy.Value;
        if (ReferenceEquals(lazy, created))
            _ = task.ContinueWith(
                _ => _inflight.TryRemove(KeyValuePair.Create(key, lazy)),
                CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default);
        return task;
    }

    /// <summary>P1: ngắt gọi nguồn sau 5 lần lấy lỗi liên tiếp (60 s, gấp đôi tới 15 phút); trong lúc ngắt dùng bản cũ cùng ô / 503 ngay.</summary>
    public CircuitBreaker Breaker { get; }

    private async Task<Entry> FetchAndStoreAsync(string key, double lat, double lon)
    {
        await Task.Yield(); // tách khỏi người gọi đầu tiên: huỷ yêu cầu của họ không huỷ lần lấy dùng chung
        if (!Breaker.TryAcquire(out var wait)) throw new WeatherSourceException("CIRCUIT_OPEN", wait);
        try
        {
            var entry = await FetchCoreAsync(key, lat, lon);
            Breaker.Success();
            return entry;
        }
        catch (WeatherSourceException)
        {
            Breaker.Failure();
            throw;
        }
        catch
        {
            Breaker.Abandon();
            throw;
        }
    }

    private async Task<Entry> FetchCoreAsync(string key, double lat, double lon)
    {
        var o = _options.CurrentValue;
        var start = _clock.GetUtcNow();
        var blocked = new DateTimeOffset(Interlocked.Read(ref _blockedUntilTicks), TimeSpan.Zero);
        if (start < blocked) throw new WeatherSourceException("SOURCE_RATE_LIMITED", blocked - start);

        var budget = TimeSpan.FromSeconds(Math.Clamp(o.TotalBudgetSeconds, 1, 30));
        var perTry = TimeSpan.FromSeconds(Math.Clamp(o.TimeoutSeconds, 1, 30));
        using var budgetCts = new CancellationTokenSource(budget, _clock);
        for (var attempt = 1; ; attempt++)
        {
            WeatherSourceException error;
            var remaining = budget - (_clock.GetUtcNow() - start);
            using (var tryCts = CancellationTokenSource.CreateLinkedTokenSource(budgetCts.Token))
            {
                tryCts.CancelAfter(remaining < perTry ? remaining : perTry);
                try
                {
                    Interlocked.Increment(ref _sourceCalls);
                    var data = await _provider.FetchAsync(lat, lon, tryCts.Token);
                    if (!Usable(data)) throw new WeatherSourceException("SOURCE_EMPTY");
                    var entry = new Entry(data, _clock.GetUtcNow());
                    _cache.Set(key, entry, new MemoryCacheEntryOptions
                    {
                        Size = 1,
                        AbsoluteExpirationRelativeToNow = TimeSpan.FromMinutes(Math.Max(o.StaleMaxMinutes, o.CacheMinutes)),
                    });
                    return entry;
                }
                catch (WeatherSourceException ex)
                {
                    error = ex;
                }
                catch (OperationCanceledException)
                {
                    error = new WeatherSourceException("TIMEOUT", transient: true);
                }
                catch (HttpRequestException)
                {
                    error = new WeatherSourceException("NETWORK", transient: true);
                }
            }

            _log.LogWarning("Thời tiết: nguồn {Provider} lỗi {Code} (lần {Attempt})", _provider.Key, error.Code, attempt);
            if (error.Code == "SOURCE_RATE_LIMITED")
            {
                var until = _clock.GetUtcNow() + (error.RetryAfter ?? TimeSpan.FromSeconds(60));
                Interlocked.Exchange(ref _blockedUntilTicks, until.UtcTicks);
                throw error;
            }
            var left = budget - (_clock.GetUtcNow() - start);
            if (!error.Transient || attempt >= 2 || left < TimeSpan.FromSeconds(1)) throw error;
            try
            {
                await Task.Delay(TimeSpan.FromMilliseconds(400), _clock, budgetCts.Token);
            }
            catch (OperationCanceledException)
            {
                throw error;
            }
        }
    }

    private static bool Usable(RawForecast d) =>
        d.Current?.TemperatureC is not null || d.Hourly.Any(h => h.TemperatureC is not null) || d.Daily.Any(x => x.MaxC is not null || x.MinC is not null);

    /// <summary>Cắt theo thời điểm đọc: 24 mốc giờ tròn kế tiếp (qua nửa đêm vẫn liền mạch), hôm nay + 6 ngày theo giờ của điểm dự báo.
    /// Không còn dự báo hôm nay → null (không dùng được).</summary>
    private WeatherForecastDto? Build(Entry e, DateTimeOffset now, bool stale)
    {
        var d = e.Data;
        var today = DateOnly.FromDateTime(now.UtcDateTime.AddSeconds(d.UtcOffsetSeconds));
        var days = d.Daily.Where(x => x.Date >= today).OrderBy(x => x.Date).Take(7).ToList();
        if (days.Count == 0 || days[0].Date != today) return null;

        var next = d.Hourly.Where(h => h.Time > now).OrderBy(h => h.Time).ToList();
        var hours = next.Count == 0 ? [] : next.TakeWhile(h => h.Time <= next[0].Time.AddHours(23)).Take(24).ToList();

        WeatherCurrentDto? current = null;
        if (d.Current is { } c)
        {
            var (cond, desc) = WeatherCodes.Map(c.Code);
            current = new(c.Time.UtcDateTime, R1(c.TemperatureC), R1(c.FeelsLikeC), Int(c.HumidityPct), R1(c.WindKmh), R1(c.PrecipitationMm), cond, desc, c.IsDay);
        }
        return new WeatherForecastDto(
            d.Timezone ?? "",
            d.UtcOffsetSeconds,
            e.FetchedAt.UtcDateTime,
            stale,
            new WeatherSourceDto(_provider.DisplayName, _provider.SourceUrl),
            current,
            [
                .. hours.Select(h =>
                {
                    var (cond, desc) = WeatherCodes.Map(h.Code);
                    return new WeatherHourDto(h.Time.UtcDateTime, R1(h.TemperatureC), Int(h.RainChancePct), cond, desc, h.IsDay);
                }),
            ],
            [
                .. days.Select(x =>
                {
                    var (cond, desc) = WeatherCodes.Map(x.Code);
                    return new WeatherDayDto(x.Date, R1(x.MinC), R1(x.MaxC), Int(x.RainChanceMaxPct), R1(x.UvMax), x.Sunrise?.UtcDateTime, x.Sunset?.UtcDateTime, cond, desc);
                }),
            ]);
    }

    private static double? R1(double? v) => v is { } x && double.IsFinite(x) ? Math.Round(x, 1, MidpointRounding.AwayFromZero) : null;

    private static int? Int(double? v) => v is { } x && double.IsFinite(x) ? (int)Math.Round(x, MidpointRounding.AwayFromZero) : null;

    public void Dispose() => _cache.Dispose();
}
