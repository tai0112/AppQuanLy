using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// V5 ER13 — xoá kỳ nháp / huỷ kỳ đã phát hành qua đồng bộ: server kiểm tra lại phụ thuộc, xoá theo phiếu nháp + hoá đơn chưa trả
/// cùng lô (nguyên tử), giữ chỉ số công tơ, chặn kỳ có tiền / đã quyết toán / nợ chuyển kỳ, xung đột phiên bản, không hồi sinh, thử lại idempotent.
/// </summary>
public sealed class V5Rental_PeriodDeleteTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_V5Rental_{Guid.NewGuid():N}";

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

    private sealed record Fx(Guid User, Guid Account, Guid Property, Guid Floor, Guid Meter, Guid Tenant, Guid Period, Guid Reading);

    private static readonly DateOnly Nov = new(2026, 11, 1);
    private static readonly DateOnly NovEnd = new(2026, 11, 30);
    private static readonly DateTimeOffset Now = DateTimeOffset.UtcNow;

    private static object Period(Fx f, int revision, int status = 1, bool deleted = false, Guid? id = null, DateOnly? month = null) => new
    {
        id = id ?? f.Period,
        propertyId = f.Property,
        period = month ?? Nov,
        startDate = month ?? Nov,
        endDate = month is { } m ? m.AddMonths(1).AddDays(-1) : NovEnd,
        status,
        revision,
        deletedAt = deleted ? Now : (DateTimeOffset?)null,
    };

    private async Task<Fx> SetupAsync(AppDbContext db, string tag)
    {
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@test.local", Username = tag, PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        var f = new Fx(me, Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7());
        var r = await Sync(db).PushAsync(me, Req(
            ("accounts", new { id = f.Account, name = "Ví", type = 1, currencyCode = "VND", openingBalance = 0m }),
            ("rentalProperties", new { id = f.Property, name = "Nhà", currencyCode = "VND" }),
            ("rentalFloors", new { id = f.Floor, propertyId = f.Property, name = "Tầng 1", sortOrder = 0 }),
            ("rentalTenants", new { id = f.Tenant, name = "Anh A" }),
            ("rentalMeters", new { id = f.Meter, propertyId = f.Property, floorId = f.Floor, meterType = 1, name = "Điện T1", unit = "kWh", precision = 1 }),
            ("rentalReadings", new { id = f.Reading, meterId = f.Meter, readOn = NovEnd, readingKind = 1, value = 1807.8m }),
            ("rentalPeriods", Period(f, 0))
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        return f;
    }

    private static object Statement(Fx f, Guid id, int status, int revision = 0, bool deleted = false) => new
    {
        id,
        periodId = f.Period,
        tenantId = f.Tenant,
        status,
        revision,
        total = 100m,
        linesJson = "[{\"amount\":100}]",
        deletedAt = deleted ? Now : (DateTimeOffset?)null,
    };

    private static object Bill(Fx f, Guid id, bool deleted = false, Guid? split = null) => new
    {
        id,
        periodId = f.Period,
        feeGroup = 1,
        amount = 500_000m,
        dataStatus = 1,
        splitGroupId = split,
        deletedAt = deleted ? Now : (DateTimeOffset?)null,
    };

    [Fact]
    public async Task R22_R23_R25_R34_DraftPeriodDelete_CascadesDrafts_KeepsReadings_RetryIdempotent()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "v5r_del");
        var draft = Guid.CreateVersion7();
        var bill = Guid.CreateVersion7();
        var other = Guid.CreateVersion7(); // phiếu nháp do máy khác tạo, máy này chưa biết
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", Statement(f, draft, 1)), ("rentalBills", Bill(f, bill))), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        // Máy này chỉ gửi tombstone kỳ (phiên bản tăng) — server xoá theo phiếu nháp + hoá đơn chưa trả trong cùng lô
        var r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, deleted: true))), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.NotNull((await db.RentalPeriods.IgnoreQueryFilters().SingleAsync(x => x.Id == f.Period)).DeletedAt);
        Assert.NotNull((await db.RentalStatements.IgnoreQueryFilters().SingleAsync(x => x.Id == draft)).DeletedAt);
        Assert.NotNull((await db.RentalBills.IgnoreQueryFilters().SingleAsync(x => x.Id == bill)).DeletedAt);
        Assert.Null((await db.RentalReadings.IgnoreQueryFilters().SingleAsync(x => x.Id == f.Reading)).DeletedAt); // chỉ số dùng chung giữ nguyên
        // Pull trả tombstone của kỳ + bản ghi con để máy khác cũng ẩn
        var pulled = (await Sync(db).PullAsync(f.User, null, CancellationToken.None)).Changes;
        Assert.Contains(pulled["rentalStatements"], x => x.GetProperty("id").GetGuid() == draft && x.GetProperty("deletedAt").ValueKind != JsonValueKind.Null);
        // Thử lại cùng tombstone (mất phản hồi) + tombstone con → idempotent
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, deleted: true)), ("rentalStatements", Statement(f, draft, 1, deleted: true)), ("rentalBills", Bill(f, bill, deleted: true))), CancellationToken.None);
        Assert.Empty(r.Rejected);
        // Máy cũ đẩy phiếu nháp vào kỳ đã xoá → từ chối (không hồi sinh)
        r = await Sync(db).PushAsync(f.User, Req(("rentalStatements", Statement(f, other, 1))), CancellationToken.None);
        Assert.Equal("rental_deleted", r.Rejected.Single().Reason);
    }

    [Fact]
    public async Task R33_RecreateAfterDelete_NeedsNewerRevision_OldStatementsNotResurrected()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "v5r_recreate");
        var draft = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", Statement(f, draft, 1))), CancellationToken.None)).Rejected);
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, deleted: true))), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        // Thiết bị cũ (chưa biết đã xoá) đẩy lại kỳ phiên bản cũ → không hồi sinh
        var r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 0))), CancellationToken.None);
        Assert.Equal("rental_deleted", r.Rejected.Single().Reason);
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1))), CancellationToken.None);
        Assert.Equal("rental_deleted", r.Rejected.Single().Reason);
        // Tạo lại có chủ đích: phiên bản mới hơn tombstone → được, cùng Id tất định (không nhân bản kỳ)
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 2))), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(1, await db.RentalPeriods.CountAsync(x => x.PropertyId == f.Property));
        // Phiếu nháp cũ đã xoá không quay lại
        r = await Sync(db).PushAsync(f.User, Req(("rentalStatements", Statement(f, draft, 1))), CancellationToken.None);
        Assert.Equal("rental_deleted", r.Rejected.Single().Reason);
        db.ChangeTracker.Clear();
        Assert.NotNull((await db.RentalStatements.IgnoreQueryFilters().SingleAsync(x => x.Id == draft)).DeletedAt);
    }

    [Fact]
    public async Task R26_R27_R28_IssuedOrPaidBlocksDelete_StatementHistoryNotDeletable_CancelNeedsNoMoney()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "v5r_issued");
        var st = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalStatements", Statement(f, st, 2, revision: 1))), CancellationToken.None)).Rejected);
        // Có phiếu đã phát hành → không xoá kỳ, không xoá phiếu (chỉ huỷ)
        var r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, deleted: true)), ("rentalStatements", Statement(f, st, 2, revision: 1, deleted: true))), CancellationToken.None);
        Assert.Equal(2, r.Rejected.Count);
        Assert.All(r.Rejected, x => Assert.Equal("rental_locked", x.Reason));
        db.ChangeTracker.Clear();
        Assert.Null((await db.RentalPeriods.IgnoreQueryFilters().SingleAsync(x => x.Id == f.Period)).DeletedAt);
        // Huỷ kỳ (chưa thu): phiếu huỷ (giữ lịch sử) + kỳ trạng thái 3, phiên bản tăng → được
        r = await Sync(db).PushAsync(f.User, Req(("rentalStatements", Statement(f, st, 3, revision: 2)), ("rentalPeriods", Period(f, 1, status: 3))), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        var cancelled = await db.RentalStatements.SingleAsync(x => x.Id == st);
        Assert.Equal(3, cancelled.Status);
        Assert.Null(cancelled.DeletedAt);
        // Kỳ đã huỷ: không xoá được (lịch sử phiếu phát hành)
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 2, status: 3, deleted: true))), CancellationToken.None);
        Assert.Equal("rental_locked", r.Rejected.Single().Reason);

        // Kỳ khác đã nhận tiền → huỷ kỳ bị chặn, hoá đơn đã trả không xoá được, giao dịch thật giữ nguyên
        var dec = new DateOnly(2026, 12, 1);
        var p2 = Guid.CreateVersion7();
        var st2 = Guid.CreateVersion7();
        var bill = Guid.CreateVersion7();
        var txIn = Guid.CreateVersion7();
        var txOut = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(
            ("rentalPeriods", Period(f, 0, id: p2, month: dec)),
            ("rentalStatements", new { id = st2, periodId = p2, tenantId = f.Tenant, status = 2, revision = 1, total = 100m, linesJson = "[{\"amount\":100}]" }),
            ("rentalBills", new { id = bill, periodId = p2, feeGroup = 1, amount = 500_000m, dataStatus = 1 }),
            ("transactions", new { id = txIn, type = 2, amount = 100m, currencyCode = "VND", accountId = f.Account, occurredAt = Now }),
            ("transactions", new { id = txOut, type = 1, amount = 500_000m, currencyCode = "VND", accountId = f.Account, occurredAt = Now }),
            ("rentalAllocations", new { id = Guid.CreateVersion7(), transactionId = txIn, targetType = 1, targetId = st2, periodId = p2, amount = 100m }),
            ("rentalAllocations", new { id = Guid.CreateVersion7(), transactionId = txOut, targetType = 2, targetId = bill, periodId = p2, amount = 500_000m })), CancellationToken.None)).Rejected);
        r = await Sync(db).PushAsync(f.User, Req(
            ("rentalPeriods", Period(f, 1, status: 3, id: p2, month: dec)),
            ("rentalBills", new { id = bill, periodId = p2, feeGroup = 1, amount = 500_000m, dataStatus = 1, deletedAt = Now })), CancellationToken.None);
        Assert.Equal(2, r.Rejected.Count);
        Assert.All(r.Rejected, x => Assert.Equal("rental_locked", x.Reason));
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, id: p2, month: dec, deleted: true))), CancellationToken.None);
        Assert.Equal("rental_locked", r.Rejected.Single().Reason);
        db.ChangeTracker.Clear();
        Assert.Equal(2, await db.Transactions.CountAsync(x => x.Id == txIn || x.Id == txOut));
    }

    [Fact]
    public async Task R29_R30_R32_SettledLocked_CarryOverBlocks_SplitBillBlocks_RevisionConflict()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "v5r_lock");
        // Thiết bị khác đã quyết toán (phiên bản 1) — máy này xoá từ phiên bản 0 → xung đột / khoá, không xoá
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", new { id = f.Period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = NovEnd, status = 2, revision = 1, resolution = 3, settlementJson = "{\"diff\":1}" })), CancellationToken.None)).Rejected);
        var r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, deleted: true))), CancellationToken.None);
        Assert.Equal("rental_locked", r.Rejected.Single().Reason);
        // Kỳ sau nhận chênh lệch chuyển sang → không xoá
        var dec = new DateOnly(2026, 12, 1);
        var p2 = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 0, id: p2, month: dec))), CancellationToken.None)).Rejected);
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, id: p2, month: dec, deleted: true))), CancellationToken.None);
        Assert.Equal("rental_locked", r.Rejected.Single().Reason);
        // Hoá đơn chia nhiều kỳ → không xoá kỳ
        var jan = new DateOnly(2027, 1, 1);
        var p3 = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(
            ("rentalPeriods", Period(f, 0, id: p3, month: jan)),
            ("rentalBills", new { id = Guid.CreateVersion7(), periodId = p3, feeGroup = 1, amount = 500_000m, dataStatus = 1, splitGroupId = Guid.CreateVersion7() })), CancellationToken.None)).Rejected);
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, id: p3, month: jan, deleted: true))), CancellationToken.None);
        Assert.Equal("rental_locked", r.Rejected.Single().Reason);
        // Xoá cùng phiên bản server (máy khác vừa mở lại → rev 1) → revision_conflict
        var feb = new DateOnly(2027, 2, 1);
        var p4 = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, id: p4, month: feb))), CancellationToken.None)).Rejected);
        r = await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 1, id: p4, month: feb, deleted: true))), CancellationToken.None);
        Assert.Equal("revision_conflict", r.Rejected.Single().Reason);
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(("rentalPeriods", Period(f, 2, id: p4, month: feb, deleted: true))), CancellationToken.None)).Rejected);
    }

    [Fact]
    public async Task R35_OtherOwnerCannotDeletePeriod()
    {
        await using var db = CreateDb();
        var a = await SetupAsync(db, "v5r_owner_a");
        var b = await SetupAsync(db, "v5r_owner_b");
        var r = await Sync(db).PushAsync(b.User, Req(("rentalPeriods", Period(a, 5, deleted: true))), CancellationToken.None);
        Assert.Equal("forbidden", r.Rejected.Single().Reason);
        db.ChangeTracker.Clear();
        Assert.Null((await db.RentalPeriods.IgnoreQueryFilters().SingleAsync(x => x.Id == a.Period)).DeletedAt);
        // Trạng thái không hợp lệ
        r = await Sync(db).PushAsync(a.User, Req(("rentalPeriods", Period(a, 1, status: 4))), CancellationToken.None);
        Assert.Equal("rental_invalid", r.Rejected.Single().Reason);
    }
}
