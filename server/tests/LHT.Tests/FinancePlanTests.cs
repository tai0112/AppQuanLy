using System.Reflection;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Api.Controllers;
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

/// <summary>
/// Web V4 đợt C · Kế hoạch (định mức + hũ) trên SQL Server thật: quyền (không quyền / chính chủ / quản trị thiếu quyền riêng / đủ quyền + phiên),
/// phép tính định mức khớp app (vượt, chưa có hạn mức, tỷ giá có / thiếu, loại chuyển khoản và thu, danh mục cha / con, tuần / ngày / năm / kỳ ngày 15),
/// nạp / rút hũ qua quy tắc nghiệp vụ không ghi trùng, xung đột phiên bản và thay đổi web xuất hiện ở /sync/pull (revision chặn thiết bị cũ).
/// </summary>
public sealed class FinancePlanTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Plan_{Guid.NewGuid():N}";
    private readonly MemoryCache _cache = new(new MemoryCacheOptions());
    private readonly TestOptionsMonitor<WebDataOptions> _opts = new(new WebDataOptions());
    private readonly RecordingRealtime _rt = new();
    private const string Tz = "Asia/Ho_Chi_Minh";
    private static readonly TimeSpan Vn = TimeSpan.FromHours(7);
    /// <summary>Mốc xem: thứ Sáu 20/11/2026 12:00 (+07) → tuần 16–22/11, kỳ tháng 1–30/11, năm 2026.</summary>
    private static readonly DateTimeOffset At = new(2026, 11, 20, 12, 0, 0, Vn);

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private static FinanceQueryService Q(AppDbContext db) => new(db, TimeProvider.System);
    private PlanWriteService W(AppDbContext db) => new(db, TimeProvider.System, _rt, Q(db));
    private DataAccessService A(AppDbContext db) => new(db, new PermissionService(db, _cache), TimeProvider.System, _opts);
    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());

    private Guid _u, _other, _admin, _viewer, _budgetViewer, _jarViewer;
    private Guid _wallet, _usdAcc, _archived, _food, _coffee, _shop, _move, _salary;

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
        _u = await UserAsync(db, "u", Perm.RoleUser);
        _other = await UserAsync(db, "other");
        _admin = await UserAsync(db, "admin", Perm.RoleAdmin);
        _viewer = await UserAsync(db, "viewer");
        _budgetViewer = await UserAsync(db, "bviewer");
        _jarViewer = await UserAsync(db, "jviewer");
        await RoleAsync(db, "P_VIEW", _viewer, Perm.QuanTriDuLieuGiaoDichXem);
        await RoleAsync(db, "P_BUDGET", _budgetViewer, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuNganSachXem);
        await RoleAsync(db, "P_JAR", _jarViewer, Perm.QuanTriDuLieuGiaoDichXem, Perm.QuanTriDuLieuHuXem);

        db.AddRange(
            new Currency { Id = Guid.CreateVersion7(), UserId = _u, Code = "VND", Name = "Việt Nam đồng", Symbol = "₫", Decimals = 0 },
            new Currency { Id = Guid.CreateVersion7(), UserId = _u, Code = "USD", Name = "Đô la Mỹ", Symbol = "$", Decimals = 2 },
            new Currency { Id = Guid.CreateVersion7(), UserId = _u, Code = "EUR", Name = "Euro", Symbol = "€", Decimals = 2 },
            new ExchangeRate { Id = Guid.CreateVersion7(), UserId = _u, FromCode = "USD", ToCode = "VND", Rate = 25_000m, EffectiveDate = new DateOnly(2026, 11, 1) });
        _wallet = Acc(db, "Ví", "VND");
        _usdAcc = Acc(db, "Ví USD", "USD");
        _archived = Acc(db, "Ví cũ", "VND", archived: true);
        _food = Cat(db, "Ăn uống", CategoryType.Expense);
        _coffee = Cat(db, "Cà phê", CategoryType.Expense, _food);
        _shop = Cat(db, "Mua sắm", CategoryType.Expense);
        _move = Cat(db, "Di chuyển", CategoryType.Expense);
        _salary = Cat(db, "Lương", CategoryType.Income);
        await db.SaveChangesAsync();

        Tx(db, TransactionType.Expense, 300_000m, "VND", _wallet, _food, D(3));
        Tx(db, TransactionType.Expense, 50_000m, "VND", _wallet, _coffee, D(10));
        Tx(db, TransactionType.Expense, 700_000m, "VND", _wallet, _shop, D(12));
        Tx(db, TransactionType.Expense, 120_000m, "VND", _wallet, _move, D(17));
        Tx(db, TransactionType.Expense, 10m, "USD", _usdAcc, _food, D(16));           // 250.000 ₫ theo tỷ giá 01/11
        Tx(db, TransactionType.Expense, 5m, "EUR", _wallet, _food, D(18));            // thiếu tỷ giá EUR → không cộng 1:1
        Tx(db, TransactionType.Expense, 30_000m, "VND", _wallet, null, D(18));        // chưa phân loại
        Tx(db, TransactionType.Income, 5_000_000m, "VND", _wallet, _salary, D(5));     // thu: không tính
        db.Add(new Transaction { Id = Guid.CreateVersion7(), UserId = _u, Type = TransactionType.Transfer, Amount = 1_000_000m, CurrencyCode = "VND", AccountId = _wallet, ToAccountId = _archived, OccurredAt = D(19) });
        Tx(db, TransactionType.Expense, 999_000m, "VND", _wallet, _food, new DateTimeOffset(2026, 10, 31, 23, 59, 0, Vn)); // kỳ trước
        Tx(db, TransactionType.Expense, 80_000m, "VND", _wallet, _food, new DateTimeOffset(2026, 12, 1, 0, 0, 0, Vn));     // đúng mốc cuối kỳ: không tính
        Tx(db, TransactionType.Expense, 1m, "VND", _wallet, _food, D(4), owner: _other); // người khác
        await db.SaveChangesAsync();
    }

    public async Task DisposeAsync()
    {
        _cache.Dispose();
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static DateTimeOffset D(int day) => new(2026, 11, day, 10, 0, 0, Vn);

    private static async Task<Guid> UserAsync(AppDbContext db, string tag, string? role = null)
    {
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@plan.local", Username = $"plan_{tag}", PasswordHash = "x", DisplayName = $"Plan {tag}" });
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

    private Guid Acc(AppDbContext db, string name, string code, bool archived = false)
    {
        var a = new Account { Id = Guid.CreateVersion7(), UserId = _u, Name = name, Type = AccountType.Cash, CurrencyCode = code, OpeningBalance = 2_000_000m, IsArchived = archived };
        db.Add(a);
        return a.Id;
    }

    private Guid Cat(AppDbContext db, string name, CategoryType type, Guid? parent = null)
    {
        var c = new Category { Id = Guid.CreateVersion7(), UserId = _u, Name = name, Type = type, ParentId = parent };
        db.Add(c);
        return c.Id;
    }

    private void Tx(AppDbContext db, TransactionType type, decimal amount, string code, Guid acc, Guid? cat, DateTimeOffset at, Guid? owner = null)
        => db.Add(new Transaction { Id = Guid.CreateVersion7(), UserId = owner ?? _u, Type = type, Amount = amount, CurrencyCode = code, AccountId = acc, CategoryId = cat, OccurredAt = at });

    private async Task<Guid> BudgetAsync(string name, BudgetScope scope, Guid? refId, BudgetPeriod period, decimal limit, byte warn = 80, bool active = true, string code = "VND")
    {
        await using var db = Db();
        var b = new Budget { Id = Guid.CreateVersion7(), UserId = _u, Name = name, Scope = scope, RefId = refId, Period = period, LimitAmount = limit, CurrencyCode = code, WarnPercent = warn, IsActive = active };
        db.Add(b);
        await db.SaveChangesAsync();
        return b.Id;
    }

    private async Task<BudgetOverviewDto> OverviewAsync(Guid? owner = null, DateTimeOffset? at = null)
    {
        await using var db = Db();
        return await Q(db).BudgetsAsync(owner ?? _u, at ?? At, Tz, default);
    }

    // ------------------------------------------------------------------ Phép tính định mức

    [Fact]
    public async Task Budget_math_matches_app_rules_overspend_fx_missing_rate_transfers_and_no_limit()
    {
        var food = await BudgetAsync("Ăn uống", BudgetScope.Category, _food, BudgetPeriod.Month, 500_000m);
        var shop = await BudgetAsync("Mua sắm", BudgetScope.Category, _shop, BudgetPeriod.Month, 1_000_000m, warn: 60);
        var total = await BudgetAsync("Tổng tháng", BudgetScope.Total, null, BudgetPeriod.Month, 2_000_000m);
        var week = await BudgetAsync("Ví theo tuần", BudgetScope.Account, _wallet, BudgetPeriod.Week, 100_000m);
        var year = await BudgetAsync("Cả năm", BudgetScope.Total, null, BudgetPeriod.Year, 10_000_000m);
        var day = await BudgetAsync("Hôm nay", BudgetScope.Total, null, BudgetPeriod.Day, 50_000m);
        var off = await BudgetAsync("Đang tắt", BudgetScope.Category, _move, BudgetPeriod.Month, 1m, active: false);

        var o = await OverviewAsync();
        var by = o.Budgets.ToDictionary(b => b.Id);
        Assert.Equal("2026-11", o.PeriodKey);
        Assert.Equal(new DateTimeOffset(2026, 11, 1, 0, 0, 0, Vn), o.From);
        Assert.Equal(new DateTimeOffset(2026, 12, 1, 0, 0, 0, Vn), o.ToExclusive);

        // Ăn uống: 300.000 + cà phê (danh mục con) 50.000 + 10 USD × 25.000 = 600.000; 5 EUR thiếu tỷ giá đếm riêng; kỳ trước / mốc cuối không tính
        var f = by[food];
        Assert.Equal("600000", f.Spent);
        Assert.Equal("500000", f.Limit);
        Assert.Equal("-100000", f.Remaining);
        Assert.Equal(120m, f.Ratio);
        Assert.True(f.Over);
        Assert.Equal(4, f.Count);
        Assert.Equal(1, f.MissingCount);
        Assert.Equal(new[] { "EUR→VND" }, f.MissingPairs);
        Assert.Equal("2026-11", f.PeriodKey);
        Assert.Equal(new DateOnly(2026, 11, 30), f.LastDay);

        var s = by[shop];
        Assert.Equal("700000", s.Spent);
        Assert.Equal(70m, s.Ratio);
        Assert.False(s.Over);
        Assert.True(s.Warning); // ngưỡng 60%

        // Tổng tháng: mọi khoản CHI quy đổi được (thu 5.000.000 và chuyển khoản 1.000.000 không tính) = 1.450.000
        Assert.Equal("1450000", by[total].Spent);
        Assert.Equal(1, by[total].MissingCount);
        // Tuần 16–22/11 trên Ví: di chuyển 17/11 + chưa phân loại 18/11 (khoản EUR thiếu tỷ giá đếm riêng; khoản USD ở ví khác)
        Assert.Equal(new DateOnly(2026, 11, 16), by[week].FirstDay);
        Assert.Equal(new DateOnly(2026, 11, 22), by[week].LastDay);
        Assert.Null(by[week].PeriodKey);
        Assert.Equal("150000", by[week].Spent);
        Assert.Equal(150m, by[week].Ratio);
        Assert.True(by[week].Over);
        // Năm 2026: tháng 11 + 31/10 + 01/12
        Assert.Equal("2529000", by[year].Spent);
        Assert.Equal(new DateOnly(2026, 1, 1), by[year].FirstDay);
        // Ngày 20/11: chưa chi
        Assert.Equal("0", by[day].Spent);
        Assert.Equal(0m, by[day].Ratio);
        Assert.False(by[off].IsActive);

        // Chưa có hạn mức: Di chuyển (định mức đang tắt không tính) + chưa phân loại; Ăn uống / Mua sắm đã có định mức
        Assert.Equal(new Guid?[] { _move, null }, o.Unbudgeted.Select(x => x.CategoryId).ToArray());
        Assert.Equal("120000", o.Unbudgeted[0].Spent);
        Assert.Equal("30000", o.Unbudgeted[1].Spent);
        Assert.Contains("EUR", o.MissingRateCurrencies);

        // Tiêu đề kỳ: ưu tiên định mức tổng theo tháng
        Assert.NotNull(o.Headline);
        Assert.Equal("total", o.Headline!.Kind);
        Assert.Equal("550000", o.Headline.Remaining);
        Assert.False(o.Headline.Over);

        // 5 khoản chi lớn nhất (theo tiền chính)
        Assert.Equal(new[] { "700000", "300000", "10", "120000", "50000" }, o.TopExpenses.Select(x => x.Amount).ToArray());
        Assert.Equal("250000", o.TopExpenses[2].AmountInBase);
        Assert.Equal("Mua sắm", o.TopExpenses[0].CategoryName);
    }

    [Fact]
    public async Task Budget_rows_drill_down_to_the_same_expenses_in_transaction_list()
    {
        var shop = await BudgetAsync("Mua sắm", BudgetScope.Category, _shop, BudgetPeriod.Month, 1_000_000m);
        var food = await BudgetAsync("Ăn uống", BudgetScope.Category, _food, BudgetPeriod.Month, 500_000m);
        var week = await BudgetAsync("Ví theo tuần", BudgetScope.Account, _wallet, BudgetPeriod.Week, 100_000m);
        var o = await OverviewAsync();
        await using var db = Db();
        async Task<TransactionPageDto> List(BudgetUsageDto b) => await Q(db).ListAsync(_u, new TransactionQuery
        {
            From = b.From, ToExclusive = b.ToExclusive, Type = 1, Tz = Tz, PageSize = 100,
            CategoryId = b.Scope == 2 ? b.RefId : null, AccountId = b.Scope == 3 ? b.RefId : null,
        }, 100, default);
        var s = o.Budgets.Single(b => b.Id == shop);
        var ls = await List(s);
        Assert.Equal(s.Count, ls.TotalCount);
        Assert.Equal(s.Spent, ls.Expense);
        // Danh mục cha gồm cả khoản của danh mục con (cà phê) và khoản ngoại tệ
        var fb = o.Budgets.Single(b => b.Id == food);
        Assert.Equal(fb.Count, (await List(fb)).TotalCount);
        var wb = o.Budgets.Single(b => b.Id == week);
        var lw = await List(wb);
        Assert.Equal(wb.Count, lw.TotalCount); // gồm khoản EUR thiếu tỷ giá (danh sách hiển thị đủ, định mức đếm riêng)
        Assert.Equal(3, lw.TotalCount);
    }

    [Fact]
    public async Task Budget_ranges_follow_app_week_month_start_day_and_year_boundaries()
    {
        Assert.Equal((new DateOnly(2026, 11, 16), new DateOnly(2026, 11, 23), (string?)null), FinanceQueryService.BudgetRange(BudgetPeriod.Week, new DateOnly(2026, 11, 22), 1));
        Assert.Equal((new DateOnly(2026, 11, 23), new DateOnly(2026, 11, 30), (string?)null), FinanceQueryService.BudgetRange(BudgetPeriod.Week, new DateOnly(2026, 11, 23), 1));
        Assert.Equal((new DateOnly(2026, 11, 15), new DateOnly(2026, 12, 15), "2026-11"), FinanceQueryService.BudgetRange(BudgetPeriod.Month, new DateOnly(2026, 11, 20), 15));
        Assert.Equal((new DateOnly(2026, 10, 15), new DateOnly(2026, 11, 15), "2026-10"), FinanceQueryService.BudgetRange(BudgetPeriod.Month, new DateOnly(2026, 11, 10), 15));
        Assert.Equal((new DateOnly(2026, 12, 15), new DateOnly(2027, 1, 15), "2026-12"), FinanceQueryService.BudgetRange(BudgetPeriod.Month, new DateOnly(2027, 1, 5), 15));
        Assert.Equal((new DateOnly(2027, 1, 1), new DateOnly(2028, 1, 1), (string?)null), FinanceQueryService.BudgetRange(BudgetPeriod.Year, new DateOnly(2027, 1, 5), 15));
        Assert.Equal((new DateOnly(2026, 11, 20), new DateOnly(2026, 11, 21), (string?)null), FinanceQueryService.BudgetRange(BudgetPeriod.Day, new DateOnly(2026, 11, 20), 1));

        // Kỳ bắt đầu ngày 15 của CHỦ DỮ LIỆU: mốc 20/11 → kỳ 15/11–14/12; mua sắm 12/11 thuộc kỳ trước
        await using (var db = Db())
        {
            db.Add(new AppSettings { Id = Guid.CreateVersion7(), UserId = _u, BaseCurrencyCode = "VND", FinanceMonthStartDay = 15 });
            await db.SaveChangesAsync();
        }
        var shop = await BudgetAsync("Mua sắm", BudgetScope.Category, _shop, BudgetPeriod.Month, 1_000_000m);
        var o = await OverviewAsync();
        Assert.Equal("2026-11", o.PeriodKey);
        Assert.Equal(new DateTimeOffset(2026, 11, 15, 0, 0, 0, Vn), o.From);
        Assert.Equal("0", o.Budgets.Single(b => b.Id == shop).Spent);
        var before = await OverviewAsync(at: new DateTimeOffset(2026, 11, 14, 23, 0, 0, Vn));
        Assert.Equal("2026-10", before.PeriodKey);
        Assert.Equal("700000", before.Budgets.Single(b => b.Id == shop).Spent);
    }

    [Fact]
    public async Task Headline_falls_back_to_sum_of_monthly_category_budgets_and_flags_overspend()
    {
        await BudgetAsync("Ăn uống", BudgetScope.Category, _food, BudgetPeriod.Month, 500_000m);
        await BudgetAsync("Mua sắm", BudgetScope.Category, _shop, BudgetPeriod.Month, 600_000m);
        await BudgetAsync("Tuần", BudgetScope.Total, null, BudgetPeriod.Week, 1m); // không phải theo tháng: bỏ qua
        var h = (await OverviewAsync()).Headline!;
        Assert.Equal("categories", h.Kind);
        Assert.Equal("1100000", h.Limit);
        Assert.Equal("1300000", h.Spent);
        Assert.Equal("-200000", h.Remaining);
        Assert.True(h.Over);
        Assert.Equal(2, h.BudgetCount);
        // Không có định mức nào → không có tiêu đề, mọi nhóm chi là "chưa có hạn mức"
        var none = await OverviewAsync(_other);
        Assert.Null(none.Headline);
        Assert.Empty(none.Budgets);
    }

    // ------------------------------------------------------------------ Ghi định mức: Id ổn định, xung đột phiên bản, đồng bộ app

    [Fact]
    public async Task Budget_create_is_idempotent_update_checks_version_and_bumps_revision_seen_by_sync()
    {
        var id = Guid.CreateVersion7();
        var req = new CreateBudgetRequest(id, " Ăn uống ", 2, _food, 3, "500000", 80);
        BudgetUsageDto created;
        await using (var db = Db()) created = await W(db).CreateBudgetAsync(_u, req, null, default);
        await using (var db = Db())
        {
            var again = await W(db).CreateBudgetAsync(_u, req, null, default);
            Assert.Equal(created.Version, again.Version);
            Assert.Equal(1, await db.Set<Budget>().CountAsync(b => b.UserId == _u));
            var taken = await Assert.ThrowsAsync<AppException>(() => W(db).CreateBudgetAsync(_u, req with { LimitAmount = "1" }, null, default));
            Assert.Equal(409, taken.StatusCode);
            // Danh mục của người khác / danh mục thu → không nhận
            var bad = await Assert.ThrowsAsync<AppException>(() => W(db).CreateBudgetAsync(_u, new CreateBudgetRequest(null, "x", 2, _salary, 3, "1", null), null, default));
            Assert.Equal(422, bad.StatusCode);
        }
        Assert.Equal("Ăn uống", created.Name);
        Assert.Equal(1, created.Revision);
        Assert.Equal("VND", created.CurrencyCode);

        BudgetUsageDto updated;
        await using (var db = Db())
            updated = await W(db).UpdateBudgetAsync(_u, id, new UpdateBudgetRequest(created.Version, "Ăn uống", 2, _food, 3, "800000", 80, true), null, default);
        Assert.Equal("800000", updated.Limit);
        Assert.Equal(2, updated.Revision);
        Assert.Contains(_rt.Sent, x => x.User == _u && x.Method == "SyncHint");

        // Phiên bản cũ (tab khác / app vừa sửa) → 409 kèm bản mới, không ghi đè
        await using (var db = Db())
        {
            var stale = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateBudgetAsync(_u, id, new UpdateBudgetRequest(created.Version, "x", 2, _food, 3, "1", 80, true), null, default));
            Assert.Equal(409, stale.StatusCode);
            var other = await Assert.ThrowsAsync<AppException>(() => W(db).UpdateBudgetAsync(_other, id, new UpdateBudgetRequest(updated.Version, "x", 1, null, 3, "1", 80, true), null, default));
            Assert.Equal(404, other.StatusCode);
        }

        // Thiết bị kéo được bản web (revision 2); bản sửa offline cũ (revision 1 / thiếu trường) bị từ chối "conflict"; bản đúng revision được nhận
        await using (var db = Db())
        {
            var pull = await Sync(db).PullAsync(_u, null, default);
            var row = pull.Changes["budgets"].Single(x => x.GetProperty("id").GetGuid() == id);
            Assert.Equal(2, row.GetProperty("revision").GetInt32());
            Assert.Equal(800000m, row.GetProperty("limitAmount").GetDecimal());
        }
        JsonElement Json(int? rev, decimal limit)
        {
            var d = new Dictionary<string, object?>
            {
                ["id"] = id, ["name"] = "Ăn uống", ["scope"] = 2, ["refId"] = _food, ["period"] = 3, ["limitAmount"] = limit, ["currencyCode"] = "VND",
                ["warnPercent"] = 80, ["isActive"] = true, ["createdAt"] = created.From, ["updatedAt"] = DateTimeOffset.UtcNow,
            };
            if (rev is not null) d["revision"] = rev;
            return JsonSerializer.SerializeToElement(d, SyncService.Json);
        }
        foreach (int? rev in new int?[] { null, 1 })
        {
            await using var db = Db();
            var res = await Sync(db).PushAsync(_u, new SyncPushRequest([new SyncChange("budgets", Json(rev, 1m))]), default);
            Assert.Equal("conflict", res.Rejected.Single().Reason);
        }
        await using (var db = Db())
        {
            Assert.Equal(800000m, (await db.Set<Budget>().SingleAsync(b => b.Id == id)).LimitAmount);
            var res = await Sync(db).PushAsync(_u, new SyncPushRequest([new SyncChange("budgets", Json(2, 900_000m))]), default);
            Assert.Single(res.Accepted);
        }
        await using (var db = Db())
        {
            var b = await db.Set<Budget>().SingleAsync(x => x.Id == id);
            Assert.Equal(900_000m, b.LimitAmount);
            Assert.Equal(2, b.Revision); // thiết bị không tự tăng revision
        }
        // Định mức tạo trên thiết bị (chưa từng sửa trên web) vẫn đồng bộ bình thường (revision 0)
        await using (var db = Db())
        {
            var nid = Guid.CreateVersion7();
            var res = await Sync(db).PushAsync(_u, new SyncPushRequest([new SyncChange("budgets", JsonSerializer.SerializeToElement(new Dictionary<string, object?>
            {
                ["id"] = nid, ["name"] = "App", ["scope"] = 1, ["period"] = 3, ["limitAmount"] = 5m, ["currencyCode"] = "VND", ["warnPercent"] = 80, ["isActive"] = true,
                ["createdAt"] = DateTimeOffset.UtcNow, ["updatedAt"] = DateTimeOffset.UtcNow,
            }, SyncService.Json))]), default);
            Assert.Single(res.Accepted);
        }
    }

    // ------------------------------------------------------------------ Hũ: nạp / rút qua quy tắc, không ghi trùng, không nhập đè số dư

    private async Task<JarDto> JarAsync(string name = "Du lịch", string target = "1000000", Guid? id = null)
    {
        await using var db = Db();
        return await W(db).CreateJarAsync(_u, new CreateJarRequest(id ?? Guid.CreateVersion7(), name, target, null, new DateOnly(2027, 6, 1), null, "#8768EB", "savings"), null, default);
    }

    private async Task<JarMoveResultDto> MoveAsync(Guid jar, Guid id, string kind, string amount, Guid? acc = null)
    {
        await using var db = Db();
        return await W(db).MoveAsync(_u, jar, new JarMoveRequest(id, kind, amount, acc ?? _wallet, "web", null), null, default);
    }

    [Fact]
    public async Task Jar_deposit_is_idempotent_and_withdraw_follows_ledger_rules()
    {
        var jar = await JarAsync();
        Assert.Equal("0", jar.Balance);
        Assert.Equal(1, jar.Revision);
        var dep = Guid.CreateVersion7();
        var r1 = await MoveAsync(jar.Id, dep, "deposit", "300000");
        var r2 = await MoveAsync(jar.Id, dep, "deposit", "300000"); // gửi lại / bấm hai lần
        Assert.Equal("300000", r1.Jar.Balance);
        Assert.Equal("300000", r2.Jar.Balance);
        Assert.Equal(dep, r2.Move.Id);
        await using (var db = Db()) Assert.Equal(1, await db.Set<JarTransaction>().CountAsync(t => t.JarId == jar.Id));
        Assert.Equal(409, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, dep, "deposit", "400000"))).StatusCode);
        Assert.Equal(409, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, dep, "withdraw", "300000"))).StatusCode);

        // Hai request đồng thời cùng Id → vẫn một bản ghi
        var par = Guid.CreateVersion7();
        var both = await Task.WhenAll(MoveAsync(jar.Id, par, "deposit", "100000"), MoveAsync(jar.Id, par, "deposit", "100000"));
        Assert.All(both, x => Assert.Equal(par, x.Move.Id));
        await using (var db = Db()) Assert.Equal(2, await db.Set<JarTransaction>().CountAsync(t => t.JarId == jar.Id));

        // Rút vượt số dư 400.000 → 422; rút đúng toàn bộ được; hết tiền → 422
        var over = await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "withdraw", "400001"));
        Assert.Equal("JAR_INSUFFICIENT", over.Code);
        var w = await MoveAsync(jar.Id, Guid.CreateVersion7(), "withdraw", "400000");
        Assert.Equal("0", w.Jar.Balance);
        Assert.Equal("-400000", w.Move.Amount);
        Assert.Equal("JAR_INSUFFICIENT", (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "withdraw", "1"))).Code);

        // Nguồn khác tiền tệ / đã lưu trữ / của người khác, số lẻ sai tiền tệ, số tiền ≤ 0 → 422
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "10", _usdAcc))).StatusCode);
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "10", _archived))).StatusCode);
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "10.5"))).StatusCode);
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "0"))).StatusCode);
        Assert.Equal(422, (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "set", "10"))).StatusCode);
        await using (var db = Db())
            Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => W(db).MoveAsync(_other, jar.Id, new JarMoveRequest(Guid.CreateVersion7(), "deposit", "1", _wallet, null, null), null, default))).StatusCode);

        // Sổ: mới nhất trước, số dư chạy; số dư nguồn tiền giảm đúng phần đang nằm trong hũ (0)
        await using (var db = Db())
        {
            var ledger = await Q(db).JarLedgerAsync(_u, jar.Id, default);
            Assert.Equal(3, ledger.Moves.Count);
            Assert.Equal("0", ledger.Moves[0].Running);
            Assert.Equal("Ví", ledger.Moves[0].AccountName);
            var list = await Q(db).JarsAsync(_u, default);
            Assert.DoesNotContain(list.Accounts, a => a.Id == _archived);
        }
    }

    [Fact]
    public async Task Jar_update_checks_version_never_touches_balance_closed_jar_rejects_deposit_and_sync_pulls_changes()
    {
        var jar = await JarAsync();
        await MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "250000");
        JarDto fresh;
        await using (var db = Db()) fresh = (await Q(db).FindJarAsync(_u, jar.Id, default))!;
        // Thêm lịch sử KHÔNG đổi phiên bản hũ (khác bảng) → sửa thông tin vẫn được
        Assert.Equal(jar.Version, fresh.Version);
        JarDto upd;
        await using (var db = Db())
            upd = await W(db).UpdateJarAsync(_u, jar.Id, new UpdateJarRequest(fresh.Version, "Du lịch Đà Lạt", "2000000", null, "ghi chú", null, null, true), null, default);
        Assert.Equal("250000", upd.Balance);
        Assert.Equal(12.5m, upd.Ratio);
        Assert.Equal(2, upd.Revision);
        Assert.True(upd.IsClosed);
        await using (var db = Db())
            Assert.Equal(409, (await Assert.ThrowsAsync<AppException>(() => W(db).UpdateJarAsync(_u, jar.Id, new UpdateJarRequest(fresh.Version, "x", "1", null, null, null, null, false), null, default))).StatusCode);
        // Hũ đã lưu trữ: không nạp, vẫn rút được
        Assert.Equal("JAR_CLOSED", (await Assert.ThrowsAsync<AppException>(() => MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "1"))).Code);
        await MoveAsync(jar.Id, Guid.CreateVersion7(), "withdraw", "50000");

        await using (var db = Db())
        {
            var pull = await Sync(db).PullAsync(_u, null, default);
            var row = pull.Changes["savingsJars"].Single(x => x.GetProperty("id").GetGuid() == jar.Id);
            Assert.Equal(2, row.GetProperty("revision").GetInt32());
            Assert.Equal("Du lịch Đà Lạt", row.GetProperty("name").GetString());
            Assert.Equal(2, pull.Changes["jarTransactions"].Count(x => x.GetProperty("jarId").GetGuid() == jar.Id));
            // Thiết bị sửa hũ từ bản cũ (revision 1) → conflict, giữ bản web
            var stale = JsonSerializer.SerializeToElement(new Dictionary<string, object?>
            {
                ["id"] = jar.Id, ["name"] = "Bản cũ", ["targetAmount"] = 1m, ["currencyCode"] = "VND", ["isClosed"] = false, ["revision"] = 1,
                ["createdAt"] = jar.CreatedAt, ["updatedAt"] = DateTimeOffset.UtcNow,
            }, SyncService.Json);
            var res = await Sync(db).PushAsync(_u, new SyncPushRequest([new SyncChange("savingsJars", stale)]), default);
            Assert.Equal("conflict", res.Rejected.Single().Reason);
        }
        // Rút từ web cũng chặn khi thiết bị đẩy lần rút làm âm (dùng chung số dư sổ)
        await using (var db = Db())
        {
            var neg = JsonSerializer.SerializeToElement(new Dictionary<string, object?>
            {
                ["id"] = Guid.CreateVersion7(), ["jarId"] = jar.Id, ["accountId"] = _wallet, ["amount"] = -200_001m, ["occurredAt"] = DateTimeOffset.UtcNow,
                ["createdAt"] = DateTimeOffset.UtcNow, ["updatedAt"] = DateTimeOffset.UtcNow,
            }, SyncService.Json);
            var res = await Sync(db).PushAsync(_u, new SyncPushRequest([new SyncChange("jarTransactions", neg)]), default);
            Assert.Equal("jar_insufficient", res.Rejected.Single().Reason);
        }
    }

    [Fact]
    public async Task Jar_moves_change_account_balance_like_the_app()
    {
        decimal Wallet(FinanceSummaryDto s) => decimal.Parse(s.Accounts!.Single(a => a.Id == _wallet).Balance, System.Globalization.CultureInfo.InvariantCulture);
        FinanceSummaryDto before;
        await using (var db = Db()) before = await Q(db).SummaryAsync(_u, At.AddDays(-1), At, Tz, true, default);
        var jar = await JarAsync();
        await MoveAsync(jar.Id, Guid.CreateVersion7(), "deposit", "300000");
        await MoveAsync(jar.Id, Guid.CreateVersion7(), "withdraw", "100000");
        await using var db2 = Db();
        var after = await Q(db2).SummaryAsync(_u, At.AddDays(-1), At, Tz, true, default);
        Assert.Equal(Wallet(before) - 200_000m, Wallet(after));
        // Nạp / rút hũ không phải khoản thu / chi
        Assert.Equal(before.Expense, after.Expense);
    }

    // ------------------------------------------------------------------ Quyền

    [Fact]
    public async Task Admin_needs_its_own_plan_permission_plus_session_and_is_audited()
    {
        await BudgetAsync("Ăn uống", BudgetScope.Category, _food, BudgetPeriod.Month, 500_000m);
        await using var db = Db();
        var reason = new OpenDataAccessRequest("Hỗ trợ đối soát ngân sách tháng 11", "view", "finance");

        // Chỉ có quyền xem giao dịch: KHÔNG suy ra quyền xem ngân sách / hũ
        var s1 = await A(db).OpenAsync(_viewer, _u, reason, null, null, default);
        var e1 = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _u, s1.AccessId, Perm.QuanTriDuLieuNganSachXem, "view_budgets", null, null, default));
        Assert.Equal(403, e1.StatusCode);
        Assert.Equal("FORBIDDEN", e1.Code);
        Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _u, s1.AccessId, Perm.QuanTriDuLieuHuXem, "view_jars", null, null, default))).StatusCode);

        // Có quyền ngân sách nhưng chưa mở phiên → ACCESS_REQUIRED; có phiên → được xem; quyền ngân sách không mở được hũ
        Assert.Equal("ACCESS_REQUIRED", (await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_budgetViewer, _u, null, Perm.QuanTriDuLieuNganSachXem, "view_budgets", null, null, default))).Code);
        var s2 = await A(db).OpenAsync(_budgetViewer, _u, reason, null, null, default);
        await A(db).RequireAsync(_budgetViewer, _u, s2.AccessId, Perm.QuanTriDuLieuNganSachXem, "view_budgets", null, null, default);
        Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_budgetViewer, _u, s2.AccessId, Perm.QuanTriDuLieuHuXem, "view_jars", null, null, default))).StatusCode);
        var s3 = await A(db).OpenAsync(_jarViewer, _u, reason, null, null, default);
        await A(db).RequireAsync(_jarViewer, _u, s3.AccessId, Perm.QuanTriDuLieuHuXem, "view_jars", null, null, default);
        // Phiên của người khác / chủ khác không dùng được
        Assert.Equal("ACCESS_REQUIRED", (await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_budgetViewer, _other, s2.AccessId, Perm.QuanTriDuLieuNganSachXem, "view_budgets", null, null, default))).Code);

        var audits = await db.Set<DataAccessAudit>().Where(x => x.OwnerUserId == _u).Select(x => new { x.ActorUserId, x.Action, x.Result }).ToListAsync();
        Assert.Contains(audits, x => x.ActorUserId == _viewer && x.Action == "view_budgets" && x.Result == "denied");
        Assert.Contains(audits, x => x.ActorUserId == _budgetViewer && x.Action == "view_budgets" && x.Result == "ok");
        Assert.Contains(audits, x => x.ActorUserId == _jarViewer && x.Action == "view_jars" && x.Result == "ok");

        // Dữ liệu trả về chỉ của chủ được chọn
        var o = await Q(db).BudgetsAsync(_u, At, Tz, default);
        Assert.Single(o.Budgets);
        Assert.Empty((await Q(db).BudgetsAsync(_other, At, Tz, default)).Budgets);
    }

    [Fact]
    public async Task Plan_permissions_are_never_granted_by_default_and_endpoints_require_them()
    {
        await using var db = Db();
        var perms = new PermissionService(db, _cache);
        foreach (var code in new[] { Perm.QuanTriDuLieuNganSachXem, Perm.QuanTriDuLieuHuXem })
        {
            Assert.Contains(code, Perm.NotAutoGranted);
            Assert.False(await perms.HasAsync(_admin, code, default)); // ADMIN không tự có
            Assert.False(await perms.HasAsync(_u, code, default));     // USER không có
            Assert.True(await db.Operations.AnyAsync(o => o.Code == code));
        }
        Assert.True(await perms.HasAsync(_u, Perm.DinhMuc, default));
        Assert.True(await perms.HasAsync(_u, Perm.HuTietKiem, default));
        Assert.False(await perms.HasAsync(_viewer, Perm.QuanTriDuLieuNganSachXem, default));

        static string[] Policies(Type t, string method) => t.GetMethod(method)!.GetCustomAttributes<HasPermissionAttribute>().Select(a => a.Policy!).ToArray();
        string P(string code) => PermissionPolicyProvider.Prefix + code;
        foreach (var m in new[] { "Budgets", "CreateBudget", "UpdateBudget" }) Assert.Equal(new[] { P(Perm.DinhMuc) }, Policies(typeof(MePlanController), m));
        foreach (var m in new[] { "Jars", "Ledger", "CreateJar", "UpdateJar", "Move" }) Assert.Equal(new[] { P(Perm.HuTietKiem) }, Policies(typeof(MePlanController), m));
        Assert.Equal(new[] { P(Perm.QuanTriDuLieuGiaoDichXem), P(Perm.QuanTriDuLieuNganSachXem) }, Policies(typeof(AdminDataController), "Budgets"));
        Assert.Equal(new[] { P(Perm.QuanTriDuLieuGiaoDichXem), P(Perm.QuanTriDuLieuHuXem) }, Policies(typeof(AdminDataController), "Jars"));
        Assert.Equal(new[] { P(Perm.QuanTriDuLieuGiaoDichXem), P(Perm.QuanTriDuLieuHuXem) }, Policies(typeof(AdminDataController), "JarLedger"));
        // Không có đường ghi Kế hoạch cho quản trị
        Assert.DoesNotContain(typeof(AdminDataController).GetMethods(), m => m.Name.Contains("Jar") && m.GetCustomAttributes<Microsoft.AspNetCore.Mvc.HttpPostAttribute>().Any());
        Assert.DoesNotContain(typeof(AdminDataController).GetMethods(), m => m.Name.Contains("Budget") && m.GetCustomAttributes<Microsoft.AspNetCore.Mvc.HttpPatchAttribute>().Any());
    }

    // ------------------------------------------------------------------ Web V4 đợt D: các chỗ còn hở của đợt C

    [Fact]
    public async Task Over_starts_at_exactly_100_percent_like_the_app()
    {
        // Mua sắm đã chi 700.000: hạn mức 700.000 → đạt 100% = "Vượt" (app: budgets.dart pct >= 1, logic.dart pct >= 100 → "Đã vượt")
        var exact = await BudgetAsync("Mua sắm vừa đủ", BudgetScope.Category, _shop, BudgetPeriod.Month, 700_000m);
        var under = await BudgetAsync("Mua sắm dư 1", BudgetScope.Category, _shop, BudgetPeriod.Month, 700_001m);
        var zero = await BudgetAsync("Hạn mức 0", BudgetScope.Category, _move, BudgetPeriod.Month, 0m);
        var total = await BudgetAsync("Tổng vừa đủ", BudgetScope.Total, null, BudgetPeriod.Month, 1_450_000m);
        var o = await OverviewAsync();
        var by = o.Budgets.ToDictionary(b => b.Id);
        Assert.Equal(100m, by[exact].Ratio);
        Assert.True(by[exact].Over);
        Assert.Equal("0", by[exact].Remaining);
        Assert.False(by[under].Over);
        Assert.Null(by[zero].Ratio);
        Assert.False(by[zero].Over); // hạn mức 0: không tính tỷ lệ, không báo vượt (app bỏ qua limit <= 0)
        Assert.True(by[total].Over);
        Assert.True(o.Headline!.Over); // tiêu đề kỳ cùng quy tắc
        Assert.True(FinanceQueryService.IsOver(1m, 1m));
        Assert.False(FinanceQueryService.IsOver(0m, 0m));
        Assert.False(FinanceQueryService.IsOver(5m, -1m));
    }

    [Fact]
    public async Task Budget_drill_down_with_missing_rate_shows_the_card_total_and_marks_excluded_rows()
    {
        var week = await BudgetAsync("Ví theo tuần", BudgetScope.Account, _wallet, BudgetPeriod.Week, 100_000m);
        var food = await BudgetAsync("Ăn uống", BudgetScope.Category, _food, BudgetPeriod.Month, 500_000m);
        var o = await OverviewAsync();
        await using var db = Db();
        async Task<TransactionPageDto> List(BudgetUsageDto b, int pageSize = 100) => await Q(db).ListAsync(_u, new TransactionQuery
        {
            From = b.From, ToExclusive = b.ToExclusive, Type = 1, Tz = Tz, PageSize = pageSize,
            CategoryId = b.Scope == 2 ? b.RefId : null, AccountId = b.Scope == 3 ? b.RefId : null,
        }, 100, default);
        foreach (var b in new[] { o.Budgets.Single(x => x.Id == week), o.Budgets.Single(x => x.Id == food) })
        {
            var l = await List(b);
            Assert.Equal(b.Count, l.TotalCount);
            Assert.Equal(b.Spent, l.ExpenseConverted);          // tổng quy đổi được = "Đã chi" của thẻ
            Assert.Equal(b.MissingCount, l.MissingRateCount);   // khoản bị loại được đếm
            Assert.Single(l.MissingRateIds!);
            Assert.Contains("EUR", l.MissingRateCurrencies);
            // Tổng cũ (tương thích app): khoản thiếu tỷ giá cộng theo số gốc
            Assert.Equal(Money.Format(decimal.Parse(b.Spent) + 5m), l.Expense);
            var eur = l.Items.Single(i => i.CurrencyCode == "EUR");
            Assert.Contains(eur.Id, l.MissingRateIds);
        }
        // Trang không chứa khoản thiếu tỷ giá → danh sách id trống nhưng tổng đếm vẫn đúng
        var p1 = await List(o.Budgets.Single(x => x.Id == food), 1);
        Assert.Equal(1, p1.MissingRateCount);
        Assert.True(p1.MissingRateIds!.Count <= 1);
    }

    [Fact]
    public async Task Plan_lookups_need_only_the_plan_permission_and_hold_no_transaction_data()
    {
        await using var db = Db();
        var l = await Q(db).PlanLookupsAsync(_u, default);
        Assert.Equal("VND", l.Settings.BaseCurrency);
        Assert.Equal(new[] { "EUR", "USD", "VND" }, l.Currencies.Select(c => c.Code).ToArray());
        Assert.Empty((await Q(db).PlanLookupsAsync(_other, default)).Currencies);
        var props = typeof(PlanLookupsDto).GetProperties().Select(p => p.Name).ToArray();
        Assert.Equal(new[] { "Settings", "Currencies" }, props);

        static string[] Policies(Type t, string method) => t.GetMethod(method)!.GetCustomAttributes<HasPermissionAttribute>().Select(a => a.Policy!).ToArray();
        string P(string code) => PermissionPolicyProvider.Prefix + code;
        Assert.Equal(new[] { P(Perm.DinhMuc) }, Policies(typeof(MePlanController), "BudgetLookups"));
        Assert.Equal(new[] { P(Perm.HuTietKiem) }, Policies(typeof(MePlanController), "JarLookups"));
        Assert.Equal(new[] { P(Perm.QuanTriDuLieuGiaoDichXem) }, Policies(typeof(AdminDataController), "Availability"));
    }

    [Fact]
    public async Task Admin_availability_counts_only_what_the_viewer_may_see_and_needs_a_session()
    {
        await BudgetAsync("Ăn uống", BudgetScope.Category, _food, BudgetPeriod.Month, 500_000m);
        await using (var seed = Db())
        {
            seed.Add(new SavingsJar { Id = Guid.CreateVersion7(), UserId = _u, Name = "Quỹ", TargetAmount = 1_000_000m, CurrencyCode = "VND" });
            await seed.SaveChangesAsync();
        }
        await using var db = Db();
        var all = await Q(db).AvailabilityAsync(_u, true, true, default);
        Assert.Equal(11, all.TransactionCount);
        Assert.Equal(1, all.BudgetCount);
        Assert.Equal(1, all.JarCount);
        var none = await Q(db).AvailabilityAsync(_u, false, false, default);
        Assert.Null(none.BudgetCount);
        Assert.Null(none.JarCount);
        var empty = await Q(db).AvailabilityAsync(_other, true, true, default);
        Assert.Equal(1, empty.TransactionCount);
        Assert.Equal(0, empty.BudgetCount);
        Assert.Equal(0, empty.JarCount);
        // Không phiên → ACCESS_REQUIRED + nhật ký denied
        var e = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _u, null, false, "view_availability", null, null, default));
        Assert.Equal("ACCESS_REQUIRED", e.Code);
        Assert.True(await db.Set<DataAccessAudit>().AnyAsync(x => x.ActorUserId == _viewer && x.Action == "view_availability" && x.Result == "denied"));
    }
}
