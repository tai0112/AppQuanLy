using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Nhà cho thuê: đồng bộ decimal, chủ sở hữu, tổng phiếu do server cộng, phân bổ không vượt giao dịch, xung đột phiên bản, kỳ không nhân bản.</summary>
public sealed class RentalSyncTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_RentalTest_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(params (string Entity, object Data)[] items) => new(items.Select(x => new SyncChange(x.Entity, J(x.Data))).ToList());

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private sealed record Fx(Guid User, Guid Account, Guid Property, Guid Floor, Guid Meter, Guid Tenant, Guid Period);

    private static readonly DateOnly Nov = new(2026, 11, 1);

    private async Task<Fx> SetupAsync(AppDbContext db, string tag)
    {
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@test.local", Username = tag, PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        var f = new Fx(me, Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7());
        var r = await Sync(db).PushAsync(me, Req(
            ("accounts", new { id = f.Account, name = "Ví", type = 1, currencyCode = "VND", openingBalance = 0m }),
            ("rentalProperties", new { id = f.Property, name = "Nhà 3 tầng", currencyCode = "VND" }),
            ("rentalFloors", new { id = f.Floor, propertyId = f.Property, name = "Tầng 1", sortOrder = 0 }),
            ("rentalTenants", new { id = f.Tenant, name = "Anh A" }),
            ("rentalMeters", new { id = f.Meter, propertyId = f.Property, floorId = f.Floor, meterType = 1, name = "Điện T1", unit = "kWh", precision = 1 }),
            ("rentalOccupancies", new { id = Guid.CreateVersion7(), tenantId = f.Tenant, propertyId = f.Property, floorId = f.Floor, effectiveFrom = Nov, headcount = 2 }),
            ("rentalPeriods", new { id = f.Period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1, revision = 0 })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        return f;
    }

    [Fact]
    public async Task T026_DecimalReadingsRoundTripExactly_TooManyDecimalsRejected()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "rt_dec");
        var ids = new[] { Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7() };
        var r = await Sync(db).PushAsync(f.User, Req(
            ("rentalReadings", new { id = ids[0], meterId = f.Meter, readOn = new DateOnly(2026, 10, 31), readingKind = 1, value = 5342.7m }),
            ("rentalReadings", new { id = ids[1], meterId = f.Meter, readOn = new DateOnly(2026, 11, 30), readingKind = 1, value = 6150.5m }),
            ("rentalReadings", new { id = ids[2], meterId = f.Meter, readOn = new DateOnly(2026, 12, 1), readingKind = 1, value = 6150.1234m })
        ), CancellationToken.None);
        Assert.Equal("rental_invalid", r.Rejected.Single().Reason);
        db.ChangeTracker.Clear();
        Assert.Equal(6150.5m, (await db.RentalReadings.AsNoTracking().SingleAsync(x => x.Id == ids[1])).Value);
        // Pull trả đúng giá trị thập phân
        var pulled = (await Sync(db).PullAsync(f.User, null, CancellationToken.None)).Changes["rentalReadings"];
        Assert.Contains(pulled, x => x.GetProperty("value").GetDecimal() == 5342.7m);
        // Âm bị chặn
        r = await Sync(db).PushAsync(f.User, Req(("rentalReadings", new { id = Guid.CreateVersion7(), meterId = f.Meter, readOn = Nov, readingKind = 1, value = -1m })), CancellationToken.None);
        Assert.Equal("rental_invalid", r.Rejected.Single().Reason);
    }

    [Fact]
    public async Task T087_OtherOwnerCannotReferenceOrEdit_PullIsolated()
    {
        await using var db = CreateDb();
        var a = await SetupAsync(db, "rt_a");
        var b = await SetupAsync(db, "rt_b");
        // B gắn tầng vào nhà của A → từ chối
        var r = await Sync(db).PushAsync(b.User, Req(("rentalFloors", new { id = Guid.CreateVersion7(), propertyId = a.Property, name = "Lậu" })), CancellationToken.None);
        Assert.Equal("rental_ref", r.Rejected.Single().Reason);
        // B sửa nhà của A (cùng Id) → forbidden
        r = await Sync(db).PushAsync(b.User, Req(("rentalProperties", new { id = a.Property, name = "Chiếm" })), CancellationToken.None);
        Assert.Equal("forbidden", r.Rejected.Single().Reason);
        // Pull của B không có dữ liệu của A
        var pulled = (await Sync(db).PullAsync(b.User, null, CancellationToken.None)).Changes["rentalProperties"];
        Assert.DoesNotContain(pulled, x => x.GetProperty("id").GetGuid() == a.Property);
    }

    [Fact]
    public async Task T040_PeriodRetrySameIdIsIdempotent_DuplicateMonthBlocked()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "rt_period");
        var again = new { id = f.Period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1, revision = 0 };
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", again)), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(1, await db.RentalPeriods.CountAsync(x => x.PropertyId == f.Property));
        // Id khác cùng tháng → không tạo kỳ thứ hai (unique)
        var r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", new { id = Guid.CreateVersion7(), propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1 })), CancellationToken.None);
        Assert.Single(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(1, await db.RentalPeriods.CountAsync(x => x.PropertyId == f.Property));
    }

    [Fact]
    public async Task T046_T081_StatementTotalRecomputed_IssuedNeedsRevision_PeriodConflictDetected()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "rt_stmt");
        var st = Guid.CreateVersion7();
        const string lines = "[{\"name\":\"Điện\",\"amount\":3231200},{\"name\":\"Nước\",\"amount\":400000}]";
        // Tổng sai so với dòng → từ chối
        var r = await Sync(db).PushAsync(f.User, Req(("rentalStatements", new { id = st, periodId = f.Period, tenantId = f.Tenant, status = 2, revision = 1, total = 9_999_999m, linesJson = lines })), CancellationToken.None);
        Assert.Equal("rental_total", r.Rejected.Single().Reason);
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", new { id = st, periodId = f.Period, tenantId = f.Tenant, status = 2, revision = 1, total = 3_631_200m, linesJson = lines })), CancellationToken.None)).Rejected);
        // Sửa phiếu đã phát hành mà không tăng phiên bản → từ chối
        const string lines2 = "[{\"name\":\"Điện\",\"amount\":3231200},{\"name\":\"Nước\",\"amount\":500000}]";
        r = await Sync(db).PushAsync(f.User, Req(("rentalStatements", new { id = st, periodId = f.Period, tenantId = f.Tenant, status = 2, revision = 1, total = 3_731_200m, linesJson = lines2 })), CancellationToken.None);
        Assert.Equal("revision_conflict", r.Rejected.Single().Reason);
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", new { id = st, periodId = f.Period, tenantId = f.Tenant, status = 2, revision = 2, total = 3_731_200m, linesJson = lines2 })), CancellationToken.None)).Rejected);

        // Hai thiết bị cùng quyết toán từ phiên bản 0: máy đầu được, máy sau (cùng phiên bản, kết quả khác) bị phát hiện xung đột
        object Settle(string json) => new { id = f.Period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 2, revision = 1, settlementJson = json };
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Settle("{\"diff\":423000}"))), CancellationToken.None)).Rejected);
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Settle("{\"diff\":423000}"))), CancellationToken.None)).Rejected); // thử lại y hệt
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Settle("{\"diff\":1}"))), CancellationToken.None);
        Assert.Equal("revision_conflict", r.Rejected.Single().Reason);
        // Phiên bản cũ hơn → xung đột
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", new { id = f.Period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1, revision = 0 })), CancellationToken.None);
        Assert.Equal("revision_conflict", r.Rejected.Single().Reason);
    }

    [Fact]
    public async Task T049_T071_BillZeroOnlyWhenConfirmed_AllocationCannotExceedTransaction()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "rt_alloc");
        var bill = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(f.User, Req(("rentalBills", new { id = Guid.CreateVersion7(), periodId = f.Period, feeGroup = 2, amount = 0m, dataStatus = 1 })), CancellationToken.None);
        Assert.Equal("rental_invalid", r.Rejected.Single().Reason);
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(
            ("rentalBills", new { id = Guid.CreateVersion7(), periodId = f.Period, feeGroup = 3, amount = 0m, dataStatus = 2 }),
            ("rentalBills", new { id = bill, periodId = f.Period, feeGroup = 1, amount = 3_520_000m, dataStatus = 1 })), CancellationToken.None)).Rejected);

        // Một giao dịch chi 3.000.000 phân bổ: 2.000.000 + 1.000.000 được, thêm 1 đồng → vượt
        var tx = Guid.CreateVersion7();
        var now = DateTimeOffset.UtcNow;
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(
            ("transactions", new { id = tx, type = 1, amount = 3_000_000m, currencyCode = "VND", accountId = f.Account, occurredAt = now }),
            ("rentalAllocations", new { id = Guid.CreateVersion7(), transactionId = tx, targetType = 2, targetId = bill, periodId = f.Period, amount = 2_000_000m }),
            ("rentalAllocations", new { id = Guid.CreateVersion7(), transactionId = tx, targetType = 2, targetId = bill, periodId = f.Period, amount = 1_000_000m })), CancellationToken.None)).Rejected);
        r = await Sync(db).PushAsync(f.User, Req(("rentalAllocations", new { id = Guid.CreateVersion7(), transactionId = tx, targetType = 2, targetId = bill, periodId = f.Period, amount = 1m })), CancellationToken.None);
        Assert.Equal("allocation_exceeds", r.Rejected.Single().Reason);
        // Giao dịch chi không phân bổ được cho phiếu thu
        var st = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", new { id = st, periodId = f.Period, tenantId = f.Tenant, status = 2, revision = 1, total = 100m, linesJson = "[{\"amount\":100}]" })), CancellationToken.None)).Rejected);
        r = await Sync(db).PushAsync(f.User, Req(("rentalAllocations", new { id = Guid.CreateVersion7(), transactionId = tx, targetType = 1, targetId = st, periodId = f.Period, amount = 1m })), CancellationToken.None);
        Assert.Equal("rental_invalid", r.Rejected.Single().Reason);
    }

    [Fact]
    public async Task T037_PercentFeeCannotReferencePercentOrItself()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "rt_pct");
        var fixedFee = Guid.CreateVersion7();
        var pct = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(
            ("rentalFeeTemplates", new { id = fixedFee, propertyId = f.Property, name = "Nước", feeGroup = 2, method = 1, amount = 400_000m, allocation = 1, cycleMonths = 1, startPeriod = Nov }),
            ("rentalFeeTemplates", new { id = pct, propertyId = f.Property, name = "Phí quản lý", feeGroup = 9, method = 5, amount = 10m, allocation = 1, cycleMonths = 1, startPeriod = Nov, percentBaseJson = $"[\"{fixedFee}\"]" })), CancellationToken.None)).Rejected);
        var r = await Sync(db).PushAsync(f.User, Req(("rentalFeeTemplates", new { id = Guid.CreateVersion7(), propertyId = f.Property, name = "Vòng", feeGroup = 9, method = 5, amount = 5m, allocation = 1, cycleMonths = 1, startPeriod = Nov, percentBaseJson = $"[\"{pct}\"]" })), CancellationToken.None);
        Assert.Equal("rental_cycle", r.Rejected.Single().Reason);
    }

    [Fact]
    public async Task FEE_DeleteTemplate_BlockedWhenInIssuedStatement_AllowedWhenUnused()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "rt_feedel");
        Guid used = Guid.CreateVersion7(), unused = Guid.CreateVersion7();
        object Fee(Guid id, string name, DateTimeOffset? del = null) => new { id, propertyId = f.Property, name, feeGroup = 2, method = 1, amount = 400_000m, allocation = 1, cycleMonths = 1, startPeriod = Nov, deletedAt = del };
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalFeeTemplates", Fee(used, "Nước")), ("rentalFeeTemplates", Fee(unused, "Rác"))), CancellationToken.None)).Rejected);
        var lines = $"[{{\"key\":\"fee:{used}\",\"name\":\"Nước\",\"group\":2,\"amount\":400000,\"templateId\":\"{used}\"}}]";
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", new { id = Guid.CreateVersion7(), periodId = f.Period, tenantId = f.Tenant, status = 2, revision = 1, total = 400_000m, linesJson = lines })), CancellationToken.None)).Rejected);
        var now = DateTimeOffset.UtcNow;
        var r = await Sync(db).PushAsync(f.User, Req(("rentalFeeTemplates", Fee(used, "Nước", now)), ("rentalFeeTemplates", Fee(unused, "Rác", now))), CancellationToken.None);
        Assert.Equal("rental_locked", r.Rejected.Single().Reason);
        Assert.Equal(used, r.Rejected.Single().Id);
    }
}
