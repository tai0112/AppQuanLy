using System.Data.Common;
using System.Diagnostics;
using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Xunit;
using Xunit.Abstractions;

namespace LHT.Tests;

/// <summary>
/// Đo /sync/pull (mục 4 kế hoạch): full / tăng dần (cursor, since cũ) / rỗng — p50, p95, số câu SQL, số byte JSON.
/// Chỉ chạy khi đặt LHT_PERF=1 (chậm, chỉ để lấy số liệu); in kết quả ra output của test.
/// </summary>
public sealed class SyncPullPerfTests(ITestOutputHelper output) : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Perf_{Guid.NewGuid():N}";
    private static bool Enabled => Environment.GetEnvironmentVariable("LHT_PERF") == "1";

    private sealed class Counter : DbCommandInterceptor
    {
        public int Count;
        public override ValueTask<InterceptionResult<DbDataReader>> ReaderExecutingAsync(DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result, CancellationToken ct = default)
        {
            Interlocked.Increment(ref Count);
            return base.ReaderExecutingAsync(command, eventData, result, ct);
        }
    }

    private AppDbContext CreateDb(Counter? counter = null)
    {
        var b = new DbContextOptionsBuilder<AppDbContext>().UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System));
        if (counter != null) b.AddInterceptors(counter);
        return new AppDbContext(b.Options);
    }

    public async Task InitializeAsync()
    {
        if (!Enabled) return;
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        if (!Enabled) return;
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private async Task<Guid> SeedUserAsync(string tag, int transactions)
    {
        await using var db = CreateDb();
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@perf.local", Username = $"perf_{tag}", PasswordHash = "x", DisplayName = tag });
        var acc = new Account { Id = Guid.CreateVersion7(), UserId = me, Name = "Ví", CurrencyCode = "VND" };
        db.Add(acc);
        var cats = Enumerable.Range(0, 40).Select(i => new Category { Id = Guid.CreateVersion7(), UserId = me, Name = $"DM {i}", Type = CategoryType.Expense }).ToList();
        db.AddRange(cats);
        await db.SaveChangesAsync();
        for (var start = 0; start < transactions; start += 1000)
        {
            db.ChangeTracker.Clear();
            for (var i = start; i < Math.Min(transactions, start + 1000); i++)
                db.Add(new Transaction
                {
                    Id = Guid.CreateVersion7(), UserId = me, Type = TransactionType.Expense, Amount = 1000 + i, CurrencyCode = "VND",
                    AccountId = acc.Id, CategoryId = cats[i % cats.Count].Id, OccurredAt = DateTimeOffset.UtcNow.AddMinutes(-i), Note = $"Ghi chú giao dịch số {i}",
                });
            await db.SaveChangesAsync();
        }
        return me;
    }

    private async Task<(double p50, double p95, int queries, long bytes, int rows)> MeasureAsync(Guid me, Func<SyncService, Task<SyncPullResponse>> pull, int n = 15)
    {
        var times = new List<double>();
        int queries = 0; long bytes = 0; int rows = 0;
        for (var i = 0; i < n + 2; i++)
        {
            var counter = new Counter();
            await using var db = CreateDb(counter);
            var svc = new SyncService(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
            var sw = Stopwatch.StartNew();
            var r = await pull(svc);
            var json = JsonSerializer.SerializeToUtf8Bytes(r, SyncService.Json);
            sw.Stop();
            if (i < 2) continue; // làm nóng
            times.Add(sw.Elapsed.TotalMilliseconds);
            queries = counter.Count; bytes = json.Length; rows = r.Changes.Values.Sum(v => v.Count);
        }
        times.Sort();
        double P(double q) => times[(int)Math.Ceiling(q * times.Count) - 1];
        return (P(0.5), P(0.95), queries, bytes, rows);
    }

    [Fact]
    public async Task Measure_pull_full_incremental_empty()
    {
        if (!Enabled) return;
        var me = await SeedUserAsync("me", 10_000);
        await SeedUserAsync("other", 10_000); // dữ liệu người khác: lọc theo UserId phải không quét lẫn
        // Dữ liệu cũ thật: lùi UpdatedAt 1 giờ (nếu không, mọi bản ghi vừa tạo đều nằm trong khoảng chồng 30s của app cũ)
        await using (var db = CreateDb())
        {
            await db.Set<Transaction>().ExecuteUpdateAsync(x => x.SetProperty(t => t.UpdatedAt, t => t.UpdatedAt.AddHours(-1)));
            await db.Set<Category>().ExecuteUpdateAsync(x => x.SetProperty(t => t.UpdatedAt, t => t.UpdatedAt.AddHours(-1)));
            await db.Set<Account>().ExecuteUpdateAsync(x => x.SetProperty(t => t.UpdatedAt, t => t.UpdatedAt.AddHours(-1)));
        }

        SyncPullResponse snap;
        await using (var db = CreateDb()) snap = await new SyncService(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage()).PullAsync(me, null, default);

        // 20 thay đổi mới sau mốc
        await using (var db = CreateDb())
        {
            var t = await db.Set<Transaction>().Where(x => x.UserId == me).OrderBy(x => x.Id).Take(20).ToListAsync();
            foreach (var x in t) x.Note += " (sửa)";
            await db.SaveChangesAsync();
        }

        var full = await MeasureAsync(me, s => s.PullAsync(me, null, default));
        var incCursor = await MeasureAsync(me, s => s.PullAsync(me, snap.ServerTime, default, snap.Cursor));
        var incLegacy = await MeasureAsync(me, s => s.PullAsync(me, snap.ServerTime, default));
        SyncPullResponse now;
        await using (var db = CreateDb()) now = await new SyncService(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage()).PullAsync(me, null, default);
        var empty = await MeasureAsync(me, s => s.PullAsync(me, now.ServerTime, default, now.Cursor));

        output.WriteLine("| Loại pull | p50 ms | p95 ms | Số câu SQL | Byte JSON | Bản ghi |");
        output.WriteLine("|---|---|---|---|---|---|");
        void Row(string name, (double p50, double p95, int q, long b, int r) m) => output.WriteLine($"| {name} | {m.p50:F1} | {m.p95:F1} | {m.q} | {m.b:N0} | {m.r:N0} |");
        Row("Đầy đủ (10.000 giao dịch)", full);
        Row("Tăng dần — cursor (20 thay đổi)", incCursor);
        Row("Tăng dần — since app cũ (20 thay đổi + chồng 30s)", incLegacy);
        Row("Rỗng — cursor", empty);
        Assert.Equal(20, incCursor.rows);
        Assert.Equal(0, empty.rows);
    }
}
