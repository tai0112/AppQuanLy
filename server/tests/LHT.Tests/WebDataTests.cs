using System.Text.Json;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.DataAccess;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

internal sealed class TestOptionsMonitor<T>(T value) : IOptionsMonitor<T>
{
    public T CurrentValue { get; set; } = value;
    public T Get(string? name) => CurrentValue;
    public IDisposable? OnChange(Action<T, string?> listener) => null;
}

internal sealed class RecordingRealtime : LHT.Application.Abstractions.IRealtimeNotifier
{
    public readonly List<(Guid User, string Method)> Sent = [];
    public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
    public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default)
    {
        lock (Sent) foreach (var u in userIds) Sent.Add((u, method));
        return Task.CompletedTask;
    }
    public bool IsOnline(Guid userId) => false;
}

/// <summary>
/// Web cá nhân + quản trị dữ liệu người dùng trên SQL Server thật: tổng / số dư, thêm sửa xoá có version, chống ghi đè từ thiết bị cũ,
/// phiên truy cập quản trị, phạm vi chủ dữ liệu, thu hồi quyền, cờ tính năng, nhật ký.
/// </summary>
public sealed class WebDataTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Web_{Guid.NewGuid():N}";
    private readonly MemoryCache _cache = new(new MemoryCacheOptions());
    private readonly TestOptionsMonitor<WebDataOptions> _opts = new(new WebDataOptions());
    private readonly RecordingRealtime _rt = new();
    private static readonly DateTimeOffset T0 = new(2026, 11, 1, 0, 0, 0, TimeSpan.FromHours(7));

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private PermissionService Perms(AppDbContext db) => new(db, _cache);
    private FinanceQueryService Q(AppDbContext db) => new(db, TimeProvider.System);
    private TransactionWriteService W(AppDbContext db) => new(db, TimeProvider.System, _rt, Q(db));
    private DataAccessService A(AppDbContext db) => new(db, Perms(db), TimeProvider.System, _opts);
    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());

    private Guid _a, _b, _admin, _viewer, _editor, _userMgr, _accA, _accB, _catA, _catAIncome, _catB, _txA;

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
        _a = await UserAsync(db, "a");
        _b = await UserAsync(db, "b");
        _admin = await UserAsync(db, "admin", Perm.RoleAdmin);
        _viewer = await UserAsync(db, "viewer");
        _editor = await UserAsync(db, "editor");
        _userMgr = await UserAsync(db, "usermgr");
        await RoleAsync(db, "DATA_VIEW", _viewer, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuNhatKy);
        await RoleAsync(db, "DATA_EDIT", _editor, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuGiaoDichSua, Perm.QuanTriDuLieuNhatKy);
        await RoleAsync(db, "USER_MGR", _userMgr, Perm.QuanTriNguoiDung);

        (_accA, _catA, _catAIncome) = await FinanceAsync(db, _a, 1_000_000m);
        (_accB, _catB, _) = await FinanceAsync(db, _b, 500_000m);
        _txA = await TxAsync(db, _a, _accA, _catA, TransactionType.Expense, 120_000m, T0.AddDays(3));
        await TxAsync(db, _a, _accA, _catAIncome, TransactionType.Income, 300_000m, T0.AddDays(4));
        await TxAsync(db, _b, _accB, _catB, TransactionType.Expense, 70_000m, T0.AddDays(5));
    }

    public async Task DisposeAsync()
    {
        _cache.Dispose();
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static async Task<Guid> UserAsync(AppDbContext db, string tag, string? role = null)
    {
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@web.local", Username = $"web_{tag}", PasswordHash = "x", DisplayName = $"User {tag}" });
        if (role is not null)
        {
            var rid = await db.Roles.Where(r => r.Code == role).Select(r => r.Id).FirstAsync();
            db.UserRoles.Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = id, RoleId = rid });
        }
        await db.SaveChangesAsync();
        return id;
    }

    private static async Task RoleAsync(AppDbContext db, string code, Guid user, params string[] ops)
    {
        var role = new Role { Id = Guid.CreateVersion7(), Code = code, Name = code };
        db.Roles.Add(role);
        foreach (var op in await db.Operations.Where(o => ops.Contains(o.Code)).ToListAsync())
            db.RoleOperations.Add(new RoleOperation { Id = Guid.CreateVersion7(), RoleId = role.Id, OperationId = op.Id });
        db.UserRoles.Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = user, RoleId = role.Id });
        await db.SaveChangesAsync();
    }

    private static async Task<(Guid Acc, Guid Exp, Guid Inc)> FinanceAsync(AppDbContext db, Guid owner, decimal opening)
    {
        var acc = new Account { Id = Guid.CreateVersion7(), UserId = owner, Name = "Ví", Type = AccountType.Cash, CurrencyCode = "VND", OpeningBalance = opening };
        var exp = new Category { Id = Guid.CreateVersion7(), UserId = owner, Name = "Ăn uống", Type = CategoryType.Expense };
        var inc = new Category { Id = Guid.CreateVersion7(), UserId = owner, Name = "Lương", Type = CategoryType.Income };
        db.AddRange(acc, exp, inc);
        await db.SaveChangesAsync();
        return (acc.Id, exp.Id, inc.Id);
    }

    private static async Task<Guid> TxAsync(AppDbContext db, Guid owner, Guid acc, Guid cat, TransactionType type, decimal amount, DateTimeOffset at, Guid? jar = null)
    {
        var t = new Transaction { Id = Guid.CreateVersion7(), UserId = owner, AccountId = acc, CategoryId = cat, Type = type, Amount = amount, CurrencyCode = "VND", OccurredAt = at, JarId = jar };
        db.Add(t);
        await db.SaveChangesAsync();
        return t.Id;
    }

    private static readonly DateTimeOffset From = T0, To = T0.AddMonths(1);

    private async Task<FinanceSummaryDto> SummaryAsync(Guid owner)
    {
        await using var db = Db();
        return await Q(db).SummaryAsync(owner, From, To, "Asia/Ho_Chi_Minh", true, default);
    }

    private async Task<TransactionDto> GetAsync(Guid owner, Guid id)
    {
        await using var db = Db();
        return await Q(db).GetAsync(owner, id, default);
    }

    // ------------------------------------------------------------------ Cá nhân

    [Fact]
    public async Task Summary_and_list_are_scoped_to_owner_and_match_app_formula()
    {
        var a = await SummaryAsync(_a);
        Assert.Equal("300000", a.Income);
        Assert.Equal("120000", a.Expense);
        Assert.Equal("180000", a.Net);
        Assert.Equal(2, a.TransactionCount);
        Assert.Equal("1180000", a.TotalBalance); // 1.000.000 + 300.000 − 120.000
        Assert.Equal("Ăn uống", a.TopExpenseCategories.Single().Name);

        var b = await SummaryAsync(_b);
        Assert.Equal("70000", b.Expense);
        Assert.Equal("430000", b.TotalBalance);

        await using var db = Db();
        var page = await Q(db).ListAsync(_a, new TransactionQuery { From = From, ToExclusive = To, PageSize = 1 }, 100, default);
        Assert.Equal(2, page.TotalCount);
        Assert.Single(page.Items);
        Assert.Equal("120000", page.Expense); // tổng trên toàn bộ phạm vi lọc, không chỉ trang hiện tại
        Assert.Equal("300000", page.Income);
        // Lọc theo danh mục của B trong dữ liệu A → rỗng (không lộ)
        var cross = await Q(db).ListAsync(_a, new TransactionQuery { CategoryId = _catB }, 100, default);
        Assert.Equal(0, cross.TotalCount);
        // ID giao dịch của A trong ngữ cảnh B → không tìm thấy
        await Assert.ThrowsAsync<AppException>(() => Q(db).GetAsync(_b, _txA, default));
    }

    [Fact]
    public async Task Balances_include_transfer_jar_and_debt_like_app()
    {
        await using var db = Db();
        var acc2 = new Account { Id = Guid.CreateVersion7(), UserId = _a, Name = "Ngân hàng", Type = AccountType.Bank, CurrencyCode = "VND" };
        var jar = new SavingsJar { Id = Guid.CreateVersion7(), UserId = _a, Name = "Hũ", CurrencyCode = "VND" };
        db.AddRange(acc2, jar);
        db.Add(new Transaction { Id = Guid.CreateVersion7(), UserId = _a, AccountId = _accA, ToAccountId = acc2.Id, Type = TransactionType.Transfer, Amount = 50_000, CurrencyCode = "VND", OccurredAt = T0.AddDays(6) });
        db.Add(new JarTransaction { Id = Guid.CreateVersion7(), UserId = _a, JarId = jar.Id, AccountId = _accA, Amount = 10_000, OccurredAt = T0.AddDays(6) });
        var debt = new Debt { Id = Guid.CreateVersion7(), UserId = _a, Kind = 1, Person = "X", Amount = 20_000, CurrencyCode = "VND", AccountId = _accA, OccurredAt = T0 };
        db.Add(debt);
        db.Add(new DebtPayment { Id = Guid.CreateVersion7(), UserId = _a, DebtId = debt.Id, Amount = 5_000, AccountId = _accA, OccurredAt = T0.AddDays(1) });
        await db.SaveChangesAsync();

        var s = await SummaryAsync(_a);
        var main = s.Accounts!.Single(x => x.Id == _accA);
        // 1.000.000 + 300.000 − 120.000 − 50.000 (chuyển) − 10.000 (nạp hũ) − 20.000 (cho vay) + 5.000 (thu nợ)
        Assert.Equal("1105000", main.Balance);
        Assert.Equal("50000", s.Accounts!.Single(x => x.Id == acc2.Id).Balance);
        Assert.Equal("120000", s.Expense); // chuyển khoản không tính chi
    }

    [Fact]
    public async Task Personal_create_update_delete_with_versions()
    {
        await using var db = Db();
        var id = Guid.CreateVersion7();
        var req = new CreateTransactionRequest(id, 1, "45000", _accA, _catA, T0.AddDays(7), "Cà phê");
        var created = await W(db).CreateAsync(_a, req, new(_a, null, null, null), default);
        Assert.Equal("45000", created.Amount);
        Assert.Equal(1, created.Revision);
        // Gửi lại cùng Id (mất mạng / bấm 2 lần) → không tạo bản thứ hai
        var again = await W(db).CreateAsync(_a, req, new(_a, null, null, null), default);
        Assert.Equal(created.Id, again.Id);
        Assert.Equal(3, (await SummaryAsync(_a)).TransactionCount);

        var upd = await W(db).UpdateAsync(_a, id, new UpdateTransactionRequest(created.Version, 1, "40000", _accA, _catA, created.OccurredAt, "Cà phê sữa", null), new(_a, null, null, null), default);
        Assert.Equal("40000", upd.Amount);
        Assert.Equal(2, upd.Revision);
        // version cũ → 409 kèm bản mới
        var ex = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_a, id, new UpdateTransactionRequest(created.Version, 1, "1", _accA, _catA, created.OccurredAt, null, null), new(_a, null, null, null), default));
        Assert.Equal(409, ex.StatusCode);
        Assert.Equal("40000", (await GetAsync(_a, id)).Amount);

        // Tham chiếu của người khác / sai loại → 422
        var bad = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_a, id, new UpdateTransactionRequest(upd.Version, 1, "1", _accB, _catA, upd.OccurredAt, null, null), new(_a, null, null, null), default));
        Assert.Equal(422, bad.StatusCode);
        bad = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_a, id, new UpdateTransactionRequest(upd.Version, 1, "1", _accA, _catAIncome, upd.OccurredAt, null, null), new(_a, null, null, null), default));
        Assert.Equal(422, bad.StatusCode);
        // B không sửa được giao dịch của A
        var nf = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_b, id, new UpdateTransactionRequest(upd.Version, 1, "1", _accB, _catB, upd.OccurredAt, null, null), new(_b, null, null, null), default));
        Assert.Equal(404, nf.StatusCode);

        await W(db).DeleteAsync(_a, id, new DeleteTransactionRequest(upd.Version, null), new(_a, null, null, null), default);
        Assert.Equal(2, (await SummaryAsync(_a)).TransactionCount);
        Assert.Contains(_rt.Sent, x => x.User == _a && x.Method == "SyncHint");

        // Thiết bị kéo được bản ghi đã xoá
        var pull = await Sync(db).PullAsync(_a, null, default);
        var row = pull.Changes["transactions"].Single(x => x.GetProperty("id").GetGuid() == id);
        Assert.NotEqual(JsonValueKind.Null, row.GetProperty("deletedAt").ValueKind);
    }

    [Fact]
    public async Task Linked_transactions_are_locked()
    {
        await using var db = Db();
        var jar = new SavingsJar { Id = Guid.CreateVersion7(), UserId = _a, Name = "Hũ", CurrencyCode = "VND" };
        db.Add(jar);
        await db.SaveChangesAsync();
        var id = await TxAsync(db, _a, _accA, _catA, TransactionType.Expense, 1000, T0.AddDays(2), jar.Id);
        var dto = await GetAsync(_a, id);
        Assert.False(dto.Editable);
        var ex = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_a, id, new UpdateTransactionRequest(dto.Version, 1, "1", _accA, _catA, dto.OccurredAt, null, null), new(_a, null, null, null), default));
        Assert.Equal("LOCKED", ex.Code);
    }

    // ------------------------------------------------------------------ Đồng bộ với app

    private static JsonElement TxJson(TransactionDto t, Guid accountId, Guid categoryId, decimal amount, int? revision)
    {
        var d = new Dictionary<string, object?>
        {
            ["id"] = t.Id, ["type"] = t.Type, ["amount"] = amount, ["currencyCode"] = "VND", ["accountId"] = accountId, ["categoryId"] = categoryId,
            ["occurredAt"] = t.OccurredAt, ["createdAt"] = t.CreatedAt, ["updatedAt"] = DateTimeOffset.UtcNow,
        };
        if (revision is not null) d["revision"] = revision;
        return JsonSerializer.SerializeToElement(d, SyncService.Json);
    }

    [Fact]
    public async Task Old_offline_device_cannot_overwrite_web_edit_but_up_to_date_device_can()
    {
        var before = await GetAsync(_a, _txA);
        await using (var db = Db())
            await W(db).UpdateAsync(_a, _txA, new UpdateTransactionRequest(before.Version, 1, "100000", _accA, _catA, before.OccurredAt, null, null), new(_a, null, null, null), default);

        // App cũ sửa offline từ bản trước khi web sửa (không có trường revision, hoặc revision 0)
        foreach (int? rev in new int?[] { null, 0 })
        {
            await using var db = Db();
            var res = await Sync(db).PushAsync(_a, new SyncPushRequest([new SyncChange("transactions", TxJson(before, _accA, _catA, 999m, rev))]), default);
            Assert.Equal("revision_conflict", res.Rejected.Single().Reason);
        }
        Assert.Equal("100000", (await GetAsync(_a, _txA)).Amount);

        // Pull trả revision mới; app gửi lại đúng revision → được ghi (sửa tiếp bình thường)
        await using (var db = Db())
        {
            var pull = await Sync(db).PullAsync(_a, null, default);
            var row = pull.Changes["transactions"].Single(x => x.GetProperty("id").GetGuid() == _txA);
            var rev = row.GetProperty("revision").GetInt32();
            Assert.Equal(1, rev);
            var res = await Sync(db).PushAsync(_a, new SyncPushRequest([new SyncChange("transactions", TxJson(before, _accA, _catA, 90_000m, rev))]), default);
            Assert.Single(res.Accepted);
        }
        var after = await GetAsync(_a, _txA);
        Assert.Equal("90000", after.Amount);
        Assert.Equal(1, after.Revision); // thiết bị không tự tăng revision
    }

    [Fact]
    public async Task Device_write_racing_web_edit_is_detected_by_revision_token()
    {
        // Thiết bị đã đọc bản ghi (tracked) TRƯỚC khi web lưu → lần lưu của thiết bị không được ghi đè âm thầm
        await using var device = Db();
        var tracked = await device.Transactions.FirstAsync(t => t.Id == _txA);
        var dto = await GetAsync(_a, _txA);
        await using (var web = Db())
            await W(web).UpdateAsync(_a, _txA, new UpdateTransactionRequest(dto.Version, 1, "100000", _accA, _catA, dto.OccurredAt, null, null), new(_a, null, null, null), default);
        tracked.Amount = 5;
        await Assert.ThrowsAsync<DbUpdateConcurrencyException>(() => device.SaveChangesAsync());
        Assert.Equal("100000", (await GetAsync(_a, _txA)).Amount);
    }

    // ------------------------------------------------------------------ Quản trị dữ liệu

    private async Task<DataAccessDto> OpenAsync(Guid actor, Guid owner, string mode = "view")
    {
        await using var db = Db();
        return await A(db).OpenAsync(actor, owner, new OpenDataAccessRequest("Hỗ trợ đối soát số dư", mode, null), "127.0.0.1", "req-1", default);
    }

    [Fact]
    public async Task Seeder_does_not_grant_data_permissions_to_admin_or_user_manager()
    {
        await using var db = Db();
        var admin = await Perms(db).GetCodesAsync(_admin);
        Assert.Contains(Perm.QuanTriNguoiDung, admin);
        Assert.DoesNotContain(Perm.QuanTriDuLieuGiaoDichXem, admin);
        Assert.DoesNotContain(Perm.QuanTriDuLieuGiaoDichSua, admin);
        // Chạy seeder lần nữa (khởi động lại) vẫn không cấp
        await new PermissionSeeder(db).SeedAsync();
        _cache.Compact(1);
        Assert.DoesNotContain(Perm.QuanTriDuLieuGiaoDichXem, await new PermissionService(db, new MemoryCache(new MemoryCacheOptions())).GetCodesAsync(_admin));

        var ex = await Assert.ThrowsAsync<AppException>(() => OpenAsync(_admin, _a));
        Assert.Equal(403, ex.StatusCode);
        ex = await Assert.ThrowsAsync<AppException>(() => OpenAsync(_userMgr, _a));
        Assert.Equal(403, ex.StatusCode);
        Assert.Equal(2, await db.DataAccessAudits.CountAsync(x => x.Result == "denied" && x.Action == "open_access"));
    }

    [Fact]
    public async Task Viewer_reads_with_session_and_every_read_is_audited()
    {
        var s = await OpenAsync(_viewer, _a);
        Assert.False(s.CanEdit);
        await using var db = Db();
        await A(db).RequireAsync(_viewer, _a, s.AccessId, false, "list_transactions", null, "r2", default);
        // Không có phiên / phiên của người khác / chủ dữ liệu khác → từ chối
        var ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _a, null, false, "view_summary", null, "r3", default));
        Assert.Equal("ACCESS_REQUIRED", ex.Code);
        ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _b, s.AccessId, false, "view_summary", null, "r4", default));
        Assert.Equal("ACCESS_REQUIRED", ex.Code);
        ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_editor, _a, s.AccessId, false, "view_summary", null, "r5", default));
        Assert.Equal("ACCESS_REQUIRED", ex.Code);
        // Phiên chỉ xem không ghi được
        ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _a, s.AccessId, true, "update_transaction", _txA, "r6", default));
        Assert.Equal(403, ex.StatusCode);

        var audits = await db.DataAccessAudits.Where(x => x.OwnerUserId == _a).ToListAsync();
        Assert.Contains(audits, x => x.Action == "open_access" && x.Result == "ok" && x.ActorUserId == _viewer && x.Reason == "Hỗ trợ đối soát số dư");
        Assert.Contains(audits, x => x.Action == "list_transactions" && x.Result == "ok" && x.AccessId == s.AccessId);
        Assert.True(audits.Count(x => x.Result == "denied") >= 2);

        // Chủ dữ liệu thấy ai đã xem
        var mine = await A(db).MineAsync(_a, 1, 50, default);
        Assert.Contains(mine.Items, x => x.ActorName.Contains("viewer") && x.Action == "list_transactions");
    }

    [Fact]
    public async Task Closed_or_expired_session_and_revoked_permission_take_effect()
    {
        var s = await OpenAsync(_viewer, _a);
        await using var db = Db();
        await A(db).CloseAsync(_viewer, _a, s.AccessId, "c", default);
        var ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _a, s.AccessId, false, "view_summary", null, "r", default));
        Assert.Equal("ACCESS_REQUIRED", ex.Code);

        var s2 = await OpenAsync(_viewer, _a);
        await db.DataAccessSessions.Where(x => x.Id == s2.AccessId).ExecuteUpdateAsync(x => x.SetProperty(p => p.ExpiresAt, DateTimeOffset.UtcNow.AddMinutes(-1)));
        ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _a, s2.AccessId, false, "view_summary", null, "r", default));
        Assert.Equal("ACCESS_REQUIRED", ex.Code);

        // Thu hồi quyền khi phiên còn hạn → bị chặn ngay ở yêu cầu kế tiếp
        var s3 = await OpenAsync(_viewer, _a);
        await A(db).RequireAsync(_viewer, _a, s3.AccessId, false, "view_summary", null, "r", default);
        var roleId = await db.Roles.Where(r => r.Code == "DATA_VIEW").Select(r => r.Id).FirstAsync();
        await new AdminService(db, Perms(db), null!, null!).SetRoleOperationsAsync(roleId, [], default);
        ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _a, s3.AccessId, false, "view_summary", null, "r", default));
        Assert.Equal(403, ex.StatusCode);
    }

    [Fact]
    public async Task Admin_edit_is_off_by_default_and_works_when_enabled_with_reason_and_audit()
    {
        // Cờ tắt (mặc định) → không mở được phiên sửa
        var ex = await Assert.ThrowsAsync<AppException>(() => OpenAsync(_editor, _a, "edit"));
        Assert.Equal("FEATURE_DISABLED", ex.Code);

        _opts.CurrentValue = new WebDataOptions { AdminWriteEnabled = true };
        var s = await OpenAsync(_editor, _a, "edit");
        Assert.True(s.CanEdit);
        var beforeA = await SummaryAsync(_a);
        var beforeB = await SummaryAsync(_b);
        var tx = await GetAsync(_a, _txA);
        Assert.Equal("120000", tx.Amount);

        await using var db = Db();
        var session = await A(db).RequireAsync(_editor, _a, s.AccessId, true, "update_transaction", _txA, "rq", default);
        // Thiếu lý do → 422
        var noReason = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_a, _txA,
            new UpdateTransactionRequest(tx.Version, 1, "100000", _accA, _catA, tx.OccurredAt, tx.Note, null), new(_editor, session.Id, null, "rq"), default));
        Assert.Equal(422, noReason.StatusCode);
        // Dùng ID giao dịch của A trong trang của B → không tìm thấy
        var cross = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateAsync(_b, _txA,
            new UpdateTransactionRequest(tx.Version, 1, "100000", _accB, _catB, tx.OccurredAt, tx.Note, "Sai đối tượng"), new(_editor, session.Id, "Sai đối tượng", "rq"), default));
        Assert.Equal(404, cross.StatusCode);

        var updated = await W(db).UpdateAsync(_a, _txA,
            new UpdateTransactionRequest(tx.Version, 1, "100000", _accA, _catA, tx.OccurredAt, tx.Note, "Người dùng báo nhập nhầm"), new(_editor, session.Id, "Người dùng báo nhập nhầm", "rq"), default);
        Assert.Equal("100000", updated.Amount);

        var afterA = await SummaryAsync(_a);
        var afterB = await SummaryAsync(_b);
        Assert.Equal(decimal.Parse(beforeA.Expense) - 20_000m, decimal.Parse(afterA.Expense));
        Assert.Equal(beforeB.Expense, afterB.Expense);
        Assert.Equal(beforeB.TotalBalance, afterB.TotalBalance);

        var audit = await db.DataAccessAudits.SingleAsync(x => x.Action == "update_transaction" && x.Result == "ok");
        Assert.Equal(_editor, audit.ActorUserId);
        Assert.Equal(_a, audit.OwnerUserId);
        Assert.Equal(_txA, audit.TargetId);
        Assert.Contains("\"120000\"", audit.BeforeJson);
        Assert.Contains("\"100000\"", audit.AfterJson);
        Assert.Contains(_rt.Sent, x => x.User == _a && x.Method == "SyncHint");

        // Tắt cờ khi phiên sửa còn hạn → ghi bị chặn
        _opts.CurrentValue = new WebDataOptions { AdminWriteEnabled = false };
        ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_editor, _a, s.AccessId, true, "update_transaction", _txA, "rq", default));
        Assert.Equal("FEATURE_DISABLED", ex.Code);
    }

    [Fact]
    public async Task Owner_search_masks_email_and_deleted_owner_is_rejected()
    {
        await using var db = Db();
        var list = await A(db).SearchOwnersAsync("web_a", default);
        var a = list.Single(x => x.Id == _a);
        Assert.Equal("a***@web.local", a.EmailMasked);
        await db.Users.Where(u => u.Id == _b).ExecuteUpdateAsync(x => x.SetProperty(u => u.DeletedAt, DateTimeOffset.UtcNow));
        var ex = await Assert.ThrowsAsync<AppException>(() => OpenAsync(_viewer, _b));
        Assert.Equal(404, ex.StatusCode);
    }

    [Fact]
    public async Task Users_paged_returns_total_beyond_200()
    {
        await using var db = Db();
        for (var i = 0; i < 205; i++)
            db.Users.Add(new User { Id = Guid.CreateVersion7(), Email = $"bulk{i}@web.local", Username = $"bulk_{i}", PasswordHash = "x", DisplayName = $"Bulk {i}" });
        await db.SaveChangesAsync();
        var svc = new AdminService(db, Perms(db), null!, null!);
        var p = await svc.GetUsersPagedAsync("bulk_", 3, 100, default);
        Assert.Equal(205, p.TotalCount);
        Assert.Equal(5, p.Items.Count);
        Assert.Equal(200, (await svc.GetUsersAsync("bulk_", default)).Count); // API cũ giữ nguyên giới hạn
    }
}

