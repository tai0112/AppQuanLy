using System.Globalization;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace LHT.Application.Features.Finance;

/// <summary>
/// Ghi Kế hoạch từ web — CHỈ chủ dữ liệu (không có đường ghi quản trị):
/// - Định mức / hũ: tạo với Id do web sinh (gửi lại cùng nội dung → trả bản đã có, khác → 409), sửa có Version (rowversion) so NGUYÊN TỬ trong
///   lệnh UPDATE (lệch → 409 kèm bản mới) và tăng Revision → thiết bị gửi bản cũ hơn qua /sync/push bị từ chối "conflict" (không ghi đè âm thầm).
/// - Nạp / rút hũ đi qua cùng quy tắc với app (jar_ledger.dart checkMove) và /sync/push (khoá ứng dụng jar:{chủ} → không chen với thiết bị):
///   số tiền &gt; 0, đúng số lẻ tiền tệ, nguồn tiền cùng chủ / cùng tiền tệ / chưa lưu trữ, hũ đang lưu trữ không nhận nạp, rút không vượt số dư.
///   KHÔNG bao giờ ghi đè số dư hũ: số dư luôn là tổng lịch sử. Id lần nạp / rút do web sinh một lần → gửi lại không tạo bản thứ hai.
/// - Mọi thay đổi có PhienBanDongBo mới (rowversion) → /sync/pull của app kéo được; sau commit gửi SyncHint (lỗi gửi chỉ ghi cảnh báo).
/// </summary>
public sealed class PlanWriteService(IAppDbContext db, TimeProvider clock, IRealtimeNotifier realtime, FinanceQueryService query, ILogger<PlanWriteService>? logger = null)
{
    private readonly ILogger _log = (ILogger?)logger ?? NullLogger.Instance;

    private const int MaxName = 100;
    private const int MaxNote = 1000;

    private static long ParseVersion(string? v)
        => long.TryParse(v, NumberStyles.None, CultureInfo.InvariantCulture, out var x) ? x
            : throw AppException.Validation(new { version = "Thiếu hoặc sai phiên bản bản ghi — tải lại rồi thử lại" });

    private static decimal ParseAmount(string? s, string field, bool allowZero)
    {
        if (!Money.TryParse(s, out var v) || v < 0 || (!allowZero && v == 0)) throw AppException.Validation(new Dictionary<string, string> { [field] = allowZero ? "Số tiền không hợp lệ" : "Nhập số tiền lớn hơn 0" });
        if (v > Money.Max) throw AppException.Validation(new Dictionary<string, string> { [field] = "Số tiền vượt giới hạn cho phép" });
        if (decimal.Round(v, 4) != v) throw AppException.Validation(new Dictionary<string, string> { [field] = "Tối đa 4 chữ số thập phân" });
        return v;
    }

    private async Task<int> DecimalsAsync(Guid owner, string code, CancellationToken ct)
        => await db.Set<Currency>().AsNoTracking().Where(c => c.UserId == owner && c.Code == code).Select(c => (int?)c.Decimals).FirstOrDefaultAsync(ct) ?? 4;

    private static void CheckDecimals(decimal v, int decimals, string code, string field)
    {
        var d = Math.Clamp(decimals, 0, 4);
        if (decimal.Round(v, d) != v)
            throw AppException.Validation(new Dictionary<string, string> { [field] = d == 0 ? $"{code} không có phần lẻ" : $"Tối đa {d} chữ số thập phân" });
    }

    private static string? CleanNote(string? note, string field = "note")
    {
        var n = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        if (n is { Length: > MaxNote }) throw AppException.Validation(new Dictionary<string, string> { [field] = $"Tối đa {MaxNote} ký tự" });
        return n;
    }

    private static string? CleanColor(string? c)
    {
        if (string.IsNullOrWhiteSpace(c)) return null;
        c = c.Trim();
        if (c.Length is not (7 or 9) || c[0] != '#' || !c[1..].All(Uri.IsHexDigit)) throw AppException.Validation(new { color = "Màu dạng #RRGGBB" });
        return c.ToUpperInvariant();
    }

    private static string? CleanIcon(string? i)
    {
        if (string.IsNullOrWhiteSpace(i)) return null;
        i = i.Trim();
        if (i.Length > 50 || !i.All(ch => char.IsAsciiLetterOrDigit(ch) || ch == '_')) throw AppException.Validation(new { icon = "Icon không hợp lệ" });
        return i;
    }

