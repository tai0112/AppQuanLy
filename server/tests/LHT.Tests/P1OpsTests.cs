using System.Net;
using System.Text;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Api.Common.Ops;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using LHT.Application.Features.Permissions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// P1 vận hành: ngưỡng ghi đè lúc chạy (biên, validator, ràng buộc chéo, nhật ký trước / sau / người sửa, nạp lại ở tiến trình khác),
/// tạm dừng upload (503 + Retry-After), đếm từ chối cộng dồn, mức cảnh báo đĩa, xoá thật hai bước (mặc định tắt), quyền mới không tự cấp,
/// và quét nhật ký: không có mật khẩu / token / ghi chú / số tiền trong log hay NhatKyApi; mã tương quan.
/// </summary>
public sealed class P1OpsTests : IAsyncLifetime
{
    private readonly UploadTestKit _kit = new();
    private readonly Guid _admin = Guid.CreateVersion7();

    public async Task InitializeAsync()
    {
        await _kit.InitAsync();
        await using var db = _kit.Db();
        db.Users.Add(new User { Id = _admin, Email = "ops@p1.local", Username = "ops_admin", PasswordHash = "x", DisplayName = "Ops" });
        await db.SaveChangesAsync();
    }

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    /// <summary>Một "tiến trình": DI riêng (store, monitor) trên cùng CSDL — mô phỏng nhiều tiến trình / máy.</summary>
    private ServiceProvider Process()
    {
        var s = new ServiceCollection();
        s.AddLogging();
        s.AddSingleton<TimeProvider>(_kit.Clock);
        s.AddOptions<UploadOptions>().Configure(o =>
        {
            o.MaxImageBytes = 5 * 1024 * 1024;
            o.TempRoot = _kit.TempRoot;
            o.MinFreeDiskBytes = 1;
        });
        s.AddSingleton<IValidateOptions<UploadOptions>, UploadOptionsValidator>();
        s.AddOptions<RequestLimitOptions>();
        s.AddSingleton<IPostConfigureOptions<RequestLimitOptions>, RequestLimitDefaults>();
        s.AddSingleton<IValidateOptions<RequestLimitOptions>, RequestLimitOptionsValidator>();
        s.AddOptions<ContentLimitOptions>();
        s.AddSingleton<IValidateOptions<ContentLimitOptions>, ContentLimitOptionsValidator>();
        s.AddOptions<AuthLimitOptions>();
        s.AddSingleton<IValidateOptions<AuthLimitOptions>, AuthLimitOptionsValidator>();
        s.AddSingleton<LimitSettingsStore>();
        s.AddSingleton<IOptionsChangeTokenSource<UploadOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IOptionsChangeTokenSource<RequestLimitOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IOptionsChangeTokenSource<ContentLimitOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IOptionsChangeTokenSource<AuthLimitOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IPostConfigureOptions<UploadOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IPostConfigureOptions<RequestLimitOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IPostConfigureOptions<ContentLimitOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddSingleton<IPostConfigureOptions<AuthLimitOptions>>(sp => sp.GetRequiredService<LimitSettingsStore>());
        s.AddScoped(_ => _kit.Db());
        s.AddScoped<IAppDbContext>(sp => sp.GetRequiredService<AppDbContext>());
        s.AddSingleton<IFileStorage>(_kit.Storage());
        s.AddSingleton<UploadTempArea>();
        s.AddScoped<OpsAdminService>();
        return s.BuildServiceProvider();
    }

    private static async Task<T> With<T>(ServiceProvider p, Func<OpsAdminService, Task<T>> f)
    {
        using var scope = p.CreateScope();
        return await f(scope.ServiceProvider.GetRequiredService<OpsAdminService>());
    }

