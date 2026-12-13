using System.Collections.Concurrent;
using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record HostPolicyDto(Guid Id, string Host, string Status, bool BlockedByServer, IReadOnlyList<string> PathPrefixes, int MinDelaySeconds, int MaxRequestsPerDay,
    string? TermsUrl, string? Basis, string? ReviewNote, Guid? RequestedBy, Guid? ReviewedBy, DateTimeOffset? ReviewedAt, string CreatedFrom, int UsedToday,
    DateTimeOffset CreatedAt, IReadOnlyList<string> Sources);

public sealed class HostPolicyRequest
{
    public string Host { get; set; } = "";
    public List<string>? PathPrefixes { get; set; }
    public int? MinDelaySeconds { get; set; }
    public int? MaxRequestsPerDay { get; set; }
    public string? TermsUrl { get; set; }
    public string? Basis { get; set; }
    public string? Reason { get; set; }
}

public sealed record AuditDto(Guid Id, Guid? ActorUserId, string Action, Guid? SourceId, string? SourceKey, Guid? HostPolicyId, int? ConfigVersion, string? Reason,
    JsonElement? Detail, DateTimeOffset OccurredAt);

/// <summary>Nhật ký quản trị: ghi trong cùng SaveChanges với thay đổi. Không lưu cookie, mật khẩu, HTML thô.</summary>
public static class GroceryAudit
{
    public static void Add(IAppDbContext db, DateTimeOffset at, Guid? actor, string action, Guid? sourceId = null, int? version = null, string? reason = null,
        object? detail = null, Guid? hostPolicyId = null)
    {
        var json = detail is null ? null : JsonSerializer.Serialize(detail, SourceConfigValidator.Json);
        db.Set<GroceryAuditEvent>().Add(new GroceryAuditEvent
        {
            Id = Guid.CreateVersion7(), ActorUserId = actor, Action = action, SourceId = sourceId, HostPolicyId = hostPolicyId, ConfigVersion = version,
            Reason = reason is { Length: > 300 } ? reason[..300] : reason, DetailJson = json is { Length: > 4000 } ? json[..4000] : json, OccurredAt = at,
        });
    }
}

/// <summary>
/// Danh sách miền mà bộ tải được gọi (cập nhật bởi <see cref="GroceryHostGate"/> ngay trước mỗi yêu cầu, từ SQL). Probe không SQL dùng danh sách cục bộ.
/// </summary>
public sealed class GroceryHostAllowList
{
    private readonly ConcurrentDictionary<string, byte> _hosts = new(StringComparer.OrdinalIgnoreCase);
    public GroceryHostAllowList(IEnumerable<string>? initial = null) { foreach (var h in initial ?? []) _hosts[h] = 0; }
    public bool Contains(string host) => _hosts.ContainsKey(host);
    public void Allow(string host) => _hosts[host] = 0;
    public void Deny(string host) => _hosts.TryRemove(host, out _);
}

/// <summary>
/// Chính sách miền dùng chung (SQL): gửi duyệt → duyệt / thu hồi, kèm căn cứ và nhật ký. Danh sách cấm cấp máy chủ (Grocery:BlockedHosts) luôn thắng.
/// Thu hồi: huỷ lượt đang chờ, yêu cầu dừng lượt đang chạy (dừng trước yêu cầu mạng kế tiếp) của mọi nguồn dùng miền đó.
/// </summary>
public sealed partial class GroceryHostPolicyService(IAppDbContext db, IOptionsMonitor<GroceryOptions> options, TimeProvider clock)
{
    public const string Pending = "pending", Approved = "approved", Revoked = "revoked";

    private GroceryOptions Opt => options.CurrentValue;

    public bool IsServerBlocked(string host) => Opt.BlockedHosts.Any(b => host.Equals(b, StringComparison.OrdinalIgnoreCase)
        || host.EndsWith("." + b.TrimStart('.'), StringComparison.OrdinalIgnoreCase));

    /// <summary>Chuẩn hoá tên miền (chữ thường, IDN → punycode). null = không hợp lệ (IP, localhost, có cổng, thiếu dấu chấm…).</summary>
    public static string? NormalizeHost(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return null;
        var h = input.Trim().TrimEnd('.');
        if (h.Contains("://") && Uri.TryCreate(h, UriKind.Absolute, out var u)) { if (u.Scheme != "https" || !u.IsDefaultPort) return null; h = u.Host; }
        try { h = new IdnMapping().GetAscii(h).ToLowerInvariant(); }
        catch (ArgumentException) { return null; }
        if (h.Length > 253 || !HostPattern().IsMatch(h)) return null;
        if (h is "localhost" || h.EndsWith(".localhost") || h.EndsWith(".local") || h.EndsWith(".internal") || h.EndsWith(".lan")) return null;
        if (System.Net.IPAddress.TryParse(h, out _)) return null;
        return h;
    }

