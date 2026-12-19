using LHT.Application.Common;
using LHT.Application.Features.DataAccess;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Grocery;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Đợt 1 • Offset phân trang tính bằng long: trang 1, trang cuối, trang rỗng hợp lệ; int.MaxValue → lỗi validation 400 (không tràn thành offset âm / lỗi SQL 500).
/// Danh sách giá đi chợ: nhiều giá trùng → thứ tự ổn định theo Offer.Id, đủ mọi bản ghi qua các trang (SQL Server thật).
/// </summary>
public sealed class PagingOffsetTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Paging_{Guid.NewGuid():N}";
    private readonly MemoryCache _cache = new(new MemoryCacheOptions());
    private Guid _owner;

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private sealed class Mon<T>(T v) : IOptionsMonitor<T>
    {
        public T CurrentValue => v;
        public T Get(string? name) => v;
        public IDisposable? OnChange(Action<T, string?> listener) => null;
    }

    private static readonly Mon<GroceryOptions> Grocery = new(new GroceryOptions { ShowTestData = true });

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
        await new GrocerySeeder(db).SeedAsync(default);
        _owner = Guid.CreateVersion7();
        db.Users.Add(new User { Id = _owner, Email = "p@paging.local", Username = "paging_owner", PasswordHash = "x", DisplayName = "Owner" });
        await db.SaveChangesAsync();
    }

    public async Task DisposeAsync()
    {
        _cache.Dispose();
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static void Is400(AppException ex)
    {
        Assert.Equal(400, ex.StatusCode);
        Assert.Equal(ErrorCodes.Validation, ex.Code);
    }

    [Fact]
    public void Offset_is_computed_in_long_and_rejects_int_overflow()
    {
        Assert.Equal(0, Paging.Offset(1, 20));
        Assert.Equal(40, Paging.Offset(3, 20));
        Assert.Equal(int.MaxValue - 1, Paging.Offset(int.MaxValue, 1));
        Is400(Assert.Throws<AppException>(() => Paging.Offset(int.MaxValue, 20)));
        Is400(Assert.Throws<AppException>(() => Paging.Offset(int.MaxValue / 100 + 2, 100)));
    }

    [Fact]
    public async Task Finance_list_first_last_empty_and_max_page()
    {
        await using (var db = Db())
        {
            var acc = new Account { Id = Guid.CreateVersion7(), UserId = _owner, Name = "Ví", Type = AccountType.Cash, CurrencyCode = "VND" };
            db.Add(acc);
            for (var i = 0; i < 5; i++)
                db.Add(new Transaction
                {
                    Id = Guid.CreateVersion7(), UserId = _owner, AccountId = acc.Id, Type = TransactionType.Expense, Amount = 1000 + i, CurrencyCode = "VND",
                    OccurredAt = new DateTimeOffset(2026, 11, 1 + i, 0, 0, 0, TimeSpan.Zero),
                });
            await db.SaveChangesAsync();
        }
        await using var db2 = Db();
        var svc = new FinanceQueryService(db2, TimeProvider.System);
        TransactionQuery Q(int page) => new() { AllTime = true, Page = page, PageSize = 2 };
        var p1 = await svc.ListAsync(_owner, Q(1), 100, default);
        Assert.Equal(2, p1.Items.Count);
        Assert.Equal(5, p1.TotalCount);
        Assert.Single((await svc.ListAsync(_owner, Q(3), 100, default)).Items); // trang cuối
        var empty = await svc.ListAsync(_owner, Q(4), 100, default);
        Assert.Empty(empty.Items);
        Assert.Equal(5, empty.TotalCount);
        Is400(await Assert.ThrowsAsync<AppException>(() => svc.ListAsync(_owner, Q(int.MaxValue), 100, default)));
    }

    [Fact]
    public async Task Data_access_audits_and_streak_admin_list_reject_overflowing_page()
    {
        await using var db = Db();
        var access = new DataAccessService(db, new PermissionService(db, _cache), TimeProvider.System, new TestOptionsMonitor<WebDataOptions>(new WebDataOptions()));
        Assert.Empty((await access.AuditsAsync(null, null, 1, 50, default)).Items);
        Assert.Empty((await access.MineAsync(_owner, 2, 50, default)).Items);
        Is400(await Assert.ThrowsAsync<AppException>(() => access.AuditsAsync(null, null, int.MaxValue, 50, default)));
        Is400(await Assert.ThrowsAsync<AppException>(() => access.MineAsync(_owner, int.MaxValue, 50, default)));

        var streaks = new PostStreakService(db, new NoopRealtime(), NullLogger<PostStreakService>.Instance);
        var first = await streaks.AdminListAsync(null, 1, 100, default);
        Assert.Contains(first.Items, r => r.UserId == _owner);
        Assert.Empty((await streaks.AdminListAsync(null, 1000, 100, default)).Items);
        Is400(await Assert.ThrowsAsync<AppException>(() => streaks.AdminListAsync(null, int.MaxValue, 100, default)));
    }

    [Fact]
    public async Task Grocery_targets_reject_overflowing_page()
    {
        await using var db = Db();
        var sourceId = await db.Set<GrocerySource>().Select(s => s.Id).FirstAsync();
        var admin = new GroceryAdminService(db, new GroceryJobQueue(db, TimeProvider.System), Grocery, TimeProvider.System);
        var first = await admin.TargetsAsync(sourceId, null, null, null, 1, 50, default);
        Assert.Empty(first.Items);
        // Thứ tự tham số PagedResult (Page, PageSize, TotalCount) đúng — app quản trị đọc totalCount / pageSize
        Assert.Equal((1, 50, 0), (first.Page, first.PageSize, first.TotalCount));
        Is400(await Assert.ThrowsAsync<AppException>(() => admin.TargetsAsync(sourceId, null, null, null, int.MaxValue, 50, default)));
    }

    [Fact]
    public async Task Grocery_offers_with_tied_prices_page_through_every_offer_once()
    {
        var now = DateTimeOffset.UtcNow;
        var expected = new HashSet<Guid>();
        await using (var db = Db())
        {
            var src = new GrocerySource { Id = Guid.CreateVersion7(), Key = "tie-src", Name = "Nguồn trùng giá", DisplayEnabled = true };
            var store = new GroceryStore { Id = Guid.CreateVersion7(), SourceId = src.Id, Code = "tie-1", Name = "CH trùng giá", Region = "HCM", BranchVerified = true };
            var product = new GroceryProduct { Id = Guid.CreateVersion7(), Key = "tie-egg", Name = "Trứng trùng giá", SortOrder = 1 };
            db.AddRange(src, store, product);
            for (var i = 0; i < 11; i++)
            {
                var l = new GroceryListing { Id = Guid.NewGuid(), SourceId = src.Id, ProductId = product.Id, SourceSku = $"sku{i}", Name = $"Trứng {i}", MatchStatus = "confirmed" };
                // Id ngẫu nhiên: thiếu khoá phụ thì SQL Server được phép trả thứ tự khác nhau giữa các lần OFFSET.
                var o = new GroceryOffer { Id = Guid.NewGuid(), ListingId = l.Id, StoreId = store.Id, PriceVnd = i < 9 ? 30_000 : 25_000, ObservedAt = now, ConfirmedAt = now };
                db.AddRange(l, o);
                expected.Add(o.Id);
            }
            await db.SaveChangesAsync();
        }
        await using var db2 = Db();
        var q = new GroceryQueryService(db2, Grocery, TimeProvider.System);
        var seen = new List<Guid>();
        var prices = new List<long>();
        for (var page = 1; page <= 4; page++)
        {
            var r = await q.GetOffersAsync(null, null, null, "tie-egg", null, true, page, 3, default);
            Assert.Equal(11, r.TotalCount);
            seen.AddRange(r.Items.Select(x => x.Id));
            prices.AddRange(r.Items.Select(x => x.PriceVnd));
        }
        Assert.Equal(11, seen.Count);
        Assert.Equal(expected, seen.ToHashSet());
        Assert.Equal(prices.Order(), prices); // vẫn tăng dần theo giá
        // Cùng giá: thứ tự theo Offer.Id ổn định, lặp lại cho kết quả giống hệt
        var again = new List<Guid>();
        for (var page = 1; page <= 4; page++) again.AddRange((await q.GetOffersAsync(null, null, null, "tie-egg", null, true, page, 3, default)).Items.Select(x => x.Id));
        Assert.Equal(seen, again);
        // Hợp đồng thứ tự: cùng giá → Offer.Id tăng dần theo cách SQL Server so uniqueidentifier (SqlGuid), không theo chuỗi.
        var expectedOrder = seen.Zip(prices).OrderBy(x => x.Second).ThenBy(x => new System.Data.SqlTypes.SqlGuid(x.First)).Select(x => x.First).ToList();
        Assert.Equal(expectedOrder, seen);
        Is400(await Assert.ThrowsAsync<AppException>(() => q.GetOffersAsync(null, null, null, "tie-egg", null, true, int.MaxValue, 3, default)));
    }
}