    [Fact]
    public async Task O01_Limits_BoundsCrossCheckAudit_ReloadInOtherProcess_Reset()
    {
        await using var a = Process();
        await using var b = Process();
        var monitorA = a.GetRequiredService<IOptionsMonitor<UploadOptions>>();
        var monitorB = b.GetRequiredService<IOptionsMonitor<UploadOptions>>();
        Assert.Equal(5 * 1024 * 1024, monitorA.CurrentValue.MaxImageBytes);

        // Ngoài danh mục / ngoài biên (dưới 1 MiB, trên 15 MiB) / thiếu lý do → 422 SETTING_INVALID, không ghi gì
        foreach (var (key, value, reason) in new (string, long, string?)[]
                 {
                     ("Uploads.TempRoot", 1, "x"), ("Uploads.MaxImageBytes", 1024 * 1024 - 1, "x"), ("Uploads.MaxImageBytes", 15L * 1024 * 1024 + 1, "x"),
                     ("Uploads.MaxImageBytes", 6 * 1024 * 1024, null),
                     // ràng buộc chéo: ảnh 6 MiB > request upload 6 MiB
                     ("Uploads.MaxImageBytes", 6 * 1024 * 1024, "lớn hơn trần request"),
                 })
        {
            var ex = await Assert.ThrowsAsync<LimitException>(() => With(a, o => o.SetAsync(key, value, reason, _admin, default)));
            Assert.Equal(ErrorCodes.SettingInvalid, ex.Code);
            Assert.Equal(422, ex.StatusCode);
        }
        await using (var db = _kit.Db()) Assert.Equal(0, await db.Set<LimitSettingAudit>().CountAsync());

        // Đúng biên trên (15 MiB) cần nâng request trước; đặt ảnh 4 MiB (hợp lệ)
        var item = await With(a, o => o.SetAsync("Uploads.MaxImageBytes", 4 * 1024 * 1024, "Giảm tải ổ đĩa", _admin, default));
        Assert.True(item.Overridden);
        Assert.Equal(4 * 1024 * 1024, item.Value);
        Assert.Equal(4 * 1024 * 1024, monitorA.CurrentValue.MaxImageBytes); // đọc nóng, không khởi động lại

        // Tiến trình B chưa nạp lại → vẫn giá trị cũ; sau lượt nạp (OpsWorker 30 giây) → giá trị mới
        Assert.Equal(5 * 1024 * 1024, monitorB.CurrentValue.MaxImageBytes);
        Assert.True(await With(b, o => o.ReloadAsync(default)));
        Assert.Equal(4 * 1024 * 1024, monitorB.CurrentValue.MaxImageBytes);

        var audits = await With(a, o => o.AuditsAsync(10, default));
        var audit = Assert.Single(audits);
        Assert.Equal("Uploads.MaxImageBytes", audit.Key);
        Assert.Null(audit.OldValue);
        Assert.Equal((4 * 1024 * 1024).ToString(), audit.NewValue);
        Assert.Equal(_admin, audit.ActorUserId);
        Assert.Equal("ops_admin", audit.ActorName);
        Assert.Equal("Giảm tải ổ đĩa", audit.Reason);

        // Chính sách tần suất + nội dung cũng sửa được (đọc nóng)
        await With(a, o => o.SetAsync("RequestLimits.posts.write.PermitLimit", 3, "thử", _admin, default));
        Assert.Equal(3, a.GetRequiredService<IOptionsMonitor<RequestLimitOptions>>().CurrentValue.Policies["posts.write"].PermitLimit);
        await With(a, o => o.SetAsync("ContentLimits.MessageMaxChars", 100, "thử", _admin, default));
        Assert.Equal(100, a.GetRequiredService<IOptionsMonitor<ContentLimitOptions>>().CurrentValue.MessageMaxChars);

        // Trả về cấu hình gốc
        _kit.Clock.Now = _kit.Clock.Now.AddMinutes(1);
        var reset = await With(a, o => o.SetAsync("Uploads.MaxImageBytes", null, "Trả lại", _admin, default));
        Assert.False(reset.Overridden);
        Assert.Equal(5 * 1024 * 1024, monitorA.CurrentValue.MaxImageBytes);
        var last = (await With(a, o => o.AuditsAsync(1, default))).Single();
        Assert.Equal((4 * 1024 * 1024).ToString(), last.OldValue);
        Assert.Null(last.NewValue);

        // Dòng hỏng trong CSDL (ngoài biên) → bỏ qua, không làm hỏng cấu hình
        await using (var db = _kit.Db())
        {
            db.Set<LimitSetting>().Add(new LimitSetting { SettingKey = "Uploads.DailyMaxImages", Value = "-5" });
            await db.SaveChangesAsync();
        }
        await With(b, o => o.ReloadAsync(default));
        Assert.Equal(new UploadOptions().DailyMaxImages, monitorB.CurrentValue.DailyMaxImages);
    }