    public async Task<List<HostPolicyDto>> ListAsync(CancellationToken ct)
    {
        var day = Today();
        var rows = await db.Set<GroceryHostPolicy>().AsNoTracking().OrderBy(p => p.Host).ToListAsync(ct);
        var sources = await db.Set<GrocerySource>().AsNoTracking().Where(s => s.AllowedHosts != null).Select(s => new { s.Key, s.AllowedHosts }).ToListAsync(ct);
        return rows.Select(p => ToDto(p, day, sources.Where(s => string.Equals(s.AllowedHosts, p.Host, StringComparison.OrdinalIgnoreCase)).Select(s => s.Key).ToList())).ToList();
    }

    private HostPolicyDto ToDto(GroceryHostPolicy p, string day, IReadOnlyList<string> sources) => new(p.Id, p.Host, p.Status, IsServerBlocked(p.Host), SplitPrefixes(p.PathPrefixes),
        p.MinDelaySeconds, p.MaxRequestsPerDay, p.TermsUrl, p.Basis, p.ReviewNote, p.RequestedBy, p.ReviewedBy, p.ReviewedAt, p.CreatedFrom, p.UsageDay == day ? p.UsageCount : 0,
        p.CreatedAt, sources);

    public static IReadOnlyList<string> SplitPrefixes(string? s) => string.IsNullOrWhiteSpace(s) ? [] : s.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    /// <summary>Miền đang được phép (đã duyệt, không bị cấm cấp máy chủ) — API dùng để kiểm cấu hình khi lưu.</summary>
    public async Task<List<string>> ApprovedHostsAsync(CancellationToken ct)
        => (await db.Set<GroceryHostPolicy>().AsNoTracking().Where(p => p.Status == Approved).Select(p => p.Host).ToListAsync(ct)).Where(h => !IsServerBlocked(h)).ToList();

    public async Task<Dictionary<string, IReadOnlyList<string>>> PathScopesAsync(CancellationToken ct)
        => (await db.Set<GroceryHostPolicy>().AsNoTracking().Where(p => p.Status == Approved).Select(p => new { p.Host, p.PathPrefixes }).ToListAsync(ct))
            .ToDictionary(x => x.Host, x => SplitPrefixes(x.PathPrefixes));

    public async Task<string?> StatusAsync(string host, CancellationToken ct)
    {
        if (IsServerBlocked(host)) return "blocked";
        return await db.Set<GroceryHostPolicy>().AsNoTracking().Where(p => p.Host == host).Select(p => p.Status).FirstOrDefaultAsync(ct);
    }

    /// <summary>
    /// Chuyển Grocery:ApprovedHosts sang SQL MỘT LẦN, chạy lặp an toàn: chỉ thêm miền chưa có dòng nào (kể cả đã xoá mềm / đã thu hồi).
    /// Không bao giờ duyệt lại miền đã bị thu hồi khi khởi động.
    /// </summary>
    public async Task<int> SeedFromSettingsAsync(IEnumerable<string> hosts, CancellationToken ct)
    {
        var known = await db.Set<GroceryHostPolicy>().IgnoreQueryFilters().Select(p => p.Host).ToListAsync(ct);
        var added = 0;
        var now = clock.GetUtcNow();
        foreach (var raw in hosts.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            if (NormalizeHost(raw) is not { } h || known.Contains(h, StringComparer.OrdinalIgnoreCase)) continue;
            var p = new GroceryHostPolicy
            {
                Id = Guid.CreateVersion7(), Host = h, Status = Approved, CreatedFrom = "appsettings", ReviewedAt = now,
                Basis = "Chuyển từ Grocery:ApprovedHosts (đã duyệt ở máy chủ trước V3)", MinDelaySeconds = 5, MaxRequestsPerDay = 1000,
            };
            db.Set<GroceryHostPolicy>().Add(p);
            GroceryAudit.Add(db, now, null, "host.seed", reason: "Chuyển một lần từ appsettings", detail: new { host = h }, hostPolicyId: p.Id);
            known.Add(h);
            added++;
        }
        if (added > 0)
        {
            try { await db.SaveChangesAsync(ct); }
            catch (DbUpdateException) { db.ChangeTracker.Clear(); return 0; } // API và worker cùng khởi động: khoá duy nhất chặn bản thứ hai
        }
        return added;
    }