    private async Task RunInTransactionAsync(Func<Task> work, CancellationToken ct)
    {
        if (!db.IsRelationalDatabase) { await work(); return; }
        var strategy = db.Database.CreateExecutionStrategy();
        await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await work();
            await tx.CommitAsync(ct);
        });
    }

    private async Task HintAsync(Guid owner, string reason, string? requestId, CancellationToken ct)
    {
        try
        {
            await realtime.ToUsersAsync([owner], "SyncHint", new { reason }, ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "SyncHint {Reason} thất bại (đã commit, không gửi lại). TraceId={TraceId}", reason, requestId ?? "-");
        }
    }

    private static AppException IdTaken(string what) => new(ErrorCodes.Conflict, $"Mã {what} đã được dùng — tải lại trang rồi thử lại", 409);

    // ------------------------------------------------------------------ Định mức

    private sealed record BudgetFields(string Name, BudgetScope Scope, Guid? RefId, BudgetPeriod Period, decimal Limit, byte Warn);

    private async Task<BudgetFields> ValidateBudgetAsync(Guid owner, string? name, int scope, Guid? refId, int period, string limitAmount, int? warn, Guid? keepRef, CancellationToken ct)
    {
        var errors = new Dictionary<string, string>();
        var n = string.IsNullOrWhiteSpace(name) ? "Định mức" : name.Trim();
        if (n.Length > MaxName) errors["name"] = $"Tối đa {MaxName} ký tự";
        if (scope is < 1 or > 3) errors["scope"] = "Phạm vi không hợp lệ";
        if (period is < 1 or > 4) errors["period"] = "Chu kỳ không hợp lệ";
        var w = warn ?? 80;
        if (w is < 1 or > 100) errors["warnPercent"] = "Ngưỡng cảnh báo 1–100%";
        if (scope is 2 or 3 && refId is null) errors["refId"] = scope == 2 ? "Chọn danh mục chi" : "Chọn nguồn tiền";
        if (errors.Count > 0) throw AppException.Validation(errors);
        var limit = ParseAmount(limitAmount, "limitAmount", false);
        if (scope == 1) refId = null;
        else if (scope == 2)
        {
            var ok = await db.Set<Category>().AsNoTracking().AnyAsync(c => c.Id == refId && c.UserId == owner && c.Type == CategoryType.Expense, ct);
            if (!ok && refId != keepRef) throw AppException.Validation(new { refId = "Danh mục chi không tồn tại" });
        }
        else
        {
            var acc = await db.Set<Account>().AsNoTracking().Where(a => a.Id == refId && a.UserId == owner).Select(a => new { a.IsArchived }).FirstOrDefaultAsync(ct);
            if (acc is null && refId != keepRef) throw AppException.Validation(new { refId = "Nguồn tiền không tồn tại" });
        }
        return new BudgetFields(n, (BudgetScope)scope, refId, (BudgetPeriod)period, limit, (byte)w);
    }

    private async Task<BudgetUsageDto> BudgetDtoAsync(Guid owner, Guid id, CancellationToken ct)
        => (await query.BudgetsAsync(owner, null, null, ct)).Budgets.FirstOrDefault(b => b.Id == id) ?? throw AppException.NotFound("Không tìm thấy định mức");

    private async Task<AppException> BudgetConflictAsync(Guid owner, Guid id, CancellationToken ct)
    {
        var cur = (await query.BudgetsAsync(owner, null, null, ct)).Budgets.FirstOrDefault(b => b.Id == id);
        return new AppException(ErrorCodes.Conflict, cur is null ? "Định mức đã bị xoá ở nơi khác" : "Định mức đã thay đổi ở nơi khác (ứng dụng / web). Xem bản mới nhất rồi sửa lại.", 409, new { current = cur });
    }

    public async Task<BudgetUsageDto> CreateBudgetAsync(Guid owner, CreateBudgetRequest req, string? requestId, CancellationToken ct)
    {
        var f = await ValidateBudgetAsync(owner, req.Name, req.Scope, req.RefId, req.Period, req.LimitAmount, req.WarnPercent, null, ct);
        var id = req.Id is { } given && given != Guid.Empty ? given : Guid.CreateVersion7();
        var baseCode = (await query.SettingsAsync(owner, ct)).BaseCurrency;

        async Task<BudgetUsageDto?> Resend()
        {
            var e = await db.Set<Budget>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(b => b.Id == id, ct);
            if (e is null) return null;
            if (e.UserId == owner && e.DeletedAt is null && e.Name == f.Name && e.Scope == f.Scope && e.RefId == f.RefId && e.Period == f.Period
                && e.LimitAmount == f.Limit && e.WarnPercent == f.Warn) return await BudgetDtoAsync(owner, id, ct);
            throw IdTaken("định mức");
        }
        if (await Resend() is { } stored) return stored;
        try
        {
            await RunInTransactionAsync(async () =>
            {
                db.Set<Budget>().Add(new Budget
                {
                    Id = id, UserId = owner, Name = f.Name, Scope = f.Scope, RefId = f.RefId, Period = f.Period, LimitAmount = f.Limit, CurrencyCode = baseCode,
                    WarnPercent = f.Warn, IsActive = true, Revision = 1,
                });
                await db.SaveChangesAsync(ct);
            }, ct);
        }
        catch (DbUpdateException)
        {
            db.ChangeTracker.Clear();
            if (await Resend() is { } raced) return raced;
            throw;
        }
        await HintAsync(owner, "budgets", requestId, ct);
        return await BudgetDtoAsync(owner, id, ct);
    }

    public async Task<BudgetUsageDto> UpdateBudgetAsync(Guid owner, Guid id, UpdateBudgetRequest req, string? requestId, CancellationToken ct)
    {
        var expected = ParseVersion(req.Version);
        var cur = await db.Set<Budget>().AsNoTracking().Where(b => b.Id == id && b.UserId == owner)
            .Select(b => new { b.RefId, V = EF.Property<long>(b, SyncService.SyncVersionProperty) }).FirstOrDefaultAsync(ct)
            ?? throw AppException.NotFound("Không tìm thấy định mức");
        if (cur.V != expected) throw await BudgetConflictAsync(owner, id, ct);
        var f = await ValidateBudgetAsync(owner, req.Name, req.Scope, req.RefId, req.Period, req.LimitAmount, req.WarnPercent, cur.RefId, ct);
        var now = clock.GetUtcNow();
        var changed = 0;
        await RunInTransactionAsync(async () =>
        {
            changed = await db.Set<Budget>()
                .Where(b => b.Id == id && b.UserId == owner && EF.Property<long>(b, SyncService.SyncVersionProperty) == expected)
                .ExecuteUpdateAsync(s => s
                    .SetProperty(b => b.Name, f.Name)
                    .SetProperty(b => b.Scope, f.Scope)
                    .SetProperty(b => b.RefId, f.RefId)
                    .SetProperty(b => b.Period, f.Period)
                    .SetProperty(b => b.LimitAmount, f.Limit)
                    .SetProperty(b => b.WarnPercent, f.Warn)
                    .SetProperty(b => b.IsActive, req.IsActive)
                    .SetProperty(b => b.UpdatedAt, now)
                    .SetProperty(b => b.Revision, b => b.Revision + 1), ct);
        }, ct);
        if (changed == 0) throw await BudgetConflictAsync(owner, id, ct);
        await HintAsync(owner, "budgets", requestId, ct);
        return await BudgetDtoAsync(owner, id, ct);
    }

    // ------------------------------------------------------------------ Hũ

    private async Task<AppException> JarConflictAsync(Guid owner, Guid id, CancellationToken ct)
    {
        var cur = await query.FindJarAsync(owner, id, ct);
        return new AppException(ErrorCodes.Conflict, cur is null ? "Hũ đã bị xoá ở nơi khác" : "Hũ đã thay đổi ở nơi khác (ứng dụng / web). Xem bản mới nhất rồi sửa lại.", 409, new { current = cur });
    }

    private static string CleanName(string? name)
    {
        var n = name?.Trim() ?? "";
        if (n.Length is 0 or > MaxName) throw AppException.Validation(new { name = n.Length == 0 ? "Nhập tên hũ" : $"Tối đa {MaxName} ký tự" });
        return n;
    }

    public async Task<JarDto> CreateJarAsync(Guid owner, CreateJarRequest req, string? requestId, CancellationToken ct)
    {
        var name = CleanName(req.Name);
        var baseCode = (await query.SettingsAsync(owner, ct)).BaseCurrency;
        var code = string.IsNullOrWhiteSpace(req.CurrencyCode) ? baseCode : req.CurrencyCode.Trim().ToUpperInvariant();
        if (code != baseCode && !await db.Set<Currency>().AsNoTracking().AnyAsync(c => c.UserId == owner && c.Code == code, ct))
            throw AppException.Validation(new { currencyCode = "Tiền tệ chưa được khai báo" });
        var target = ParseAmount(req.TargetAmount, "targetAmount", false);
        CheckDecimals(target, await DecimalsAsync(owner, code, ct), code, "targetAmount");
        var note = CleanNote(req.Note);
        var color = CleanColor(req.Color);
        var icon = CleanIcon(req.Icon);
        var id = req.Id is { } given && given != Guid.Empty ? given : Guid.CreateVersion7();

        async Task<JarDto?> Resend()
        {
            var e = await db.Set<SavingsJar>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(j => j.Id == id, ct);
            if (e is null) return null;
            if (e.UserId == owner && e.DeletedAt is null && e.Name == name && e.TargetAmount == target && e.CurrencyCode == code && e.Deadline == req.Deadline
                && e.Note == note && e.Color == color && e.Icon == icon) return await query.FindJarAsync(owner, id, ct);
            throw IdTaken("hũ");
        }
        if (await Resend() is { } stored) return stored;
        try
        {
            await RunInTransactionAsync(async () =>
            {
                db.Set<SavingsJar>().Add(new SavingsJar
                {
                    Id = id, UserId = owner, Name = name, TargetAmount = target, CurrencyCode = code, Deadline = req.Deadline, Note = note, Color = color, Icon = icon,
                    Priority = 2, Revision = 1,
                });
                await db.SaveChangesAsync(ct);
            }, ct);
        }
        catch (DbUpdateException)
        {
            db.ChangeTracker.Clear();
            if (await Resend() is { } raced) return raced;
            throw;
        }
        await HintAsync(owner, "jars", requestId, ct);
        return (await query.FindJarAsync(owner, id, ct))!;
    }

    /// <summary>Sửa thông tin hũ (tên, mục tiêu, hạn, ghi chú, màu, lưu trữ). Không đổi tiền tệ, không chạm số dư.</summary>
    public async Task<JarDto> UpdateJarAsync(Guid owner, Guid id, UpdateJarRequest req, string? requestId, CancellationToken ct)
    {
        var expected = ParseVersion(req.Version);
        var cur = await query.FindJarAsync(owner, id, ct) ?? throw AppException.NotFound("Không tìm thấy hũ tiết kiệm");
        if (cur.Version != req.Version) throw await JarConflictAsync(owner, id, ct);
        var name = CleanName(req.Name);
        var target = ParseAmount(req.TargetAmount, "targetAmount", false);
        CheckDecimals(target, await DecimalsAsync(owner, cur.CurrencyCode, ct), cur.CurrencyCode, "targetAmount");
        var note = CleanNote(req.Note);
        var color = CleanColor(req.Color);
        var icon = CleanIcon(req.Icon);
        var now = clock.GetUtcNow();
        var changed = 0;
        await RunInTransactionAsync(async () =>
        {
            changed = await db.Set<SavingsJar>()
                .Where(j => j.Id == id && j.UserId == owner && EF.Property<long>(j, SyncService.SyncVersionProperty) == expected)
                .ExecuteUpdateAsync(s => s
                    .SetProperty(j => j.Name, name)
                    .SetProperty(j => j.TargetAmount, target)
                    .SetProperty(j => j.Deadline, req.Deadline)
                    .SetProperty(j => j.Note, note)
                    .SetProperty(j => j.Color, color)
                    .SetProperty(j => j.Icon, icon)
                    .SetProperty(j => j.IsClosed, req.IsClosed)
                    .SetProperty(j => j.UpdatedAt, now)
                    .SetProperty(j => j.Revision, j => j.Revision + 1), ct);
        }, ct);
        if (changed == 0) throw await JarConflictAsync(owner, id, ct);
        await HintAsync(owner, "jars", requestId, ct);
        return (await query.FindJarAsync(owner, id, ct))!;
    }

    private static JarMoveDto MoveDto(JarTransaction t, string? accountName, decimal running)
        => new(t.Id, Money.Format(t.Amount), t.AccountId, accountName, t.Note, t.OccurredAt, t.OperationId is not null, Money.Format(running));

    /// <summary>
    /// Nạp (Kind = "deposit") / rút ("withdraw") hũ. Toàn bộ kiểm tra số dư + ghi chạy trong MỘT transaction giữ khoá ứng dụng jar:{chủ}
    /// (cùng khoá với /sync/push) → hai thao tác đồng thời (web / thiết bị) không cùng rút quá số dư.
    /// Gửi lại cùng Id + cùng nội dung → trả bản đã ghi (không ghi thêm); cùng Id khác nội dung → 409.
    /// </summary>
    public async Task<JarMoveResultDto> MoveAsync(Guid owner, Guid jarId, JarMoveRequest req, string? requestId, CancellationToken ct)
    {
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Thiếu mã thao tác" });
        var deposit = req.Kind switch
        {
            "deposit" => true,
            "withdraw" => false,
            _ => throw AppException.Validation(new { kind = "Chọn nạp hoặc rút" }),
        };
        var amount = ParseAmount(req.Amount, "amount", false);
        var signed = deposit ? amount : -amount;
        var note = CleanNote(req.Note);

        async Task<JarMoveResultDto?> Resend()
        {
            var e = await db.Set<JarTransaction>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(t => t.Id == req.Id, ct);
            if (e is null) return null;
            if (e.UserId == owner && e.DeletedAt is null && e.JarId == jarId && e.Amount == signed && e.AccountId == req.AccountId && e.OperationId is null)
            {
                var ledger = await query.JarLedgerAsync(owner, jarId, ct);
                return new JarMoveResultDto(ledger.Jar, ledger.Moves.First(m => m.Id == e.Id));
            }
            throw IdTaken("thao tác");
        }
        if (await Resend() is { } stored) return stored;

        JarTransaction? row = null;
        string? accountName = null;
        decimal running = 0;
        try
        {
            await RunInTransactionAsync(async () =>
            {
                if (db.IsRelationalDatabase) await db.AcquireAppLockAsync($"jar:{owner:N}", ct);
                var jar = await db.Set<SavingsJar>().AsNoTracking().Where(j => j.Id == jarId && j.UserId == owner)
                    .Select(j => new { j.CurrencyCode, j.IsClosed }).FirstOrDefaultAsync(ct) ?? throw AppException.NotFound("Không tìm thấy hũ tiết kiệm");
                CheckDecimals(amount, await DecimalsAsync(owner, jar.CurrencyCode, ct), jar.CurrencyCode, "amount");
                var acc = await db.Set<Account>().AsNoTracking().Where(a => a.Id == req.AccountId && a.UserId == owner)
                    .Select(a => new { a.Name, a.CurrencyCode, a.IsArchived }).FirstOrDefaultAsync(ct)
                    ?? throw AppException.Validation(new { accountId = "Chọn nguồn tiền" });
                if (acc.IsArchived) throw AppException.Validation(new { accountId = $"Nguồn tiền \"{acc.Name}\" đã lưu trữ" });
                if (!string.Equals(acc.CurrencyCode, jar.CurrencyCode, StringComparison.OrdinalIgnoreCase))
                    throw AppException.Validation(new { accountId = $"Nguồn tiền phải cùng tiền tệ với hũ ({jar.CurrencyCode})" });
                if (deposit && jar.IsClosed) throw new AppException("JAR_CLOSED", "Hũ đang lưu trữ — bỏ lưu trữ để nạp thêm", 422);
                var balance = await db.Set<JarTransaction>().Where(t => t.JarId == jarId && t.UserId == owner).SumAsync(t => (decimal?)t.Amount, ct) ?? 0;
                if (!deposit)
                {
                    if (balance <= 0) throw new AppException("JAR_INSUFFICIENT", balance < 0 ? "Hũ đang âm — chỉ có thể nạp thêm" : "Hũ đã hết tiền", 422);
                    if (amount > balance) throw new AppException("JAR_INSUFFICIENT", $"Vượt số dư — hũ chỉ còn {balance.ToString("#,0.####", CultureInfo.GetCultureInfo("vi-VN"))} {jar.CurrencyCode}", 422, new { balance = Money.Format(balance) });
                }
                row = new JarTransaction
                {
                    Id = req.Id, UserId = owner, JarId = jarId, AccountId = req.AccountId, Amount = signed, Note = note, OccurredAt = req.OccurredAt ?? clock.GetUtcNow(),
                };
                db.Set<JarTransaction>().Add(row);
                await db.SaveChangesAsync(ct);
                accountName = acc.Name;
                running = balance + signed;
            }, ct);
        }
        catch (DbUpdateException)
        {
            db.ChangeTracker.Clear();
            if (await Resend() is { } raced) return raced;
            throw;
        }
        await HintAsync(owner, "jars", requestId, ct);
        return new JarMoveResultDto((await query.FindJarAsync(owner, jarId, ct))!, MoveDto(row!, accountName, running));
    }
}
