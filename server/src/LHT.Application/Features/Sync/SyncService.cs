using System.Data;
using System.Reflection;
using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Permissions;
using LHT.Domain.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Sync;

/// <summary>
/// Đồng bộ offline-first cho dữ liệu cá nhân.
/// - Push: app gửi các bản ghi đã sửa (kể cả xoá mềm). Server upsert theo Id, ghi đè theo thứ tự đến (last-write-wins).
/// - Pull: app lấy mọi bản ghi có UpdatedAt &gt; mốc lần trước (gồm bản ghi đã xoá để app xoá theo).
/// Lịch trình được chia sẻ: người tham gia cũng pull được, người có quyền sửa cũng push được.
/// </summary>
public partial class SyncService(IAppDbContext db, TimeProvider clock, IRealtimeNotifier realtime, IFileStorage storage, IPermissionService? perms = null,
    Microsoft.Extensions.Options.IOptionsMonitor<ContentLimitOptions>? contentLimits = null,
    Microsoft.Extensions.Options.IOptionsMonitor<SyncLimitOptions>? syncLimits = null)
{
    private const decimal MaxDebtAmount = 999_999_999_999_999m;

    /// <summary>Danh sách bảng được đồng bộ, theo thứ tự phụ thuộc (bảng cha trước).</summary>
    public static readonly (string Name, Type Type, bool PullOnly)[] Entities =
    [
        ("appSettings", typeof(AppSettings), false),
        ("currencies", typeof(Currency), false),
        ("exchangeRates", typeof(ExchangeRate), false),
        ("accounts", typeof(Account), false),
        ("categories", typeof(Category), false),
        ("savingsJars", typeof(SavingsJar), false),
        ("plans", typeof(Plan), false),
        ("events", typeof(Event), false),
        ("eventParticipants", typeof(EventParticipant), true),
        ("eventPhotos", typeof(EventPhoto), false),
        ("eventItems", typeof(EventItem), false),
        ("recurringRules", typeof(RecurringRule), false),
        ("transactions", typeof(Transaction), false),
        ("jarTransactions", typeof(JarTransaction), false),
        ("debts", typeof(Debt), false),
        ("debtPayments", typeof(DebtPayment), false),
        ("netWorthItems", typeof(NetWorthItem), false),
        ("netWorthValuations", typeof(NetWorthValuation), false),
        ("netWorthSnapshots", typeof(NetWorthSnapshot), false),
        ("budgets", typeof(Budget), false),
        ("attachments", typeof(Attachment), false),
        ("electricityPriceTables", typeof(ElectricityPriceTable), false),
        ("electricityTiers", typeof(ElectricityTier), false),
        ("electricityMeters", typeof(ElectricityMeter), false),
        ("electricityBills", typeof(ElectricityBill), false),
        ("loveCounters", typeof(LoveCounter), false),
        ("cycleSettings", typeof(CycleSettings), false),
        ("cyclePeriods", typeof(CyclePeriod), false),
        ("cycleLogs", typeof(CycleLog), false),
        ("reminders", typeof(Reminder), false),
        // Nhà cho thuê (cha trước con)
        ("rentalProperties", typeof(RentalProperty), false),
        ("rentalFloors", typeof(RentalFloor), false),
        ("rentalTenants", typeof(RentalTenant), false),
        ("rentalMeters", typeof(RentalMeter), false),
        ("rentalReadings", typeof(RentalReading), false),
        ("rentalOccupancies", typeof(RentalOccupancy), false),
        ("rentalFeeTemplates", typeof(RentalFeeTemplate), false),
        ("rentalPeriods", typeof(RentalPeriod), false),
        ("rentalStatements", typeof(RentalStatement), false),
        ("rentalBills", typeof(RentalBill), false),
        ("rentalAllocations", typeof(RentalAllocation), false),
        // Map V2b — nơi quen + mẫu ghi nhanh (sau danh mục). App cũ không biết bảng này: không đẩy, bản kéo về bị bỏ qua.
        ("favoritePlaces", typeof(FavoritePlace), false),
        // Map V4 — chuyến đi (sau giao dịch: chỉ liên kết ID). App cũ không biết bảng này: không đẩy, bản kéo về bị bỏ qua.
        ("trips", typeof(Trip), false),
    ];

    private static readonly HashSet<string> NetWorthEntities = ["netWorthItems", "netWorthValuations", "netWorthSnapshots"];

    public static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private static readonly MethodInfo UpsertMethod = typeof(SyncService).GetMethod(nameof(UpsertAsync), BindingFlags.NonPublic | BindingFlags.Instance)!;
    private static readonly MethodInfo PullMethod = typeof(SyncService).GetMethod(nameof(PullEntityAsync), BindingFlags.NonPublic | BindingFlags.Instance)!;

    public async Task<SyncPushResponse> PushAsync(Guid me, SyncPushRequest req, CancellationToken ct)
    {
        // Tài khoản đã xoá (token cũ còn hạn) không được ghi lại dữ liệu
        if (!await db.Set<User>().AnyAsync(u => u.Id == me && !u.IsLocked, ct)) throw new AppException(ErrorCodes.Unauthorized, "Tài khoản không còn tồn tại hoặc đã bị khoá", 401);
        // P1: trần số bản ghi / lô (app gửi 200 / lô) — trước mọi truy vấn theo bản ghi
        ContentRules.MaxItems(req.Changes, SyncLimits.MaxChangesPerPush, "changes", "Số bản ghi mỗi lượt đồng bộ");
        var index = Entities.Select((e, i) => (e.Name, i)).ToDictionary(x => x.Name, x => x.i);
        var rejected = new List<SyncRejected>();
        var valid = new List<(SyncChange Change, Guid Id)>();
        var maxRecord = SyncLimits.MaxRecordBytes;

        foreach (var c in req.Changes)
        {
            var id = c.Data.ValueKind == JsonValueKind.Object && c.Data.TryGetProperty("id", out var idEl) && idEl.TryGetGuid(out var g) ? g : Guid.Empty;
            if (!index.TryGetValue(c.Entity ?? "", out var i) || Entities[i].PullOnly)
                rejected.Add(new(c.Entity ?? "", id, "unknown_entity"));
            else if (id == Guid.Empty)
                rejected.Add(new(c.Entity!, id, "missing_id"));
            else if (c.Data.GetRawText().Length > maxRecord)
                rejected.Add(new(c.Entity!, id, "too_large"));
            else valid.Add((c, id));
        }

        // Bảng cha trước; danh mục cấp 1 trước danh mục con.
        var ordered = valid.OrderBy(v => index[v.Change.Entity])
            .ThenBy(v => v.Change.Data.TryGetProperty("parentId", out var p) && p.ValueKind != JsonValueKind.Null ? 1 : 0)
            .ToList();

        var accepted = new List<Guid>();
        var sharedEvents = new HashSet<Guid>();
        var candidateFileIds = new HashSet<Guid>();
        var batchRejected = new List<SyncRejected>();

        // Ảnh chứng từ công nợ (loại 7 / 8 theo payload HOẶC theo liên kết đã lưu) cũng cần quyền Công nợ, kể cả lượt đẩy chỉ có ảnh.
        var storedDebtPhotos = await StoredDebtPhotoIdsAsync(ordered, ct);
        bool IsDebtItem((SyncChange Change, Guid Id) v) => v.Change.Entity is "debts" or "debtPayments"
            || (v.Change.Entity == "attachments" && (IsDebtPhotoPayload(v.Change) || storedDebtPhotos.Contains(v.Id)));
        var hasDebtChanges = ordered.Any(IsDebtItem);
        var canUseDebt = !hasDebtChanges || perms is null || await perms.HasAsync(me, Perm.CongNo, ct);
        if (!canUseDebt)
        {
            foreach (var item in ordered.Where(IsDebtItem).ToList())
            {
                rejected.Add(new(item.Change.Entity, item.Id, "forbidden"));
                ordered.Remove(item);
            }
            hasDebtChanges = false;
        }

        // Tài sản ròng: cần quyền riêng (app cũ / người bị thu quyền không ghi được bảng mới)
        if (perms is not null && ordered.Any(v => NetWorthEntities.Contains(v.Change.Entity)) && !await perms.HasAsync(me, Perm.TaiSanRong, ct))
        {
            foreach (var item in ordered.Where(v => NetWorthEntities.Contains(v.Change.Entity)).ToList())
            {
                rejected.Add(new(item.Change.Entity, item.Id, "forbidden"));
                ordered.Remove(item);
            }
        }

        // Nghiệp vụ tiền liên kết (chi từ hũ / hoàn tác): mọi bản ghi cùng operationId xử lý chung, tất cả hoặc không gì cả.
        var operations = ordered.Where(v => OperationKey(v.Change) is not null)
            .GroupBy(v => OperationKey(v.Change)!.Value)
            .Select(g => (Id: g.Key, Items: g.ToList()))
            .ToList();
        foreach (var op in operations)
            foreach (var item in op.Items) ordered.Remove(item);
        // Hũ (của mình) đang bị xoá trong lần đẩy này: lịch sử của nó được xoá theo dù nằm ở lô thường hay nhóm nghiệp vụ.
        var deletingIds = valid.Where(v => v.Change.Entity == "savingsJars" && v.Change.Data.TryGetProperty("deletedAt", out var dj) && dj.ValueKind != JsonValueKind.Null)
            .Select(v => v.Id).ToList();
        _deletingJars = deletingIds.Count == 0 ? [] : (await db.Set<SavingsJar>().IgnoreQueryFilters().Where(j => deletingIds.Contains(j.Id) && j.UserId == me).Select(j => j.Id).ToListAsync(ct)).ToHashSet();
        // Sổ hũ: khoá tuần tự theo người dùng để hai thiết bị không cùng rút / chi quá số dư hũ.
        var needsJarLock = operations.Count > 0 || ordered.Any(v => v.Change.Entity == "jarTransactions");
        // Nhà cho thuê: khoá tuần tự theo người dùng — xoá nhà / xoá kỳ kiểm tra phụ thuộc rồi lưu, không để thiết bị khác chen ghi giữa chừng.
        var needsRentalLock = ordered.Any(v => RentalEntityNames.Contains(v.Change.Entity));
        // P1 — khoá gắn tệp ↔ dọn tệp: lô có bảng tham chiếu tệp giữ khoá CHIA SẺ files:{me} tới khi commit; dọn tệp mồ côi / xoá thật
        // giữ khoá ĐỘC QUYỀN cùng tên khi kiểm tra tham chiếu + xoá dòng → không có lượt gắn nào chen giữa "kiểm tra" và "xoá".
        var needsFileLock = ordered.Any(v => FileRefEntities.Contains(v.Change.Entity)) || operations.Count > 0 && operations.Any(o => o.Items.Any(i => FileRefEntities.Contains(i.Change.Entity)));

        // Bản ghi được chấp nhận: xoá thanh toán / khoản nợ kéo theo ảnh công nợ; gỡ ảnh công nợ → file thành ứng viên dọn (sau commit).
        async Task AfterAcceptedAsync(SyncChange change, Guid id)
        {
            await CascadeDebtPhotosAsync(me, change, id, candidateFileIds, ct);
            if (change.Entity == "attachments" && (IsDebtPhotoPayload(change) || storedDebtPhotos.Contains(id)) && IsDeletePayload(change)
                && change.Data.TryGetProperty("fileId", out var dfEl) && dfEl.TryGetGuid(out var dfid))
                candidateFileIds.Add(dfid);
        }

        async Task ExecuteBatchAsync()
        {
            // Lượt 1: lưu cả lô. Nếu lỗi → lượt 2 lưu từng bản ghi để tách bản ghi lỗi.
            foreach (var (change, id) in ordered)
            {
                // Chỉ lệnh XOÁ mới làm tệp thành ứng viên dọn: bản ghi tạo / sửa bị từ chối không được kéo theo xoá ảnh vừa tải lên
                // (trước đây mọi thay đổi đính kèm đều thành ứng viên → ảnh của bản ghi bị từ chối có thể bị xoá trước khi gửi lại).
                if (change.Entity == "attachments" && !IsDebtPhotoPayload(change) && !storedDebtPhotos.Contains(id) && IsDeletePayload(change)
                    && change.Data.TryGetProperty("fileId", out var fidEl) && fidEl.TryGetGuid(out var fid))
                {
                    candidateFileIds.Add(fid);
                }
                else if (change.Entity == "eventPhotos" && IsDeletePayload(change) && change.Data.TryGetProperty("fileId", out var pidEl) && pidEl.TryGetGuid(out var pid))
                {
                    candidateFileIds.Add(pid);
                }
                else if (change.Entity == "transactions" && change.Data.TryGetProperty("deletedAt", out var dAt) && dAt.ValueKind != JsonValueKind.Null)
                {
                    var atts = await db.Set<Attachment>().Where(a => a.UserId == me && a.OwnerId == id && a.OwnerType == AttachmentOwnerType.Transaction && a.DeletedAt == null).ToListAsync(ct);
                    var now = clock.GetUtcNow();
                    foreach (var a in atts)
                    {
                        a.DeletedAt = now;
                        candidateFileIds.Add(a.FileId);
                    }
                }
                else if (change.Entity == "events" && change.Data.TryGetProperty("deletedAt", out var dAtEv) && dAtEv.ValueKind != JsonValueKind.Null)
                {
                    var photos = await db.Set<EventPhoto>().Where(p => p.EventId == id && p.DeletedAt == null).ToListAsync(ct);
                    var now = clock.GetUtcNow();
                    foreach (var p in photos)
                    {
                        p.DeletedAt = now;
                        candidateFileIds.Add(p.FileId);
                    }
                }

                var reason = await RunUpsert(me, change, sharedEvents, ct);
                if (reason is null)
                {
                    accepted.Add(id);
                    await AfterAcceptedAsync(change, id);
                }
                else batchRejected.Add(new(change.Entity, id, reason));
            }
            try
            {
                await db.SaveChangesAsync(ct);
            }
            catch (DbUpdateException)
            {
                db.ChangeTracker.Clear();
                accepted.Clear();
                batchRejected.Clear();
                foreach (var (change, id) in ordered)
                {
                    var reason = await RunUpsert(me, change, sharedEvents, ct);
                    if (reason is null)
                    {
                        try
                        {
                            await AfterAcceptedAsync(change, id);
                            await db.SaveChangesAsync(ct);
                            accepted.Add(id);
                        }
                        catch (DbUpdateException ex)
                        {
                            db.ChangeTracker.Clear();
                            var msg = ex.InnerException?.Message ?? ex.Message;
                            Console.WriteLine($"[Sync Rejected] Entity: {change.Entity}, Id: {id}, Error: {msg}");
                            reason = msg.Contains("duplicate key", StringComparison.OrdinalIgnoreCase) ? "conflict" : "invalid";
                        }
                    }
                    if (reason is not null) batchRejected.Add(new(change.Entity, id, reason));
                }
            }
        }

        if ((hasDebtChanges || needsJarLock || needsRentalLock || needsFileLock) && db.IsRelationalDatabase)
        {
            // Khoá tuần tự theo người dùng trong transaction SQL Server để chống 2 thiết bị đồng thời trả vượt dư nợ / rút quá hũ.
            var strategy = db.Database.CreateExecutionStrategy();
            await strategy.ExecuteAsync(async () =>
            {
                accepted.Clear();
                batchRejected.Clear();
                db.ChangeTracker.Clear();
                await using var tx = await db.Database.BeginTransactionAsync(ct);
                if (hasDebtChanges) await db.AcquireAppLockAsync($"debt:{me:N}", ct);
                if (needsJarLock) await db.AcquireAppLockAsync($"jar:{me:N}", ct);
                if (needsRentalLock) await db.AcquireAppLockAsync($"rental:{me:N}", ct);
                if (needsFileLock) await db.AcquireAppLockAsync(FileLockResource(me), shared: true, ct);
                await ExecuteBatchAsync();
                await tx.CommitAsync(ct);
            });
        }
        else
        {
            await ExecuteBatchAsync();
        }
        rejected.AddRange(batchRejected);

        foreach (var op in operations)
        {
            var (opAccepted, opRejected) = await ExecuteOperationAsync(me, op.Id, op.Items, index, sharedEvents, ct);
            accepted.AddRange(opAccepted);
            rejected.AddRange(opRejected);
        }

        // Dọn dẹp các tệp ảnh mồ côi (không còn bản ghi nào tham chiếu)
        if (candidateFileIds.Count > 0)
        {
            await CleanOrphanFilesAsync(me, candidateFileIds, ct);
        }

        // Báo cho những người cùng lịch trình chung để họ pull lại.
        if (sharedEvents.Count > 0)
        {
            var users = await db.Set<EventParticipant>().Where(p => sharedEvents.Contains(p.EventId) && p.Status != ParticipantStatus.Declined)
                .Select(p => p.ParticipantUserId)
                .Union(db.Set<Event>().IgnoreQueryFilters().Where(e => sharedEvents.Contains(e.Id)).Select(e => e.UserId))
                .ToListAsync(ct);
            await realtime.ToUsersAsync(users.Where(u => u != me), "SyncHint", new { reason = "events" }, ct);
        }

        return new SyncPushResponse(accepted, rejected, clock.GetUtcNow());
    }

    /// <summary>Thuộc tính ẩn rowversion trên mọi bảng đồng bộ (xem AppDbContext).</summary>
    public const string SyncVersionProperty = "SyncVersion";

    /// <summary>
    /// App cũ chỉ gửi since (mốc giờ máy chủ lượt trước). UpdatedAt được gán lúc SaveChanges, TRƯỚC commit → giao dịch commit muộn
    /// có thể mang UpdatedAt nhỏ hơn mốc đã trả. Lùi since một khoảng để app cũ vẫn kéo được phần lớn ca đó (trùng lặp vô hại:
    /// app bỏ qua bản ghi cùng nội dung / đang sửa dở). App mới dùng cursor rowversion — không cần.
    /// </summary>
    public static readonly TimeSpan LegacySinceOverlap = TimeSpan.FromSeconds(30);

    /// <summary>
    /// Mốc dưới cho app cũ chỉ gửi since: chuẩn hoá UTC rồi lùi <see cref="LegacySinceOverlap"/>, chặn tại DateTimeOffset.MinValue
    /// (since = MinValue / sát biên không còn ném ArgumentOutOfRangeException → 500, mà kéo như từ đầu).
    /// </summary>
    public static DateTimeOffset LegacySinceFloor(DateTimeOffset since)
    {
        var utc = since.ToUniversalTime();
        return utc.UtcTicks - DateTimeOffset.MinValue.UtcTicks <= LegacySinceOverlap.Ticks ? DateTimeOffset.MinValue : utc - LegacySinceOverlap;
    }

    private const string CursorPrefix = "rv1:";

    /// <summary>Cửa sổ pull: theo rowversion (After, Upper) / theo mốc giờ (Since, app cũ) / đầy đủ (cả hai null).</summary>
    private sealed record PullWindow(long? After, long? Upper, DateTimeOffset? Since);

    public static string? FormatCursor(long? value) => value is null ? null : CursorPrefix + value.Value.ToString(System.Globalization.CultureInfo.InvariantCulture);

    public static long? ParseCursor(string? cursor) =>
        cursor is not null && cursor.StartsWith(CursorPrefix, StringComparison.Ordinal) &&
        long.TryParse(cursor.AsSpan(CursorPrefix.Length), System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var v) && v >= 0
            ? v : null;

    /// <summary>
    /// MIN_ACTIVE_ROWVERSION(): rowversion nhỏ nhất còn có thể thuộc giao dịch CHƯA commit. Mọi bản ghi có rowversion nhỏ hơn
    /// đều đã commit → dùng làm cận trên của lượt pull và cursor kế tiếp (= giá trị − 1). Thứ tự commit được bảo đảm,
    /// không suy từ mốc giờ hay Id.
    /// </summary>
    private Task<long?> MinActiveRowVersionAsync(CancellationToken ct) => db.MinActiveRowVersionAsync(ct);

    /// <summary>
    /// Kéo thay đổi. Ưu tiên [cursor] (app mới) — chỉ trả thay đổi ĐÃ COMMIT trong (cursor, MIN_ACTIVE_ROWVERSION), kể cả ghi từ worker /
    /// SQL trực tiếp, xoá mềm. Không cursor + có [since] → chế độ app cũ (lùi <see cref="LegacySinceOverlap"/>). Không gì → đầy đủ.
    /// Cursor lớn hơn mốc hiện tại (CSDL khôi phục từ sao lưu…) → trả ảnh chụp đầy đủ, Reset = true.
    /// Lịch trình người dùng vừa được mời / chấp nhận trong cửa sổ → kèm toàn bộ dữ liệu lịch trình đó (bản ghi cũ hơn cursor).
    /// </summary>
    /// <param name="limit">
    /// P1 — kéo THEO TRANG (app mới gửi ?limit=): tối đa [limit] bản ghi (cộng các bản ghi của lịch trình vừa được cấp quyền) theo thứ tự
    /// commit; cursor trả về = rowversion của bản ghi cuối trang, HasMore = còn trang sau. Mất mạng / huỷ giữa chừng → app kéo lại từ
    /// cursor đã lưu của trang trước (không mất, không trùng ngoài trang đang dở). Không gửi limit (app cũ) hoặc chế độ since → như trước.
    /// </param>
    public async Task<SyncPullResponse> PullAsync(Guid me, DateTimeOffset? since, CancellationToken ct, string? cursor = null, int? limit = null)
    {
        db.SetCommandTimeout(TimeSpan.FromSeconds(SyncLimits.QueryTimeoutSeconds));
        var serverTime = clock.GetUtcNow();
        var upper = await MinActiveRowVersionAsync(ct);
        var after = ParseCursor(cursor);
        var reset = false;
        var hasMore = false;
        PullWindow window;
        if (after is not null && upper is not null)
        {
            if (after.Value < upper.Value) window = new(after, upper, null);
            else { window = new(null, null, null); reset = true; }
        }
        else if (since is not null) window = new(null, null, LegacySinceFloor(since.Value));
        else window = new(null, null, null);

        var canPullDebt = perms is null || await perms.HasAsync(me, Perm.CongNo, ct);
        var canPullNetWorth = perms is null || await perms.HasAsync(me, Perm.TaiSanRong, ct);
        _hideDebtPhotos = !canPullDebt;
        var types = Entities.Where(e => (canPullDebt || (e.Type != typeof(Debt) && e.Type != typeof(DebtPayment)))
                                        && (canPullNetWorth || !NetWorthEntities.Contains(e.Name))).ToList();

        // Theo trang: chỉ ở chế độ cursor / đầy đủ (cần rowversion). Đầy đủ = cursor 0.
        if (limit is { } want && want > 0 && window.Since is null && upper is not null)
        {
            var take = Math.Clamp(want, 100, SyncLimits.PullPageMax);
            var from = window.After ?? 0;
            var rvs = new List<long>();
            foreach (var (_, type, _) in types)
                rvs.AddRange(await (Task<List<long>>)PullRvMethod.MakeGenericMethod(type).Invoke(this, [me, from, upper.Value, take + 1, ct])!);
            rvs.Sort();
            var pageUpper = upper.Value;
            if (rvs.Count > take)
            {
                pageUpper = rvs[take - 1] + 1;
                hasMore = true;
            }
            window = new(from, pageUpper, null);
            upper = pageUpper;
        }

        var granted = await GrantedEventsAsync(me, window, ct);
        var result = new Dictionary<string, List<JsonElement>>();
        foreach (var (name, type, _) in types)
        {
            var task = (Task<List<JsonElement>>)PullMethod.MakeGenericMethod(type).Invoke(this, [me, window, granted, ct])!;
            var items = await task;
            if (items.Count > 0) result[name] = items;
        }
        return new SyncPullResponse(result, serverTime, FormatCursor(upper - 1), reset, hasMore);
    }

    private static readonly MethodInfo PullRvMethod = typeof(SyncService).GetMethod(nameof(PullRowVersionsAsync), BindingFlags.NonPublic | BindingFlags.Instance)!;

    /// <summary>Rowversion (tăng dần) của tối đa [take] bản ghi trong (after, upper) mà người dùng được kéo — để chọn mốc cắt trang.</summary>
    private Task<List<long>> PullRowVersionsAsync<T>(Guid me, long after, long upper, int take, CancellationToken ct) where T : BaseEntity
        => PullQuery<T>(me)
            .Where(x => EF.Property<long>(x, SyncVersionProperty) > after && EF.Property<long>(x, SyncVersionProperty) < upper)
            .OrderBy(x => EF.Property<long>(x, SyncVersionProperty))
            .Select(x => EF.Property<long>(x, SyncVersionProperty))
            .Take(take).ToListAsync(ct);

    /// <summary>Lịch trình người dùng vừa được thêm / chấp nhận tham gia trong cửa sổ pull (quyền truy cập mới).</summary>
    private async Task<HashSet<Guid>> GrantedEventsAsync(Guid me, PullWindow w, CancellationToken ct)
    {
        if (w.After is null && w.Since is null) return []; // kéo đầy đủ đã gồm mọi lịch trình
        var q = db.Set<EventParticipant>().IgnoreQueryFilters().AsNoTracking()
            .Where(p => p.ParticipantUserId == me && p.DeletedAt == null && p.Status != ParticipantStatus.Declined);
        q = w.After is { } a
            ? q.Where(p => EF.Property<long>(p, SyncVersionProperty) > a && EF.Property<long>(p, SyncVersionProperty) < w.Upper!.Value)
            : q.Where(p => p.UpdatedAt > w.Since!.Value);
        return [.. await q.Select(p => p.EventId).Distinct().ToListAsync(ct)];
    }

    private Task<string?> RunUpsert(Guid me, SyncChange change, HashSet<Guid> sharedEvents, CancellationToken ct)
    {
        var type = Entities.First(e => e.Name == change.Entity).Type;
        return (Task<string?>)UpsertMethod.MakeGenericMethod(type).Invoke(this, [me, change.Data, sharedEvents, ct])!;
    }

    // ---------------------------------------------------------------- Upsert

    private async Task<string?> UpsertAsync<T>(Guid me, JsonElement data, HashSet<Guid> sharedEvents, CancellationToken ct)
        where T : BaseEntity
    {
        T incoming;
        try { incoming = data.Deserialize<T>(Json)!; }
        catch (JsonException) { return "invalid"; }

        if (incoming is Transaction tx)
        {
            await ResolveTransactionReferencesAsync(me, tx, data, ct);
        }

        var existing = await db.Set<T>().IgnoreQueryFilters().FirstOrDefaultAsync(x => x.Id == incoming.Id, ct);

        // Kiểm tra quyền
        switch (incoming)
        {
            case Event inEvent:
                if (CheckEventLimits(inEvent, existing as Event, data) is { } evLimit) return evLimit;
                var importantErr = PrepareImportantFields(inEvent, existing as Event, data);
                if (importantErr is not null) return importantErr;
                if (existing is Event ev && ev.UserId != me)
                {
                    var canEdit = await db.Set<EventParticipant>().AnyAsync(p => p.EventId == ev.Id && p.ParticipantUserId == me
                        && p.Status == ParticipantStatus.Accepted && p.Role != MemberRole.Viewer, ct);
                    if (!canEdit) return "forbidden";
                    sharedEvents.Add(ev.Id);
                }
                else if (existing is Event own && await db.Set<EventParticipant>().AnyAsync(p => p.EventId == own.Id, ct))
                    sharedEvents.Add(own.Id);
                break;

            case EventPhoto photo:
                if (!await CanAccessEventAsync(me, photo.EventId, ct)) return "forbidden";
                if (existing is EventPhoto old && old.AddedByUserId != me &&
                    !await db.Set<Event>().AnyAsync(e => e.Id == old.EventId && e.UserId == me, ct)) return "forbidden";
                photo.AddedByUserId = existing is EventPhoto o2 ? o2.AddedByUserId : me;
                sharedEvents.Add(photo.EventId);
                break;

            case EventItem item:
                // Hoạt động trong lịch trình: chủ lịch trình và người đã tham gia đều thêm/sửa được.
                if (!await CanAccessEventAsync(me, item.EventId, ct)) return "forbidden";
                if (existing is EventItem oldItem && oldItem.EventId != item.EventId) return "forbidden";
                item.AddedByUserId = existing is EventItem o3 ? o3.AddedByUserId : me;
                // App cũ không biết lệch ngày kết thúc (không gửi trường) → giữ giá trị đang lưu, không làm mất hoạt động qua đêm.
                if (!data.TryGetProperty("endDayOffset", out _)) item.EndDayOffset = existing is EventItem o4 ? o4.EndDayOffset : 0;
                if (item.EndDayOffset is < 0 or > 7) return "invalid";
                sharedEvents.Add(item.EventId);
                break;

            case Debt debt:
                if (existing is Debt exDebt && exDebt.UserId != me) return "forbidden";
                var debtErr = await ValidateDebtAsync(me, debt, existing as Debt, ct);
                if (debtErr is not null) return debtErr;
                break;

            case DebtPayment payment:
                if (existing is DebtPayment exPay && exPay.UserId != me) return "forbidden";
                var payErr = await ValidateDebtPaymentAsync(me, payment, existing as DebtPayment, ct);
                if (payErr is not null) return payErr;
                break;

            case NetWorthItem nwItem:
                if (existing is NetWorthItem exItem && exItem.UserId != me) return "forbidden";
                // App cũ không biết các trường giá vốn → giữ nguyên giá trị đã lưu khi gói thiếu khoá.
                PreserveAbsent(nwItem, existing as NetWorthItem, data, GoldCostProps);
                var itemErr = await ValidateNetWorthItemAsync(nwItem, existing as NetWorthItem, ct) ?? ValidateGoldCost(nwItem, existing as NetWorthItem, data);
                if (itemErr is not null) return itemErr;
                break;

            case NetWorthValuation valuation:
                if (existing is NetWorthValuation exVal && exVal.UserId != me) return "forbidden";
                var valErr = await ValidateValuationAsync(me, valuation, existing as NetWorthValuation, ct);
                if (valErr is not null) return valErr;
                break;

            case NetWorthSnapshot snapshot:
                if (existing is NetWorthSnapshot exSnap && exSnap.UserId != me) return "forbidden";
                var snapErr = await ValidateSnapshotAsync(me, snapshot, existing as NetWorthSnapshot, ct);
                if (snapErr is not null) return snapErr;
                break;

            case Budget budget:
                if (existing is Budget exBudget && exBudget.UserId != me) return "forbidden";
                if (CheckPlanRevision(budget, existing as Budget, data) is { } budgetRev) return budgetRev;
                break;

            case SavingsJar jar:
                if (existing is SavingsJar exJar && exJar.UserId != me) return "forbidden";
                if (CheckPlanRevision(jar, existing as SavingsJar, data) is { } jarRev) return jarRev;
                var jarErr = await PrepareJarAsync(me, jar, existing as SavingsJar, data, ct);
                if (jarErr is not null) return jarErr;
                break;

            case JarTransaction jt:
                if (existing is JarTransaction exJt && exJt.UserId != me) return "forbidden";
                var jtErr = await PrepareJarTransactionAsync(me, jt, existing as JarTransaction, data, ct);
                if (jtErr is not null) return jtErr;
                break;

            case Transaction txn:
                if (existing is Transaction exTxn && exTxn.UserId != me) return "forbidden";
                if (CheckTransactionLimits(txn, existing as Transaction, data) is { } txLimit) return txLimit;
                var revErr = CheckTransactionRevision(txn, existing as Transaction, data);
                if (revErr is not null) return revErr;
                var txnErr = await PrepareTransactionLinkAsync(me, txn, existing as Transaction, data, ct);
                if (txnErr is not null) return txnErr;
                break;

            case RentalProperty or RentalFloor or RentalMeter or RentalReading or RentalTenant or RentalOccupancy
                or RentalFeeTemplate or RentalPeriod or RentalStatement or RentalBill or RentalAllocation:
                if (existing is OwnedEntity exRental && exRental.UserId != me) return "forbidden";
                var rentalErr = await ValidateRentalAsync(me, incoming, existing, ct);
                if (rentalErr is not null) return rentalErr;
                break;

            case Attachment att:
                if (existing is Attachment exAtt && exAtt.UserId != me) return "forbidden";
                if (IsDebtPhoto(att.OwnerType) || (existing is Attachment oldAtt && IsDebtPhoto(oldAtt.OwnerType)))
                {
                    var attErr = await ValidateDebtPhotoAsync(me, att, existing as Attachment, ct);
                    if (attErr == NoopReason) return null;
                    if (attErr is not null) return attErr;
                }
                break;

            case FavoritePlace place:
                if (existing is FavoritePlace exPlace && exPlace.UserId != me) return "forbidden";
                var placeErr = await PreparePlaceAsync(me, place, existing as FavoritePlace, data, ct);
                if (placeErr == NoopReason) return null;
                if (placeErr is not null) return placeErr;
                break;

            case Trip trip:
                if (existing is Trip exTrip && exTrip.UserId != me) return "forbidden";
                var tripErr = PrepareTrip(trip, existing as Trip, data);
                if (tripErr == NoopReason) return null;
                if (tripErr is not null) return tripErr;
                break;

            case OwnedEntity:
                if (existing is OwnedEntity ex && ex.UserId != me) return "forbidden";
                break;
        }

        if (existing is null)
        {
            if (incoming is OwnedEntity owned) owned.UserId = me;
            db.Set<T>().Add(incoming);
        }
        else
        {
            var owner = (existing as OwnedEntity)?.UserId;
            var created = existing.CreatedAt;
            db.Entry(existing).CurrentValues.SetValues(incoming);
            if (existing is OwnedEntity o && owner is not null) o.UserId = owner.Value;
            existing.CreatedAt = created;
            db.Entry(existing).State = EntityState.Modified;
        }
        return null;
    }

    // ---------------------------------------------------------------- Pull

    /// <summary>Bản ghi loại T người dùng được kéo (chủ sở hữu / lịch trình được chia sẻ; ẩn ảnh công nợ khi không có quyền).</summary>
    private IQueryable<T> PullQuery<T>(Guid me) where T : BaseEntity
    {
        var set = db.Set<T>().IgnoreQueryFilters().AsNoTracking();
        var accessibleEvents = db.Set<Event>().IgnoreQueryFilters().Where(e => e.UserId == me).Select(e => e.Id)
            .Union(db.Set<EventParticipant>().Where(p => p.ParticipantUserId == me && p.Status != ParticipantStatus.Declined).Select(p => p.EventId));

        IQueryable<T> q = typeof(T) switch
        {
            var t when t == typeof(Event) => set.Where(x => accessibleEvents.Contains(x.Id)),
            var t when t == typeof(EventPhoto) => (IQueryable<T>)db.Set<EventPhoto>().IgnoreQueryFilters().AsNoTracking()
                .Where(p => accessibleEvents.Contains(p.EventId)),
            var t when t == typeof(EventItem) => (IQueryable<T>)db.Set<EventItem>().IgnoreQueryFilters().AsNoTracking()
                .Where(p => accessibleEvents.Contains(p.EventId)),
            var t when t == typeof(EventParticipant) => (IQueryable<T>)db.Set<EventParticipant>().IgnoreQueryFilters().AsNoTracking()
                .Where(p => accessibleEvents.Contains(p.EventId)),
            _ => set.Where(OwnedBy<T>(me)),
        };
        // Không có quyền Công nợ → không kéo ảnh chứng từ công nợ (kể cả dấu xoá).
        if (_hideDebtPhotos && typeof(T) == typeof(Attachment))
            q = (IQueryable<T>)((IQueryable<Attachment>)q).Where(a => a.OwnerType != AttachmentOwnerType.Debt && a.OwnerType != AttachmentOwnerType.DebtPayment);
        return q;
    }

    private async Task<List<JsonElement>> PullEntityAsync<T>(Guid me, PullWindow w, HashSet<Guid> granted, CancellationToken ct) where T : BaseEntity
    {
        var q = PullQuery<T>(me);

        List<T> list;
        if (w.After is { } after)
        {
            var upper = w.Upper!.Value;
            list = await q.Where(x => EF.Property<long>(x, SyncVersionProperty) > after && EF.Property<long>(x, SyncVersionProperty) < upper)
                .OrderBy(x => EF.Property<long>(x, SyncVersionProperty)).ToListAsync(ct);
        }
        else if (w.Since is { } since) list = await q.Where(x => x.UpdatedAt > since).OrderBy(x => x.UpdatedAt).ToListAsync(ct);
        else list = await q.ToListAsync(ct);

        // Quyền xem lịch trình mới cấp: dữ liệu cũ của lịch trình đó không nằm trong cửa sổ → kéo kèm toàn bộ
        if (granted.Count > 0 && (w.After is not null || w.Since is not null))
        {
            var extra = typeof(T) switch
            {
                var t when t == typeof(Event) => await q.Where(x => granted.Contains(x.Id)).ToListAsync(ct),
                var t when t == typeof(EventPhoto) => (await ((IQueryable<EventPhoto>)q).Where(x => granted.Contains(x.EventId)).ToListAsync(ct)).Cast<T>().ToList(),
                var t when t == typeof(EventItem) => (await ((IQueryable<EventItem>)q).Where(x => granted.Contains(x.EventId)).ToListAsync(ct)).Cast<T>().ToList(),
                var t when t == typeof(EventParticipant) => (await ((IQueryable<EventParticipant>)q).Where(x => granted.Contains(x.EventId)).ToListAsync(ct)).Cast<T>().ToList(),
                _ => [],
            };
            if (extra.Count > 0)
            {
                var seen = list.Select(x => x.Id).ToHashSet();
                list.AddRange(extra.Where(x => seen.Add(x.Id)));
            }
        }
        return list.Select(x => JsonSerializer.SerializeToElement(x, Json)).ToList();
    }

    /// <summary>Biểu thức x =&gt; x.UserId == me cho kiểu T bất kỳ kế thừa OwnedEntity.</summary>
    private static System.Linq.Expressions.Expression<Func<T, bool>> OwnedBy<T>(Guid me)
    {
        var x = System.Linq.Expressions.Expression.Parameter(typeof(T), "x");
        var body = System.Linq.Expressions.Expression.Equal(
            System.Linq.Expressions.Expression.Property(x, nameof(OwnedEntity.UserId)),
            System.Linq.Expressions.Expression.Constant(me));
        return System.Linq.Expressions.Expression.Lambda<Func<T, bool>>(body, x);
    }

    /// Có quyền với lịch trình: là chủ (kể cả lịch trình MỚI nằm cùng lô đồng bộ, chưa lưu DB) hoặc người tham gia đã đồng ý.
    /// Lưu ý: app tạo lịch trình + hoạt động/ảnh lúc offline sẽ gửi chung một lô → phải xét cả bản ghi đang chờ lưu.
    private async Task<bool> CanAccessEventAsync(Guid me, Guid eventId, CancellationToken ct)
        => db.Set<Event>().Local.Any(e => e.Id == eventId && e.UserId == me)
           || await db.Set<Event>().AnyAsync(e => e.Id == eventId && e.UserId == me, ct)
           || await db.Set<EventParticipant>().AnyAsync(p => p.EventId == eventId && p.ParticipantUserId == me && p.Status == ParticipantStatus.Accepted, ct);

    /// <summary>
    /// Tự động tìm và ánh xạ lại Danh mục / Tài khoản khi ID không tồn tại trên DB.
    /// Tìm theo tên danh mục (nếu có), hoặc theo ghi chú, hoặc tự tạo mới theo đúng ID/Tên từ client.
    /// </summary>
    private async Task ResolveTransactionReferencesAsync(Guid me, Transaction tx, JsonElement data, CancellationToken ct)
    {
        var categoryName = tx.CategoryName
            ?? (data.TryGetProperty("categoryName", out var cn) && cn.ValueKind == JsonValueKind.String ? cn.GetString() : null);
        var accountName = tx.AccountName
            ?? (data.TryGetProperty("accountName", out var an) && an.ValueKind == JsonValueKind.String ? an.GetString() : null);

        // 1. Ánh xạ Danh mục (CategoryId)
        if (tx.CategoryId.HasValue && tx.CategoryId.Value != Guid.Empty)
        {
            var catExists = db.Set<Category>().Local.Any(c => c.Id == tx.CategoryId.Value && c.UserId == me)
                || await db.Set<Category>().AnyAsync(c => c.Id == tx.CategoryId.Value && c.UserId == me, ct);
            if (!catExists)
            {
                Category? matched = null;
                var targetCatType = (CategoryType)tx.Type;

                // 1.1 Tìm theo tên danh mục (cùng loại chi/thu)
                if (!string.IsNullOrWhiteSpace(categoryName))
                {
                    var nameTrim = categoryName.Trim();
                    matched = db.Set<Category>().Local
                        .FirstOrDefault(c => c.UserId == me && c.Type == targetCatType && c.Name.Equals(nameTrim, StringComparison.OrdinalIgnoreCase))
                        ?? await db.Set<Category>()
                            .FirstOrDefaultAsync(c => c.UserId == me && c.Type == targetCatType && c.Name.ToLower() == nameTrim.ToLower(), ct)
                        ?? db.Set<Category>().Local
                            .FirstOrDefault(c => c.UserId == me && c.Name.Equals(nameTrim, StringComparison.OrdinalIgnoreCase))
                        ?? await db.Set<Category>()
                            .FirstOrDefaultAsync(c => c.UserId == me && c.Name.ToLower() == nameTrim.ToLower(), ct);
                }

                // 1.2 Tìm theo ghi chú nếu ghi chú có nhắc đến tên danh mục
                if (matched == null && !string.IsNullOrWhiteSpace(tx.Note))
                {
                    var noteTrim = tx.Note.Trim().ToLower();
                    matched = db.Set<Category>().Local
                        .FirstOrDefault(c => c.UserId == me && c.Type == targetCatType && (c.Name.ToLower() == noteTrim || noteTrim.Contains(c.Name.ToLower())))
                        ?? await db.Set<Category>()
                            .FirstOrDefaultAsync(c => c.UserId == me && c.Type == targetCatType && (c.Name.ToLower() == noteTrim || noteTrim.Contains(c.Name.ToLower())), ct);
                }

                if (matched != null)
                {
                    tx.CategoryId = matched.Id;
                }
                else if (!string.IsNullOrWhiteSpace(categoryName))
                {
                    // Tự động tạo danh mục theo tên và giữ đúng CategoryId của client
                    var icon = data.TryGetProperty("categoryIcon", out var icEl) && icEl.ValueKind == JsonValueKind.String ? icEl.GetString() : (tx.Type == TransactionType.Income ? "payments" : "restaurant");
                    var color = data.TryGetProperty("categoryColor", out var colEl) && colEl.ValueKind == JsonValueKind.String ? colEl.GetString() : (tx.Type == TransactionType.Income ? "#30A46C" : "#F76B15");
                    var newCat = new Category
                    {
                        Id = tx.CategoryId.Value,
                        UserId = me,
                        Name = categoryName.Trim(),
                        Type = targetCatType,
                        Icon = icon,
                        Color = color,
                        CreatedAt = clock.GetUtcNow(),
                        UpdatedAt = clock.GetUtcNow()
                    };
                    db.Set<Category>().Add(newCat);
                    tx.CategoryId = newCat.Id;
                }
                else
                {
                    // Fallback về danh mục "Khác" hoặc danh mục đầu tiên cùng loại
                    var fallback = db.Set<Category>().Local
                        .FirstOrDefault(c => c.UserId == me && c.Type == targetCatType && c.Name == "Khác")
                        ?? await db.Set<Category>()
                            .Where(c => c.UserId == me && c.Type == targetCatType && c.Name == "Khác")
                            .FirstOrDefaultAsync(ct)
                        ?? db.Set<Category>().Local
                            .Where(c => c.UserId == me && c.Type == targetCatType && c.ParentId == null)
                            .OrderBy(c => c.SortOrder)
                            .FirstOrDefault()
                        ?? await db.Set<Category>()
                            .Where(c => c.UserId == me && c.Type == targetCatType && c.ParentId == null)
                            .OrderBy(c => c.SortOrder)
                            .FirstOrDefaultAsync(ct);
                    tx.CategoryId = fallback?.Id;
                }
            }
        }
        else if (tx.Type != TransactionType.Transfer)
        {
            // Giao dịch thu/chi chưa có CategoryId, thử tìm theo tên nếu có
            if (!string.IsNullOrWhiteSpace(categoryName))
            {
                var targetCatType = (CategoryType)tx.Type;
                var matched = db.Set<Category>().Local
                    .FirstOrDefault(c => c.UserId == me && c.Type == targetCatType && c.Name.Equals(categoryName.Trim(), StringComparison.OrdinalIgnoreCase))
                    ?? await db.Set<Category>()
                        .FirstOrDefaultAsync(c => c.UserId == me && c.Type == targetCatType && c.Name.ToLower() == categoryName.Trim().ToLower(), ct);
                if (matched != null) tx.CategoryId = matched.Id;
            }
        }

        // 2. Ánh xạ Tài khoản nguồn (AccountId)
        if (tx.AccountId != Guid.Empty)
        {
            var accExists = db.Set<Account>().Local.Any(a => a.Id == tx.AccountId && a.UserId == me)
                || await db.Set<Account>().AnyAsync(a => a.Id == tx.AccountId && a.UserId == me, ct);
            if (!accExists)
            {
                Account? matchedAcc = null;
                if (!string.IsNullOrWhiteSpace(accountName))
                {
                    var accTrim = accountName.Trim();
                    matchedAcc = db.Set<Account>().Local
                        .FirstOrDefault(a => a.UserId == me && a.Name.Equals(accTrim, StringComparison.OrdinalIgnoreCase))
                        ?? await db.Set<Account>()
                            .FirstOrDefaultAsync(a => a.UserId == me && a.Name.ToLower() == accTrim.ToLower(), ct);
                }

                if (matchedAcc != null)
                {
                    tx.AccountId = matchedAcc.Id;
                }
                else if (!string.IsNullOrWhiteSpace(accountName))
                {
                    var newAcc = new Account
                    {
                        Id = tx.AccountId,
                        UserId = me,
                        Name = accountName.Trim(),
                        CurrencyCode = string.IsNullOrEmpty(tx.CurrencyCode) ? "VND" : tx.CurrencyCode,
                        Type = AccountType.Cash,
                        Color = "#30A46C",
                        Icon = "payments",
                        CreatedAt = clock.GetUtcNow(),
                        UpdatedAt = clock.GetUtcNow()
                    };
                    db.Set<Account>().Add(newAcc);
                    tx.AccountId = newAcc.Id;
                }
                else
                {
                    // Fallback về tài khoản mặc định/đầu tiên của user
                    var fallbackAcc = db.Set<Account>().Local
                        .Where(a => a.UserId == me)
                        .OrderBy(a => a.SortOrder)
                        .FirstOrDefault()
                        ?? await db.Set<Account>()
                            .Where(a => a.UserId == me)
                            .OrderBy(a => a.SortOrder)
                            .FirstOrDefaultAsync(ct);
                    if (fallbackAcc != null)
                    {
                        tx.AccountId = fallbackAcc.Id;
                        if (string.IsNullOrEmpty(tx.CurrencyCode)) tx.CurrencyCode = fallbackAcc.CurrencyCode;
                    }
                }
            }
        }

        // 3. Ánh xạ Tài khoản nhận (ToAccountId)
        if (tx.ToAccountId.HasValue && tx.ToAccountId.Value != Guid.Empty)
        {
            var toAccExists = db.Set<Account>().Local.Any(a => a.Id == tx.ToAccountId.Value && a.UserId == me)
                || await db.Set<Account>().AnyAsync(a => a.Id == tx.ToAccountId.Value && a.UserId == me, ct);
            if (!toAccExists)
            {
                var toAccountName = data.TryGetProperty("toAccountName", out var tan) && tan.ValueKind == JsonValueKind.String ? tan.GetString() : null;
                Account? matchedToAcc = null;
                if (!string.IsNullOrWhiteSpace(toAccountName))
                {
                    var toTrim = toAccountName.Trim();
                    matchedToAcc = db.Set<Account>().Local
                        .FirstOrDefault(a => a.UserId == me && a.Name.Equals(toTrim, StringComparison.OrdinalIgnoreCase))
                        ?? await db.Set<Account>()
                            .FirstOrDefaultAsync(a => a.UserId == me && a.Name.ToLower() == toTrim.ToLower(), ct);
                }

                if (matchedToAcc != null)
                {
                    tx.ToAccountId = matchedToAcc.Id;
                }
                else
                {
                    tx.ToAccountId = null;
                    tx.ToAmount = null;
                }
            }
        }
    }

    /// <summary>
    /// Dọn dẹp các tệp ảnh mồ côi (không còn bất kỳ entity nào tham chiếu) khỏi ổ đĩa và CSDL.
    /// </summary>
    /// <summary>Khoá gắn tệp ↔ dọn tệp theo CHỦ tệp (tệp chỉ được gắn / dọn bởi chính chủ).</summary>
    public static string FileLockResource(Guid owner) => $"files:{owner:N}";

    /// <summary>Bảng đồng bộ có cột tham chiếu tệp (xem FileReferences).</summary>
    private static readonly HashSet<string> FileRefEntities =
        ["attachments", "eventPhotos", "events", "savingsJars", "plans", "loveCounters", "rentalReadings", "rentalBills"];

    private async Task CleanOrphanFilesAsync(Guid me, IEnumerable<Guid> fileIds, CancellationToken ct)
    {
        foreach (var fid in fileIds)
        {
            if (fid == Guid.Empty) continue;
            string? path = null, thumb = null;
            long size = 0;
            try
            {
                // Kiểm tra tham chiếu + xoá dòng dưới khoá ĐỘC QUYỀN files:{me}: lượt đồng bộ đang gắn tệp (khoá chia sẻ) phải commit xong trước.
                await InExclusiveFileLockAsync(me, async () =>
                {
                    // Còn tham chiếu nào (danh mục chung, gồm cả nhà trọ, tin nhắn ảnh, giữ chỗ upload) → giữ tệp
                    if (await LHT.Application.Features.Files.FileReferences.IsReferencedAsync(db, fid, ct)) return;
                    // Chỉ file của chính người đẩy (payload có thể mang fileId của người khác).
                    var storedFile = await db.Set<StoredFile>().FirstOrDefaultAsync(f => f.Id == fid && f.UserId == me, ct);
                    if (storedFile is null) return;
                    // Ghi CSDL trước, xoá file vật lý sau: lỗi ghi thì file còn nguyên (không có dòng trỏ tới file đã mất).
                    // Liên kết đã xoá mềm (dấu xoá để máy khác đồng bộ) vẫn trỏ khoá ngoại tới file → chỉ đánh dấu xoá mềm dòng file.
                    var tombstones = await LHT.Application.Features.Files.FileReferences.HasTombstonesAsync(db, fid, ct);
                    if (tombstones) storedFile.DeletedAt = clock.GetUtcNow();
                    else db.Set<StoredFile>().Remove(storedFile);
                    await db.SaveChangesAsync(ct);
                    (path, thumb, size) = (storedFile.Path, storedFile.ThumbPath, storedFile.Size);
                }, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                db.ChangeTracker.Clear();
                Console.WriteLine($"[Orphan Cleanup Error] FileId: {fid}: {ex.GetType().Name}");
                continue;
            }
            if (path is not null)
            {
                {
                    try
                    {
                        await storage.DeleteAsync(path, ct);
                        if (!string.IsNullOrEmpty(thumb)) await storage.DeleteAsync(thumb, ct);
                        // Byte đã thu hồi thật → hoàn dung lượng "đã lưu" (không hoàn hạn mức ngày). Lỗi ở đây: đối soát tính lại sau.
                        await LHT.Application.Features.Files.Uploads.StorageQuotaService.RefundStoredAsync(db, me, size, ct);
                        Console.WriteLine($"[Orphan Cleaned] FileId: {fid}");
                    }
                    catch (Exception ex)
                    {
                        Console.WriteLine($"[Orphan Cleanup Error] FileId: {fid}: {ex.GetType().Name}");
                    }
                }
            }
        }
    }

    private async Task InExclusiveFileLockAsync(Guid owner, Func<Task> body, CancellationToken ct)
    {
        if (!db.IsRelationalDatabase || db.Database.CurrentTransaction is not null)
        {
            await body();
            return;
        }
        var strategy = db.Database.CreateExecutionStrategy();
        await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.AcquireAppLockAsync(FileLockResource(owner), shared: false, ct);
            await body();
            await tx.CommitAsync(ct);
        });
    }

    // ---------------------------------------------------------------- Công nợ (Validation & Toàn vẹn)

    private async Task<Account?> FindAccountAsync(Guid accountId, CancellationToken ct)
        => db.Set<Account>().Local.FirstOrDefault(a => a.Id == accountId)
           ?? await db.Set<Account>().IgnoreQueryFilters().FirstOrDefaultAsync(a => a.Id == accountId, ct);

    private async Task<Debt?> FindDebtAsync(Guid debtId, CancellationToken ct)
        => db.Set<Debt>().Local.FirstOrDefault(d => d.Id == debtId)
           ?? await db.Set<Debt>().IgnoreQueryFilters().FirstOrDefaultAsync(d => d.Id == debtId, ct);

    /// <summary>Tổng tiền đã thanh toán còn hiệu lực của khoản nợ (loại trừ [excludePaymentId], gộp cả bản ghi đang staged trong Local).</summary>
    private async Task<decimal> SumOtherActivePaymentsAsync(Guid debtId, Guid? excludePaymentId, CancellationToken ct)
    {
        var dbPayments = await db.Set<DebtPayment>()
            .IgnoreQueryFilters()
            .AsNoTracking()
            .Where(p => p.DebtId == debtId && p.Id != excludePaymentId)
            .Select(p => new { p.Id, p.Amount, p.DeletedAt })
            .ToListAsync(ct);

        var map = new Dictionary<Guid, decimal>();
        foreach (var p in dbPayments)
        {
            if (p.DeletedAt is null) map[p.Id] = p.Amount;
        }
        foreach (var lp in db.Set<DebtPayment>().Local.Where(p => p.DebtId == debtId && p.Id != excludePaymentId))
        {
            if (lp.DeletedAt is null) map[lp.Id] = lp.Amount;
            else map.Remove(lp.Id);
        }
        return map.Values.Sum();
    }

    private async Task<string?> ValidateDebtAsync(Guid me, Debt d, Debt? existing, CancellationToken ct)
    {
        d.Person = d.Person?.Trim() ?? "";
        d.CurrencyCode = d.CurrencyCode?.Trim().ToUpperInvariant() ?? "";

        if (d.DeletedAt is not null)
        {
            // Xoá mềm khoản nợ → xoá mềm toàn bộ thanh toán con còn hiệu lực để không bao giờ còn payment mồ côi.
            if (existing is not null)
            {
                var now = clock.GetUtcNow();
                var childPayments = await db.Set<DebtPayment>().Where(p => p.DebtId == d.Id && p.DeletedAt == null).ToListAsync(ct);
                foreach (var cp in childPayments)
                {
                    cp.DeletedAt = now;
                    cp.UpdatedAt = now;
                }
            }
            return null;
        }

        if (d.Kind is not (1 or 2)) return "invalid";
        if (string.IsNullOrWhiteSpace(d.Person) || d.Person.Length > 200) return "invalid";
        if (string.IsNullOrWhiteSpace(d.CurrencyCode) || d.CurrencyCode.Length > 10) return "invalid";
        if (d.Amount <= 0 || d.Amount > MaxDebtAmount) return "invalid";
        if (d.DueDate.HasValue && d.DueDate.Value < DateOnly.FromDateTime(d.OccurredAt.DateTime)) return "invalid_due_date";

        if (d.AccountId.HasValue)
        {
            var acc = await FindAccountAsync(d.AccountId.Value, ct);
            if (acc is null || acc.UserId != me) return "forbidden";
            if (!string.Equals(acc.CurrencyCode, d.CurrencyCode, StringComparison.OrdinalIgnoreCase)) return "currency_mismatch";
        }

        if (existing is not null)
        {
            var activePaid = await SumOtherActivePaymentsAsync(d.Id, null, ct);
            if (activePaid > 0)
            {
                // Khóa các trường tài chính cốt lõi sau khi đã có thanh toán để bảo toàn sổ tiền.
                if (existing.Kind != d.Kind
                    || !string.Equals(existing.CurrencyCode, d.CurrencyCode, StringComparison.OrdinalIgnoreCase)
                    || existing.AccountId != d.AccountId)
                    return "locked_has_payments";

                if (d.Amount < activePaid) return "amount_below_paid";
            }
        }

        return null;
    }

    private async Task<string?> ValidateDebtPaymentAsync(Guid me, DebtPayment p, DebtPayment? existing, CancellationToken ct)
    {
        if (existing is not null && existing.DebtId != p.DebtId) return "forbidden";

        var debt = await FindDebtAsync(p.DebtId, ct);
        if (debt is null || debt.UserId != me) return "forbidden";

        // Xoá mềm thanh toán luôn hợp lệ (nếu thuộc chủ sở hữu).
        if (p.DeletedAt is not null) return null;

        if (debt.DeletedAt is not null) return "debt_deleted";
        if (p.Amount <= 0 || p.Amount > MaxDebtAmount) return "invalid";
        if (DateOnly.FromDateTime(p.OccurredAt.DateTime) < DateOnly.FromDateTime(debt.OccurredAt.DateTime)) return "invalid_date";

        if (p.AccountId.HasValue)
        {
            var acc = await FindAccountAsync(p.AccountId.Value, ct);
            if (acc is null || acc.UserId != me) return "forbidden";
            if (!string.Equals(acc.CurrencyCode, debt.CurrencyCode, StringComparison.OrdinalIgnoreCase)) return "currency_mismatch";
        }

        var otherPaid = await SumOtherActivePaymentsAsync(p.DebtId, p.Id, ct);
        if (otherPaid + p.Amount > debt.Amount) return "overpayment";

        return null;
    }

    // ---------------------------------------------------------------- Tài sản ròng (Validation)

    private static readonly byte[] AssetGroups = [1, 2, 3, 4, 5, 9];
    private static readonly byte[] LiabilityGroups = [11, 12, 19];

    /// <summary>Hôm nay theo giờ Việt Nam (+1 ngày bù múi giờ máy khác).</summary>
    private DateOnly LatestAllowedDate() => DateOnly.FromDateTime(clock.GetUtcNow().ToOffset(TimeSpan.FromHours(7)).DateTime).AddDays(1);

    private async Task<NetWorthItem?> FindNetWorthItemAsync(Guid id, CancellationToken ct)
        => db.Set<NetWorthItem>().Local.FirstOrDefault(i => i.Id == id)
           ?? await db.Set<NetWorthItem>().IgnoreQueryFilters().FirstOrDefaultAsync(i => i.Id == id, ct);

    private async Task<string?> ValidateNetWorthItemAsync(NetWorthItem it, NetWorthItem? existing, CancellationToken ct)
    {
        it.Name = it.Name?.Trim() ?? "";
        it.CurrencyCode = it.CurrencyCode?.Trim().ToUpperInvariant() ?? "";
        if (it.DeletedAt is not null)
        {
            // Xoá mềm tài sản → xoá mềm các lần định giá; mốc lịch sử cũ giữ nguyên.
            if (existing is not null)
            {
                var now = clock.GetUtcNow();
                foreach (var v in await db.Set<NetWorthValuation>().Where(v => v.ItemId == it.Id && v.DeletedAt == null).ToListAsync(ct))
                {
                    v.DeletedAt = now;
                    v.UpdatedAt = now;
                }
            }
            return null;
        }
        if (it.Kind is not (1 or 2)) return "invalid";
        if (!(it.Kind == 1 ? AssetGroups : LiabilityGroups).Contains(it.Group)) return "invalid";
        if (it.Name.Length is 0 or > 200) return "invalid";
        if (it.CurrencyCode.Length is 0 or > 10) return "invalid";
        if (it.InitialValue is < 0 or > MaxDebtAmount) return "invalid";
        return null;
    }

    internal static readonly string[] GoldCostProps =
    [
        nameof(NetWorthItem.CostTotal), nameof(NetWorthItem.CostQuantity), nameof(NetWorthItem.CostUnit), nameof(NetWorthItem.CostMode),
        nameof(NetWorthItem.CostUnitPrice), nameof(NetWorthItem.CostPriceUnit), nameof(NetWorthItem.CostFee), nameof(NetWorthItem.CostCurrency),
        nameof(NetWorthItem.PurchaseDate),
    ];

    private static readonly Dictionary<string, decimal> GoldGrams = new() { ["luong"] = 37.5m, ["chi"] = 3.75m, ["g"] = 1m };
    private const decimal MaxGoldQuantity = 1_000_000m;

    /// <summary>
    /// Giá vốn lô vàng. Hợp đồng mới (gói có khoá costTotal): tạo mới / đổi tài sản khác thành vàng bắt buộc có giá vốn &gt; 0,
    /// khối lượng &gt; 0 và đơn vị hợp lệ. App cũ (không gửi khoá) vẫn tạo được như trước. Không suy vốn từ InitialValue.
    /// </summary>
    internal static string? ValidateGoldCost(NetWorthItem it, NetWorthItem? existing, JsonElement data)
    {
        if (it.DeletedAt is not null) return null;
        var isGold = it.Kind == 1 && it.Group == 1;
        var becameGold = isGold && (existing is null || existing.Kind != 1 || existing.Group != 1);
        var newContract = data.ValueKind == JsonValueKind.Object && data.TryGetProperty("costTotal", out _);
        var any = it.CostTotal is not null || it.CostQuantity is not null || it.CostUnitPrice is not null || it.CostFee is not null;
        if (!any)
        {
            if (becameGold && newContract) return "gold_cost_required";
            it.CostUnit = it.CostMode = it.CostPriceUnit = it.CostCurrency = null;
            return null;
        }
        if (!isGold) return "invalid";
        if (it.CostTotal is not { } total || total <= 0 || total > MaxDebtAmount) return "gold_cost_required";
        if (it.CostQuantity is not { } qty || qty <= 0 || qty > MaxGoldQuantity) return "gold_cost_required";
        it.CostUnit = it.CostUnit?.Trim().ToLowerInvariant();
        if (it.CostUnit is null || !GoldGrams.ContainsKey(it.CostUnit)) return "invalid";
        it.CostMode = it.CostMode?.Trim().ToLowerInvariant() ?? "total";
        it.CostCurrency = string.IsNullOrWhiteSpace(it.CostCurrency) ? it.CurrencyCode : it.CostCurrency.Trim().ToUpperInvariant();
        if (it.CostCurrency.Length > 10) return "invalid";
        if (it.CostFee is < 0 or > MaxDebtAmount) return "invalid";
        if (it.PurchaseDate is { } pd && (pd.Year < 1900 || pd > DateOnly.FromDateTime(DateTime.UtcNow).AddDays(1))) return "invalid_date";
        switch (it.CostMode)
        {
            case "total":
                it.CostUnitPrice = null;
                it.CostPriceUnit = null;
                it.CostFee = null; // tổng hoá đơn đã gồm phí
                break;
            case "unit":
                if (it.CostUnitPrice is not { } price || price <= 0 || price > MaxDebtAmount) return "gold_cost_required";
                it.CostPriceUnit = it.CostPriceUnit?.Trim().ToLowerInvariant() ?? it.CostUnit;
                if (!GoldGrams.ContainsKey(it.CostPriceUnit)) return "invalid";
                var expected = price * qty * GoldGrams[it.CostUnit] / GoldGrams[it.CostPriceUnit] + (it.CostFee ?? 0);
                if (Math.Abs(expected - total) > 1m) return "invalid";
                break;
            default:
                return "invalid";
        }
        return null;
    }

    private async Task<string?> ValidateValuationAsync(Guid me, NetWorthValuation v, NetWorthValuation? existing, CancellationToken ct)
    {
        if (existing is not null && existing.ItemId != v.ItemId) return "forbidden";
        var item = await FindNetWorthItemAsync(v.ItemId, ct);
        if (item is null || item.UserId != me) return "forbidden";
        if (v.DeletedAt is not null) return null;
        if (item.DeletedAt is not null) return "item_deleted";
        if (v.Value < 0 || v.Value > MaxDebtAmount) return "invalid";
        if (v.EffectiveDate > LatestAllowedDate() || v.EffectiveDate.Year < 1900) return "invalid_date";
        return null;
    }

    private async Task<string?> ValidateSnapshotAsync(Guid me, NetWorthSnapshot s, NetWorthSnapshot? existing, CancellationToken ct)
    {
        var latest = LatestAllowedDate();
        // Mốc đã qua (trước hôm qua) là đã chốt: không sửa / xoá được nữa.
        var lockedBefore = latest.AddDays(-2);
        if (existing is not null && existing.SnapshotDate < lockedBefore) return "snapshot_locked";
        if (s.DeletedAt is not null) return null;
        if (existing is null && s.SnapshotDate < lockedBefore) return "snapshot_locked";
        if (s.SnapshotDate > latest) return "invalid_date";
        if (existing is not null && existing.SnapshotDate != s.SnapshotDate) return "invalid";
        s.BaseCurrency = s.BaseCurrency?.Trim().ToUpperInvariant() ?? "";
        if (s.BaseCurrency.Length is 0 or > 10) return "invalid";
        if (s.Assets < 0 || s.Liabilities < 0 || s.Assets > MaxDebtAmount || s.Liabilities > MaxDebtAmount) return "invalid";
        if (Math.Abs(s.NetWorth - (s.Assets - s.Liabilities)) > 0.0001m) return "invalid";
        if (s.MissingCurrencies?.Length > 100) return "invalid";
        // Đã có mốc khác cùng ngày (Id khác) → conflict
        var dup = db.Set<NetWorthSnapshot>().Local.Any(x => x.UserId == me && x.SnapshotDate == s.SnapshotDate && x.Id != s.Id && x.DeletedAt == null)
                  || await db.Set<NetWorthSnapshot>().AnyAsync(x => x.UserId == me && x.SnapshotDate == s.SnapshotDate && x.Id != s.Id, ct);
        if (dup) return "conflict";
        return null;
    }

    // ---------------------------------------------------------------- Ngày quan trọng (trường mở rộng của Event)

    private static readonly System.Text.RegularExpressions.Regex TimeRe = new(@"^\d{1,2}:\d{2}$");

    /// <summary>
    /// App cũ không biết các trường ngày quan trọng → JSON gửi lên thiếu hẳn trường đó: giữ nguyên giá trị đang có
    /// (khác với gửi null/false chủ ý). App cũ sửa NGÀY của lịch âm → từ chối để không làm lệch ngày âm gốc.
    /// Sau đó kiểm tra hợp lệ (enum, JSON có phiên bản, giới hạn độ dài).
    /// </summary>
    // ---------------------------------------------------------------- Hũ tiết kiệm & nghiệp vụ chi từ hũ

    private const decimal MaxMoney = 999_999_999_999_999m;

    /// <summary>Nghiệp vụ đang xử lý (chỉ trong <see cref="ExecuteOperationAsync"/>) — bản ghi liên kết chỉ được sửa tiền khi đi cùng nghiệp vụ.</summary>
    private Guid? _activeOperation;

    private HashSet<Guid> _deletingJars = [];

    /// <summary>Khoá nhóm nghiệp vụ: trường "operationId" (app mới gửi cho giao dịch / lần nạp-rút / hũ trong cùng một thao tác).</summary>
    private static Guid? OperationKey(SyncChange c)
        => c.Entity is "transactions" or "jarTransactions" or "savingsJars"
           && c.Data.TryGetProperty("operationId", out var el) && el.ValueKind == JsonValueKind.String && el.TryGetGuid(out var g) && g != Guid.Empty
            ? g : null;

    /// <summary>Giữ giá trị cũ cho các trường app cũ không gửi (upsert cả dòng không được xoá trường mới).</summary>
    private static void PreserveAbsent<T>(T incoming, T? existing, JsonElement data, params string[] props) where T : class
    {
        if (existing is null) return;
        foreach (var name in props)
        {
            var key = char.ToLowerInvariant(name[0]) + name[1..];
            if (data.TryGetProperty(key, out _)) continue;
            var pi = typeof(T).GetProperty(name)!;
            pi.SetValue(incoming, pi.GetValue(existing));
        }
    }

    private static bool BadMoney(decimal v) => v < 0 || v > MaxMoney;

    private async Task<bool> OwnsAsync<T>(Guid me, Guid id, CancellationToken ct) where T : OwnedEntity
        => db.Set<T>().Local.Any(x => x.Id == id && x.UserId == me && x.DeletedAt == null)
           || await db.Set<T>().AnyAsync(x => x.Id == id && x.UserId == me, ct);

    private async Task<string?> PrepareJarAsync(Guid me, SavingsJar j, SavingsJar? existing, JsonElement data, CancellationToken ct)
    {
        PreserveAbsent(j, existing, data, nameof(SavingsJar.CategoryId), nameof(SavingsJar.Note), nameof(SavingsJar.HasSpendingGoal), nameof(SavingsJar.ProductUrl),
            nameof(SavingsJar.Priority), nameof(SavingsJar.PlannedMonthlyAmount), nameof(SavingsJar.RemindEnabled), nameof(SavingsJar.CompletedAt),
            nameof(SavingsJar.ActualCost), nameof(SavingsJar.CompletionOperationId), nameof(SavingsJar.CoverFileId));
        if (existing is null && !data.TryGetProperty("priority", out _)) j.Priority = 2;
        if (j.DeletedAt is not null) return null;

        j.Name = j.Name?.Trim() ?? "";
        if (j.Name.Length is 0 or > 100) return "invalid";
        if (string.IsNullOrWhiteSpace(j.CurrencyCode) || j.CurrencyCode.Length > 10) return "invalid";
        if (BadMoney(j.TargetAmount)) return "invalid";
        if (j.PlannedMonthlyAmount is { } pm && (pm <= 0 || pm > MaxMoney)) return "invalid";
        if (j.ActualCost is { } ac && BadMoney(ac)) return "invalid";
        if (j.Priority is < 1 or > 3) return "invalid";
        if (j.Note?.Length > 1000) return "invalid";
        if (string.IsNullOrWhiteSpace(j.ProductUrl)) j.ProductUrl = null;
        else if (j.ProductUrl.Length > 1000 || !Uri.TryCreate(j.ProductUrl.Trim(), UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https")) return "invalid";
        else j.ProductUrl = j.ProductUrl.Trim();

        // Danh mục mới gán: phải là danh mục hũ của chính mình (kể cả danh mục tạo cùng lô offline)
        if (j.CategoryId is { } cid && cid != existing?.CategoryId)
        {
            var ok = db.Set<Category>().Local.Any(c => c.Id == cid && c.UserId == me && c.Type == CategoryType.SavingsJar && c.DeletedAt == null)
                     || await db.Set<Category>().AnyAsync(c => c.Id == cid && c.UserId == me && c.Type == CategoryType.SavingsJar, ct);
            if (!ok) return "invalid";
        }
        // Đã có lịch sử nạp/rút thì không đổi tiền tệ (số dư cũ sẽ sai nghĩa)
        if (existing is not null && !string.Equals(existing.CurrencyCode, j.CurrencyCode, StringComparison.OrdinalIgnoreCase)
            && await db.Set<JarTransaction>().AnyAsync(t => t.JarId == j.Id, ct)) return "currency_locked";
        return null;
    }

    /// <summary>Hũ đã xoá (trong DB hoặc đang xoá trong cùng lô) → cho phép xoá kèm lịch sử, kể cả lần chi liên kết.</summary>
    private async Task<bool> JarDeletedAsync(Guid jarId, CancellationToken ct)
        => _deletingJars.Contains(jarId)
           || db.Set<SavingsJar>().Local.Any(x => x.Id == jarId && x.DeletedAt != null)
           || await db.Set<SavingsJar>().IgnoreQueryFilters().AnyAsync(x => x.Id == jarId && x.DeletedAt != null, ct);

    private async Task<string?> PrepareJarTransactionAsync(Guid me, JarTransaction t, JarTransaction? existing, JsonElement data, CancellationToken ct)
    {
        PreserveAbsent(t, existing, data, nameof(JarTransaction.OperationId));
        if (existing is not null && existing.JarId != t.JarId) return "invalid";
        if (!await OwnsAsync<SavingsJar>(me, t.JarId, ct) && !(t.DeletedAt is not null && await JarDeletedAsync(t.JarId, ct))) return "forbidden";
        if (t.DeletedAt is null)
        {
            if (t.Amount == 0 || Math.Abs(t.Amount) > MaxMoney) return "invalid";
            if (t.AccountId is { } aid && aid != existing?.AccountId && !await OwnsAsync<Account>(me, aid, ct)) return "forbidden";
            // Bản ghi mới / đổi tiền / đổi tài khoản: đúng độ chính xác tiền tệ của hũ, tài khoản cùng tiền tệ và chưa lưu trữ.
            // (Dữ liệu cũ không đổi tiền thì giữ nguyên để app cũ sửa ghi chú vẫn được.)
            var moneyTouched = existing is null || existing.DeletedAt is not null || existing.Amount != t.Amount || existing.AccountId != t.AccountId;
            if (moneyTouched)
            {
                var linkErr = await ValidateJarMoneyAsync(me, t, ct);
                if (linkErr is not null) return linkErr;
            }
        }

        // Bản ghi thuộc nghiệp vụ chi: chỉ sửa tiền / xoá khi đi cùng cả nghiệp vụ (hoặc hũ bị xoá)
        var linkedOp = existing?.OperationId ?? t.OperationId;
        if (linkedOp is not null && _activeOperation != linkedOp)
        {
            var moneyChanged = existing is null || existing.Amount != t.Amount || existing.AccountId != t.AccountId || (existing.DeletedAt is null) != (t.DeletedAt is null)
                               || existing.OperationId != t.OperationId;
            if (moneyChanged && !(t.DeletedAt is not null && await JarDeletedAsync(t.JarId, ct))) return "linked_operation";
        }

        // Không để hũ âm do lần rút / xoá / sửa giảm lần nạp (số dư cũ âm từ trước thì chỉ chặn làm âm thêm).
        // So sánh decimal chính xác (không epsilon): rút đúng toàn bộ được, thừa 1 đơn vị nhỏ nhất bị chặn.
        decimal Eff(JarTransaction? x) => x is null || x.DeletedAt is not null ? 0 : x.Amount;
        var delta = Eff(t) - Eff(existing);
        if (delta < 0 && !await JarDeletedAsync(t.JarId, ct))
        {
            var balance = await JarBalanceAsync(t.JarId, t.Id, ct) + Eff(t);
            if (balance < 0) return "jar_insufficient";
        }
        return null;
    }

    /// <summary>
    /// Kiểm tra tiền của một lần nạp/rút: tối đa 4 số lẻ (decimal(19,4)) và không vượt số lẻ của tiền tệ hũ; tài khoản (nếu có)
    /// phải cùng tiền tệ với hũ (<c>currency_mismatch</c>) và chưa lưu trữ (<c>account_invalid</c>).
    /// </summary>
    private async Task<string?> ValidateJarMoneyAsync(Guid me, JarTransaction t, CancellationToken ct)
    {
        if (decimal.Round(t.Amount, 4) != t.Amount) return "invalid";
        var jar = db.Set<SavingsJar>().Local.FirstOrDefault(x => x.Id == t.JarId)
                  ?? await db.Set<SavingsJar>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == t.JarId, ct);
        if (jar is null) return null; // hũ đang xoá: đã xử lý ở trên
        var decimals = db.Set<Currency>().Local.FirstOrDefault(c => c.UserId == me && c.Code == jar.CurrencyCode && c.DeletedAt == null)?.Decimals
                       ?? await db.Set<Currency>().Where(c => c.UserId == me && c.Code == jar.CurrencyCode).Select(c => (byte?)c.Decimals).FirstOrDefaultAsync(ct);
        if (decimals is { } d && d < 4 && decimal.Round(t.Amount, d) != t.Amount) return "invalid";
        if (t.AccountId is { } aid)
        {
            var acc = db.Set<Account>().Local.FirstOrDefault(a => a.Id == aid)
                      ?? await db.Set<Account>().AsNoTracking().FirstOrDefaultAsync(a => a.Id == aid, ct);
            if (acc is null) return "forbidden";
            if (!string.Equals(acc.CurrencyCode, jar.CurrencyCode, StringComparison.OrdinalIgnoreCase)) return "currency_mismatch";
            if (acc.IsArchived) return "account_invalid";
        }
        return null;
    }

    /// <summary>Số dư hũ theo sổ (lịch sử nạp/rút còn hiệu lực), gồm cả bản ghi đang chờ lưu trong lô; bỏ qua bản ghi [exceptId].</summary>
    private async Task<decimal> JarBalanceAsync(Guid jarId, Guid exceptId, CancellationToken ct)
    {
        var local = db.Set<JarTransaction>().Local.Where(x => x.JarId == jarId && x.Id != exceptId).ToList();
        var localIds = local.Select(x => x.Id).Append(exceptId).ToList();
        var fromDb = await db.Set<JarTransaction>().Where(x => x.JarId == jarId && !localIds.Contains(x.Id)).SumAsync(x => (decimal?)x.Amount, ct) ?? 0;
        return fromDb + local.Where(x => x.DeletedAt == null).Sum(x => x.Amount);
    }

    /// <summary>
    /// Chống thiết bị ghi đè bản đã sửa trên web (cá nhân / quản trị). Revision do máy chủ quản lý: web tăng mỗi lần ghi; app nhận
    /// trường "revision" khi pull và gửi lại nguyên bản ghi khi sửa (LocalStore.put gộp bản cũ) — kể cả app cũ chưa biết trường này.
    /// Bản gửi lên có revision nhỏ hơn bản máy chủ (thiết bị sửa offline TRƯỚC khi thấy bản web) → "revision_conflict", giữ bản máy chủ.
    /// Thiếu trường (bản ghi tạo / kéo trước khi có cột) coi như 0. Thiết bị không tự tăng được revision.
    /// </summary>
    internal static string? CheckTransactionRevision(Transaction incoming, Transaction? existing, JsonElement data)
    {
        var sent = data.TryGetProperty("revision", out var r) && r.ValueKind == JsonValueKind.Number && r.TryGetInt32(out var v) ? v : 0;
        var server = existing?.Revision ?? 0;
        if (existing is not null && sent < server) return "revision_conflict";
        incoming.Revision = server;
        return null;
    }

    /// <summary>
    /// Định mức / hũ đã sửa trên web (Revision máy chủ tăng): thiết bị gửi bản cũ hơn → "conflict" (app bỏ bản máy, kéo lại bản máy chủ —
    /// nhánh xử lý chung đã có ở mọi bản app, không cần app mới). Thiếu trường "revision" (app / bản ghi trước khi có cột) coi như 0.
    /// Thiết bị không tự tăng được revision: luôn giữ giá trị máy chủ.
    /// </summary>
    internal static string? CheckPlanRevision<T>(T incoming, T? existing, JsonElement data) where T : class
    {
        static int Get(T x) => x switch { Budget b => b.Revision, SavingsJar j => j.Revision, _ => 0 };
        static void Set(T x, int v)
        {
            if (x is Budget b) b.Revision = v;
            else if (x is SavingsJar j) j.Revision = v;
        }
        var sent = data.TryGetProperty("revision", out var r) && r.ValueKind == JsonValueKind.Number && r.TryGetInt32(out var v) ? v : 0;
        var server = existing is null ? 0 : Get(existing);
        if (existing is not null && sent < server) return "conflict";
        Set(incoming, server);
        return null;
    }

    private async Task<string?> PrepareTransactionLinkAsync(Guid me, Transaction t, Transaction? existing, JsonElement data, CancellationToken ct)
    {
        PreserveAbsent(t, existing, data, nameof(Transaction.JarId), nameof(Transaction.OperationId));
        if (t.DeletedAt is null && t.JarId is { } jid && jid != existing?.JarId && !await OwnsAsync<SavingsJar>(me, jid, ct)) return "forbidden";
        var linkedOp = existing?.OperationId ?? t.OperationId;
        if (linkedOp is not null && _activeOperation != linkedOp)
        {
            var moneyChanged = existing is null || existing.Amount != t.Amount || existing.AccountId != t.AccountId || existing.Type != t.Type
                               || !string.Equals(existing.CurrencyCode, t.CurrencyCode, StringComparison.OrdinalIgnoreCase)
                               || (existing.DeletedAt is null) != (t.DeletedAt is null) || existing.OperationId != t.OperationId || existing.JarId != t.JarId;
            if (moneyChanged) return "linked_operation";
        }
        return null;
    }

    /// <summary>
    /// Một nghiệp vụ tiền (chi thực hiện mục tiêu, rút phần dư, hoàn tác): chạy trong transaction riêng + khoá sổ hũ của người dùng.
    /// Bất kỳ bản ghi nào bị từ chối, hoặc kết quả cuối không phải một nghiệp vụ hợp lệ → huỷ toàn bộ (không lưu nửa vời).
    /// Gửi lại cùng nghiệp vụ (retry / bấm 2 lần) chỉ upsert lại đúng các Id cũ → không sinh giao dịch thứ hai.
    /// </summary>
    private async Task<(List<Guid> Accepted, List<SyncRejected> Rejected)> ExecuteOperationAsync(
        Guid me, Guid opId, List<(SyncChange Change, Guid Id)> items, Dictionary<string, int> index, HashSet<Guid> sharedEvents, CancellationToken ct)
    {
        var accepted = new List<Guid>();
        var rejected = new List<SyncRejected>();
        var sorted = items.OrderBy(v => index[v.Change.Entity]).ToList();

        async Task<bool> Run()
        {
            accepted.Clear();
            rejected.Clear();
            db.ChangeTracker.Clear();
            string? failReason = null;
            (string Entity, Guid Id)? failed = null;
            _activeOperation = opId;
            try
            {
                foreach (var (change, id) in sorted)
                {
                    var reason = await RunUpsert(me, change, sharedEvents, ct);
                    if (reason is not null) { failReason = reason; failed = (change.Entity, id); break; }
                }
                failReason ??= await ValidateOperationAsync(me, opId, ct);
            }
            finally { _activeOperation = null; }

            if (failReason is null)
            {
                try { await db.SaveChangesAsync(ct); }
                catch (DbUpdateException) { failReason = "invalid"; }
            }
            if (failReason is not null)
            {
                db.ChangeTracker.Clear();
                foreach (var (change, id) in sorted)
                    rejected.Add(new(change.Entity, id, failed is { } f && f.Id == id && f.Entity == change.Entity ? failReason : (failed is null ? failReason : "operation_rejected")));
                return false;
            }
            accepted.AddRange(sorted.Select(x => x.Id));
            return true;
        }

        if (db.IsRelationalDatabase)
        {
            var strategy = db.Database.CreateExecutionStrategy();
            await strategy.ExecuteAsync(async () =>
            {
                await using var tx = await db.Database.BeginTransactionAsync(ct);
                await db.AcquireAppLockAsync($"jar:{me:N}", ct);
                if (await Run()) await tx.CommitAsync(ct);
                else await tx.RollbackAsync(ct);
            });
        }
        else
        {
            await Run();
        }
        return (accepted, rejected);
    }

    /// <summary>
    /// Trạng thái cuối của nghiệp vụ phải là: (a) không còn bản ghi tiền nào (đã hoàn tác / chỉ sửa hũ), hoặc
    /// (b) đúng MỘT giao dịch chi + lần rút hũ khớp tài khoản và số tiền (cùng tiền tệ với hũ), có thể kèm lần rút phần dư.
    /// </summary>
    private async Task<string?> ValidateOperationAsync(Guid me, Guid opId, CancellationToken ct)
    {
        var localTx = db.Set<Transaction>().Local.Where(x => x.OperationId == opId || db.Entry(x).Property(nameof(Transaction.OperationId)).OriginalValue as Guid? == opId).ToList();
        var localJt = db.Set<JarTransaction>().Local.Where(x => x.OperationId == opId || db.Entry(x).Property(nameof(JarTransaction.OperationId)).OriginalValue as Guid? == opId).ToList();
        var localTxIds = localTx.Select(x => x.Id).ToList();
        var localJtIds = localJt.Select(x => x.Id).ToList();
        var txs = localTx.Where(x => x.DeletedAt == null && x.OperationId == opId)
            .Concat(await db.Set<Transaction>().AsNoTracking().Where(x => x.OperationId == opId && !localTxIds.Contains(x.Id)).ToListAsync(ct)).ToList();
        var jts = localJt.Where(x => x.DeletedAt == null && x.OperationId == opId)
            .Concat(await db.Set<JarTransaction>().AsNoTracking().Where(x => x.OperationId == opId && !localJtIds.Contains(x.Id)).ToListAsync(ct)).ToList();

        if (txs.Count == 0 && jts.Count == 0) return null;
        // Xoá cả hũ: lịch sử hũ đi theo hũ (phần còn lại về tài khoản nguồn), khoản chi đã ghi vẫn là chi tiêu thật → hợp lệ.
        var jarOfOp = txs.Select(x => x.JarId).Concat(localJt.Select(x => (Guid?)x.JarId)).FirstOrDefault(x => x is not null);
        if (jarOfOp is { } dj && await JarDeletedAsync(dj, ct)) return null;
        if (txs.Count != 1 || jts.Count == 0) return "linked_operation";
        var spend = txs[0];
        if (spend.UserId != me && spend.UserId != Guid.Empty) return "forbidden";
        if (spend.Type != TransactionType.Expense || spend.Amount <= 0 || spend.JarId is null) return "invalid";
        if (jts.Any(j => j.JarId != spend.JarId || j.Amount >= 0)) return "invalid";
        if (!jts.Any(j => j.AccountId == spend.AccountId && -j.Amount == spend.Amount)) return "invalid";
        var jar = db.Set<SavingsJar>().Local.FirstOrDefault(x => x.Id == spend.JarId)
                  ?? await db.Set<SavingsJar>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == spend.JarId, ct);
        if (jar is null || jar.UserId != me) return "forbidden";
        if (!string.Equals(jar.CurrencyCode, spend.CurrencyCode, StringComparison.OrdinalIgnoreCase)) return "currency_mismatch";
        return null;
    }

    private static string? PrepareImportantFields(Event e, Event? existing, JsonElement data)
    {
        bool Has(string name) => data.TryGetProperty(name, out _);
        if (existing is not null)
        {
            if (!Has("isImportant")) e.IsImportant = existing.IsImportant;
            if (!Has("countdownMode")) e.CountdownMode = existing.CountdownMode;
            if (!Has("calendarType"))
            {
                e.CalendarType = existing.CalendarType;
                if (existing.CalendarType == 2 && e.DeletedAt is null && DateOnly.FromDateTime(e.StartAt.DateTime) != DateOnly.FromDateTime(existing.StartAt.DateTime))
                    return "legacy_client_lunar";
            }
            if (!Has("lunarDateJson")) e.LunarDateJson = existing.LunarDateJson;
            if (!Has("reminderOffsetsJson")) e.ReminderOffsetsJson = existing.ReminderOffsetsJson;
        }
        else
        {
            if (!Has("countdownMode")) e.CountdownMode = 1;
            if (!Has("calendarType")) e.CalendarType = 1;
        }
        if (e.DeletedAt is not null) return null;

        if (e.CountdownMode is not (1 or 2) || e.CalendarType is not (1 or 2)) return "invalid";
        if (e.LunarDateJson?.Length > 500 || e.ReminderOffsetsJson?.Length > 500) return "invalid";
        if (e.CalendarType == 2)
        {
            if (!ValidLunar(e.LunarDateJson)) return "invalid";
            // Âm lịch: chỉ một lần hoặc lặp hằng năm (lặp âm hằng tháng chưa hỗ trợ)
            if (e.RRule is not null && e.RRule != "FREQ=YEARLY") return "invalid";
        }
        else if (e.LunarDateJson is not null && !ValidLunar(e.LunarDateJson)) return "invalid";
        if (e.ReminderOffsetsJson is not null && !ValidReminders(e.ReminderOffsetsJson)) return "invalid";
        return null;
    }

    private static bool ValidLunar(string? json)
    {
        if (string.IsNullOrEmpty(json)) return false;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var r = doc.RootElement;
            if (r.ValueKind != JsonValueKind.Object) return false;
            int Int(string n) => r.TryGetProperty(n, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var i) ? i : int.MinValue;
            if (Int("v") != 1) return false;
            var y = Int("y"); var m = Int("m"); var d = Int("d");
            if (y is < 1900 or > 2100 || m is < 1 or > 12 || d is < 1 or > 30) return false;
            if (r.TryGetProperty("leap", out var leap) && leap.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) return false;
            if (r.TryGetProperty("leapPolicy", out var lp) && lp.GetString() is not ("skip" or "normal")) return false;
            return true;
        }
        catch (JsonException) { return false; }
        catch (InvalidOperationException) { return false; }
    }

    private static bool ValidReminders(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var r = doc.RootElement;
            if (r.ValueKind != JsonValueKind.Object) return false;
            if (!r.TryGetProperty("v", out var v) || !v.TryGetInt32(out var ver) || ver != 1) return false;
            if (!r.TryGetProperty("days", out var days) || days.ValueKind != JsonValueKind.Array || days.GetArrayLength() > 10) return false;
            foreach (var d in days.EnumerateArray())
                if (d.ValueKind != JsonValueKind.Number || !d.TryGetInt32(out var n) || n is < 0 or > 365) return false;
            if (r.TryGetProperty("time", out var t))
            {
                var ts = t.GetString() ?? "";
                if (!TimeRe.IsMatch(ts)) return false;
                var parts = ts.Split(':');
                if (int.Parse(parts[0]) > 23 || int.Parse(parts[1]) > 59) return false;
            }
            return true;
        }
        catch (JsonException) { return false; }
        catch (InvalidOperationException) { return false; }
        catch (FormatException) { return false; }
    }
}