    public async Task<HostPolicyDto> RequestAsync(Guid userId, HostPolicyRequest req, CancellationToken ct)
    {
        var errors = new Dictionary<string, string>();
        var host = NormalizeHost(req.Host);
        if (host is null) errors["host"] = "Tên miền công khai không hợp lệ (không IP, localhost, cổng riêng)";
        else if (IsServerBlocked(host)) errors["host"] = "Miền nằm trong danh sách cấm của máy chủ";
        Limits(errors, req);
        if (errors.Count > 0) throw AppException.Validation(errors, "Thông tin miền chưa hợp lệ");
        var now = clock.GetUtcNow();
        var p = await db.Set<GroceryHostPolicy>().FirstOrDefaultAsync(x => x.Host == host, ct);
        if (p is not null && p.Status != Revoked) throw new AppException(ErrorCodes.Conflict, $"Miền đã có (trạng thái {p.Status})", 409);
        if (p is null)
        {
            p = new GroceryHostPolicy { Id = Guid.CreateVersion7(), Host = host!, CreatedFrom = "admin" };
            db.Set<GroceryHostPolicy>().Add(p);
        }
        p.Status = Pending;
        p.RequestedBy = userId;
        Apply(p, req);
        GroceryAudit.Add(db, now, userId, "host.request", reason: req.Reason, detail: new { host, req.PathPrefixes, req.TermsUrl }, hostPolicyId: p.Id);
        await db.SaveChangesAsync(ct);
        return ToDto(p, Today(), []);
    }

    public async Task<HostPolicyDto> ApproveAsync(Guid id, Guid userId, HostPolicyRequest req, CancellationToken ct)
    {
        var p = await db.Set<GroceryHostPolicy>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy miền");
        var errors = new Dictionary<string, string>();
        if (IsServerBlocked(p.Host)) errors["host"] = "Miền nằm trong danh sách cấm của máy chủ — không duyệt được trong app";
        if (string.IsNullOrWhiteSpace(req.Basis ?? p.Basis)) errors["basis"] = "Ghi căn cứ duyệt (đã đọc robots, điều kiện sử dụng, mục đích cá nhân)";
        Limits(errors, req);
        if (errors.Count > 0) throw AppException.Validation(errors, "Chưa duyệt được miền");
        var now = clock.GetUtcNow();
        Apply(p, req);
        p.Status = Approved;
        p.ReviewedBy = userId;
        p.ReviewedAt = now;
        p.ReviewNote = Trunc(req.Reason, 300);
        GroceryAudit.Add(db, now, userId, "host.approve", reason: req.Reason, detail: new { p.Host, p.PathPrefixes, p.MinDelaySeconds, p.MaxRequestsPerDay }, hostPolicyId: p.Id);
        await db.SaveChangesAsync(ct);
        return ToDto(p, Today(), []);
    }

