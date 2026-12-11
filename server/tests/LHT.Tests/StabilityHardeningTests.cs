using System.Text;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Api.Services;
using LHT.Application.Abstractions;
using LHT.Application.Features.ExchangeRates;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>Nguồn HTTP treo: chỉ kết thúc khi HttpClient.Timeout huỷ (mô phỏng Vietcombank / ER-API không phản hồi).</summary>
internal sealed class HangingHandler : HttpMessageHandler
{
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        await Task.Delay(Timeout.Infinite, ct);
        throw new InvalidOperationException();
    }
}

internal sealed class CapturingLogQueue : IApiLogQueue
{
    public List<ApiLog> Items { get; } = [];
    public void Queue(ApiLog log) => Items.Add(log);
}

internal sealed class StaticOptions<T>(T value) : IOptionsMonitor<T>
{
    public T CurrentValue => value;
    public T Get(string? name) => value;
    public IDisposable? OnChange(Action<T, string?> listener) => null;
}

/// <summary>Chống ngừng phục vụ / mất dữ liệu: job nền không làm dừng API, quy tắc định kỳ hỏng không chặn người khác, nhật ký API an toàn và được dọn.</summary>
public sealed class StabilityHardeningTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Stability_{Guid.NewGuid():N}";

    private DbContextOptions<AppDbContext> Opts => new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName))
        .AddInterceptors(new AuditInterceptor(TimeProvider.System))
        .Options;

    public async Task InitializeAsync()
    {
        await using var db = new AppDbContext(Opts);
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = new AppDbContext(Opts);
        await db.Database.EnsureDeletedAsync();
    }

    private ServiceProvider BuildServices()
    {
        var s = new ServiceCollection();
        s.AddLogging();
        s.AddDbContext<AppDbContext>(o => o.UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)));
        s.AddScoped<IAppDbContext>(sp => sp.GetRequiredService<AppDbContext>());
        return s.BuildServiceProvider();
    }

    private static async Task<Guid> SeedUserAsync(AppDbContext db, string tag)
    {
        var uid = Guid.CreateVersion7();
        db.Users.Add(new User { Id = uid, Email = $"{tag}@test.local", Username = tag, PasswordHash = "h", DisplayName = tag });
        await db.SaveChangesAsync();
        return uid;
    }

    // ------------------------------------------------------------------ F01: nguồn tỷ giá treo

    [Fact]
    public async Task FxSource_Timeout_IsHandled_NotThrown()
    {
        var feed = new FxFeedClient(new HttpClient(new HangingHandler()) { Timeout = TimeSpan.FromMilliseconds(200) }, TimeProvider.System);
        var src = new HttpMarketRateSource(feed, NullLogger<HttpMarketRateSource>.Instance);
        var ex = await Record.ExceptionAsync(() => src.GetVndQuotesAsync(["USD"], CancellationToken.None));
        Assert.Null(ex);
    }

    [Fact]
    public async Task ExchangeRateWorker_UpstreamHangs_HostKeepsRunning()
    {
        await using (var db = new AppDbContext(Opts))
        {
            var uid = await SeedUserAsync(db, "fx");
            db.Set<AppSettings>().Add(new AppSettings { Id = Guid.CreateVersion7(), UserId = uid, BaseCurrencyCode = "VND" });
            db.Set<Currency>().Add(new Currency { Id = Guid.CreateVersion7(), UserId = uid, Code = "USD", Name = "USD", Symbol = "$", AutoRate = true });
            await db.SaveChangesAsync();
        }

        var b = Host.CreateApplicationBuilder();
        b.Configuration.AddInMemoryCollection(new Dictionary<string, string?> { ["ExchangeRates:StartDelaySeconds"] = "0", ["ExchangeRates:IntervalHours"] = "0.25" });
        b.Services.AddDbContext<AppDbContext>(o => o.UseSqlServer(TestDb.ConnStr(_dbName)));
        b.Services.AddScoped<IAppDbContext>(sp => sp.GetRequiredService<AppDbContext>());
        b.Services.AddSingleton(TimeProvider.System);
        b.Services.AddSingleton<IRealtimeNotifier, NoopRealtime>();
        b.Services.AddSingleton(new FxFeedClient(new HttpClient(new HangingHandler()) { Timeout = TimeSpan.FromMilliseconds(300) }, TimeProvider.System));
        b.Services.AddScoped<IMarketRateSource, HttpMarketRateSource>();
        b.Services.AddScoped<AutoExchangeRateService>();
        b.Services.AddHostedService<ExchangeRateWorker>();
        using var host = b.Build();
        var life = host.Services.GetRequiredService<IHostApplicationLifetime>();
        var stopping = new TaskCompletionSource();
        life.ApplicationStopping.Register(() => stopping.TrySetResult());

        await host.StartAsync();
        var first = await Task.WhenAny(stopping.Task, Task.Delay(TimeSpan.FromSeconds(5)));
        await host.StopAsync();
        Assert.NotSame(stopping.Task, first); // trước khi sửa: host tự dừng ~0,3s sau lượt đầu
    }

    // ------------------------------------------------------------------ F10: quy tắc định kỳ hỏng không chặn người khác

    [Fact]
    public async Task RecurringWorker_BadRule_DoesNotBlockOtherUsers()
    {
        var due = DateTimeOffset.UtcNow.AddHours(-1);
        Guid good, missingCat, missingAcc, foreignAcc, accA, accB;
        await using (var db = new AppDbContext(Opts))
        {
            var a = await SeedUserAsync(db, "ra");
            var b = await SeedUserAsync(db, "rb");
            accA = Guid.CreateVersion7();
            accB = Guid.CreateVersion7();
            db.Set<Account>().Add(new Account { Id = accA, UserId = a, Name = "Ví A", CurrencyCode = "VND" });
            db.Set<Account>().Add(new Account { Id = accB, UserId = b, Name = "Ví B", CurrencyCode = "VND" });
            RecurringRule Rule(Guid user, Guid acc, Guid? cat) => new()
            {
                Id = Guid.CreateVersion7(),
                UserId = user,
                Name = "Rule",
                RRule = "FREQ=MONTHLY",
                NextRunAt = due,
                TemplateJson = JsonSerializer.Serialize(new { amount = 1000, accountId = acc, categoryId = cat, type = 1 }),
            };
            var r1 = Rule(b, accB, null); // hợp lệ
            var r2 = Rule(a, accA, Guid.NewGuid()); // danh mục chưa có trên máy chủ (trước đây: vi phạm khoá ngoại → hỏng cả lô)
            var r3 = Rule(a, Guid.NewGuid(), null); // tài khoản chưa đồng bộ lên
            var r4 = Rule(a, accB, null); // tài khoản của người khác
            db.Set<RecurringRule>().AddRange(r1, r2, r3, r4);
            await db.SaveChangesAsync();
            (good, missingCat, missingAcc, foreignAcc) = (r1.Id, r2.Id, r3.Id, r4.Id);
        }

        using var sp = BuildServices();
        var worker = new RecurringRuleWorker(sp.GetRequiredService<IServiceScopeFactory>(), NullLogger<RecurringRuleWorker>.Instance);
        var created = await worker.ProcessDueRulesAsync(CancellationToken.None);
        Assert.Equal(2, created);

        await using var check = new AppDbContext(Opts);
        var txs = await check.Set<Transaction>().ToListAsync();
        Assert.Single(txs, t => t.RecurringRuleId == good && t.AccountId == accB);
        var catTx = Assert.Single(txs, t => t.RecurringRuleId == missingCat);
        Assert.Null(catTx.CategoryId);
        Assert.DoesNotContain(txs, t => t.RecurringRuleId == missingAcc || t.RecurringRuleId == foreignAcc);
        // Quy tắc chưa chạy được giữ nguyên hạn để lượt sau thử lại
        var waiting = await check.Set<RecurringRule>().Where(r => r.Id == missingAcc).SingleAsync();
        Assert.True(waiting.NextRunAt <= DateTimeOffset.UtcNow);

        // Chạy lại không sinh trùng
        Assert.Equal(0, await worker.ProcessDueRulesAsync(CancellationToken.None));
    }

    // ------------------------------------------------------------------ F05: nhật ký API không lưu token / dữ liệu nhạy cảm

    private static async Task<ApiLog> RunMiddlewareAsync(string path, string requestJson, string responseJson)
    {
        var queue = new CapturingLogQueue();
        var mw = new ApiLoggingMiddleware(async ctx =>
        {
            ctx.Response.ContentType = "application/json";
            await ctx.Response.WriteAsync(responseJson);
        }, queue, new StaticOptions<ApiLogOptions>(new ApiLogOptions()), NullLogger<ApiLoggingMiddleware>.Instance);
        var ctx = new DefaultHttpContext();
        ctx.Request.Method = "POST";
        ctx.Request.Path = path;
        ctx.Request.ContentType = "application/json";
        var bytes = Encoding.UTF8.GetBytes(requestJson);
        ctx.Request.Body = new MemoryStream(bytes);
        ctx.Request.ContentLength = bytes.Length;
        var output = new MemoryStream();
        ctx.Response.Body = output;
        await mw.InvokeAsync(ctx);
        Assert.Equal(responseJson, Encoding.UTF8.GetString(output.ToArray())); // phản hồi tới client không đổi
        return Assert.Single(queue.Items);
    }

    [Fact]
    public async Task ApiLog_LoginAndSync_NoBodiesStored()
    {
        var login = await RunMiddlewareAsync("/api/v1/auth/login", """{"login":"a","password":"x"}""", """{"data":{"accessToken":"eyJabc","refreshToken":"r"}}""");
        Assert.Null(login.RequestBody);
        Assert.Null(login.ResponseBody);
        var sync = await RunMiddlewareAsync("/api/v1/sync/push", """{"changes":[{"entity":"transactions","data":{"amount":5000}}]}""", """{"data":{}}""");
        Assert.Null(sync.RequestBody);
    }

    [Fact]
    public async Task ApiLog_OtherPaths_MaskAnyTokenOrPasswordKey()
    {
        var log = await RunMiddlewareAsync("/api/v1/market/refresh", """{"fcmToken":"dev-123","newPassword":"p","note":"ok"}""", """{"data":{"accessToken":"eyJxyz"}}""");
        Assert.DoesNotContain("dev-123", log.RequestBody);
        Assert.DoesNotContain("eyJxyz", log.ResponseBody);
        Assert.Contains("\"note\":\"ok\"", log.RequestBody);
    }

    [Theory]
    [InlineData("/api/v1/me", true)]
    [InlineData("/api/v1/me/delete", true)]
    [InlineData("/api/v1/market/latest", false)]
    [InlineData("/api/v1/meXYZ", false)]
    [InlineData("/API/V1/SYNC/pull", true)]
    public void ApiLogOptions_NoBodyPrefix_MatchesBySegment(string path, bool expected)
        => Assert.Equal(expected, new ApiLogOptions().IsNoBody(path));

    // ------------------------------------------------------------------ F06: dọn nhật ký

    [Fact]
    public async Task ApiLogRetention_DeletesOld_AndScrubsSensitiveBodies()
    {
        var now = DateTimeOffset.UtcNow;
        await using (var db = new AppDbContext(Opts))
        {
            ApiLog Log(string path, DateTimeOffset at, string? body) => new()
            {
                Id = Guid.CreateVersion7(), CreatedAt = at, UpdatedAt = at, Method = "GET", Path = path, StatusCode = 200, ResponseBody = body,
            };
            for (var i = 0; i < 250; i++) db.ApiLogs.Add(Log("/api/v1/market/latest", now.AddDays(-30), "{}"));
            db.ApiLogs.Add(Log("/api/v1/market/latest", now, "{\"keep\":1}"));
            db.ApiLogs.Add(Log("/api/v1/auth/login", now, "{\"accessToken\":\"eyJold\"}"));
            await db.SaveChangesAsync();
            // AuditInterceptor đặt lại CreatedAt khi thêm → chỉnh ngày bằng SQL
            await db.ApiLogs.Where(x => x.ResponseBody == "{}").ExecuteUpdateAsync(s => s.SetProperty(x => x.CreatedAt, now.AddDays(-30)));
        }

        using var sp = BuildServices();
        var worker = new ApiLogRetentionWorker(sp.GetRequiredService<IServiceScopeFactory>(),
            new StaticOptions<ApiLogOptions>(new ApiLogOptions { RetentionDays = 14, DeleteBatchSize = 100 }), TimeProvider.System,
            NullLogger<ApiLogRetentionWorker>.Instance);
        var (deleted, scrubbed) = await worker.CleanupAsync(CancellationToken.None);
        Assert.Equal(250, deleted);
        Assert.Equal(1, scrubbed);

        await using var check = new AppDbContext(Opts);
        var rest = await check.ApiLogs.ToListAsync();
        Assert.Equal(2, rest.Count);
        Assert.Contains(rest, x => x.ResponseBody == "{\"keep\":1}");
        Assert.DoesNotContain(rest, x => x.ResponseBody?.Contains("eyJold") == true);
    }
}
