using System.Globalization;
using LHT.Api.Common.Limits;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace LHT.Api.Common.Ops;

/// <summary>
/// Vận hành P1 cho Web Admin: ngưỡng ghi đè (kiểm tra biên + validator cấu hình + nhật ký trước / sau / người sửa / lý do), tạm dừng upload,
/// thống kê lưu trữ + cảnh báo đĩa, thống kê từ chối. Không đọc / trả nội dung người dùng.
/// </summary>
public sealed class OpsAdminService(
    IAppDbContext db, LimitSettingsStore store, TimeProvider clock, IFileStorage storage, UploadTempArea temp,
    IOptionsFactory<UploadOptions> uploadFactory, IOptionsFactory<RequestLimitOptions> rateFactory,
    IOptionsFactory<ContentLimitOptions> contentFactory, IOptionsFactory<AuthLimitOptions> authFactory,
    IOptionsMonitor<UploadOptions> uploads, IOptionsMonitor<RequestLimitOptions> rates,
    IOptionsMonitor<ContentLimitOptions> content, IOptionsMonitor<AuthLimitOptions> auth,
    ILogger<OpsAdminService> log)
{
    public const int ReasonMaxChars = 300;
    public const int MaxPauseMinutes = 10_080; // 7 ngày

    // ───────────────────────────── Ngưỡng

    public sealed record LimitItem(string Key, string Group, string Label, string Unit, long Min, long Max, long? Value, bool Overridden, DateTimeOffset? UpdatedAt);

    public async Task<List<LimitItem>> ListAsync(CancellationToken ct)
    {
        var rows = await db.Set<LimitSetting>().AsNoTracking().ToDictionaryAsync(r => r.SettingKey, ct);
        var (u, r, c, a) = (uploads.CurrentValue, rates.CurrentValue, content.CurrentValue, auth.CurrentValue);
        return LimitSettingCatalog.Entries
            .Select(e => new LimitItem(e.Key, e.Group, e.Label, e.Unit, e.Min, e.Max, LimitSettingCatalog.Current(e.Key, u, r, c, a),
                rows.ContainsKey(e.Key), rows.TryGetValue(e.Key, out var row) ? row.UpdatedAt : null))
            .ToList();
    }

    /// <summary>Đặt (value != null) hoặc trả về cấu hình gốc (value == null). Ngoài danh mục / ngoài biên / làm hỏng cấu hình → 422 SETTING_INVALID.</summary>
    public async Task<LimitItem> SetAsync(string key, long? value, string? reason, Guid actor, CancellationToken ct)
    {
        var entry = LimitSettingCatalog.Find(key) ?? throw Invalid("key", "Ngưỡng này không cho phép sửa lúc chạy");
        var why = CheckReason(reason);
        if (value is { } v && (v < entry.Min || v > entry.Max))
            throw new LimitException(ErrorCodes.SettingInvalid, $"Giá trị phải trong khoảng {entry.Min}–{entry.Max}", 422, "value", entry.Max, entry.Unit);

        var next = new Dictionary<string, string>(store.Values, StringComparer.Ordinal);
        if (value is { } nv) next[key] = nv.ToString(CultureInfo.InvariantCulture);
        else next.Remove(key);
        if (Validate(next) is { } problem) throw Invalid("value", problem);

        var before = Current(key);
        await PersistAsync(key, value?.ToString(CultureInfo.InvariantCulture), why, actor, ct);
        var after = Current(key);
        log.LogInformation("ops.limit_changed key={Key} before={Before} after={After} actor={Actor}", key, before, after, actor);
        return (await ListAsync(ct)).First(i => i.Key == key);
    }

    /// <summary>Tạm dừng nhận ảnh mới đến now + minutes (1–10080). Ảnh đã có vẫn xem / gắn được; upload trả 503 UPLOADS_PAUSED + Retry-After.</summary>
    public async Task<DateTimeOffset?> PauseUploadsAsync(int? minutes, string? reason, Guid actor, CancellationToken ct)
    {
        var why = CheckReason(reason);
        string? value = null;
        if (minutes is { } m)
        {
            if (m < 1 || m > MaxPauseMinutes)
                throw new LimitException(ErrorCodes.SettingInvalid, $"Thời gian tạm dừng phải trong khoảng 1–{MaxPauseMinutes} phút", 422, "minutes", MaxPauseMinutes, "minutes");
            value = clock.GetUtcNow().AddMinutes(m).ToString("O", CultureInfo.InvariantCulture);
        }
        await PersistAsync(LimitSettingCatalog.UploadsPausedUntil, value, why, actor, ct);
        log.LogInformation("ops.uploads_paused until={Until} actor={Actor}", value ?? "-", actor);
        return uploads.CurrentValue.PausedUntil is { } until && until > clock.GetUtcNow() ? until : null;
    }

    private async Task PersistAsync(string key, string? value, string reason, Guid actor, CancellationToken ct)
    {
        // Một khoá → một dòng; tuần tự hoá theo khoá (nhiều quản trị / nhiều tiến trình) trong giao dịch + applock
        var strategy = db.Database.CreateExecutionStrategy();
        await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = db.IsRelationalDatabase ? await db.Database.BeginTransactionAsync(ct) : null;
            if (tx is not null) await db.AcquireAppLockAsync($"ops-setting:{key}", ct);
            var row = await db.Set<LimitSetting>().FirstOrDefaultAsync(r => r.SettingKey == key, ct);
            var old = row?.Value;
            if (value is null)
            {
                if (row is not null) db.Set<LimitSetting>().Remove(row);
            }
            else if (row is null)
            {
                db.Set<LimitSetting>().Add(new LimitSetting { SettingKey = key, Value = value, ActorUserId = actor });
            }
            else
            {
                row.Value = value;
                row.ActorUserId = actor;
            }
            db.Set<LimitSettingAudit>().Add(new LimitSettingAudit { SettingKey = key, OldValue = old, NewValue = value, ActorUserId = actor, Reason = reason });
            await db.SaveChangesAsync(ct);
            if (tx is not null) await tx.CommitAsync(ct);
        });
        await ReloadAsync(ct);
    }

    /// <summary>Nạp lại ghi đè từ CSDL vào bộ nhớ tiến trình này (OpsWorker gọi mỗi 30 giây). Bản không hợp lệ → giữ bản cũ.</summary>
    public async Task<bool> ReloadAsync(CancellationToken ct)
    {
        var rows = await db.Set<LimitSetting>().AsNoTracking().Select(r => new { r.SettingKey, r.Value }).ToListAsync(ct);
        var next = rows.Where(r => r.SettingKey == LimitSettingCatalog.UploadsPausedUntil || LimitSettingCatalog.Find(r.SettingKey) is not null)
            .ToDictionary(r => r.SettingKey, r => r.Value, StringComparer.Ordinal);
        if (Validate(next) is { } problem)
        {
            LogThrottle.Shared.Warn(log, "ops.settings_invalid", "ops.settings_invalid keep_previous=true reason={Reason}", problem);
            return false;
        }
        return store.Replace(next);
    }

    /// <summary>Kiểm tra bộ ghi đè ứng viên bằng chính validator khởi động + ràng buộc chéo; null = hợp lệ.</summary>
    public string? Validate(IReadOnlyDictionary<string, string> candidate)
    {
        using var _ = store.Preview(candidate);
        try
        {
            var u = uploadFactory.Create(Options.DefaultName);
            var r = rateFactory.Create(Options.DefaultName);
            contentFactory.Create(Options.DefaultName);
            authFactory.Create(Options.DefaultName);
            // Request upload = ảnh + phần multipart → trần body chính sách phải lớn hơn trần ảnh (5 MiB ảnh ↔ 6 MiB request)
            if (r.Policies.TryGetValue(RequestPolicies.FilesUpload, out var fp) && fp.MaxBodyBytes <= u.MaxImageBytes)
                return "RequestLimits.files.upload.MaxBodyBytes phải lớn hơn Uploads.MaxImageBytes";
            return null;
        }
        catch (OptionsValidationException ex)
        {
            return string.Join("; ", ex.Failures);
        }
    }

    private long? Current(string key)
        => LimitSettingCatalog.Current(key, uploads.CurrentValue, rates.CurrentValue, content.CurrentValue, auth.CurrentValue);

    public sealed record AuditItem(Guid Id, string Key, string? OldValue, string? NewValue, Guid? ActorUserId, string? ActorName, string? Reason, DateTimeOffset At);

    public async Task<List<AuditItem>> AuditsAsync(int limit, CancellationToken ct)
    {
        var rows = await db.Set<LimitSettingAudit>().AsNoTracking().OrderByDescending(a => a.CreatedAt).Take(Math.Clamp(limit, 1, 500)).ToListAsync(ct);
        var ids = rows.Where(r => r.ActorUserId != null).Select(r => r.ActorUserId!.Value).Distinct().ToList();
        var names = await db.Set<User>().IgnoreQueryFilters().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.Username, ct);
        return rows.Select(r => new AuditItem(r.Id, r.SettingKey, r.OldValue, r.NewValue, r.ActorUserId,
            r.ActorUserId is { } id ? names.GetValueOrDefault(id) : null, r.Reason, r.CreatedAt)).ToList();
    }

    // ───────────────────────────── Thống kê

    public sealed record DiskInfo(bool Measurable, long? TotalBytes, long? FreeBytes, double? UsedPercent, int AlertLevel);
    public sealed record TopUser(Guid UserId, string? Username, long StoredBytes, int Files);
    public sealed record StorageStats(
        long FileCount, long FileBytes, long QuotaStoredBytes, long ReservedBytes, int ActiveReservations, long TempBytes, int TempFiles,
        DiskInfo Disk, DateTimeOffset? UploadsPausedUntil, bool RealDeleteEnabled, List<TopUser> TopUsers);

    public async Task<StorageStats> StatsAsync(int top, CancellationToken ct)
    {
        var files = await db.Set<StoredFile>().GroupBy(_ => 1).Select(g => new { Count = g.LongCount(), Bytes = g.Sum(f => f.Size) }).FirstOrDefaultAsync(ct);
        var quotas = await db.Set<StorageQuota>().GroupBy(_ => 1)
            .Select(g => new { Stored = g.Sum(q => q.StoredBytes), Reserved = g.Sum(q => q.ReservedBytes) }).FirstOrDefaultAsync(ct);
        var reservations = await db.Set<UploadReservation>().CountAsync(ct);
        var topRows = await db.Set<StoredFile>().GroupBy(f => f.UserId)
            .Select(g => new { UserId = g.Key, Bytes = g.Sum(f => f.Size), Files = g.Count() })
            .OrderByDescending(x => x.Bytes).Take(Math.Clamp(top, 1, 100)).ToListAsync(ct);
        var ids = topRows.Select(t => t.UserId).ToList();
        var names = await db.Set<User>().IgnoreQueryFilters().Where(u => ids.Contains(u.Id)).ToDictionaryAsync(u => u.Id, u => u.Username, ct);
        var (tempFiles, tempBytes) = TempUsage(temp.Root);
        var o = uploads.CurrentValue;
        return new StorageStats(files?.Count ?? 0, files?.Bytes ?? 0, quotas?.Stored ?? 0, quotas?.Reserved ?? 0, reservations, tempBytes, tempFiles,
            Disk(storage.LocalRoot ?? temp.Root), o.PausedUntil is { } p && p > clock.GetUtcNow() ? p : null, o.RealDeleteEnabled,
            topRows.Select(t => new TopUser(t.UserId, names.GetValueOrDefault(t.UserId), t.Bytes, t.Files)).ToList());
    }

    public static (int Files, long Bytes) TempUsage(string root)
    {
        try
        {
            if (!Directory.Exists(root)) return (0, 0);
            var n = 0;
            long b = 0;
            foreach (var f in new DirectoryInfo(root).EnumerateFiles("*", SearchOption.TopDirectoryOnly))
            {
                n++;
                b += f.Length;
            }
            return (n, b);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return (0, 0);
        }
    }

    /// <summary>Mức cảnh báo đĩa: 0 (bình thường), 80, 90, 95 (% đã dùng); không đo được → Measurable=false, AlertLevel=-1.</summary>
    public static DiskInfo Disk(string path)
    {
        try
        {
            var full = Path.GetFullPath(path);
            var probe = full;
            while (!Directory.Exists(probe) && Path.GetDirectoryName(probe) is { } parent) probe = parent;
            var d = new DriveInfo(probe);
            return Classify(d.TotalSize, d.AvailableFreeSpace);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            return new DiskInfo(false, null, null, null, -1);
        }
    }

    public static DiskInfo Classify(long total, long free)
    {
        if (total <= 0) return new DiskInfo(false, null, null, null, -1);
        var used = Math.Round((total - free) * 100.0 / total, 1);
        var level = used >= 95 ? 95 : used >= 90 ? 90 : used >= 80 ? 80 : 0;
        return new DiskInfo(true, total, free, used, level);
    }

    public sealed record RejectionItem(int DayKey, int StatusCode, string Code, string Area, long Count);

    public async Task<List<RejectionItem>> RejectionsAsync(int days, CancellationToken ct)
    {
        var from = StorageQuotaService.VnDayKey(clock.GetUtcNow().AddDays(-(Math.Clamp(days, 1, 90) - 1)));
        return await db.Set<RejectionStat>().AsNoTracking().Where(r => r.DayKey >= from)
            .OrderByDescending(r => r.DayKey).ThenByDescending(r => r.Count).Take(1000)
            .Select(r => new RejectionItem(r.DayKey, r.StatusCode, r.Code, r.Area, r.Count)).ToListAsync(ct);
    }

    /// <summary>Cộng dồn số đếm vào bảng (một dòng / ngày × mã × nhóm). Nhiều tiến trình → cập nhật nguyên tử + chèn có xử lý trùng khoá.</summary>
    public async Task FlushRejectionsAsync(IReadOnlyDictionary<RejectionCounter.Key, long> counts, CancellationToken ct)
    {
        foreach (var (k, n) in counts)
        {
            var updated = await db.Set<RejectionStat>()
                .Where(r => r.DayKey == k.DayKey && r.StatusCode == k.Status && r.Code == k.Code && r.Area == k.Area)
                .ExecuteUpdateAsync(s => s.SetProperty(r => r.Count, r => r.Count + n), ct);
            if (updated > 0) continue;
            db.Set<RejectionStat>().Add(new RejectionStat { DayKey = k.DayKey, StatusCode = k.Status, Code = k.Code, Area = k.Area, Count = n });
            try
            {
                await db.SaveChangesAsync(ct);
            }
            catch (DbUpdateException)
            {
                // Tiến trình khác vừa chèn cùng khoá → cộng vào dòng đó
                db.ChangeTracker.Clear();
                await db.Set<RejectionStat>()
                    .Where(r => r.DayKey == k.DayKey && r.StatusCode == k.Status && r.Code == k.Code && r.Area == k.Area)
                    .ExecuteUpdateAsync(s => s.SetProperty(r => r.Count, r => r.Count + n), ct);
            }
        }
    }

    private static string CheckReason(string? reason)
    {
        var r = reason?.Trim();
        if (string.IsNullOrEmpty(r)) throw Invalid("reason", "Cần nhập lý do");
        if (r.Length > ReasonMaxChars) throw Invalid("reason", $"Lý do tối đa {ReasonMaxChars} ký tự");
        return r;
    }

    private static LimitException Invalid(string field, string message) => new(ErrorCodes.SettingInvalid, message, 422, field);
}