    [Fact]
    public async Task O02_PauseUploads_Bounds_503WithRetryAfter_Resume()
    {
        await using var p = Process();
        foreach (var m in new[] { 0, 10_081 })
            await Assert.ThrowsAsync<LimitException>(() => With(p, o => o.PauseUploadsAsync(m, "x", _admin, default)));
        var until = await With(p, o => o.PauseUploadsAsync(30, "Bảo trì ổ đĩa", _admin, default));
        Assert.Equal(_kit.Clock.Now.AddMinutes(30), until);

        var monitor = p.GetRequiredService<IOptionsMonitor<UploadOptions>>();
        await using (var db = _kit.Db())
        {
            var storage = _kit.Storage();
            var temp = new UploadTempArea(monitor, NullLogger<UploadTempArea>.Instance, _ => long.MaxValue);
            var quota = new StorageQuotaService(db, monitor, _kit.Clock, NullLogger<StorageQuotaService>.Instance);
            var validator = new ImageValidator(_kit.Inspector, _kit.Budget, monitor, NullLogger<ImageValidator>.Instance);
            var uploads = new ImageUploadService(db, storage, quota, validator, temp, monitor, _kit.Clock, NullLogger<ImageUploadService>.Instance);
            var bytes = UploadTestKit.Jpeg();
            var ex = await Assert.ThrowsAsync<LimitException>(() => uploads.UploadAsync(_admin, Guid.CreateVersion7(), new MemoryStream(bytes), "a.jpg", "image/jpeg", bytes.Length, default));
            Assert.Equal(503, ex.StatusCode);
            Assert.Equal(ErrorCodes.UploadsPaused, ex.Code);
            Assert.InRange(ex.RetryAfterSeconds!.Value, 1, 30 * 60);

            Assert.Null(await With(p, o => o.PauseUploadsAsync(null, "Xong", _admin, default)));
            var dto = await uploads.UploadAsync(_admin, Guid.CreateVersion7(), new MemoryStream(bytes), "a.jpg", "image/jpeg", bytes.Length, default);
            Assert.NotNull(dto);
        }
        Assert.Equal(2, (await With(p, o => o.AuditsAsync(10, default))).Count(a => a.Key == LimitSettingCatalog.UploadsPausedUntil));
    }