/// <summary>Bảo vệ backend cho khu quản trị người dùng (phụ lục: tự nâng quyền, admin cuối, thao tác đồng thời).</summary>
public sealed class AdminHardeningTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_AdmH_{Guid.NewGuid():N}";
    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);
    private static AdminService Svc(AppDbContext db) => new(db, new PermissionService(db, new MemoryCache(new MemoryCacheOptions())),
        new LHT.Application.Features.Auth.AuthService(db, null!, TimeProvider.System, new NoopRealtime()), null!);

    private Guid _admin1, _admin2, _mgr, _adminRole, _userRole;

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
        _adminRole = await db.Roles.Where(r => r.Code == Perm.RoleAdmin).Select(r => r.Id).FirstAsync();
        _userRole = await db.Roles.Where(r => r.Code == Perm.RoleUser).Select(r => r.Id).FirstAsync();
        _admin1 = await U(db, "ad1", _adminRole);
        _admin2 = await U(db, "ad2", _adminRole);
        var mgrRole = new Role { Id = Guid.CreateVersion7(), Code = "MGR", Name = "Quản lý tài khoản" };
        db.Roles.Add(mgrRole);
        var op = await db.Operations.FirstAsync(o => o.Code == Perm.QuanTriNguoiDung);
        db.RoleOperations.Add(new RoleOperation { Id = Guid.CreateVersion7(), RoleId = mgrRole.Id, OperationId = op.Id });
        await db.SaveChangesAsync();
        _mgr = await U(db, "mgr", mgrRole.Id);
    }

    public async Task DisposeAsync()
    {
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static async Task<Guid> U(AppDbContext db, string tag, Guid role)
    {
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@adm.local", Username = $"adm_{tag}", PasswordHash = "x", DisplayName = tag });
        db.UserRoles.Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = id, RoleId = role });
        await db.SaveChangesAsync();
        return id;
    }

    [Fact]
    public async Task User_manager_cannot_escalate_to_admin()
    {
        await using var db = Db();
        var ex = await Assert.ThrowsAsync<AppException>(() => Svc(db).SetUserRolesAsync(_mgr, [_adminRole], default, _mgr));
        Assert.Equal(403, ex.StatusCode);
        ex = await Assert.ThrowsAsync<AppException>(() => Svc(db).CreateUserAsync(new CreateUserRequest("x@adm.local", "adm_x", "X", "secret1", [_adminRole]), default, _mgr));
        Assert.Equal(403, ex.StatusCode);
        // Vai trò USER (quyền người dùng) cũng vượt quyền quản lý tài khoản → bị chặn; admin (có quyền Vai trò) gán được
        await Svc(db).SetUserRolesAsync(_mgr, [_adminRole], default, _admin1);
    }

    [Fact]
    public async Task Last_active_admin_is_protected_even_when_other_admin_is_locked()
    {
        await using var db = Db();
        await db.Users.Where(u => u.Id == _admin2).ExecuteUpdateAsync(x => x.SetProperty(u => u.IsLocked, true));
        var ex = await Assert.ThrowsAsync<AppException>(() => Svc(db).SetUserRolesAsync(_admin1, [_userRole], default, _admin1));
        Assert.Equal(409, ex.StatusCode);
    }

    [Fact]
    public async Task Concurrent_mutual_lock_keeps_one_active_admin()
    {
        var t1 = Task.Run(async () => { await using var db = Db(); await Svc(db).SetLockedAsync(_admin1, _admin2, true, default); });
        var t2 = Task.Run(async () => { await using var db = Db(); await Svc(db).SetLockedAsync(_admin2, _admin1, true, default); });
        try { await Task.WhenAll(t1, t2); } catch (AppException) { }
        await using var check = Db();
        Assert.True(await check.Users.CountAsync(u => (u.Id == _admin1 || u.Id == _admin2) && !u.IsLocked) >= 1);
    }
}
