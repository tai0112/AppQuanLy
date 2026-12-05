using System.Text.RegularExpressions;
using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace LHT.Application.Features.MarketPrices;

/// <summary>
/// Lấy giá từ các nguồn đã bật và ghi lịch sử dùng chung. Một lần lấy phục vụ mọi người dùng.
/// - Mỗi nguồn chạy riêng: nguồn A lỗi không chặn nguồn B.
/// - Giá không đổi → không thêm dòng; giá đổi → thêm dòng mới (lịch sử chỉ thêm).
/// - Lô rỗng / sai định dạng → giữ dữ liệu cũ, ghi mã lỗi; không bao giờ ghi giá cũ thành giá mới.
/// - Nguồn lỗi liên tiếp → giãn lịch (luỹ thừa + nhiễu), tôn trọng Retry-After.
/// - Ghi trong transaction + khoá ứng dụng → nhiều bản máy chủ chạy cùng lúc không sinh trùng.
/// </summary>
public sealed partial class MarketRefreshService(
    IAppDbContext db,
    IEnumerable<IMarketQuoteProvider> providers,
    MarketConfig config,
    TimeProvider clock,
    ILogger<MarketRefreshService> log)
{
    /// <summary>Tăng mỗi khi có giá mới → bộ đệm truy vấn biết cần làm mới.</summary>
    public static long DataVersion => Interlocked.Read(ref _dataVersion);
    private static long _dataVersion;
    private static DateTimeOffset _lastCleanup;
    private static readonly SemaphoreSlim SingleFlight = new(1, 1);

    /// <summary>Kết quả từng nguồn. Status: ok, error, skipped (chưa tới lượt / đang chờ Retry-After). NextAt: lần lấy kế tiếp sớm nhất.</summary>
    public sealed record SourceResult(string Source, string Status, int Inserted, string? ErrorCode, DateTimeOffset? NextAt = null);

    /// <summary>Lịch: mỗi nguồn được lấy lại khi đã qua IntervalMinutes kể từ lần thử gần nhất (bấm "Lấy giá ngay" cũng tính là một lần).</summary>
    public enum Mode { Scheduled, Manual }

    [GeneratedRegex("^[A-Za-z0-9_.-]{1,60}$")]
    private static partial Regex ProductCodeRe();

    public static IEnumerable<string> EnabledSources(MarketPricesOptions o)
    {
        if (!o.Enabled) yield break;
        if (o.Fx.Enabled) foreach (var s in o.Fx.Sources) yield return s;
        if (o.Gold.Enabled) foreach (var s in o.Gold.Sources) yield return s;
        if (o.Fuel.Enabled) foreach (var s in o.Fuel.Sources) yield return s;
    }

    /// <param name="force">Bỏ qua lịch giãn cách (chỉ dùng cho quản trị / test).</param>
    /// <param name="mode">Manual = người dùng bấm "Lấy giá ngay": chỉ cần cách lần thử trước ManualCooldownMinutes.</param>
    public async Task<List<SourceResult>> RunAsync(CancellationToken ct, bool force = false, Mode mode = Mode.Scheduled)
    {
        var results = new List<SourceResult>();
        // Một lượt tại một thời điểm trong tiến trình (nhiều yêu cầu cùng lúc không nhân số lần gọi nguồn)
        // Job nền: đang có lượt khác thì bỏ qua. Bấm tay: chờ lượt đang chạy xong (tối đa 30 giây) rồi xét khoảng chờ → báo đúng "vừa lấy lúc…".
        if (!await SingleFlight.WaitAsync(mode == Mode.Manual ? TimeSpan.FromSeconds(30) : TimeSpan.Zero, ct)) return results;
        try
        {
            var o = config.Current;
            var enabled = EnabledSources(o).ToHashSet(StringComparer.OrdinalIgnoreCase);
            foreach (var p in providers.Where(p => enabled.Contains(p.SourceKey) && !p.IsManual))
                results.Add(await RunSourceAsync(p, o, force, mode, ct));
            await CleanupAsync(o, ct);
        }
        finally
        {
            SingleFlight.Release();
        }
        return results;
    }

    private async Task<SourceResult> RunSourceAsync(IMarketQuoteProvider p, MarketPricesOptions o, bool force, Mode mode, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var status = await db.Set<MarketSourceStatus>().FirstOrDefaultAsync(s => s.SourceKey == p.SourceKey, ct);
        if (status is null)
        {
            status = new MarketSourceStatus { Id = Guid.CreateVersion7(), SourceKey = p.SourceKey };
            db.Set<MarketSourceStatus>().Add(status);
        }
        if (!force)
        {
            if (status.RetryAfter is { } ra && ra > now) return new(p.SourceKey, "skipped", 0, status.ErrorCode, ra);
            var gap = TimeSpan.FromMinutes(mode == Mode.Manual ? o.ManualCooldownMinutes : o.IntervalMinutes);
            if (status.LastAttemptAt is { } la && now - la < gap) return new(p.SourceKey, "skipped", 0, null, la + gap);
        }

        status.LastAttemptAt = now;
        try
        {
            var batch = await p.FetchAsync(ct);
            var (rows, rejected) = Clean(batch.Rows);
            if (rejected > 0) log.LogWarning("Nguồn {Source}: bỏ {Count} dòng giá không hợp lệ", p.SourceKey, rejected);
            if (rows.Count == 0) throw new MarketSourceException("EMPTY");

            var inserted = await PersistAsync(p, o, batch, rows, ct);
            status.Status = "ok";
            status.ErrorCode = null;
            status.ConsecutiveFailures = 0;
            status.RetryAfter = null;
            status.LastSuccessAt = batch.FetchedAt;
            status.LastPublishedAt = batch.PublishedAt ?? status.LastPublishedAt;
            await db.SaveChangesAsync(ct);
            Interlocked.Increment(ref _dataVersion); // giờ lấy thành công đổi → làm mới bộ đệm đọc
            return new(p.SourceKey, "ok", inserted, null);
        }
        catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested)
        {
            db.ChangeTracker.Clear(); // bỏ mọi thay đổi dở dang của lô lỗi
            var code = ex switch
            {
                MarketSourceException m => m.Code,
                HttpRequestException h => h.StatusCode is { } sc ? $"HTTP_{(int)sc}" : "NETWORK",
                OperationCanceledException => "TIMEOUT",
                System.Xml.XmlException or System.Text.Json.JsonException or FormatException => "SCHEMA",
                _ => "ERROR",
            };
            var fresh = await db.Set<MarketSourceStatus>().FirstOrDefaultAsync(s => s.SourceKey == p.SourceKey, ct);
            if (fresh is null)
            {
                fresh = new MarketSourceStatus { Id = Guid.CreateVersion7(), SourceKey = p.SourceKey };
                db.Set<MarketSourceStatus>().Add(fresh);
            }
            fresh.LastAttemptAt = now;
            fresh.Status = "error";
            fresh.ErrorCode = code;
            fresh.ConsecutiveFailures++;
            var wait = (ex as MarketSourceException)?.RetryAfter ?? Backoff(fresh.ConsecutiveFailures, o.IntervalMinutes);
            fresh.RetryAfter = now + wait;
            await db.SaveChangesAsync(ct);
            // Chỉ ghi mã lỗi + loại ngoại lệ, không ghi nội dung trả về của nguồn
            log.LogWarning("Không lấy được giá từ {Source}: {Code} ({Type}); thử lại sau {Wait}", p.SourceKey, code, ex.GetType().Name, wait);
            return new(p.SourceKey, "error", 0, code);
        }
    }

    /// <summary>Lỗi lần 1 thử lại sau ~5 phút, rồi gấp đôi, tối đa 6 giờ; cộng nhiễu ±20% để các máy chủ không gọi dồn.</summary>
    public static TimeSpan Backoff(int failures, int intervalMinutes)
    {
        var minutes = Math.Min(5 * Math.Pow(2, Math.Max(0, failures - 1)), 360);
        minutes = Math.Min(minutes, Math.Max(intervalMinutes, 5) * 8);
        var jitter = 0.8 + Random.Shared.NextDouble() * 0.4;
        return TimeSpan.FromMinutes(minutes * jitter);
    }

    /// <summary>Bỏ dòng sai: giá ≤ 0 / quá lớn, mã lạ, loại giá lạ, trùng (giữ dòng đầu).</summary>
    public static (List<MarketRow> Rows, int Rejected) Clean(IEnumerable<MarketRow> rows)
    {
        var ok = new List<MarketRow>();
        var seen = new HashSet<(string, string, string?)>();
        var rejected = 0;
        foreach (var r in rows)
        {
            var valid = r.Value > 0 && r.Value < 1_000_000_000_000m && r.UnitFactor > 0
                && ProductCodeRe().IsMatch(r.ProductCode ?? "") && MarketSides.All.Contains(r.Side ?? "");
            if (!valid || !seen.Add((r.ProductCode!.ToUpperInvariant(), r.Side!, r.Region))) { rejected++; continue; }
            ok.Add(r with { ProductCode = r.ProductCode.ToUpperInvariant() });
        }
        return (ok, rejected);
    }

    public static string KeyOf(string kind, string source, string code, string? region)
        => region is null ? $"{kind}:{source}:{code}" : $"{kind}:{source}:{code}:{region}";

    /// <summary>
    /// Ghi một lô giá quản trị viên nhập (đã kiểm tra theo danh mục). Lịch sử chỉ thêm; cập nhật tình trạng nguồn.
    /// </summary>
    public async Task<int> PersistManualAsync(IMarketQuoteProvider p, MarketBatch batch, IReadOnlyList<MarketRow> rows, CancellationToken ct)
    {
        var inserted = await PersistAsync(p, config.Current, batch, rows.ToList(), ct);
        var status = await db.Set<MarketSourceStatus>().FirstOrDefaultAsync(s => s.SourceKey == p.SourceKey, ct);
        if (status is null)
        {
            status = new MarketSourceStatus { Id = Guid.CreateVersion7(), SourceKey = p.SourceKey };
            db.Set<MarketSourceStatus>().Add(status);
        }
        status.LastAttemptAt = batch.FetchedAt;
        status.LastSuccessAt = batch.FetchedAt;
        status.LastPublishedAt = batch.PublishedAt ?? status.LastPublishedAt;
        status.Status = "ok";
        status.ErrorCode = null;
        status.ConsecutiveFailures = 0;
        status.RetryAfter = null;
        await db.SaveChangesAsync(ct);
        Interlocked.Increment(ref _dataVersion); // trạng thái nguồn đổi → bộ đệm truy vấn làm mới
        return inserted;
    }

    private async Task<int> PersistAsync(IMarketQuoteProvider p, MarketPricesOptions o, MarketBatch batch, List<MarketRow> rows, CancellationToken ct)
    {
        // Ngoại tệ: chỉ lưu các mã được công bố (+ đồng đối chiếu để tính chéo) — không phình CSDL bằng 160 mã không ai xem
        var wanted = p.Kind == MarketKinds.Fx ? o.Fx.Codes.Concat(o.Fx.BaseCode == "VND" ? [] : [o.Fx.BaseCode]).ToHashSet() : null;
        var keep = rows.Where(r => wanted is null || wanted.Contains(r.ProductCode)).ToList();
        var listed = rows.Select(r => KeyOf(p.Kind, p.SourceKey, r.ProductCode, r.Region)).ToHashSet();

        // Máy chủ bật tự thử lại kết nối (EnableRetryOnFailure) → transaction phải chạy trong execution strategy;
        // mỗi lần thử lại bỏ các mã / điểm giá còn dở của lần trước để không ghi trùng.
        async Task<int> Body()
        {

            var instruments = await db.Set<MarketInstrument>().Where(i => i.SourceKey == p.SourceKey).ToListAsync(ct);
            var byKey = instruments.ToDictionary(i => i.Key);
            // Sản phẩm không còn trong bảng nguồn → đánh dấu ngừng niêm yết, giữ lịch sử.
            // Nguồn nhập tay: một lần nhập có thể chỉ gồm vài sản phẩm → trạng thái niêm yết lấy theo danh mục cấu hình, không theo lô.
            if (!p.IsManual) foreach (var i in instruments) i.IsActive = listed.Contains(i.Key);

            foreach (var g in keep.GroupBy(r => KeyOf(p.Kind, p.SourceKey, r.ProductCode, r.Region)))
            {
                var r = g.First();
                var name = p.Kind == MarketKinds.Fx ? CurrencyNames.NameOf(r.ProductCode, r.Name) : r.Name ?? r.ProductCode;
                if (!byKey.TryGetValue(g.Key, out var inst))
                {
                    inst = new MarketInstrument
                    {
                        Id = Guid.CreateVersion7(),
                        Key = g.Key,
                        Kind = p.Kind,
                        SourceKey = p.SourceKey,
                        ProductCode = r.ProductCode,
                        RegionCode = r.Region,
                        QuoteCurrency = "VND",
                        Unit = r.Unit ?? (p.Kind == MarketKinds.Fx ? $"1 {r.ProductCode}" : (p.Kind == MarketKinds.Gold ? o.Gold.DisplayUnit : o.Fuel.DisplayUnit)),
                        IsActive = true,
                        Name = name,
                        UnitFactor = r.UnitFactor,
                    };
                    db.Set<MarketInstrument>().Add(inst);
                    byKey[g.Key] = inst;
                }
                else
                {
                    if (inst.Name != name) inst.Name = name;
                    if (inst.UnitFactor != r.UnitFactor) inst.UnitFactor = r.UnitFactor;
                }
            }

            // Giá mới nhất của từng chuỗi (mã × loại giá) để so — chỉ thêm khi khác
            var ids = byKey.Values.Select(i => i.Id).ToList();
            var latest = await db.Set<MarketQuote>()
                .Where(q => ids.Contains(q.InstrumentId))
                .GroupBy(q => new { q.InstrumentId, q.Side })
                .Select(g => g.OrderByDescending(q => q.ObservedAt).First())
                .ToListAsync(ct);
            var last = latest.ToDictionary(q => (q.InstrumentId, q.Side), q => q.Value);

            var inserted = 0;
            foreach (var r in keep)
            {
                var inst = byKey[KeyOf(p.Kind, p.SourceKey, r.ProductCode, r.Region)];
                if (last.TryGetValue((inst.Id, r.Side), out var prev) && prev == r.Value) continue;
                db.Set<MarketQuote>().Add(new MarketQuote
                {
                    Id = Guid.CreateVersion7(),
                    InstrumentId = inst.Id,
                    Side = r.Side,
                    Value = r.Value,
                    PublishedAt = batch.PublishedAt,
                    EffectiveAt = r.EffectiveAt,
                    ObservedAt = batch.FetchedAt,
                    SourceRevision = batch.Revision,
                    TimestampQuality = batch.PublishedAt is null ? "observed" : "published",
                });
                last[(inst.Id, r.Side)] = r.Value;
                inserted++;
            }
            await db.SaveChangesAsync(ct);
            return inserted;
        }

        if (!db.IsRelationalDatabase) return await Body();
        return await db.Database.CreateExecutionStrategy().ExecuteAsync(async () =>
        {
            foreach (var e in db.ChangeTracker.Entries().Where(e => e.Entity is MarketInstrument or MarketQuote).ToList())
                e.State = EntityState.Detached;
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.AcquireAppLockAsync($"market:{p.SourceKey}", ct);
            var inserted = await Body();
            await tx.CommitAsync(ct);
            return inserted;
        });
    }

    /// <summary>Xoá lịch sử quá hạn giữ (mỗi ngày một lần); giá mới nhất của từng chuỗi luôn còn.</summary>
    private async Task CleanupAsync(MarketPricesOptions o, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        if (now - _lastCleanup < TimeSpan.FromHours(24) || !db.IsRelationalDatabase) return;
        _lastCleanup = now;
        var cutoff = now.AddDays(-o.RetentionDays);
        var set = db.Set<MarketQuote>();
        var n = await set
            .Where(q => q.ObservedAt < cutoff && set.Any(x => x.InstrumentId == q.InstrumentId && x.Side == q.Side && x.ObservedAt > q.ObservedAt))
            .ExecuteDeleteAsync(ct);
        if (n > 0) log.LogInformation("Thị trường: xoá {Count} điểm giá cũ hơn {Days} ngày", n, o.RetentionDays);
    }

    /// <summary>Chỉ dùng trong test.</summary>
    public static void ResetForTests() => _lastCleanup = default;
}
