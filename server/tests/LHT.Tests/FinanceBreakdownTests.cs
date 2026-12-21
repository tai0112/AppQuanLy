using LHT.Application.Common;
using LHT.Application.Features.DataAccess;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Permissions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Web V4 · finance/breakdown trên SQL Server thật: đoạn 7 ngày kể từ đầu kỳ (đoạn cuối ngắn hơn, kể cả đoạn rỗng), chi theo nguồn tiền (giữ nguồn
/// lưu trữ có phát sinh), loại chuyển khoản, mốc cuối không tính, kỳ bắt đầu ngày 15 đi qua năm mới, thiếu / có tỷ giá, phiên truy cập quản trị.
/// Số liệu tháng mốc tương đương mẫu LinTin_Web_V4_Preview.html: thu 18.500.000, chi 10.200.000, còn 8.300.000.
/// </summary>
public sealed class FinanceBreakdownTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_WebV4_{Guid.NewGuid():N}";
    private readonly MemoryCache _cache = new(new MemoryCacheOptions());
    private readonly TestOptionsMonitor<WebDataOptions> _opts = new(new WebDataOptions());
    private const string Tz = "Asia/Ho_Chi_Minh";
    private static readonly TimeSpan Vn = TimeSpan.FromHours(7);
    private static readonly TimeZoneInfo Zone = Money.Zone(Tz);

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private static FinanceQueryService Q(AppDbContext db) => new(db, TimeProvider.System);
    private DataAccessService A(AppDbContext db) => new(db, new PermissionService(db, _cache), TimeProvider.System, _opts);

    private Guid _u, _viewer, _vcb, _cash, _momo, _old;
    private readonly Dictionary<string, Guid> _cat = [];

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
        _u = await UserAsync(db, "u");
        _viewer = await UserAsync(db, "viewer");
        var role = new Role { Id = Guid.CreateVersion7(), Code = "V4_VIEW", Name = "V4_VIEW" };
        db.Roles.Add(role);
        var op = await db.Operations.SingleAsync(o => o.Code == Perm.QuanTriDuLieuGiaoDichXem);
        db.RoleOperations.Add(new RoleOperation { Id = Guid.CreateVersion7(), RoleId = role.Id, OperationId = op.Id });
        db.UserRoles.Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = _viewer, RoleId = role.Id });

        _vcb = Account(db, "Vietcombank", 0);
        _cash = Account(db, "Tiền mặt", 1);
        _momo = Account(db, "Ví MoMo", 2);
        _old = Account(db, "Ví cũ", 3, archived: true);
        Account(db, "Ví cũ không phát sinh", 4, archived: true);
        foreach (var (name, type) in new[] { ("Nhà ở", CategoryType.Expense), ("Ăn uống", CategoryType.Expense), ("Mua sắm", CategoryType.Expense), ("Di chuyển", CategoryType.Expense),
                     ("Giải trí", CategoryType.Expense), ("Lương", CategoryType.Income), ("Thu khác", CategoryType.Income) })
        {
            var c = new Category { Id = Guid.CreateVersion7(), UserId = _u, Name = name, Type = type };
            db.Add(c);
            _cat[name] = c.Id;
        }
        await db.SaveChangesAsync();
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
        db.Users.Add(new User { Id = id, Email = $"{tag}@v4.local", Username = $"v4_{tag}", PasswordHash = "x", DisplayName = $"V4 {tag}" });
        await db.SaveChangesAsync();
        return id;
    }

    private Guid Account(AppDbContext db, string name, int order, bool archived = false)
    {
        var a = new Account { Id = Guid.CreateVersion7(), UserId = _u, Name = name, Type = AccountType.Bank, CurrencyCode = "VND", IsArchived = archived, SortOrder = order };
        db.Add(a);
        return a.Id;
    }

    private Transaction Tx(Guid acc, string? cat, TransactionType type, decimal amount, DateTimeOffset at, string currency = "VND")
        => new() { Id = Guid.CreateVersion7(), UserId = _u, AccountId = acc, CategoryId = cat is null ? null : _cat[cat], Type = type, Amount = amount, CurrencyCode = currency, OccurredAt = at };

    private static DateTimeOffset Day(int y, int m, int d, int h = 10) => new(y, m, d, h, 0, 0, Vn);

    /// <summary>Tháng mốc của mẫu V4 (cùng ngày / số tiền / nguồn với LinTin_Web_V4_Preview.html).</summary>
    private void SeedAnchorMonth(AppDbContext db, int y, int m)
    {
        db.AddRange(
            Tx(_cash, "Ăn uống", TransactionType.Expense, 85_000, Day(y, m, 21)),
            Tx(_momo, "Giải trí", TransactionType.Expense, 65_000, Day(y, m, 20)),
            Tx(_vcb, "Mua sắm", TransactionType.Expense, 1_630_000, Day(y, m, 19)),
            Tx(_vcb, "Thu khác", TransactionType.Income, 1_850_000, Day(y, m, 18)),
            Tx(_cash, "Di chuyển", TransactionType.Expense, 110_000, Day(y, m, 17)),
            Tx(_vcb, "Lương", TransactionType.Income, 16_650_000, Day(y, m, 15)),
            Tx(_momo, "Giải trí", TransactionType.Expense, 595_000, Day(y, m, 13)),
            Tx(_vcb, "Ăn uống", TransactionType.Expense, 1_865_000, Day(y, m, 11)),
            Tx(_vcb, "Di chuyển", TransactionType.Expense, 950_000, Day(y, m, 9)),
            Tx(_cash, "Ăn uống", TransactionType.Expense, 700_000, Day(y, m, 6)),
            Tx(_vcb, "Nhà ở", TransactionType.Expense, 4_200_000, Day(y, m, 2)));
    }

    [Fact]
    public async Task December_fixture_weeks_accounts_and_totals_match_summary()
    {
        var (from, to) = FinanceQueryService.PeriodBounds(2026, 12, 1, Zone);
        await using (var db = Db())
        {
            SeedAnchorMonth(db, 2026, 12);
            // Chuyển khoản nội bộ: không tính vào thu / chi, tuần hay nguồn
            db.Add(new Transaction { Id = Guid.CreateVersion7(), UserId = _u, AccountId = _vcb, ToAccountId = _cash, Type = TransactionType.Transfer, Amount = 3_000_000, CurrencyCode = "VND", OccurredAt = Day(2026, 12, 3) });
            // Đúng mốc cuối (00:00 1/1 giờ VN) không thuộc kỳ; 23:59 31/12 thuộc đoạn 29 – 31
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 999_000, to));
            db.Add(Tx(_old, "Giải trí", TransactionType.Expense, 40_000, to.AddMinutes(-1)));
            // Kỳ trước: không tính
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 123_000, from.AddMinutes(-1)));
            await db.SaveChangesAsync();
        }

        await using (var db = Db())
        {
            var b = await Q(db).BreakdownAsync(_u, from, to, Tz, default);
            Assert.Equal("18500000", b.Income);
            Assert.Equal("10240000", b.Expense);
            Assert.Equal(12, b.Count);
            Assert.Equal(2, b.IncomeCount);
            Assert.Equal(10, b.ExpenseCount);
            Assert.Empty(b.MissingRateCurrencies);

            Assert.Equal(5, b.Weeks.Count);
            Assert.Equal([(1, 7), (8, 14), (15, 21), (22, 28), (29, 31)], b.Weeks.Select(w => (w.FirstDay.Day, w.LastDay.Day)).ToArray());
            Assert.Equal(["4900000", "3410000", "1890000", "0", "40000"], b.Weeks.Select(w => w.Expense).ToArray());
            Assert.Equal(["0", "0", "18500000", "0", "0"], b.Weeks.Select(w => w.Income).ToArray());
            Assert.Equal(from, b.Weeks[0].From);
            Assert.Equal(to, b.Weeks[^1].ToExclusive);
            Assert.Equal(new DateTimeOffset(2026, 12, 29, 0, 0, 0, Vn), b.Weeks[^1].From);

            var acc = b.Accounts.ToDictionary(a => a.Name);
            Assert.Equal(["Vietcombank", "Tiền mặt", "Ví MoMo", "Ví cũ"], b.Accounts.Select(a => a.Name).ToArray()); // lưu trữ không phát sinh bị bỏ
            Assert.Equal("8645000", acc["Vietcombank"].Expense);
            Assert.Equal("18500000", acc["Vietcombank"].Income);
            Assert.Equal("895000", acc["Tiền mặt"].Expense);
            Assert.Equal("660000", acc["Ví MoMo"].Expense);
            Assert.Equal("40000", acc["Ví cũ"].Expense);
            Assert.True(acc["Ví cũ"].IsArchived);

            // Khớp tổng quan cùng khoảng
            var s = await Q(db).SummaryAsync(_u, from, to, Tz, false, default);
            Assert.Equal(s.Income, b.Income);
            Assert.Equal(s.Expense, b.Expense);

            // Danh sách "toàn bộ thu và chi" (bỏ chuyển khoản) cùng kỳ: 12 dòng; mặc định vẫn gồm chuyển khoản (tương thích ngược)
            var noTransfers = await Q(db).ListAsync(_u, new TransactionQuery { From = from, ToExclusive = to, ExcludeTransfers = true, Tz = Tz }, 100, default);
            Assert.Equal(12, noTransfers.TotalCount);
            Assert.DoesNotContain(noTransfers.Items, t => t.Type == 3);
            var all = await Q(db).ListAsync(_u, new TransactionQuery { From = from, ToExclusive = to, Tz = Tz }, 100, default);
            Assert.Equal(13, all.TotalCount);

            // Danh sách mở từ đoạn tuần "Ngày 1 – 7": 2 khoản chi, tổng 4.900.000
            var week = await Q(db).ListAsync(_u, new TransactionQuery { From = b.Weeks[0].From, ToExclusive = b.Weeks[0].ToExclusive, Type = 1, Tz = Tz }, 100, default);
            Assert.Equal(2, week.TotalCount);
            Assert.Equal("4900000", week.Expense);
            // Danh sách mở từ nguồn Vietcombank: 4 khoản chi, tổng 8.645.000
            var vcb = await Q(db).ListAsync(_u, new TransactionQuery { From = from, ToExclusive = to, Type = 1, AccountId = _vcb, Tz = Tz }, 100, default);
            Assert.Equal(4, vcb.TotalCount);
            Assert.Equal("8645000", vcb.Expense);
        }
    }

    [Fact]
    public async Task Period_starting_on_15th_crosses_into_new_year_with_short_last_week()
    {
        var (from, to) = FinanceQueryService.PeriodBounds(2026, 12, 15, Zone); // 15/12/2026 – 14/1/2027
        await using (var db = Db())
        {
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 100_000, Day(2026, 12, 31, 23)));
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 200_000, Day(2027, 1, 1, 0)));
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 300_000, Day(2027, 1, 14, 23)));
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 999_000, Day(2027, 1, 15, 0))); // kỳ sau
            await db.SaveChangesAsync();
        }
        await using (var db = Db())
        {
            var b = await Q(db).BreakdownAsync(_u, from, to, Tz, default);
            Assert.Equal(["15/12–21/12", "22/12–28/12", "29/12–4/1", "5/1–11/1", "12/1–14/1"],
                b.Weeks.Select(w => $"{w.FirstDay.Day}/{w.FirstDay.Month}–{w.LastDay.Day}/{w.LastDay.Month}").ToArray());
            Assert.Equal(["0", "0", "300000", "0", "300000"], b.Weeks.Select(w => w.Expense).ToArray());
            Assert.Equal("600000", b.Expense);

            // Xu hướng 6 kỳ kết thúc ở kỳ 2027-01 đi qua năm trước
            var t = await Q(db).TrendsAsync(_u, "2027-01", 6, Tz, default);
            Assert.Equal(["2026-08", "2026-09", "2026-10", "2026-11", "2026-12", "2027-01"], t.Points.Select(p => p.Key).ToArray());
        }
    }

    [Fact]
    public async Task Foreign_currency_uses_rate_of_local_day_and_reports_missing_rates()
    {
        var (from, to) = FinanceQueryService.PeriodBounds(2026, 11, 1, Zone);
        await using (var db = Db())
        {
            db.Add(new ExchangeRate { Id = Guid.CreateVersion7(), UserId = _u, FromCode = "USD", ToCode = "VND", Rate = 25_000, EffectiveDate = new DateOnly(2026, 11, 1) });
            db.Add(new ExchangeRate { Id = Guid.CreateVersion7(), UserId = _u, FromCode = "USD", ToCode = "VND", Rate = 26_000, EffectiveDate = new DateOnly(2026, 11, 10) });
            db.Add(Tx(_vcb, "Ăn uống", TransactionType.Expense, 100_000, Day(2026, 11, 2)));
            db.Add(Tx(_momo, "Ăn uống", TransactionType.Expense, 10, Day(2026, 11, 3), "USD"));  // 250.000
            db.Add(Tx(_momo, "Ăn uống", TransactionType.Expense, 10, Day(2026, 11, 12), "USD")); // 260.000
            db.Add(Tx(_cash, "Ăn uống", TransactionType.Expense, 7, Day(2026, 11, 20), "EUR"));  // thiếu tỷ giá → cộng số gốc
            await db.SaveChangesAsync();
        }
        await using (var db = Db())
        {
            var b = await Q(db).BreakdownAsync(_u, from, to, Tz, default);
            Assert.Equal(["EUR"], b.MissingRateCurrencies);
            Assert.Equal("610007", b.Expense);
            Assert.Equal(["350000", "260000", "7", "0", "0"], b.Weeks.Select(w => w.Expense).ToArray());
            Assert.Equal("510000", b.Accounts.Single(a => a.AccountId == _momo).Expense);
            var s = await Q(db).SummaryAsync(_u, from, to, Tz, false, default);
            Assert.Equal(s.Expense, b.Expense);
            Assert.Equal(s.MissingRateCurrencies, b.MissingRateCurrencies);
        }
    }

    [Fact]
    public async Task Rejects_invalid_or_too_long_ranges_and_empty_period_has_empty_buckets()
    {
        await using var db = Db();
        var (from, to) = FinanceQueryService.PeriodBounds(2026, 2, 1, Zone);
        var b = await Q(db).BreakdownAsync(_u, from, to, Tz, default);
        Assert.Equal(4, b.Weeks.Count); // tháng 2/2026 có 28 ngày → 4 đoạn đủ 7 ngày
        Assert.All(b.Weeks, w => Assert.Equal("0", w.Expense));
        Assert.Equal("0", b.Income);
        await Assert.ThrowsAsync<AppException>(() => Q(db).BreakdownAsync(_u, to, from, Tz, default));
        await Assert.ThrowsAsync<AppException>(() => Q(db).BreakdownAsync(_u, from, from.AddDays(120), Tz, default));
    }

    [Fact]
    public async Task Admin_breakdown_requires_open_access_session_and_is_audited()
    {
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<AppException>(() => A(db).RequireAsync(_viewer, _u, null, false, "view_breakdown", null, "r1", default));
            Assert.Equal("ACCESS_REQUIRED", ex.Code);
            var s = await A(db).OpenAsync(_viewer, _u, new OpenDataAccessRequest("Kiểm tra theo yêu cầu người dùng", "view", null), null, "r2", default);
            await A(db).RequireAsync(_viewer, _u, s.AccessId, false, "view_breakdown", null, "r3", default);
        }
        await using (var db = Db())
        {
            var actions = await db.Set<DataAccessAudit>().Where(a => a.OwnerUserId == _u).Select(a => new { a.Action, a.Result }).ToListAsync();
            Assert.Contains(actions, a => a.Action == "view_breakdown" && a.Result == "denied");
            Assert.Contains(actions, a => a.Action == "view_breakdown" && a.Result == "ok");
        }
    }
}
