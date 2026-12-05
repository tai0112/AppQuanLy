using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.ExchangeRates;

/// <summary>
/// Giá 1 đơn vị ngoại tệ tính bằng VND, kèm tên nguồn và thời điểm lấy được từ nguồn (AsOf).
/// AsOf cũ hơn <see cref="AutoExchangeRateService.MaxQuoteAge"/> → không được ghi thành tỷ giá hôm nay.
/// </summary>
public sealed record VndQuote(decimal VndPerUnit, string Source, DateTimeOffset? AsOf = null);

/// <summary>Nguồn tỷ giá thị trường (HTTP thật ở tầng Api; bản giả trong test).</summary>
public interface IMarketRateSource
{
    /// <summary>Trả về giá VND của các mã cần (thiếu mã nào thì không có trong kết quả; VND không cần trả).</summary>
    Task<IReadOnlyDictionary<string, VndQuote>> GetVndQuotesAsync(IReadOnlyCollection<string> codes, CancellationToken ct);
}

/// <summary>
/// Ghi tỷ giá tự động của HÔM NAY cho từng người dùng: mỗi tiền tệ bật "tự động" (khác tiền chính) → 1 bản ghi
/// (ngoại tệ → tiền chính) với Nguồn = 1. Chạy lại trong ngày chỉ cập nhật bản ghi đó (không sinh thêm).
/// - Đã có tỷ giá NHẬP TAY cùng ngày → giữ của người dùng, không ghi đè.
/// - Người dùng đã xoá bản tự động của hôm nay → không tạo lại trong ngày.
/// - Các ngày trước giữ nguyên (lịch sử để quy đổi giao dịch cũ đúng tỷ giá lúc đó).
/// Bản ghi mới có UpdatedAt mới → app tự kéo về ở lần đồng bộ sau (kèm SyncHint để đồng bộ ngay).
/// </summary>
public sealed class AutoExchangeRateService(IAppDbContext db, IMarketRateSource source, TimeProvider clock, IRealtimeNotifier realtime)
{
    public const byte SourceManual = 0, SourceAuto = 1;

    /// <summary>Giá lấy từ nguồn cũ hơn mức này (nguồn lỗi, đang dùng bản đệm cũ) thì bỏ qua — không biến dữ liệu cũ thành tỷ giá hôm nay.</summary>
    public TimeSpan MaxQuoteAge { get; set; } = TimeSpan.FromHours(12);

    /// <summary>Múi giờ chốt "ngày" của tỷ giá (Việt Nam).</summary>
    public static TimeZoneInfo VietnamTz { get; } = FindTz();

    private static TimeZoneInfo FindTz()
    {
        try { return TimeZoneInfo.FindSystemTimeZoneById("Asia/Ho_Chi_Minh"); }
        catch
        {
            try { return TimeZoneInfo.FindSystemTimeZoneById("SE Asia Standard Time"); }
            catch { return TimeZoneInfo.CreateCustomTimeZone("UTC+7", TimeSpan.FromHours(7), "UTC+7", "UTC+7"); }
        }
    }

    public sealed record RunResult(int Created, int Updated, int SkippedManual, int Users, IReadOnlyCollection<string> MissingCodes);

    public async Task<RunResult> RunAsync(CancellationToken ct)
    {
        var today = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(clock.GetUtcNow(), VietnamTz).DateTime);

        // Tiền tệ bật tự động của người dùng còn hoạt động (tài khoản đã xoá mềm bị bộ lọc chung loại ra)
        var currencies = await db.Set<Currency>()
            .Where(c => c.AutoRate && db.Set<User>().Any(u => u.Id == c.UserId))
            .Select(c => new { c.UserId, c.Code })
            .ToListAsync(ct);
        if (currencies.Count == 0) return new(0, 0, 0, 0, []);

        var userIds = currencies.Select(c => c.UserId).Distinct().ToList();
        var bases = await db.Set<AppSettings>()
            .Where(s => userIds.Contains(s.UserId))
            .Select(s => new { s.UserId, s.BaseCurrencyCode })
            .ToListAsync(ct);
        var baseOf = bases.GroupBy(b => b.UserId).ToDictionary(g => g.Key, g => Norm(g.First().BaseCurrencyCode) ?? "VND");

        var pairs = currencies
            .Select(c => (c.UserId, From: Norm(c.Code)!, To: baseOf.GetValueOrDefault(c.UserId, "VND")))
            .Where(p => !string.IsNullOrEmpty(p.From) && p.From != p.To)
            .Distinct()
            .ToList();
        if (pairs.Count == 0) return new(0, 0, 0, 0, []);

        var needed = pairs.SelectMany(p => new[] { p.From, p.To }).Where(c => c != "VND").Distinct().ToList();
        var quotes = needed.Count == 0 ? new Dictionary<string, VndQuote>() : await source.GetVndQuotesAsync(needed, ct);
        var nowUtc = clock.GetUtcNow();
        bool Fresh(VndQuote q) => q.AsOf is not { } at || nowUtc - at <= MaxQuoteAge;
        decimal? Vnd(string code) => code == "VND" ? 1m : quotes.TryGetValue(code, out var q) && q.VndPerUnit > 0 && Fresh(q) ? q.VndPerUnit : null;

        // Mọi bản ghi của hôm nay (kể cả đã xoá) của các người dùng liên quan
        var pairUsers = pairs.Select(p => p.UserId).Distinct().ToList();
        var todayRows = await db.Set<ExchangeRate>()
            .IgnoreQueryFilters()
            .Where(r => pairUsers.Contains(r.UserId) && r.EffectiveDate == today)
            .ToListAsync(ct);

        int created = 0, updated = 0, skipped = 0;
        var changedUsers = new HashSet<Guid>();
        var missing = new SortedSet<string>();
        foreach (var (userId, from, to) in pairs)
        {
            var vf = Vnd(from);
            var vt = Vnd(to);
            if (vf is null) missing.Add(from);
            if (vt is null) missing.Add(to);
            if (vf is null || vt is null) continue;
            var rate = Math.Round(vf.Value / vt.Value, 10, MidpointRounding.AwayFromZero);
            if (rate <= 0) continue;

            var rows = todayRows.Where(r => r.UserId == userId && r.FromCode == from && r.ToCode == to).ToList();
            var live = rows.FirstOrDefault(r => r.DeletedAt == null);
            if (live is not null)
            {
                if (live.Source != SourceAuto) { skipped++; continue; } // người dùng tự nhập → giữ nguyên
                if (live.Rate != rate)
                {
                    live.Rate = rate;
                    updated++;
                    changedUsers.Add(userId);
                }
                continue;
            }
            if (rows.Any(r => r.Source == SourceAuto)) continue; // đã xoá bản tự động hôm nay → tôn trọng

            db.Set<ExchangeRate>().Add(new ExchangeRate
            {
                Id = Guid.CreateVersion7(),
                UserId = userId,
                FromCode = from,
                ToCode = to,
                Rate = rate,
                EffectiveDate = today,
                Source = SourceAuto,
            });
            created++;
            changedUsers.Add(userId);
        }

        if (created + updated > 0)
        {
            await db.SaveChangesAsync(ct);
            await realtime.ToUsersAsync(changedUsers, "SyncHint", new { reason = "rates" }, ct);
        }
        return new(created, updated, skipped, changedUsers.Count, missing);
    }

    private static string? Norm(string? code) => string.IsNullOrWhiteSpace(code) ? null : code.Trim().ToUpperInvariant();
}
