using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Finance;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Notifier ném lỗi khi gửi SyncHint (mất kết nối SignalR / backplane) — dùng để kiểm tra lệnh ghi không bị coi là thất bại.</summary>
internal sealed class ThrowingRealtime : IRealtimeNotifier
{
    public int Calls;
    public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => ToUsersAsync(userIds, method, payload, ct);
    public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default)
    {
        Interlocked.Increment(ref Calls);
        throw new InvalidOperationException("hub down");
    }
    public bool IsOnline(Guid userId) => false;
}

/// <summary>
/// Đợt 1 • TransactionWriteService trên SQL Server thật:
/// (1) lỗi gửi SyncHint sau commit không làm hỏng kết quả ghi, không ghi lại, DB + nhật ký chỉ một lần;
/// (2) gửi lại cùng Id: cùng nội dung trả bản đã lưu, khác nội dung (ghi chú, thời điểm, đã xoá, khác chủ) trả 409 và không ghi đè; hai request đồng thời.
/// </summary>
public sealed class TransactionWriteHardeningTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_TxWrite_{Guid.NewGuid():N}";
    private static readonly DateTimeOffset T0 = new(2026, 11, 1, 8, 30, 15, TimeSpan.FromHours(7));
    private Guid _a, _b, _accA, _catA, _accB, _catB;

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private static TransactionWriteService W(AppDbContext db, IRealtimeNotifier rt) => new(db, TimeProvider.System, rt, new FinanceQueryService(db, TimeProvider.System));

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        _a = await UserAsync(db, "a");
        _b = await UserAsync(db, "b");
        (_accA, _catA) = await RefsAsync(db, _a);
        (_accB, _catB) = await RefsAsync(db, _b);
    }

    public async Task DisposeAsync()
    {
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static async Task<Guid> UserAsync(AppDbContext db, string tag)
    {
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@txw.local", Username = $"txw_{tag}", PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        return id;
    }

    private static async Task<(Guid Acc, Guid Cat)> RefsAsync(AppDbContext db, Guid owner)
    {
        var acc = new Account { Id = Guid.CreateVersion7(), UserId = owner, Name = "Ví", Type = AccountType.Cash, CurrencyCode = "VND" };
        var cat = new Category { Id = Guid.CreateVersion7(), UserId = owner, Name = "Ăn", Type = CategoryType.Expense };
        db.AddRange(acc, cat);
        await db.SaveChangesAsync();
        return (acc.Id, cat.Id);
    }

    private CreateTransactionRequest Req(Guid id, string? note = "  Cà phê  ", DateTimeOffset? at = null, string amount = "45000")
        => new(id, 1, amount, _accA, _catA, at ?? T0, note);

    private static WriteContext Owner(Guid owner) => new(owner, null, null, "rq-owner");
    private WriteContext Admin() => new(_b, Guid.CreateVersion7(), "Hỗ trợ theo yêu cầu", "rq-admin");

    private async Task<(int Rows, int Audits)> CountAsync(Guid id)
    {
        await using var db = Db();
        var rows = await db.Set<Transaction>().IgnoreQueryFilters().CountAsync(t => t.Id == id);
        var audits = await db.Set<DataAccessAudit>().CountAsync(a => a.TargetId == id);
        return (rows, audits);
    }

    // ------------------------------------------------------------------ (1) SyncHint sau commit

    [Fact]
    public async Task Hint_failure_after_commit_does_not_fail_create_update_delete_and_writes_once()
    {
        var rt = new ThrowingRealtime();
        var id = Guid.CreateVersion7();
        var admin = Admin();

        TransactionDto created;
        await using (var db = Db()) created = await W(db, rt).CreateAsync(_a, Req(id), admin, default);
        Assert.Equal(id, created.Id);
        Assert.Equal("Cà phê", created.Note);
        Assert.Equal((1, 1), await CountAsync(id));
        Assert.Equal(1, rt.Calls); // thử gửi đúng một lần, không thử lại / không chạy lại lệnh ghi

        TransactionDto updated;
        await using (var db = Db())
            updated = await W(db, rt).UpdateAsync(_a, id, new UpdateTransactionRequest(created.Version, 1, "50000", _accA, _catA, T0, "Trà", admin.Reason), admin, default);
        Assert.Equal("50000", updated.Amount);
        Assert.Equal(created.Revision + 1, updated.Revision); // tăng đúng một lần
        Assert.Equal((1, 2), await CountAsync(id));

        await using (var db = Db())
            await W(db, rt).DeleteAsync(_a, id, new DeleteTransactionRequest(updated.Version, admin.Reason), admin, default);
        await using (var db = Db())
        {
            var row = await db.Set<Transaction>().IgnoreQueryFilters().SingleAsync(t => t.Id == id);
            Assert.NotNull(row.DeletedAt);
            Assert.Equal(updated.Revision + 1, row.Revision);
        }
        Assert.Equal((1, 3), await CountAsync(id));
        Assert.Equal(3, rt.Calls);
    }

    [Fact]
    public async Task Hint_cancellation_is_respected_after_commit()
    {
        using var cts = new CancellationTokenSource();
        var rt = new CancellingRealtime(cts);
        var id = Guid.CreateVersion7();
        await using (var db = Db())
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => W(db, rt).CreateAsync(_a, Req(id), Owner(_a), cts.Token));
        Assert.Equal((1, 0), await CountAsync(id)); // đã commit, không rollback / không ghi lại
    }

    private sealed class CancellingRealtime(CancellationTokenSource cts) : IRealtimeNotifier
    {
        public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
        public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default)
        {
            cts.Cancel();
            ct.ThrowIfCancellationRequested();
            return Task.CompletedTask;
        }
        public bool IsOnline(Guid userId) => false;
    }

    // ------------------------------------------------------------------ (2) Gửi lại cùng Id

    [Fact]
    public async Task Resend_same_content_returns_stored_row()
    {
        var id = Guid.CreateVersion7();
        TransactionDto first;
        await using (var db = Db()) first = await W(db, new NoopRealtime()).CreateAsync(_a, Req(id), Owner(_a), default);
        // Cùng thời điểm nhưng khác offset (cùng instant) + ghi chú khác khoảng trắng → coi là cùng nội dung.
        TransactionDto again;
        await using (var db = Db())
            again = await W(db, new NoopRealtime()).CreateAsync(_a, Req(id, note: "Cà phê ", at: T0.ToUniversalTime()), Owner(_a), default);
        Assert.Equal(first.Version, again.Version);
        Assert.Equal(first.Revision, again.Revision);
        Assert.Equal((1, 0), await CountAsync(id));
    }

    [Theory]
    [InlineData("note")]
    [InlineData("time")]
    [InlineData("amount")]
    public async Task Resend_with_different_content_returns_409_without_overwrite(string what)
    {
        var id = Guid.CreateVersion7();
        TransactionDto first;
        await using (var db = Db()) first = await W(db, new NoopRealtime()).CreateAsync(_a, Req(id), Owner(_a), default);
        var req = what switch
        {
            "note" => Req(id, note: "Trà sữa"),
            "time" => Req(id, at: T0.AddTicks(10)), // lệch 1 µs — vẫn trong độ chính xác datetimeoffset(7)
            _ => Req(id, amount: "45001"),
        };
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<AppException>(() => W(db, new NoopRealtime()).CreateAsync(_a, req, Owner(_a), default));
            Assert.Equal(409, ex.StatusCode);
        }
        await using (var db = Db())
        {
            var row = await db.Set<Transaction>().AsNoTracking().SingleAsync(t => t.Id == id);
            Assert.Equal("Cà phê", row.Note);
            Assert.Equal(T0, row.OccurredAt);
            Assert.Equal(45000m, row.Amount);
            Assert.Equal(first.Revision, row.Revision);
        }
    }

    [Fact]
    public async Task Resend_after_delete_or_by_other_owner_returns_409()
    {
        var id = Guid.CreateVersion7();
        TransactionDto first;
        await using (var db = Db()) first = await W(db, new NoopRealtime()).CreateAsync(_a, Req(id), Owner(_a), default);

        // Khác chủ: cùng Id, tài khoản / danh mục của B.
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<AppException>(() => W(db, new NoopRealtime())
                .CreateAsync(_b, new CreateTransactionRequest(id, 1, "45000", _accB, _catB, T0, "Cà phê"), Owner(_b), default));
            Assert.Equal(409, ex.StatusCode);
        }

        await using (var db = Db()) await W(db, new NoopRealtime()).DeleteAsync(_a, id, new DeleteTransactionRequest(first.Version, null), Owner(_a), default);
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<AppException>(() => W(db, new NoopRealtime()).CreateAsync(_a, Req(id), Owner(_a), default));
            Assert.Equal(409, ex.StatusCode);
        }
        await using (var db = Db())
        {
            var row = await db.Set<Transaction>().IgnoreQueryFilters().AsNoTracking().SingleAsync(t => t.Id == id);
            Assert.Equal(_a, row.UserId);
            Assert.NotNull(row.DeletedAt); // không hồi sinh
        }
    }

    [Fact]
    public async Task Concurrent_resend_same_id_creates_one_row_and_each_request_gets_stored_or_409()
    {
        for (var round = 0; round < 5; round++)
        {
            var id = Guid.CreateVersion7();
            var same = await Task.WhenAll(Enumerable.Range(0, 4).Select(async _ =>
            {
                await using var db = Db();
                return await W(db, new NoopRealtime()).CreateAsync(_a, Req(id), Owner(_a), default);
            }));
            Assert.All(same, d => Assert.Equal(id, d.Id));
            Assert.Single(same.Select(d => d.Version).Distinct());
            Assert.Equal((1, 0), await CountAsync(id));

            // Khác ghi chú cùng lúc: đúng một bản thắng, còn lại 409 — không phụ thuộc chuỗi lỗi tiếng Anh.
            var id2 = Guid.CreateVersion7();
            var results = await Task.WhenAll(Enumerable.Range(0, 4).Select(async i =>
            {
                await using var db = Db();
                try { await W(db, new NoopRealtime()).CreateAsync(_a, Req(id2, note: $"n{i}"), Owner(_a), default); return 200; }
                catch (AppException ex) { return ex.StatusCode; }
            }));
            Assert.Equal(1, results.Count(r => r == 200));
            Assert.Equal(3, results.Count(r => r == 409));
            Assert.Equal((1, 0), await CountAsync(id2));
        }
    }
}