    [Fact]
    public async Task O03_RejectionCounts_AccumulateAcrossFlushes_AndProcesses()
    {
        var counter = new RejectionCounter();
        HttpContext Ctx(string path, string? code)
        {
            var c = new DefaultHttpContext();
            c.Request.Path = path;
            if (code is not null) RejectionCounter.Mark(c, code);
            return c;
        }
        counter.Count(Ctx("/api/v1/files/upload", ErrorCodes.PayloadTooLarge), 413, _kit.Clock.Now);
        counter.Count(Ctx("/api/v1/files/upload", ErrorCodes.PayloadTooLarge), 413, _kit.Clock.Now);
        counter.Count(Ctx("/api/v1/me/transactions", "VALIDATION_ERROR"), 422, _kit.Clock.Now);
        counter.Count(Ctx("/api/v1/posts", null), 200, _kit.Clock.Now); // không đếm
        counter.Count(Ctx("/api/v1/sync/push/" + Guid.NewGuid(), null), 429, _kit.Clock.Now);
        await using var p = Process();
        await With(p, async o => { await o.FlushRejectionsAsync(counter.Drain(), default); return 0; });
        counter.Count(Ctx("/api/v1/files/upload", ErrorCodes.PayloadTooLarge), 413, _kit.Clock.Now);
        await With(p, async o => { await o.FlushRejectionsAsync(counter.Drain(), default); return 0; });
        Assert.Empty(counter.Drain());

        var rows = await With(p, o => o.RejectionsAsync(7, default));
        Assert.Equal(3, rows.Single(r => r.StatusCode == 413).Count);
        Assert.Equal("files", rows.Single(r => r.StatusCode == 413).Area);
        Assert.Equal("me.transactions", rows.Single(r => r.StatusCode == 422).Area);
        var r429 = rows.Single(r => r.StatusCode == 429);
        Assert.Equal("HTTP_429", r429.Code);
        Assert.Equal("sync", r429.Area); // không bao giờ chứa Id / nội dung đường dẫn
    }

    [Theory]
    [InlineData(1000, 201, 0)]   // 79.9 %
    [InlineData(1000, 200, 80)]
    [InlineData(1000, 100, 90)]
    [InlineData(1000, 50, 95)]
    [InlineData(1000, 0, 95)]
    public void O04_DiskAlertLevels(long total, long free, int level)
    {
        var d = OpsAdminService.Classify(total, free);
        Assert.True(d.Measurable);
        Assert.Equal(level, d.AlertLevel);
        Assert.False(OpsAdminService.Classify(0, 0).Measurable);
        Assert.Equal(-1, OpsAdminService.Classify(0, 0).AlertLevel);
    }

    [Fact]
    public async Task O05_RealDelete_OffByDefault_TwoStep_RecheckRestoresReferenced()
    {
        var user = await _kit.UserAsync("rd");
        var ids = new List<Guid>();
        for (var i = 0; i < 2; i++)
        {
            await using var s = _kit.Create();
            var bytes = UploadTestKit.Jpeg(64 + i, 48);
            ids.Add((await s.Uploads.UploadAsync(user, Guid.CreateVersion7(), new MemoryStream(bytes), "a.jpg", "image/jpeg", bytes.Length, default)).Id);
        }
        var stored = (await _kit.StateAsync(user)).QuotaStored;
        _kit.Clock.Now = _kit.Clock.Now.AddHours(49);

        // Mặc định TẮT → không đổi gì
        await using (var s = _kit.Create())
        {
            var off = await s.Maintenance.RealDeleteUnusedAsync(_admin, default);
            Assert.False(off.Enabled);
            Assert.Equal(0, off.Staged);
        }
        Assert.Equal(2, (await _kit.StateAsync(user)).Files);

        _kit.Options.RealDeleteEnabled = true;
        await using (var s = _kit.Create())
        {
            var step1 = await s.Maintenance.RealDeleteUnusedAsync(_admin, default);
            Assert.Equal(2, step1.Staged);
            Assert.Equal(0, step1.Purged);
        }
        var afterStage = await _kit.StateAsync(user);
        Assert.Equal(0, afterStage.Files);      // xoá mềm: API gắn tệp không còn thấy
        Assert.Equal(2, afterStage.DiskFiles);  // byte còn nguyên trong thời gian chờ

        // Trong thời gian chờ, máy offline đồng bộ một đính kèm trỏ tới tệp thứ nhất
        await using (var db = _kit.Db())
        {
            db.Set<Attachment>().Add(new Attachment { Id = Guid.CreateVersion7(), UserId = user, FileId = ids[0], OwnerType = AttachmentOwnerType.Transaction, OwnerId = Guid.CreateVersion7() });
            await db.SaveChangesAsync();
        }
        // Chưa hết thời gian chờ → bước 2 chưa chạy
        await using (var s = _kit.Create()) Assert.Equal(0, (await s.Maintenance.RealDeleteUnusedAsync(_admin, default)).Purged);

        _kit.Clock.Now = _kit.Clock.Now.AddHours(25);
        await using (var s = _kit.Create())
        {
            var step2 = await s.Maintenance.RealDeleteUnusedAsync(_admin, default);
            Assert.Equal(1, step2.Purged);
            Assert.Equal(1, step2.Restored);
        }
        var end = await _kit.StateAsync(user);
        Assert.Equal(1, end.Files);
        Assert.Equal(1, end.DiskFiles);
        Assert.True(end.QuotaStored < stored && end.QuotaStored > 0);
        await using (var db = _kit.Db())
        {
            Assert.NotNull(await db.Set<StoredFile>().SingleOrDefaultAsync(f => f.Id == ids[0]));
            Assert.Equal(2, await db.Set<LimitSettingAudit>().CountAsync(a => a.SettingKey == StorageMaintenanceService.RealDeleteStageKey && a.ActorUserId == _admin));
        }
    }