    public async Task<HostPolicyDto> RevokeAsync(Guid id, Guid userId, string? reason, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(reason)) throw AppException.Validation(new Dictionary<string, string> { ["reason"] = "Ghi lý do thu hồi" }, "Cần lý do");
        var p = await db.Set<GroceryHostPolicy>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy miền");
        var now = clock.GetUtcNow();
        p.Status = Revoked;
        p.ReviewedBy = userId;
        p.ReviewedAt = now;
        p.ReviewNote = Trunc(reason, 300);
        var sources = await db.Set<GrocerySource>().Where(s => s.AllowedHosts == p.Host).Select(s => s.Id).ToListAsync(ct);
        GroceryAudit.Add(db, now, userId, "host.revoke", reason: reason, detail: new { p.Host, sources = sources.Count }, hostPolicyId: p.Id);
        await db.SaveChangesAsync(ct);
        await StopJobsAsync(db, sources, Err_HostRevoked, now, ct);
        return ToDto(p, Today(), []);
    }

    private const string Err_HostRevoked = GroceryV3.Err.HostRevoked;

    /// <summary>Huỷ lượt chờ, đánh dấu yêu cầu dừng lượt đang chạy (worker kiểm trước mỗi yêu cầu mạng).</summary>
    public static async Task StopJobsAsync(IAppDbContext db, IReadOnlyCollection<Guid> sourceIds, string code, DateTimeOffset now, CancellationToken ct)
    {
        if (sourceIds.Count == 0) return;
        await db.Set<GroceryJob>().Where(j => sourceIds.Contains(j.SourceId) && j.Status == JobStatus.Queued)
            .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, JobStatus.Canceled).SetProperty(j => j.ErrorCode, code)
                .SetProperty(j => j.FinishedAt, now).SetProperty(j => j.UpdatedAt, now), ct);
        await db.Set<GroceryJob>().Where(j => sourceIds.Contains(j.SourceId) && j.Status == JobStatus.Running && j.CancelRequestedAt == null)
            .ExecuteUpdateAsync(u => u.SetProperty(j => j.CancelRequestedAt, now).SetProperty(j => j.UpdatedAt, now), ct);
    }

    private static void Limits(Dictionary<string, string> errors, HostPolicyRequest req)
    {
        if (req.MinDelaySeconds is < 5 or > 600) errors["minDelaySeconds"] = "Giãn cách 5–600 giây";
        if (req.MaxRequestsPerDay is < 1 or > 50_000) errors["maxRequestsPerDay"] = "Ngân sách 1–50.000 yêu cầu / ngày";
        if (req.PathPrefixes is { } pp)
        {
            if (pp.Count > SourceConfigValidator.MaxPathScopes) errors["pathPrefixes"] = $"Tối đa {SourceConfigValidator.MaxPathScopes} tiền tố";
            for (var i = 0; i < pp.Count; i++)
            {
                var pe = SourceConfigValidator.PathError(pp[i]) ?? (pp[i].Contains(',') ? "Không dùng dấu phẩy" : null);
                if (pe is not null) errors[$"pathPrefixes[{i}]"] = pe;
            }
        }
        if (req.TermsUrl is { Length: > 0 } t && !(t.Length <= 300 && Uri.TryCreate(t, UriKind.Absolute, out var u) && u.Scheme == "https"))
            errors["termsUrl"] = "URL https (≤ 300 ký tự)";
        if (req.Basis is { Length: > 1000 }) errors["basis"] = "≤ 1000 ký tự";
    }

    private static void Apply(GroceryHostPolicy p, HostPolicyRequest req)
    {
        if (req.PathPrefixes is { } pp) p.PathPrefixes = pp.Count == 0 ? null : string.Join(',', pp.Select(x => x.Trim()));
        if (req.MinDelaySeconds is { } d) p.MinDelaySeconds = d;
        if (req.MaxRequestsPerDay is { } m) p.MaxRequestsPerDay = m;
        if (req.TermsUrl is not null) p.TermsUrl = req.TermsUrl.Length == 0 ? null : req.TermsUrl;
        if (req.Basis is not null) p.Basis = req.Basis;
    }

    private string Today() => clock.GetUtcNow().ToOffset(VietnamOffset).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    private static string? Trunc(string? s, int n) => s is null ? null : s.Length <= n ? s : s[..n];

    public async Task<List<AuditDto>> AuditAsync(Guid? sourceId, int take, CancellationToken ct)
    {
        var rows = await (from a in db.Set<GroceryAuditEvent>().AsNoTracking()
                          join s in db.Set<GrocerySource>() on a.SourceId equals s.Id into sj from s in sj.DefaultIfEmpty()
                          where sourceId == null || a.SourceId == sourceId
                          orderby a.OccurredAt descending
                          select new { a, Key = s == null ? null : s.Key }).Take(Math.Clamp(take, 1, 300)).ToListAsync(ct);
        return rows.Select(x => new AuditDto(x.a.Id, x.a.ActorUserId, x.a.Action, x.a.SourceId, x.Key, x.a.HostPolicyId, x.a.ConfigVersion, x.a.Reason,
            x.a.DetailJson is { } d ? JsonDocument.Parse(d).RootElement.Clone() : null, x.a.OccurredAt)).ToList();
    }

    [GeneratedRegex(@"^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$")] private static partial Regex HostPattern();
}

