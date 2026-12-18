using System.Text.Json;
using LHT.Application.Abstractions;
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
using Xunit;

namespace LHT.Tests;

/// <summary>Kho tệp trong bộ nhớ cho test ảnh (đường dẫn → nội dung).</summary>
internal sealed class MemoryFileStorage : IFileStorage
{
    public readonly Dictionary<string, byte[]> Files = [];
    public Task<string> SaveAsync(Guid userId, Guid fileId, string extension, Stream content, CancellationToken ct = default) => Task.FromResult($"{userId}/{fileId}{extension}");
    public Task<Stream?> OpenReadAsync(string path, CancellationToken ct = default)
        => Task.FromResult<Stream?>(Files.TryGetValue(path, out var b) ? new MemoryStream(b) : null);
    public Task DeleteAsync(string path, CancellationToken ct = default) { Files.Remove(path); return Task.CompletedTask; }
}

/// <summary>
/// Web V2 trên SQL Server thật: toàn bộ lịch sử (1.001 giao dịch / 3 năm), cơ cấu chi có nhóm "Khác" khớp bộ lọc, xu hướng 6 kỳ theo ngày bắt đầu kỳ,
/// quyền thêm / sửa / xoá tách riêng cho quản trị viên, vòng thêm → sửa → xoá mềm với tổng và đồng bộ, ảnh giao dịch theo chủ / giao dịch / quyền.
/// </summary>
public sealed class WebDataV2Tests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_WebV2_{Guid.NewGuid():N}";
    private readonly MemoryCache _cache = new(new MemoryCacheOptions());
    private readonly TestOptionsMonitor<WebDataOptions> _opts = new(new WebDataOptions());
    private readonly RecordingRealtime _rt = new();
    private readonly MemoryFileStorage _files = new();
    private const string Tz = "Asia/Ho_Chi_Minh";
    private static readonly TimeSpan Vn = TimeSpan.FromHours(7);

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private PermissionService Perms(AppDbContext db) => new(db, _cache);
    private static FinanceQueryService Q(AppDbContext db) => new(db, TimeProvider.System);
    private TransactionWriteService W(AppDbContext db) => new(db, TimeProvider.System, _rt, Q(db));
    private DataAccessService A(AppDbContext db) => new(db, Perms(db), TimeProvider.System, _opts);
    private TransactionImageService I(AppDbContext db) => new(db, _files, Q(db));
    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());

    private Guid _a, _b, _viewer, _creator, _full, _imageViewer, _accA, _accB, _catB;

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
        _a = await UserAsync(db, "a");
        _b = await UserAsync(db, "b");
        _viewer = await UserAsync(db, "viewer");
        _creator = await UserAsync(db, "creator");
        _full = await UserAsync(db, "full");
        _imageViewer = await UserAsync(db, "img");
        await RoleAsync(db, "V2_VIEW", _viewer, Perm.QuanTriDuLieuGiaoDichXem);
        await RoleAsync(db, "V2_CREATE", _creator, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuGiaoDichTao);
        await RoleAsync(db, "V2_FULL", _full, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuGiaoDichTao, Perm.QuanTriDuLieuGiaoDichSua, Perm.QuanTriDuLieuGiaoDichXoa);
        await RoleAsync(db, "V2_IMG", _imageViewer, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuGiaoDichAnh);
        _accA = await AccountAsync(db, _a, "Ví A");
        _accB = await AccountAsync(db, _b, "Ví B");
        _catB = await CategoryAsync(db, _b, "Ăn B", CategoryType.Expense);
    }

    public async Task DisposeAsync()
    {
        _cache.Dispose();
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static async Task<Guid> UserAsync(AppDbContext db, string tag)
    {
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@v2.local", Username = $"v2_{tag}", PasswordHash = "x", DisplayName = $"V2 {tag}" });
        await db.SaveChangesAsync();
        return id;
    }

    private static async Task RoleAsync(AppDbContext db, string code, Guid user, params string[] ops)
    {
        var role = new Role { Id = Guid.CreateVersion7(), Code = code, Name = code };
        db.Roles.Add(role);
        var found = await db.Operations.Where(o => ops.Contains(o.Code)).ToListAsync();
        Assert.Equal(ops.Length, found.Count); // mã quyền tồn tại thật trong catalog
        foreach (var op in found) db.RoleOperations.Add(new RoleOperation { Id = Guid.CreateVersion7(), RoleId = role.Id, OperationId = op.Id });
        db.UserRoles.Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = user, RoleId = role.Id });
        await db.SaveChangesAsync();
    }

    private static async Task<Guid> AccountAsync(AppDbContext db, Guid owner, string name, bool archived = false, decimal opening = 0)
    {
        var a = new Account { Id = Guid.CreateVersion7(), UserId = owner, Name = name, Type = AccountType.Cash, CurrencyCode = "VND", IsArchived = archived, OpeningBalance = opening };
        db.Add(a);
        await db.SaveChangesAsync();
        return a.Id;
    }

    private static async Task<Guid> CategoryAsync(AppDbContext db, Guid owner, string name, CategoryType type, Guid? parent = null)
    {
        var c = new Category { Id = Guid.CreateVersion7(), UserId = owner, Name = name, Type = type, ParentId = parent };
        db.Add(c);
        await db.SaveChangesAsync();
        return c.Id;
    }

    private static Transaction Tx(Guid owner, Guid acc, Guid? cat, TransactionType type, decimal amount, DateTimeOffset at)
        => new() { Id = Guid.CreateVersion7(), UserId = owner, AccountId = acc, CategoryId = cat, Type = type, Amount = amount, CurrencyCode = "VND", OccurredAt = at };

    private async Task<DataAccessDto> OpenAsync(Guid actor, Guid owner, string mode)
    {
        await using var db = Db();
        return await A(db).OpenAsync(actor, owner, new OpenDataAccessRequest("Kiểm tra theo yêu cầu người dùng", mode, null), null, "rq", default);
    }

    // ------------------------------------------------------------------ Toàn bộ lịch sử

    [Fact]
    public async Task All_time_history_pages_through_1001_transactions_over_three_years_with_totals()
    {
        await using (var db = Db())
        {
            var archived = await AccountAsync(db, _a, "Ví cũ", archived: true);
            var cat = await CategoryAsync(db, _a, "Chi tiêu", CategoryType.Expense);
            var inc = await CategoryAsync(db, _a, "Thu nhập", CategoryType.Income);
            var start = new DateTimeOffset(2023, 1, 10, 8, 0, 0, Vn);
            decimal income = 0, expense = 0;
            for (var i = 0; i < 1001; i++)
            {
                // Mỗi 3 dòng cùng thời điểm (thứ tự ổn định nhờ Id); trải ~3 năm; không có dòng nào trong tháng hiện tại
                var at = start.AddDays(i / 3 * 3);
                var isIncome = i % 4 == 0;
                var amount = 1000m + i;
                if (isIncome) income += amount; else expense += amount;
                db.Add(Tx(_a, i % 5 == 0 ? archived : _accA, isIncome ? inc : cat, isIncome ? TransactionType.Income : TransactionType.Expense, amount, at));
            }
            // Chuyển khoản nội bộ: có trong lịch sử nhưng KHÔNG cộng vào thu / chi
            db.Add(new Transaction { Id = Guid.CreateVersion7(), UserId = _a, AccountId = _accA, ToAccountId = archived, Type = TransactionType.Transfer, Amount = 5_000_000, CurrencyCode = "VND", OccurredAt = start.AddDays(1) });
            // Dòng đã xoá mềm: không tính
            var gone = Tx(_a, _accA, cat, TransactionType.Expense, 9_999_999, start.AddDays(2));
            gone.DeletedAt = DateTimeOffset.UtcNow;
            db.Add(gone);
            await db.SaveChangesAsync();

            // Tháng hiện tại trống
            var now = DateTimeOffset.UtcNow;
            var month = await Q(db).ListAsync(_a, new TransactionQuery { From = new DateTimeOffset(now.Year, now.Month, 1, 0, 0, 0, Vn), ToExclusive = new DateTimeOffset(now.Year, now.Month, 1, 0, 0, 0, Vn).AddMonths(1) }, 100, default);
            Assert.Equal(0, month.TotalCount);

            var seen = new List<Guid>();
            DateTimeOffset? prev = null;
            TransactionPageDto page;
            var p = 1;
            do
            {
                // allTime bỏ qua mọi khoảng ngày được gửi kèm (không tự gán tháng hiện tại)
                page = await Q(db).ListAsync(_a, new TransactionQuery { AllTime = true, From = now.AddDays(-1), ToExclusive = now, Page = p++, PageSize = 100 }, 100, default);
                Assert.Equal(1002, page.TotalCount);
                Assert.Equal(Money.Format(income), page.Income);
                Assert.Equal(Money.Format(expense), page.Expense);
                Assert.Equal(Money.Format(income - expense), page.Net);
                foreach (var t in page.Items)
                {
                    if (prev is { } pv) Assert.True(t.OccurredAt <= pv); // mới nhất trước
                    prev = t.OccurredAt;
                    seen.Add(t.Id);
                }
            } while (page.Items.Count == 100);
            Assert.Equal(1002, seen.Count);
            Assert.Equal(1002, seen.Distinct().Count()); // không trùng / sót khi nhiều dòng cùng thời điểm
            Assert.Equal(start, (await Q(db).GetAsync(_a, seen[^1], default)).OccurredAt); // mở được khoản cũ nhất

            // Lọc theo nguồn đã lưu trữ: gồm cả chuyển khoản vào
            var arch = await Q(db).ListAsync(_a, new TransactionQuery { AllTime = true, AccountId = archived, PageSize = 10 }, 100, default);
            Assert.Equal(1001 / 5 + 1 + 1, arch.TotalCount);
        }

        // Quản trị viên chỉ xem (cờ ghi tắt) đọc được toàn bộ lịch sử; B không lẫn dữ liệu A
        var s = await OpenAsync(_viewer, _a, "view");
        await using (var db = Db())
        {
            await A(db).RequireAsync(_viewer, _a, s.AccessId, false, "list_transactions", null, "r", default);
            var all = await Q(db).ListAsync(_a, new TransactionQuery { AllTime = true, PageSize = 100 }, 100, false, default);
            Assert.Equal(1002, all.TotalCount);
            Assert.All(all.Items, t => Assert.Null(t.ImageCount)); // không có quyền ảnh → không lộ số ảnh
            await Assert.ThrowsAsync<AppException>(() => Q(db).ListAsync(_a, new TransactionQuery { AllTime = true, HasImages = true }, 100, false, default));
            var b = await Q(db).ListAsync(_b, new TransactionQuery { AllTime = true }, 100, default);
            Assert.Equal(0, b.TotalCount);
            var ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _b, s.AccessId, false, "list_transactions", null, "r", default));
            Assert.Equal("ACCESS_REQUIRED", ex.Code);
        }
    }

    // ------------------------------------------------------------------ Cơ cấu chi + nhóm "Khác"

    [Fact]
    public async Task Expense_slices_sum_to_total_and_other_filter_returns_exactly_the_remainder()
    {
        var from = new DateTimeOffset(2026, 10, 1, 0, 0, 0, Vn);
        var to = from.AddMonths(1);
        await using var db = Db();
        var cats = new List<Guid>();
        for (var i = 0; i < 10; i++) cats.Add(await CategoryAsync(db, _a, $"Nhóm {i}", CategoryType.Expense));
        var child = await CategoryAsync(db, _a, "Con của nhóm 9", CategoryType.Expense, cats[9]);
        var deleted = await CategoryAsync(db, _a, "Đã xoá", CategoryType.Expense);
        for (var i = 0; i < 10; i++) db.Add(Tx(_a, _accA, cats[i], TransactionType.Expense, (i + 1) * 10_000m, from.AddDays(i)));
        db.Add(Tx(_a, _accA, child, TransactionType.Expense, 1_000m, from.AddDays(1)));       // cộng vào nhóm 9 (cha)
        db.Add(Tx(_a, _accA, null, TransactionType.Expense, 3_000m, from.AddDays(2)));        // chưa phân loại
        db.Add(Tx(_a, _accA, deleted, TransactionType.Expense, 2_000m, from.AddDays(3)));     // danh mục bị xoá → chưa phân loại
        db.Add(Tx(_a, _accA, cats[0], TransactionType.Expense, 777m, to.AddDays(1)));         // ngoài kỳ
        await db.SaveChangesAsync();
        await db.Categories.Where(c => c.Id == deleted).ExecuteUpdateAsync(x => x.SetProperty(c => c.DeletedAt, DateTimeOffset.UtcNow));

        var s = await Q(db).SummaryAsync(_a, from, to, Tz, false, default);
        Assert.Equal(FinanceQueryService.MaxSlices, s.TopExpenseCategories.Count);
        Assert.Equal("other", s.TopExpenseCategories[^1].Kind);
        Assert.Equal(decimal.Parse(s.Expense), s.TopExpenseCategories.Sum(x => decimal.Parse(x.Amount)));
        Assert.Equal(cats[9], s.TopExpenseCategories[0].CategoryId);
        Assert.Equal("101000", s.TopExpenseCategories[0].Amount);
        Assert.Equal(2, s.TopExpenseCategories[0].Count);

        // Bấm từng lát → danh sách cùng kỳ có tổng chi đúng bằng lát (kể cả "Khác" và "Chưa phân loại")
        var unc = await Q(db).ListAsync(_a, new TransactionQuery { From = from, ToExclusive = to, CategoryGroup = "uncategorized" }, 100, default);
        Assert.Equal("5000", unc.Expense);
        Assert.Equal(2, unc.TotalCount);
        var other = await Q(db).ListAsync(_a, new TransactionQuery { From = from, ToExclusive = to, CategoryGroup = "other", PageSize = 1 }, 100, default);
        Assert.Equal(s.TopExpenseCategories[^1].Amount, other.Expense);
        Assert.Equal(s.TopExpenseCategories[^1].Count, other.TotalCount);
        foreach (var slice in s.TopExpenseCategories.Where(x => x.Kind == "category"))
        {
            var l = await Q(db).ListAsync(_a, new TransactionQuery { From = from, ToExclusive = to, Type = 1, CategoryId = slice.CategoryId }, 100, default);
            Assert.Equal(slice.Amount, l.Expense);
        }
        Assert.Contains(s.CategoryStats!, x => x.CategoryId == cats[9] && x.Count == 2);

        var bad = await Assert.ThrowsAsync<AppException>(() => Q(db).ListAsync(_a, new TransactionQuery { CategoryGroup = "x" }, 100, default));
        Assert.Equal(422, bad.StatusCode);
    }

    // ------------------------------------------------------------------ Xu hướng

    [Fact]
    public async Task Trends_follow_month_start_day_include_empty_periods_and_exclude_transfers()
    {
        await using var db = Db();
        db.Add(new AppSettings { Id = Guid.CreateVersion7(), UserId = _a, BaseCurrencyCode = "VND", FinanceMonthStartDay = 15 });
        var cat = await CategoryAsync(db, _a, "Chi", CategoryType.Expense);
        db.Add(Tx(_a, _accA, cat, TransactionType.Expense, 100m, new DateTimeOffset(2026, 11, 14, 23, 59, 0, Vn))); // kỳ 2026-10 (15/10–14/11)
        db.Add(Tx(_a, _accA, cat, TransactionType.Expense, 200m, new DateTimeOffset(2026, 11, 15, 0, 0, 0, Vn)));   // kỳ 2026-11
        db.Add(Tx(_a, _accA, null, TransactionType.Income, 500m, new DateTimeOffset(2026, 12, 1, 0, 0, 0, Vn)));    // kỳ 2026-11
        db.Add(new Transaction { Id = Guid.CreateVersion7(), UserId = _a, AccountId = _accA, ToAccountId = _accA, Type = TransactionType.Transfer, Amount = 9_000, CurrencyCode = "VND", OccurredAt = new DateTimeOffset(2026, 12, 1, 0, 0, 0, Vn) });
        await db.SaveChangesAsync();

        var t = await Q(db).TrendsAsync(_a, "2026-11", 6, Tz, default);
        Assert.Equal(15, t.MonthStartDay);
        Assert.Equal(["2026-06", "2026-07", "2026-08", "2026-09", "2026-10", "2026-11"], t.Points.Select(p => p.Key));
        Assert.Equal(new DateTimeOffset(2026, 11, 15, 0, 0, 0, Vn), t.Points[^1].From);
        Assert.Equal("100", t.Points[4].Expense);
        Assert.Equal("200", t.Points[5].Expense);
        Assert.Equal("500", t.Points[5].Income);
        Assert.Equal("300", t.Points[5].Net);
        Assert.Equal("0", t.Points[0].Income); // kỳ trống vẫn có mặt
        // Cột của kỳ = summary cùng kỳ
        var p5 = t.Points[5];
        var sum = await Q(db).SummaryAsync(_a, p5.From, p5.ToExclusive, Tz, false, default);
        Assert.Equal(sum.Expense, p5.Expense);
        Assert.Equal(sum.Income, p5.Income);

        await Assert.ThrowsAsync<AppException>(() => Q(db).TrendsAsync(_a, "2026-13", 6, Tz, default));
        await Assert.ThrowsAsync<AppException>(() => Q(db).TrendsAsync(_a, "2026-11", 100, Tz, default));
    }

    // ------------------------------------------------------------------ Quyền ghi tách riêng + vòng thêm / sửa / xoá

    [Fact]
    public async Task Write_session_needs_view_plus_any_write_permission_and_each_action_checks_its_own()
    {
        // Cờ tắt: kể cả quyền đầy đủ cũng không mở được phiên ghi; chỉ xem không cần cờ
        var off = await Assert.ThrowsAsync<AppException>(() => OpenAsync(_full, _a, "edit"));
        Assert.Equal("FEATURE_DISABLED", off.Code);
        Assert.False((await OpenAsync(_viewer, _a, "view")).CanCreate);

        _opts.CurrentValue = new WebDataOptions { AdminWriteEnabled = true };
        var denied = await Assert.ThrowsAsync<AppException>(() => OpenAsync(_viewer, _a, "edit"));
        Assert.Equal(403, denied.StatusCode);

        // Chỉ có quyền thêm → mở được phiên ghi, thêm được, nhưng KHÔNG sửa / xoá được
        var cs = await OpenAsync(_creator, _a, "edit");
        Assert.True(cs.CanCreate);
        Assert.False(cs.CanEdit);
        Assert.False(cs.CanDelete);
        await using (var db = Db())
        {
            var caps = await A(db).CapabilitiesAsync(_creator, default);
            Assert.True(caps.CanCreate && !caps.CanEdit && !caps.CanDelete && caps.HasWritePermission);
            await A(db).RequireAsync(_creator, _a, cs.AccessId, Perm.QuanTriDuLieuGiaoDichTao, "create_transaction", null, "r", default);
            foreach (var p in new[] { Perm.QuanTriDuLieuGiaoDichSua, Perm.QuanTriDuLieuGiaoDichXoa })
            {
                var ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_creator, _a, cs.AccessId, p, "x", null, "r", default));
                Assert.Equal(403, ex.StatusCode);
            }
        }
        // Phiên chỉ xem của người có quyền đầy đủ → không ghi được
        var view = await OpenAsync(_full, _a, "view");
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_full, _a, view.AccessId, Perm.QuanTriDuLieuGiaoDichTao, "create_transaction", null, "r", default));
            Assert.Equal(403, ex.StatusCode);
        }
    }

    [Fact]
    public async Task Admin_add_120k_edit_to_100k_then_soft_delete_moves_totals_syncs_and_leaves_b_untouched()
    {
        _opts.CurrentValue = new WebDataOptions { AdminWriteEnabled = true };
        Guid cat;
        await using (var db = Db()) cat = await CategoryAsync(db, _a, "Ăn uống", CategoryType.Expense);
        var from = new DateTimeOffset(2026, 12, 1, 0, 0, 0, Vn);
        var to = from.AddMonths(1);
        async Task<decimal> ExpenseA() { await using var d = Db(); return decimal.Parse((await Q(d).SummaryAsync(_a, from, to, Tz, true, default)).Expense); }
        async Task<string?> BalanceB() { await using var d = Db(); return (await Q(d).SummaryAsync(_b, from, to, Tz, true, default)).TotalBalance; }
        var e0 = await ExpenseA();
        var b0 = await BalanceB();
        var s = await OpenAsync(_full, _a, "edit");
        var id = Guid.CreateVersion7();
        var ctx = new WriteContext(_full, s.AccessId, "Người dùng nhờ nhập hộ", "rq");

        await using var db2 = Db();
        // Thiếu lý do → 422; tham chiếu của B → 422; gửi lại cùng Id → không trùng
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => W(db2).CreateAsync(_a, new CreateTransactionRequest(id, 1, "120000", _accA, cat, from.AddDays(2), null), ctx with { Reason = null }, default))).StatusCode);
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => W(db2).CreateAsync(_a, new CreateTransactionRequest(id, 1, "120000", _accA, _catB, from.AddDays(2), null), ctx, default))).StatusCode);
        var created = await W(db2).CreateAsync(_a, new CreateTransactionRequest(id, 1, "120000", _accA, cat, from.AddDays(2), "Ăn trưa", ctx.Reason), ctx, default);
        await W(db2).CreateAsync(_a, new CreateTransactionRequest(id, 1, "120000", _accA, cat, from.AddDays(2), "Ăn trưa", ctx.Reason), ctx, default);
        Assert.Equal(e0 + 120_000, await ExpenseA());

        var upd = await W(db2).UpdateAsync(_a, id, new UpdateTransactionRequest(created.Version, 1, "100000", _accA, cat, created.OccurredAt, created.Note, "Sửa số tiền"), ctx with { Reason = "Sửa số tiền" }, default);
        Assert.Equal(e0 + 100_000, await ExpenseA());

        // Xoá bằng version cũ → 409; đúng version → xoá mềm, về ban đầu
        Assert.Equal(409, (await Assert.ThrowsAsync<AppException>(() => W(db2).DeleteAsync(_a, id, new DeleteTransactionRequest(created.Version, "Xoá"), ctx with { Reason = "Xoá nhầm" }, default))).StatusCode);
        await W(db2).DeleteAsync(_a, id, new DeleteTransactionRequest(upd.Version, "Người dùng yêu cầu xoá"), ctx with { Reason = "Người dùng yêu cầu xoá" }, default);
        Assert.Equal(e0, await ExpenseA());
        Assert.Equal(b0, await BalanceB());

        var audits = await db2.DataAccessAudits.Where(a => a.TargetId == id && a.Result == "ok").Select(a => a.Action).ToListAsync();
        Assert.Contains("create_transaction", audits);
        Assert.Contains("update_transaction", audits);
        Assert.Contains("delete_transaction", audits);
        Assert.True(_rt.Sent.Count(x => x.User == _a && x.Method == "SyncHint") >= 3);
        Assert.DoesNotContain(_rt.Sent, x => x.User == _b);

        // Điện thoại offline còn bản cũ (revision 2) gửi lên sau khi web xoá → bị từ chối, dòng không sống lại
        var row = await db2.Transactions.IgnoreQueryFilters().AsNoTracking().SingleAsync(t => t.Id == id);
        Assert.NotNull(row.DeletedAt);
        var stale = JsonSerializer.SerializeToElement(new Dictionary<string, object?>
        {
            ["id"] = id, ["type"] = 1, ["amount"] = 100000m, ["currencyCode"] = "VND", ["accountId"] = _accA, ["categoryId"] = cat,
            ["occurredAt"] = created.OccurredAt, ["createdAt"] = created.CreatedAt, ["updatedAt"] = DateTimeOffset.UtcNow, ["revision"] = upd.Revision,
        }, SyncService.Json);
        var res = await Sync(db2).PushAsync(_a, new SyncPushRequest([new SyncChange("transactions", stale)]), default);
        Assert.Equal("revision_conflict", res.Rejected.Single().Reason);
        Assert.Equal(e0, await ExpenseA());

        // Không xoá được chuyển khoản (thao tác bị khoá)
        var transfer = new Transaction { Id = Guid.CreateVersion7(), UserId = _a, AccountId = _accA, ToAccountId = _accA, Type = TransactionType.Transfer, Amount = 1, CurrencyCode = "VND", OccurredAt = from };
        db2.Add(transfer);
        await db2.SaveChangesAsync();
        var tdto = await Q(db2).GetAsync(_a, transfer.Id, default);
        Assert.False(tdto.Editable);
        Assert.Equal("LOCKED", (await Assert.ThrowsAsync<AppException>(() => W(db2).DeleteAsync(_a, transfer.Id, new DeleteTransactionRequest(tdto.Version, "x"), ctx, default))).Code);
    }

    // ------------------------------------------------------------------ Ảnh giao dịch

    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, (byte)'J', (byte)'F', (byte)'I', (byte)'F'];

    private async Task<(Guid File, Guid Att)> ImageAsync(AppDbContext db, Guid owner, Guid txId, byte[]? bytes, int order = 0, string mime = "image/jpeg")
    {
        var fid = Guid.CreateVersion7();
        var path = $"{owner}/{fid}.jpg";
        if (bytes is not null) _files.Files[path] = bytes;
        db.Add(new StoredFile { Id = fid, UserId = owner, Path = path, MimeType = mime, Size = bytes?.Length ?? 0 });
        var att = new Attachment { Id = Guid.CreateVersion7(), UserId = owner, OwnerType = AttachmentOwnerType.Transaction, OwnerId = txId, FileId = fid, SortOrder = order };
        db.Add(att);
        await db.SaveChangesAsync();
        return (fid, att.Id);
    }

    [Fact]
    public async Task Images_are_counted_listed_and_served_only_for_the_right_owner_transaction_and_permission()
    {
        await using var db = Db();
        var cat = await CategoryAsync(db, _a, "Mua sắm", CategoryType.Expense);
        var tx = Tx(_a, _accA, cat, TransactionType.Expense, 50_000, new DateTimeOffset(2026, 12, 3, 9, 0, 0, Vn));
        var other = Tx(_a, _accA, cat, TransactionType.Expense, 10_000, new DateTimeOffset(2026, 12, 4, 9, 0, 0, Vn));
        var txB = Tx(_b, _accB, _catB, TransactionType.Expense, 1_000, new DateTimeOffset(2026, 12, 4, 9, 0, 0, Vn));
        db.AddRange(tx, other, txB);
        await db.SaveChangesAsync();
        var (_, a1) = await ImageAsync(db, _a, tx.Id, Jpeg, 1);
        var (_, a0) = await ImageAsync(db, _a, tx.Id, Jpeg, 0);
        var (_, gone) = await ImageAsync(db, _a, tx.Id, null, 2);                                 // tệp mất trên ổ đĩa
        var (_, html) = await ImageAsync(db, _a, tx.Id, "<html>x</html>"u8.ToArray(), 3);         // nội dung không phải ảnh
        var (_, deleted) = await ImageAsync(db, _a, tx.Id, Jpeg, 4);
        await db.Attachments.Where(a => a.Id == deleted).ExecuteUpdateAsync(x => x.SetProperty(a => a.DeletedAt, DateTimeOffset.UtcNow));
        var (_, onB) = await ImageAsync(db, _b, txB.Id, Jpeg);

        // Đếm theo nhóm, bỏ ảnh đã xoá; lọc "có ảnh"
        var page = await Q(db).ListAsync(_a, new TransactionQuery { AllTime = true }, 100, default);
        Assert.Equal(4, page.Items.Single(t => t.Id == tx.Id).ImageCount);
        Assert.Equal(0, page.Items.Single(t => t.Id == other.Id).ImageCount);
        var withImg = await Q(db).ListAsync(_a, new TransactionQuery { AllTime = true, HasImages = true }, 100, default);
        Assert.Equal(tx.Id, withImg.Items.Single().Id);

        var list = await I(db).ListAsync(_a, tx.Id, default);
        Assert.Equal([a0, a1, gone, html], list.Select(x => x.Id));
        var (bytes, mime) = await I(db).OpenAsync(_a, tx.Id, a0, default);
        Assert.Equal("image/jpeg", mime);
        Assert.Equal(Jpeg, bytes);
        Assert.Equal(410, (await Assert.ThrowsAsync<AppException>(() => I(db).OpenAsync(_a, tx.Id, gone, default))).StatusCode);
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => I(db).OpenAsync(_a, tx.Id, html, default))).StatusCode);
        // Đúng ID ảnh nhưng sai giao dịch / sai chủ / đã xoá → 404
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => I(db).OpenAsync(_a, other.Id, a0, default))).StatusCode);
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => I(db).OpenAsync(_b, tx.Id, a0, default))).StatusCode);
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => I(db).OpenAsync(_a, txB.Id, onB, default))).StatusCode);
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => I(db).OpenAsync(_a, tx.Id, deleted, default))).StatusCode);
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => I(db).ListAsync(_b, tx.Id, default))).StatusCode);

        // Sửa số tiền trên web không làm mất liên kết ảnh
        var dto = await Q(db).GetAsync(_a, tx.Id, default);
        await W(db).UpdateAsync(_a, tx.Id, new UpdateTransactionRequest(dto.Version, 1, "45000", _accA, cat, dto.OccurredAt, null, null), new(_a, null, null, null), default);
        Assert.Equal(4, (await Q(db).GetAsync(_a, tx.Id, default)).ImageCount);

        // Quản trị viên: cần quyền xem ảnh riêng (chỉ quyền xem giao dịch → 403), lượt xem ảnh được ghi nhật ký
        var vs = await OpenAsync(_viewer, _a, "view");
        Assert.False(vs.CanViewImages);
        Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _a, vs.AccessId, Perm.QuanTriDuLieuGiaoDichAnh, "view_image", tx.Id, "r", default))).StatusCode);
        var ims = await OpenAsync(_imageViewer, _a, "view");
        Assert.True(ims.CanViewImages);
        await A(db).RequireAsync(_imageViewer, _a, ims.AccessId, Perm.QuanTriDuLieuGiaoDichAnh, "view_image", tx.Id, "r", default);
        Assert.True(await db.DataAccessAudits.AnyAsync(a => a.ActorUserId == _imageViewer && a.Action == "view_image" && a.Result == "ok" && a.TargetId == tx.Id));
        // Phiên của A không dùng được cho B
        Assert.Equal("ACCESS_REQUIRED", (await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_imageViewer, _b, ims.AccessId, Perm.QuanTriDuLieuGiaoDichAnh, "view_image", txB.Id, "r", default))).Code);
    }

    [Fact]
    public async Task Image_permission_is_not_auto_granted_to_admin()
    {
        await using var db = Db();
        var adminRole = await db.Roles.SingleAsync(r => r.Code == Perm.RoleAdmin);
        var granted = await (from ro in db.RoleOperations join o in db.Operations on ro.OperationId equals o.Id where ro.RoleId == adminRole.Id select o.Code).ToListAsync();
        foreach (var code in Perm.NotAutoGranted) Assert.DoesNotContain(code, granted);
        Assert.Contains(Perm.QuanTriDuLieuGiaoDichAnh, Perm.NotAutoGranted);
    }
}
