using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Xoá nhà cho thuê qua /sync/push (tombstone nhà): chỉ nhà nhập nhầm / chưa sử dụng; máy chủ kiểm tra lại phụ thuộc, xoá mềm
/// nhà + tầng + công tơ + mẫu phí nguyên tử, không để thiết bị cũ hồi sinh, không đụng người thuê / nhà khác / người khác.
/// </summary>
public sealed class RentalPropertyDeleteTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_RentalDel_{Guid.NewGuid():N}";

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

    private static readonly DateOnly Nov = new(2026, 11, 1);

    private sealed record Fx(Guid User, Guid Property, Guid Floor, Guid Meter, Guid Fee, Guid Tenant, Guid OtherProperty);

    private async Task<SyncPushResponse> PushAsync(Guid me, params (string Entity, object Data)[] items)
    {
        await using var db = CreateDb();
        return await Sync(db).PushAsync(me, Req(items), CancellationToken.None);
    }

    /// <summary>Nhà mới tạo nhanh: tầng + công tơ + mẫu phí (chưa dùng). Kèm người thuê và một nhà khác.</summary>
    private async Task<Fx> SetupAsync(string tag)
    {
        var me = Guid.CreateVersion7();
        await using (var db = CreateDb())
        {
            db.Users.Add(new User { Id = me, Email = $"{tag}{me:N}@t.local", Username = $"{tag}{me:N}"[..20], PasswordHash = "x", DisplayName = tag });
            await db.SaveChangesAsync();
        }
        var f = new Fx(me, Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7());
        var r = await PushAsync(me,
            ("rentalProperties", new { id = f.Property, name = "Nhà nhập nhầm", currencyCode = "VND" }),
            ("rentalProperties", new { id = f.OtherProperty, name = "Nhà khác", currencyCode = "VND" }),
            ("rentalFloors", new { id = f.Floor, propertyId = f.Property, name = "Tầng 1", sortOrder = 0 }),
            ("rentalTenants", new { id = f.Tenant, name = "Anh A" }),
            ("rentalMeters", new { id = f.Meter, propertyId = f.Property, floorId = f.Floor, meterType = 1, name = "Điện T1", unit = "kWh", precision = 1 }),
            ("rentalFeeTemplates", new { id = f.Fee, propertyId = f.Property, name = "Tiền phòng", method = 1, allocation = 1, cycleMonths = 1, amount = 3_000_000m, startPeriod = Nov }));
        Assert.Empty(r.Rejected);
        return f;
    }

    private async Task<RentalProperty> PropertyAsync(Guid id)
    {
        await using var db = CreateDb();
        return await db.Set<RentalProperty>().IgnoreQueryFilters().AsNoTracking().SingleAsync(x => x.Id == id);
    }

    private static object Tomb(Fx f) => new { id = f.Property, name = "Nhà nhập nhầm", currencyCode = "VND", deletedAt = DateTimeOffset.UtcNow };

    [Fact]
    public async Task D01_Fresh_property_with_starter_config_is_deleted_atomically_and_retry_is_idempotent()
    {
        var f = await SetupAsync("d01");
        string? cursor;
        await using (var db = CreateDb()) cursor = (await Sync(db).PullAsync(f.User, null, default)).Cursor; // thiết bị 2 đã đồng bộ

        var r = await PushAsync(f.User, ("rentalProperties", Tomb(f)));
        Assert.Empty(r.Rejected);
        await using (var db = CreateDb())
        {
            Assert.NotNull((await db.Set<RentalFloor>().IgnoreQueryFilters().SingleAsync(x => x.Id == f.Floor)).DeletedAt);
            Assert.NotNull((await db.Set<RentalMeter>().IgnoreQueryFilters().SingleAsync(x => x.Id == f.Meter)).DeletedAt);
            Assert.NotNull((await db.Set<RentalFeeTemplate>().IgnoreQueryFilters().SingleAsync(x => x.Id == f.Fee)).DeletedAt);
            Assert.Null((await db.Set<RentalTenant>().SingleAsync(x => x.Id == f.Tenant)).DeletedAt); // người thuê dùng chung: giữ
            Assert.Null((await db.Set<RentalProperty>().SingleAsync(x => x.Id == f.OtherProperty)).DeletedAt); // nhà khác: giữ

            // Thiết bị 2 kéo tiếp: nhận tombstone nhà + cấu hình con
            var pull = await Sync(db).PullAsync(f.User, null, default, cursor);
            Assert.Contains(pull.Changes["rentalProperties"], x => x.GetProperty("id").GetGuid() == f.Property && x.GetProperty("deletedAt").ValueKind != JsonValueKind.Null);
            Assert.Contains(pull.Changes["rentalFloors"], x => x.GetProperty("id").GetGuid() == f.Floor);
            Assert.Contains(pull.Changes["rentalMeters"], x => x.GetProperty("id").GetGuid() == f.Meter);
            Assert.Contains(pull.Changes["rentalFeeTemplates"], x => x.GetProperty("id").GetGuid() == f.Fee);
        }
        var deletedAt = (await PropertyAsync(f.Property)).DeletedAt;

        // Gửi lại (mất phản hồi / bấm lại): chấp nhận, không lỗi, không xoá lặp
        r = await PushAsync(f.User, ("rentalProperties", Tomb(f)));
        Assert.Empty(r.Rejected);
        Assert.NotNull(deletedAt);
    }

    [Fact]
    public async Task D02_Open_period_blocks_until_period_is_deleted()
    {
        var f = await SetupAsync("d02");
        var period = Guid.CreateVersion7();
        var per = new { id = period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1, revision = 0 };
        Assert.Empty((await PushAsync(f.User, ("rentalPeriods", per))).Rejected);

        var r = await PushAsync(f.User, ("rentalProperties", Tomb(f)));
        Assert.Equal("rental_period_open", r.Rejected.Single().Reason);
        Assert.Null((await PropertyAsync(f.Property)).DeletedAt);
        await using (var db = CreateDb()) Assert.Null((await db.Set<RentalFloor>().SingleAsync(x => x.Id == f.Floor)).DeletedAt); // không xoá dở

        // Người dùng xoá kỳ nháp theo quy tắc hiện hành rồi thử lại
        Assert.Empty((await PushAsync(f.User, ("rentalPeriods", new { id = period, propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1, revision = 1, deletedAt = DateTimeOffset.UtcNow }))).Rejected);
        Assert.Empty((await PushAsync(f.User, ("rentalProperties", Tomb(f)))).Rejected);
        Assert.NotNull((await PropertyAsync(f.Property)).DeletedAt);
    }

    [Fact]
    public async Task D03_History_forces_archive_flow()
    {
        // Chỉ số công tơ đã ghi
        var a = await SetupAsync("d03a");
        Assert.Empty((await PushAsync(a.User, ("rentalReadings", new { id = Guid.CreateVersion7(), meterId = a.Meter, readOn = Nov, readingKind = 1, value = 120m }))).Rejected);
        Assert.Equal("rental_in_use", (await PushAsync(a.User, ("rentalProperties", Tomb(a)))).Rejected.Single().Reason);

        // Phạm vi thuê
        var b = await SetupAsync("d03b");
        Assert.Empty((await PushAsync(b.User, ("rentalOccupancies", new { id = Guid.CreateVersion7(), tenantId = b.Tenant, propertyId = b.Property, floorId = b.Floor, effectiveFrom = Nov, headcount = 1 }))).Rejected);
        Assert.Equal("rental_in_use", (await PushAsync(b.User, ("rentalProperties", Tomb(b)))).Rejected.Single().Reason);

        // Kỳ đã quyết toán
        var c = await SetupAsync("d03c");
        Assert.Empty((await PushAsync(c.User, ("rentalPeriods", new { id = Guid.CreateVersion7(), propertyId = c.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 2, revision = 1 }))).Rejected);
        Assert.Equal("rental_in_use", (await PushAsync(c.User, ("rentalProperties", Tomb(c)))).Rejected.Single().Reason);

        // Luồng lưu trữ vẫn chạy, dữ liệu giữ nguyên
        Assert.Empty((await PushAsync(c.User, ("rentalProperties", new { id = c.Property, name = "Nhà nhập nhầm", currencyCode = "VND", isArchived = true }))).Rejected);
        var p = await PropertyAsync(c.Property);
        Assert.True(p.IsArchived);
        Assert.Null(p.DeletedAt);
    }

    [Fact]
    public async Task D04_Old_device_cannot_resurrect_deleted_property_or_attach_new_data()
    {
        var f = await SetupAsync("d04");
        Assert.Empty((await PushAsync(f.User, ("rentalProperties", Tomb(f)))).Rejected);

        var r = await PushAsync(f.User,
            ("rentalProperties", new { id = f.Property, name = "Sửa trên máy cũ", currencyCode = "VND" }),
            ("rentalFloors", new { id = f.Floor, propertyId = f.Property, name = "Tầng 1 (sửa)", sortOrder = 0 }),
            ("rentalFloors", new { id = Guid.CreateVersion7(), propertyId = f.Property, name = "Tầng mới", sortOrder = 1 }),
            ("rentalMeters", new { id = Guid.CreateVersion7(), propertyId = f.Property, meterType = 1, name = "Công tơ mới", unit = "kWh", precision = 1 }),
            ("rentalFeeTemplates", new { id = f.Fee, propertyId = f.Property, name = "Tiền phòng (sửa)", method = 1, allocation = 1, cycleMonths = 1, amount = 1m, startPeriod = Nov }),
            ("rentalReadings", new { id = Guid.CreateVersion7(), meterId = f.Meter, readOn = Nov, readingKind = 1, value = 5m }),
            ("rentalOccupancies", new { id = Guid.CreateVersion7(), tenantId = f.Tenant, propertyId = f.Property, floorId = f.Floor, effectiveFrom = Nov, headcount = 1 }),
            ("rentalPeriods", new { id = Guid.CreateVersion7(), propertyId = f.Property, period = Nov, startDate = Nov, endDate = new DateOnly(2026, 11, 30), status = 1, revision = 0 }));
        Assert.Empty(r.Accepted);
        Assert.All(r.Rejected, x => Assert.Equal("rental_deleted", x.Reason));
        Assert.Equal(8, r.Rejected.Count);
        Assert.NotNull((await PropertyAsync(f.Property)).DeletedAt);
        await using var db = CreateDb();
        Assert.NotNull((await db.Set<RentalFloor>().IgnoreQueryFilters().SingleAsync(x => x.Id == f.Floor)).DeletedAt);
    }

    [Fact]
    public async Task D05_Other_user_cannot_delete_my_property()
    {
        var f = await SetupAsync("d05a");
        var other = await SetupAsync("d05b");
        var r = await PushAsync(other.User, ("rentalProperties", Tomb(f)));
        Assert.Equal("forbidden", r.Rejected.Single().Reason);
        Assert.Null((await PropertyAsync(f.Property)).DeletedAt);
    }

    [Fact]
    public async Task D06_Concurrent_delete_and_new_reading_from_two_devices_never_both_win()
    {
        for (var round = 0; round < 8; round++)
        {
            var f = await SetupAsync($"d06{round}");
            var reading = Guid.CreateVersion7();
            var del = Task.Run(() => PushAsync(f.User, ("rentalProperties", Tomb(f))));
            var add = Task.Run(() => PushAsync(f.User, ("rentalReadings", new { id = reading, meterId = f.Meter, readOn = Nov, readingKind = 1, value = 7m })));
            var (rd, ra) = (await del, await add);
            var deleted = rd.Rejected.Count == 0;
            var added = ra.Rejected.Count == 0;
            Assert.True(deleted ^ added, $"vòng {round}: xoá={deleted}, chỉ số={added}");
            if (deleted) Assert.Equal("rental_deleted", ra.Rejected.Single().Reason);
            else Assert.Equal("rental_in_use", rd.Rejected.Single().Reason);
            await using var db = CreateDb();
            var meter = await db.Set<RentalMeter>().IgnoreQueryFilters().SingleAsync(x => x.Id == f.Meter);
            Assert.Equal(deleted, meter.DeletedAt is not null); // không xoá dở một phần
        }
    }
}