/// <summary>
/// Cổng kiểm soát MỖI yêu cầu mạng của worker (khảo sát, xem thử, khám phá, cập nhật, thử lại):
///  lượt bị huỷ? nguồn còn bật / đúng phiên bản? miền không bị cấm cấp máy chủ, đang được duyệt, đường dẫn trong phạm vi?
///  còn ngân sách ngày của miền? → giữ chỗ trong SQL (giãn cách chung cho mọi worker) rồi chờ tới lượt. Trả mã lỗi để dừng đúng lý do.
/// </summary>
public sealed class GroceryHostGate(IAppDbContext db, IOptionsMonitor<GroceryOptions> options, TimeProvider clock, GroceryHostAllowList allow,
    Func<TimeSpan, CancellationToken, Task>? delay = null)
{
    private readonly Func<TimeSpan, CancellationToken, Task> _delay = delay ?? ((t, ct) => t <= TimeSpan.Zero ? Task.CompletedTask : Task.Delay(t, clock, ct));

    public sealed record Context(Guid JobId, Guid SourceId, int? ConfigVersion, bool RequireActive, int MinDelaySeconds);

    public async Task<string?> AcquireAsync(Uri url, Context c, CancellationToken ct)
    {
        var job = await db.Set<GroceryJob>().AsNoTracking().Where(j => j.Id == c.JobId).Select(j => new { j.Status, j.CancelRequestedAt }).FirstOrDefaultAsync(ct);
        if (job is null || job.Status != JobStatus.Running || job.CancelRequestedAt is not null) return GroceryV3.Err.Canceled;
        if (c.RequireActive)
        {
            var src = await db.Set<GrocerySource>().AsNoTracking().Where(s => s.Id == c.SourceId).Select(s => new { s.CollectEnabled, s.ActiveConfigVersion, s.PausedUntil })
                .FirstOrDefaultAsync(ct);
            if (src is null || !src.CollectEnabled) return Err.SourceDisabled;
            if (src.ActiveConfigVersion != c.ConfigVersion) return Err.ConfigChanged;
            if (src.PausedUntil is { } pu && pu > clock.GetUtcNow()) return GroceryV3.Err.SourcePaused;
        }
        var host = url.Host.ToLowerInvariant();
        var blocked = options.CurrentValue.BlockedHosts.Any(b => host.Equals(b, StringComparison.OrdinalIgnoreCase) || host.EndsWith("." + b.TrimStart('.'), StringComparison.OrdinalIgnoreCase));
        var p = await db.Set<GroceryHostPolicy>().AsNoTracking().FirstOrDefaultAsync(x => x.Host == host, ct);
        if (blocked || p is null || p.Status != GroceryHostPolicyService.Approved)
        {
            allow.Deny(host);
            return blocked ? GroceryV3.Err.HostBlocked : p?.Status == GroceryHostPolicyService.Revoked ? GroceryV3.Err.HostRevoked : GroceryV3.Err.HostPending;
        }
        var prefixes = GroceryHostPolicyService.SplitPrefixes(p.PathPrefixes);
        if (prefixes.Count > 0 && !prefixes.Any(x => url.AbsolutePath.StartsWith(x, StringComparison.Ordinal)) && url.AbsolutePath != "/robots.txt")
            return GroceryV3.Err.PathOutOfScope;

        var now = clock.GetUtcNow();
        var day = now.ToOffset(VietnamOffset).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        var gap = Math.Max(5, Math.Max(p.MinDelaySeconds, c.MinDelaySeconds));
        // Giữ chỗ nguyên tử: đếm ngân sách ngày + đẩy mốc "lượt tải kế tiếp" của cả miền (mọi worker, mọi loại lượt)
        var n = await db.Set<GroceryHostPolicy>()
            .Where(x => x.Id == p.Id && x.Status == GroceryHostPolicyService.Approved && (x.UsageDay != day || x.UsageCount < x.MaxRequestsPerDay))
            .ExecuteUpdateAsync(u => u
                .SetProperty(x => x.UsageCount, x => x.UsageDay == day ? x.UsageCount + 1 : 1)
                .SetProperty(x => x.UsageDay, day)
                .SetProperty(x => x.NextFetchAt, x => (x.NextFetchAt != null && x.NextFetchAt > now ? x.NextFetchAt.Value : now).AddSeconds(gap)), ct);
        if (n == 0)
        {
            var still = await db.Set<GroceryHostPolicy>().AsNoTracking().Where(x => x.Id == p.Id).Select(x => x.Status).FirstOrDefaultAsync(ct);
            return still == GroceryHostPolicyService.Approved ? GroceryV3.Err.DailyBudget : GroceryV3.Err.HostRevoked;
        }
        var next = await db.Set<GroceryHostPolicy>().AsNoTracking().Where(x => x.Id == p.Id).Select(x => x.NextFetchAt).FirstAsync(ct);
        var slot = (next ?? now) - TimeSpan.FromSeconds(gap);
        if (slot > now) await _delay(slot - now, ct);
        allow.Allow(host);
        return null;
    }
}