    [Fact]
    public void O06_NewPermission_NotAutoGranted_AndCatalogued()
    {
        Assert.Contains(Perm.QuanTriGioiHan, Perm.NotAutoGranted);
        Assert.Contains(PermissionCatalog.Modules.SelectMany(m => m.Operations), o => o.Code == Perm.QuanTriGioiHan && !o.ForUser);
        // Danh mục chỉnh lúc chạy không gồm khoá an toàn
        Assert.Null(LimitSettingCatalog.Find("Uploads.RealDeleteEnabled"));
        Assert.Null(LimitSettingCatalog.Find("Uploads.TempRoot"));
        Assert.Equal(15L * 1024 * 1024, LimitSettingCatalog.Find("Uploads.MaxImageBytes")!.Max);
    }

    // ───────────────────────────── Quét nhật ký

    private sealed class CaptureLogs : ILoggerProvider
    {
        public readonly List<string> Lines = [];
        public ILogger CreateLogger(string categoryName) => new L(this);
        public void Dispose() { }

        private sealed class L(CaptureLogs o) : ILogger
        {
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull
            {
                lock (o.Lines) o.Lines.Add("scope:" + JsonSerializer.Serialize(state));
                return null;
            }
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
            {
                lock (o.Lines) o.Lines.Add(formatter(state, exception) + (exception is null ? "" : " " + exception));
            }
        }
    }

    private sealed class CaptureQueue : IApiLogQueue
    {
        public readonly List<ApiLog> Items = [];
        public void Queue(ApiLog log)
        {
            lock (Items) Items.Add(log);
        }
    }

