using System.Data.Common;
using LHT.Application.Features.Finance;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Xunit;

namespace LHT.Tests;

/// <summary>Đếm số câu SQL đọc bảng tỷ giá (TyGia).</summary>
internal sealed class RateQueryCounter : DbCommandInterceptor
{
    public int Count;
    private void Seen(DbCommand c)
    {
        if (c.CommandText.Contains("[TyGia]", StringComparison.Ordinal)) Interlocked.Increment(ref Count);
    }
    public override ValueTask<InterceptionResult<DbDataReader>> ReaderExecutingAsync(DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result, CancellationToken ct = default)
    {
        Seen(command);
        return base.ReaderExecutingAsync(command, eventData, result, ct);
    }
}

/// <summary>
/// Đợt 1 • FinanceQueryService.ListAsync + lọc nhóm "Khác": một bảng tỷ giá cho mỗi request (không nạp hai lần, không dùng chung giữa người dùng);
/// tổng tiền và danh sách tiền tệ thiếu tỷ giá giữ nguyên.
/// </summary>
public sealed class FinanceRateSharingTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Rates_{Guid.NewGuid():N}";
    private static readonly DateTimeOffset From = new(2026, 10, 1, 0, 0, 0, TimeSpan.FromHours(7));
    private static readonly DateTimeOffset To = From.AddMonths(1);
    private Guid _a, _b;

    private AppDbContext Db(RateQueryCounter? counter = null)
    {
        var b = new DbContextOptionsBuilder<AppDbContext>().UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System));
        if (counter is not null) b.AddInterceptors(counter);
        return new AppDbContext(b.Options);
    }

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        _a = await SeedAsync(db, "a", usdRate: 25_000m);
        _b = await SeedAsync(db, "b", usdRate: null); // B không có tỷ giá USD → không được dùng tỷ giá của A
    }

    public async Task DisposeAsync()
    {
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    /// <summary>10 nhóm chi: 7 nhóm lớn (VND) + nhóm "Khác" gồm 2 USD, 30.000 VND và 5 EUR (thiếu tỷ giá → tính nguyên số, báo thiếu).</summary>
    private static async Task<Guid> SeedAsync(AppDbContext db, string tag, decimal? usdRate)
    {
        var u = Guid.CreateVersion7();
        db.Users.Add(new User { Id = u, Email = $"{tag}@rates.local", Username = $"rates_{tag}", PasswordHash = "x", DisplayName = tag });
        Account Acc(string cur) => new() { Id = Guid.CreateVersion7(), UserId = u, Name = cur, Type = AccountType.Cash, CurrencyCode = cur };
        var vnd = Acc("VND");
        var usd = Acc("USD");
        var eur = Acc("EUR");
        db.AddRange(vnd, usd, eur);
        var cats = Enumerable.Range(0, 10).Select(i => new Category { Id = Guid.CreateVersion7(), UserId = u, Name = $"N{i}", Type = CategoryType.Expense }).ToList();
        db.AddRange(cats);
        Transaction Tx(Account a, Category c, decimal amount, int day) => new()
        {
            Id = Guid.CreateVersion7(), UserId = u, AccountId = a.Id, CategoryId = c.Id, Type = TransactionType.Expense, Amount = amount, CurrencyCode = a.CurrencyCode,
            OccurredAt = From.AddDays(day),
        };
        db.Add(Tx(usd, cats[0], 2m, 1));
        db.Add(Tx(vnd, cats[1], 30_000m, 2));
        db.Add(Tx(eur, cats[2], 5m, 3));
        for (var i = 3; i < 10; i++) db.Add(Tx(vnd, cats[i], i * 1_000_000m, i));
        if (usdRate is { } r)
            db.Add(new ExchangeRate { Id = Guid.CreateVersion7(), UserId = u, FromCode = "USD", ToCode = "VND", Rate = r, EffectiveDate = new DateOnly(2026, 1, 1) });
        await db.SaveChangesAsync();
        return u;
    }

    [Fact]
    public async Task Other_group_list_loads_rates_once_and_keeps_totals_and_missing_rates()
    {
        var counter = new RateQueryCounter();
        await using var db = Db(counter);
        var q = new FinanceQueryService(db, TimeProvider.System);

        var summary = await q.SummaryAsync(_a, From, To, "Asia/Ho_Chi_Minh", false, default);
        var otherSlice = summary.TopExpenseCategories.Single(x => x.Kind == "other");
        Assert.Equal("80005", otherSlice.Amount); // 2×25.000 + 30.000 + 5 (EUR thiếu tỷ giá)

        counter.Count = 0;
        var other = await q.ListAsync(_a, new TransactionQuery { From = From, ToExclusive = To, CategoryGroup = "other", Tz = "Asia/Ho_Chi_Minh" }, 100, default);
        Assert.Equal(1, counter.Count); // trước đây 2 (GroupFilterAsync + tổng)
        Assert.Equal(otherSlice.Amount, other.Expense);
        Assert.Equal(3, other.TotalCount);
        Assert.Equal(["EUR"], other.MissingRateCurrencies);

        counter.Count = 0;
        var plain = await q.ListAsync(_a, new TransactionQuery { From = From, ToExclusive = To, Tz = "Asia/Ho_Chi_Minh" }, 100, default);
        Assert.Equal(1, counter.Count);
        Assert.Equal(["EUR"], plain.MissingRateCurrencies);
        Assert.Equal(summary.Expense, plain.Expense);
    }

    [Fact]
    public async Task Rates_are_never_shared_between_users()
    {
        await using var db = Db();
        var q = new FinanceQueryService(db, TimeProvider.System);
        var a = await q.ListAsync(_a, new TransactionQuery { From = From, ToExclusive = To, CategoryGroup = "other" }, 100, default);
        var b = await q.ListAsync(_b, new TransactionQuery { From = From, ToExclusive = To, CategoryGroup = "other" }, 100, default);
        Assert.Equal("80005", a.Expense);
        Assert.Equal("30007", b.Expense); // B: USD không quy đổi được → 2 + 30.000 + 5
        Assert.Equal(["EUR", "USD"], b.MissingRateCurrencies);
        Assert.Equal(["EUR"], a.MissingRateCurrencies);
    }
}
