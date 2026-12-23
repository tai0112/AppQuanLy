using System.Globalization;
using System.Text.Json;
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
/// Thêm / sửa / xoá mềm giao dịch thu – chi đơn giản từ web (chủ dữ liệu hoặc quản trị viên qua phiên truy cập).
/// - Chống ghi đè: so version (rowversion PhienBanDongBo) NGUYÊN TỬ trong lệnh UPDATE (WHERE version = đã đọc) → lệch trả 409 kèm bản mới.
/// - Mỗi lần ghi tăng Revision: thiết bị gửi bản cũ hơn qua /sync/push bị từ chối revision_conflict (xem SyncService), không ghi đè âm thầm.
/// - Kiểm tra tài khoản / danh mục cùng chủ, đúng loại; không sửa giao dịch gắn nghiệp vụ khác (hũ, chuyển khoản, định kỳ, nhà thuê…).
/// - Quản trị viên: ghi nhật ký (trước / sau, giới hạn trường, che ghi chú) trong CÙNG transaction với thay đổi.
/// - Sau commit gửi SyncHint cho chủ dữ liệu để app kéo thay đổi. Gửi thất bại chỉ ghi cảnh báo (kèm mã truy vết) — lệnh ghi đã commit vẫn
///   thành công, không chạy lại; app vẫn nhận thay đổi ở lượt /sync/pull kế tiếp.
/// </summary>
public sealed class TransactionWriteService(IAppDbContext db, TimeProvider clock, IRealtimeNotifier realtime, FinanceQueryService query,
    ILogger<TransactionWriteService>? logger = null)
{
    private readonly ILogger _log = (ILogger?)logger ?? NullLogger.Instance;

    private const int MaxNote = 2000;

    private static long ParseVersion(string? v)
        => long.TryParse(v, NumberStyles.None, CultureInfo.InvariantCulture, out var x) ? x
            : throw AppException.Validation(new { version = "Thiếu hoặc sai phiên bản bản ghi — tải lại rồi thử lại" });

    private static (TransactionType Type, decimal Amount, string? Note) ValidateFields(int type, string amount, string? note)
    {
        var errors = new Dictionary<string, string>();
        if (type is not (1 or 2)) errors["type"] = "Chỉ hỗ trợ khoản chi hoặc khoản thu";
        if (!Money.TryParse(amount, out var value) || value <= 0) errors["amount"] = "Số tiền phải lớn hơn 0";
        else if (value > Money.Max) errors["amount"] = "Số tiền quá lớn";
        else if (decimal.Round(value, 4) != value) errors["amount"] = "Tối đa 4 chữ số thập phân";
        var n = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        // P1: đếm ký tự hiển thị (grapheme) — cùng quy ước với app / web; trần = ContentLimits:TransactionNoteMaxChars (mặc định 2.000)
        if (n is { Length: > MaxNote } && ContentRules.Graphemes(n) > MaxNote) errors["note"] = $"Ghi chú tối đa {ContentRules.Fmt(MaxNote)} ký tự";
        if (errors.Count > 0) throw AppException.Validation(errors);
        return ((TransactionType)type, value, n);
    }

    /// <summary>Tài khoản + danh mục thuộc chủ dữ liệu, chưa xoá, đúng loại. Trả mã tiền tệ của tài khoản.</summary>
    private async Task<string> ValidateRefsAsync(Guid owner, TransactionType type, Guid accountId, Guid categoryId, Guid? keepAccountId, CancellationToken ct)
    {
        var acc = await db.Set<Account>().AsNoTracking().Where(a => a.Id == accountId && a.UserId == owner)
            .Select(a => new { a.CurrencyCode, a.IsArchived }).FirstOrDefaultAsync(ct);
        if (acc is null) throw AppException.Validation(new { accountId = "Nguồn tiền không tồn tại" });
        if (acc.IsArchived && accountId != keepAccountId) throw AppException.Validation(new { accountId = "Nguồn tiền đã lưu trữ" });
        var catType = await db.Set<Category>().AsNoTracking().Where(c => c.Id == categoryId && c.UserId == owner)
            .Select(c => (CategoryType?)c.Type).FirstOrDefaultAsync(ct);
        if (catType is null) throw AppException.Validation(new { categoryId = "Danh mục không tồn tại" });
        if ((byte)catType.Value != (byte)type) throw AppException.Validation(new { categoryId = "Danh mục không khớp loại thu / chi" });
        return acc.CurrencyCode;
    }

    private async Task EnsureEditableAsync(Guid owner, Transaction t, CancellationToken ct)
    {
        var reason = FinanceQueryService.LockReason(t) ?? (await query.LinkedAsync(owner, [t.Id], ct)).GetValueOrDefault(t.Id);
        if (reason is not null) throw new AppException("LOCKED", reason, 422);
    }

    private async Task<(Transaction T, long Version)> LoadAsync(Guid owner, Guid id, CancellationToken ct)
    {
        var row = await db.Set<Transaction>().AsNoTracking().Where(t => t.Id == id && t.UserId == owner)
            .Select(t => new { T = t, V = EF.Property<long>(t, SyncService.SyncVersionProperty) }).FirstOrDefaultAsync(ct);
        return row is null ? throw AppException.NotFound("Không tìm thấy giao dịch") : (row.T, row.V);
    }

    private async Task<AppException> ConflictAsync(Guid owner, Guid id, CancellationToken ct)
    {
        var current = await query.FindAsync(owner, id, ct);
        return new AppException(ErrorCodes.Conflict, current is null
            ? "Giao dịch đã bị xoá ở nơi khác"
            : "Giao dịch đã thay đổi ở nơi khác (ứng dụng / web). Xem bản mới nhất rồi sửa lại.", 409, new { current });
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

    /// <summary>
    /// Gợi ý đồng bộ SAU commit. Lỗi gửi (hub / backplane / kết nối) không làm hỏng kết quả ghi: chỉ ghi cảnh báo kèm mã truy vết.
    /// Huỷ request vẫn được tôn trọng (ném lại). Không thử gửi lại, không chạy lại lệnh ghi.
    /// </summary>
    private async Task HintAsync(Guid owner, WriteContext ctx, string action, CancellationToken ct)
    {
        try
        {
            await realtime.ToUsersAsync([owner], "SyncHint", new { reason = "transactions" }, ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            var trace = ctx.RequestId ?? System.Diagnostics.Activity.Current?.Id ?? Guid.NewGuid().ToString("N");
            _log.LogWarning(ex, "SyncHint sau {Action} thất bại (đã commit, không gửi lại). TraceId={TraceId}", action, trace);
        }
    }

    /// <summary>datetimeoffset (mặc định precision 7) lưu đến 100 ns = 1 tick → so theo instant UTC ở cùng độ chính xác.</summary>
    private static bool SameStoredInstant(DateTimeOffset a, DateTimeOffset b) => a.UtcTicks == b.UtcTicks;

    private static AppException IdTaken() => new(ErrorCodes.Conflict, "Mã giao dịch đã được dùng — tải lại trang rồi thử lại", 409);

    /// <summary>
    /// Gửi lại cùng Id: cùng chủ, chưa xoá và trùng toàn bộ trường nghiệp vụ (loại, số tiền, tài khoản, danh mục, thời điểm, ghi chú đã chuẩn hoá)
    /// → trả bản đã lưu; khác bất kỳ điều gì → 409, không ghi đè. null nếu Id chưa tồn tại.
    /// </summary>
    private async Task<TransactionDto?> ExistingForResendAsync(Guid owner, Guid id, TransactionType type, decimal amount, Guid accountId, Guid categoryId,
        DateTimeOffset occurredAt, string? note, CancellationToken ct)
    {
        var existing = await db.Set<Transaction>().IgnoreQueryFilters().AsNoTracking().Where(t => t.Id == id)
            .Select(t => new { t.UserId, t.Type, t.Amount, t.AccountId, t.CategoryId, t.OccurredAt, t.Note, t.DeletedAt }).FirstOrDefaultAsync(ct);
        if (existing is null) return null;
        if (existing.UserId == owner && existing.DeletedAt is null && existing.Type == type && existing.Amount == amount
            && existing.AccountId == accountId && existing.CategoryId == categoryId && SameStoredInstant(existing.OccurredAt, occurredAt)
            && string.Equals(existing.Note, note, StringComparison.Ordinal))
            return await query.GetAsync(owner, id, ct);
        throw IdTaken();
    }

    private static void RequireReason(WriteContext ctx)
    {
        if (ctx.IsAdmin && (ctx.Reason is null || ctx.Reason.Trim().Length < 5))
            throw AppException.Validation(new { reason = "Nhập lý do (tối thiểu 5 ký tự)" });
        if (ctx.Reason is { Length: > 500 }) throw AppException.Validation(new { reason = "Lý do tối đa 500 ký tự" });
    }

    /// <summary>Ảnh chụp giới hạn trường để ghi nhật ký (không có nội dung ghi chú).</summary>
    public static string Snapshot(TransactionType type, decimal amount, string currency, Guid accountId, Guid? categoryId, DateTimeOffset occurredAt, string? note, bool deleted = false, bool? noteChanged = null)
        => JsonSerializer.Serialize(new
        {
            type = (int)type, amount = Money.Format(amount), currency, accountId, categoryId, occurredAt,
            note = note is null ? null : $"(ẩn, {note.Length} ký tự)",
            noteChanged,
            deleted,
        });

    private void AddAudit(Guid owner, WriteContext ctx, string action, Guid targetId, string? before, string? after, string result = "ok")
    {
        if (!ctx.IsAdmin) return;
        db.Set<DataAccessAudit>().Add(new DataAccessAudit
        {
            Id = Guid.CreateVersion7(), ActorUserId = ctx.ActorId, OwnerUserId = owner, AccessId = ctx.AccessId, Action = action,
            TargetType = "transaction", TargetId = targetId, Reason = ctx.Reason?.Trim(), Result = result, BeforeJson = before, AfterJson = after,
            RequestId = ctx.RequestId,
        });
    }

    public async Task<TransactionDto> CreateAsync(Guid owner, CreateTransactionRequest req, WriteContext ctx, CancellationToken ct)
    {
        RequireReason(ctx);
        var (type, amount, note) = ValidateFields(req.Type, req.Amount, req.Note);
        var id = req.Id is { } given && given != Guid.Empty ? given : Guid.CreateVersion7();
        if (req.OccurredAt == default) throw AppException.Validation(new { occurredAt = "Bắt buộc" });

        // Gửi lại cùng Id (mất mạng / bấm 2 lần): trả bản đã có nếu cùng nội dung, không tạo giao dịch thứ hai.
        if (await ExistingForResendAsync(owner, id, type, amount, req.AccountId, req.CategoryId, req.OccurredAt, note, ct) is { } stored) return stored;

        var currency = await ValidateRefsAsync(owner, type, req.AccountId, req.CategoryId, null, ct);
        try
        {
            await RunInTransactionAsync(async () =>
            {
                db.Set<Transaction>().Add(new Transaction
                {
                    Id = id, UserId = owner, Type = type, Amount = amount, CurrencyCode = currency, AccountId = req.AccountId,
                    CategoryId = req.CategoryId, OccurredAt = req.OccurredAt, Note = note, Revision = 1,
                });
                AddAudit(owner, ctx, "create_transaction", id, null, Snapshot(type, amount, currency, req.AccountId, req.CategoryId, req.OccurredAt, note));
                await db.SaveChangesAsync(ct);
            }, ct);
        }
        catch (DbUpdateException)
        {
            // Hai request cùng Id chạy song song: khoá chính chặn bản thứ hai. Sau rollback đọc lại theo Id (không dựa chuỗi lỗi của driver):
            // đã có bản → xử lý như gửi lại; chưa có → lỗi thật, ném lại nguyên trạng.
            db.ChangeTracker.Clear();
            if (await ExistingForResendAsync(owner, id, type, amount, req.AccountId, req.CategoryId, req.OccurredAt, note, ct) is { } raced) return raced;
            throw;
        }
        await HintAsync(owner, ctx, "create", ct);
        return await query.GetAsync(owner, id, ct);
    }

    public async Task<TransactionDto> UpdateAsync(Guid owner, Guid id, UpdateTransactionRequest req, WriteContext ctx, CancellationToken ct)
    {
        RequireReason(ctx);
        var expected = ParseVersion(req.Version);
        var (type, amount, note) = ValidateFields(req.Type, req.Amount, req.Note);
        if (req.OccurredAt == default) throw AppException.Validation(new { occurredAt = "Bắt buộc" });

        var (cur, version) = await LoadAsync(owner, id, ct);
        if (version != expected) throw await ConflictAsync(owner, id, ct);
        await EnsureEditableAsync(owner, cur, ct);
        var currency = await ValidateRefsAsync(owner, type, req.AccountId, req.CategoryId, cur.AccountId, ct);

        var before = Snapshot(cur.Type, cur.Amount, cur.CurrencyCode, cur.AccountId, cur.CategoryId, cur.OccurredAt, cur.Note);
        var after = Snapshot(type, amount, currency, req.AccountId, req.CategoryId, req.OccurredAt, note, noteChanged: !string.Equals(cur.Note, note, StringComparison.Ordinal));
        var now = clock.GetUtcNow();
        var changed = 0;
        await RunInTransactionAsync(async () =>
        {
            // So version + chủ + chưa xoá trong CÙNG lệnh UPDATE → thiết bị / tab khác ghi chen giữa thì 0 dòng → 409.
            changed = await db.Set<Transaction>()
                .Where(t => t.Id == id && t.UserId == owner && EF.Property<long>(t, SyncService.SyncVersionProperty) == expected)
                .ExecuteUpdateAsync(s => s
                    .SetProperty(t => t.Type, type)
                    .SetProperty(t => t.Amount, amount)
                    .SetProperty(t => t.CurrencyCode, currency)
                    .SetProperty(t => t.AccountId, req.AccountId)
                    .SetProperty(t => t.CategoryId, req.CategoryId)
                    .SetProperty(t => t.OccurredAt, req.OccurredAt)
                    .SetProperty(t => t.Note, note)
                    .SetProperty(t => t.UpdatedAt, now)
                    .SetProperty(t => t.Revision, t => t.Revision + 1), ct);
            if (changed == 0) return;
            AddAudit(owner, ctx, "update_transaction", id, before, after);
            await db.SaveChangesAsync(ct);
        }, ct);
        if (changed == 0) throw await ConflictAsync(owner, id, ct);
        await HintAsync(owner, ctx, "update", ct);
        return await query.GetAsync(owner, id, ct);
    }

    public async Task DeleteAsync(Guid owner, Guid id, DeleteTransactionRequest req, WriteContext ctx, CancellationToken ct)
    {
        RequireReason(ctx);
        var expected = ParseVersion(req.Version);
        var (cur, version) = await LoadAsync(owner, id, ct);
        if (version != expected) throw await ConflictAsync(owner, id, ct);
        await EnsureEditableAsync(owner, cur, ct);
        var now = clock.GetUtcNow();
        var changed = 0;
        await RunInTransactionAsync(async () =>
        {
            changed = await db.Set<Transaction>()
                .Where(t => t.Id == id && t.UserId == owner && EF.Property<long>(t, SyncService.SyncVersionProperty) == expected)
                .ExecuteUpdateAsync(s => s
                    .SetProperty(t => t.DeletedAt, now)
                    .SetProperty(t => t.UpdatedAt, now)
                    .SetProperty(t => t.Revision, t => t.Revision + 1), ct);
            if (changed == 0) return;
            // Ảnh đính kèm xoá mềm theo giao dịch (như /sync/push); tệp mồ côi do quy trình dọn tệp hiện có xử lý.
            await db.Set<Attachment>().Where(a => a.UserId == owner && a.OwnerId == id && a.OwnerType == AttachmentOwnerType.Transaction)
                .ExecuteUpdateAsync(s => s.SetProperty(a => a.DeletedAt, now).SetProperty(a => a.UpdatedAt, now), ct);
            AddAudit(owner, ctx, "delete_transaction", id,
                Snapshot(cur.Type, cur.Amount, cur.CurrencyCode, cur.AccountId, cur.CategoryId, cur.OccurredAt, cur.Note),
                Snapshot(cur.Type, cur.Amount, cur.CurrencyCode, cur.AccountId, cur.CategoryId, cur.OccurredAt, cur.Note, deleted: true));
            await db.SaveChangesAsync(ct);
        }, ct);
        if (changed == 0) throw await ConflictAsync(owner, id, ct);
        await HintAsync(owner, ctx, "delete", ct);
    }
}