    [Fact]
    public async Task L01_LogScan_NoPasswordTokenNoteAmount_CorrelationId_RepeatedRejectionsThrottled()
    {
        const string password = "Pw-SECRET-9f1x", token = "tok-SECRET-77ab", note = "GhiChu-BiMat-42zz", amount = "987654321123";
        var logs = new CaptureLogs();
        var queue = new CaptureQueue();
        var counter = new RejectionCounter();
        var b = WebApplication.CreateBuilder(new WebApplicationOptions { EnvironmentName = "Production", Args = ["--hostBuilder:reloadConfigOnChange=false"] });
        b.WebHost.UseUrls("http://127.0.0.1:0");
        b.Logging.ClearProviders();
        b.Logging.AddProvider(logs);
        b.Logging.SetMinimumLevel(LogLevel.Trace);
        b.Services.AddSingleton<IApiLogQueue>(queue);
        b.Services.AddSingleton(counter);
        await using var app = b.Build();
        app.UseMiddleware<ApiLoggingMiddleware>();
        app.UseMiddleware<ExceptionMiddleware>();
        app.MapPost("/api/v1/auth/login", (HttpContext _) => throw new AppException(ErrorCodes.Unauthorized, "Sai tên đăng nhập hoặc mật khẩu", 401));
        app.MapPost("/api/v1/me/transactions", async (HttpContext c) =>
        {
            using var r = new StreamReader(c.Request.Body);
            _ = await r.ReadToEndAsync();
            throw new LimitException(ErrorCodes.ContentTooLong, "Ghi chú tối đa 2.000 ký tự", 422, "note", 2000, "chars");
        });
        app.MapPost("/api/v1/market/echo", async (HttpContext c) =>
        {
            using var r = new StreamReader(c.Request.Body);
            var raw = await r.ReadToEndAsync();
            c.Response.ContentType = "application/json";
            await c.Response.WriteAsync(raw);
        });
        app.MapGet("/api/v1/limited", (HttpContext c) => RequestLimitMiddleware.WriteAsync(c, new LimitException(ErrorCodes.RateLimited, "Chậm lại", 429, null, 1, "requests", 5)));
        await app.StartAsync();
        var addr = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.First();
        using var http = new HttpClient { BaseAddress = new Uri(addr) };

        HttpRequestMessage Post(string path, object body, string? corr = null)
        {
            var m = new HttpRequestMessage(HttpMethod.Post, path) { Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json") };
            m.Headers.TryAddWithoutValidation("Authorization", "Bearer " + token);
            if (corr is not null) m.Headers.TryAddWithoutValidation(Correlation.Header, corr);
            return m;
        }
        var login = await http.SendAsync(Post("/api/v1/auth/login", new { login = "alice", password }, "corr-abc_123"));
        Assert.Equal(HttpStatusCode.Unauthorized, login.StatusCode);
        Assert.Equal("corr-abc_123", login.Headers.GetValues(Correlation.Header).Single());
        var tx = await http.SendAsync(Post("/api/v1/me/transactions", new { amount = decimal.Parse(amount), note }, "bad id <script>"));
        Assert.Equal(HttpStatusCode.UnprocessableEntity, tx.StatusCode);
        var generated = tx.Headers.GetValues(Correlation.Header).Single();
        Assert.Matches("^[0-9a-f]{32}$", generated);
        var echo = await http.SendAsync(Post("/api/v1/market/echo", new { refreshToken = token, password, fcmToken = token }));
        Assert.Equal(HttpStatusCode.OK, echo.StatusCode);
        for (var i = 0; i < 5; i++) Assert.Equal((HttpStatusCode)429, (await http.GetAsync("/api/v1/limited")).StatusCode);
        await app.StopAsync();

        var everything = string.Join("\n", logs.Lines) + "\n" + JsonSerializer.Serialize(queue.Items);
        foreach (var secret in new[] { password, token, note, amount })
            Assert.DoesNotContain(secret, everything);
        Assert.Contains(queue.Items, l => l.CorrelationId == "corr-abc_123" && l.StatusCode == 401);
        Assert.Contains(queue.Items, l => l.CorrelationId == generated && l.StatusCode == 422);
        Assert.Contains(logs.Lines, l => l.StartsWith("scope:") && l.Contains("corr-abc_123"));

        // 5 lần 429 cùng nguồn → 1 dòng cảnh báo (phần còn lại gộp), bộ đếm vẫn đủ 5
        Assert.Single(logs.Lines, l => l.Contains("/api/v1/limited") && l.Contains("429"));
        var counts = counter.Drain();
        Assert.Equal(5, counts.Single(kv => kv.Key.Status == 429).Value);
        Assert.Equal(ErrorCodes.RateLimited, counts.Single(kv => kv.Key.Status == 429).Key.Code);
        Assert.Equal(ErrorCodes.ContentTooLong, counts.Single(kv => kv.Key.Status == 422).Key.Code);
    }
}
