using System.Text;
using LHT.Api.Common;
using LHT.Api.Hubs;
using LHT.Api.Services;
using LHT.Application;
using LHT.Application.Abstractions;
using LHT.Application.Features.Permissions;
using LHT.Infrastructure;
using LHT.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder = WebApplication.CreateBuilder(args);
var config = builder.Configuration;

// Log ra console + file (logs/app-*.log, logs/errors-*.log) — cấu hình ở mục "Logs" trong appsettings
builder.AddFileLogging();

// Tầng nghiệp vụ + hạ tầng (SQL Server, file, push)
builder.Services.AddApplication();
builder.Services.AddInfrastructure(config);

// Người dùng hiện tại, token, realtime
builder.Services.AddHttpContextAccessor();
builder.Services.AddScoped<ICurrentUser, CurrentUser>();
builder.Services.AddSingleton<ITokenService, JwtTokenService>();
builder.Services.AddSingleton<PresenceTracker>();
builder.Services.AddSingleton<IRealtimeNotifier, RealtimeNotifier>();
builder.Services.AddSingleton<IUserIdProvider, SubUserIdProvider>();

// Job nền lỗi (vd nguồn tỷ giá treo → timeout) KHÔNG được làm dừng cả API: chỉ ghi log, các job tự bắt lỗi từng lượt.
builder.Services.Configure<HostOptions>(o => o.BackgroundServiceExceptionBehavior = BackgroundServiceExceptionBehavior.Ignore);

// Hàng đợi & xử lý nhật ký API nền; tự dọn nhật ký cũ (mục "ApiLogs" trong appsettings)
builder.Services.Configure<ApiLogOptions>(config.GetSection("ApiLogs"));
builder.Services.AddSingleton<ApiLogQueue>();
builder.Services.AddSingleton<IApiLogQueue>(sp => sp.GetRequiredService<ApiLogQueue>());
builder.Services.AddHostedService<ApiLogProcessor>();
builder.Services.AddHostedService<ApiLogRetentionWorker>();
builder.Services.AddHostedService<RecurringRuleWorker>();
builder.Services.Configure<LHT.Application.Features.LiveShareOptions>(config.GetSection(LHT.Application.Features.LiveShareOptions.Section));
builder.Services.AddHostedService<LiveShareWorker>(); // Map V6: hết hạn / tắt chia sẻ vị trí trực tiếp
// Thông báo đẩy tin nhắn qua hàng đợi SQL (ghi cùng giao dịch với tin) — xem ChatPushDispatcher
builder.Services.AddSingleton<PushOutboxSignal>();
builder.Services.AddSingleton<IPushOutboxSignal>(sp => sp.GetRequiredService<PushOutboxSignal>());
builder.Services.AddHostedService<ChatPushWorker>();
// Lấy bảng tỷ giá (Vietcombank / ExchangeRate-API) — một lần gọi nguồn dùng chung cho tỷ giá hạch toán và Thị trường
builder.Services.AddHttpClient<FxFeedClient>(c => c.Timeout = TimeSpan.FromSeconds(20))
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
// Tỷ giá tự động cho hạch toán — xem Services/ExchangeRateWorker.cs
builder.Services.AddScoped<LHT.Application.Features.ExchangeRates.IMarketRateSource, HttpMarketRateSource>();
builder.Services.AddScoped(sp =>
{
    var svc = ActivatorUtilities.CreateInstance<LHT.Application.Features.ExchangeRates.AutoExchangeRateService>(sp);
    svc.MaxQuoteAge = TimeSpan.FromHours(Math.Clamp(config.GetValue("ExchangeRates:MaxQuoteAgeHours", 12.0), 1, 72));
    return svc;
});
builder.Services.AddHostedService<ExchangeRateWorker>();
// Thị trường (giá công khai dùng chung, cấu hình tập trung ở mục MarketPrices) — xem Services/MarketPriceWorker.cs
builder.Services.Configure<LHT.Application.Features.MarketPrices.MarketPricesOptions>(config.GetSection("MarketPrices"));
// Web (Next.js): cờ ghi cá nhân / quản trị dữ liệu người dùng, hạn phiên truy cập — mục "WebData" (đọc nóng)
builder.Services.Configure<LHT.Application.Features.Finance.WebDataOptions>(config.GetSection("WebData"));
// Cấu hình nhắc chung cho mọi người dùng (đọc nóng, giữ bản hợp lệ gần nhất)
builder.Services.Configure<LHT.Application.Features.Reminders.ReminderOptions>(config.GetSection("Reminders"));
builder.Services.AddSingleton<LHT.Application.Features.Reminders.ReminderConfig>();
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.IMarketQuoteProvider, VcbMarketProvider>();
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.IMarketQuoteProvider, ErApiMarketProvider>();
// Vàng / xăng dầu tự động từ trang công khai (SJC, Bảo Tín Minh Châu, Saigon Petro) — xem Services/GoodsFeedClient.cs
builder.Services.AddHttpClient<GoodsFeedClient>(c => c.Timeout = TimeSpan.FromSeconds(20))
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.IMarketQuoteProvider, SjcMarketProvider>();
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.IMarketQuoteProvider, BtmcMarketProvider>();
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.IMarketQuoteProvider, SaigonPetroMarketProvider>();
// Nguồn còn lại: quản trị viên nhập theo bảng công bố (chưa có cách lấy tự động hợp lệ)
foreach (var mp in LHT.Application.Features.MarketPrices.ManualMarketProvider.CreateAll().Where(p => ManualSourceIsManual(p.SourceKey)))
    builder.Services.AddSingleton<LHT.Application.Features.MarketPrices.IMarketQuoteProvider>(mp);
static bool ManualSourceIsManual(string key) => LHT.Application.Features.MarketPrices.ManualMarketSources.Find(key) is { Auto: false };
builder.Services.AddSingleton(sp => new LHT.Application.Features.MarketPrices.MarketConfig(
    sp.GetRequiredService<Microsoft.Extensions.Options.IOptionsMonitor<LHT.Application.Features.MarketPrices.MarketPricesOptions>>(),
    ["vcb", "erapi", .. LHT.Application.Features.MarketPrices.ManualMarketSources.All.Select(s => s.Key)],
    sp.GetRequiredService<ILogger<LHT.Application.Features.MarketPrices.MarketConfig>>()));
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.MarketRefreshService>();
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.MarketQueryService>();
builder.Services.AddScoped<LHT.Application.Features.MarketPrices.MarketManualEntryService>();
builder.Services.AddHostedService<MarketPriceWorker>();
// Thời tiết theo vị trí (Open-Meteo qua máy chủ, cache RAM theo ô tọa độ) — mục "Weather", xem Services/OpenMeteoWeatherProvider.cs
builder.Services.AddWeather(config);
// Đi chợ theo ngân sách: API chỉ đọc giá trong SQL + quản trị nguồn / CSV. Thu thập chạy ở tiến trình riêng LHT.Grocery.Worker (không đăng ký scheduler crawler trong IIS).
LHT.Infrastructure.Grocery.GroceryRegistration.AddGroceryCore(builder.Services, config);
// Cập nhật APK Android phân phối trực tiếp — xem Controllers/AppUpdatesController.cs
var appUpdateOptions = config.GetSection("AppUpdates").Get<LHT.Application.Features.AppUpdates.AppUpdateOptions>() ?? new();
// Root tương đối tính từ thư mục API (IIS có thể chạy với thư mục làm việc khác)
if (!Path.IsPathRooted(appUpdateOptions.Root)) appUpdateOptions.Root = Path.Combine(builder.Environment.ContentRootPath, appUpdateOptions.Root);
builder.Services.AddSingleton(appUpdateOptions);
builder.Services.AddSingleton<LHT.Application.Features.AppUpdates.AndroidReleaseService>();

// Giới hạn tài nguyên (P0.1): chính sách theo endpoint (RequestLimits:Policies) + ngưỡng upload ảnh (Uploads) — kiểm tra khi khởi động.
// Bộ đếm tần suất / đồng thời trong RAM TỪNG tiến trình; hạn mức lưu trữ / ngày bền trong SQL Server.
builder.Services.AddOptions<LHT.Api.Common.Limits.RequestLimitOptions>().Bind(config.GetSection(LHT.Api.Common.Limits.RequestLimitOptions.Section)).ValidateOnStart();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IPostConfigureOptions<LHT.Api.Common.Limits.RequestLimitOptions>, LHT.Api.Common.Limits.RequestLimitDefaults>();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IValidateOptions<LHT.Api.Common.Limits.RequestLimitOptions>, LHT.Api.Common.Limits.RequestLimitOptionsValidator>();
builder.Services.AddSingleton<LHT.Api.Common.Limits.SlidingWindowLimiter>();
builder.Services.AddSingleton<LHT.Api.Common.Limits.ConcurrencyGate>();
builder.Services.AddSingleton<LHT.Api.Common.Limits.RequestLimitGuard>();
// P1: giãn đăng nhập sai (AuthLimits), trần đồng bộ / báo cáo (SyncLimits) — đọc nóng, kiểm tra khi khởi động
builder.Services.AddOptions<LHT.Api.Common.Limits.AuthLimitOptions>().Bind(config.GetSection(LHT.Api.Common.Limits.AuthLimitOptions.Section)).ValidateOnStart();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IValidateOptions<LHT.Api.Common.Limits.AuthLimitOptions>, LHT.Api.Common.Limits.AuthLimitOptionsValidator>();
builder.Services.AddSingleton<LHT.Api.Common.Limits.LoginThrottle>();
builder.Services.AddOptions<LHT.Application.Common.SyncLimitOptions>().Bind(config.GetSection(LHT.Application.Common.SyncLimitOptions.Section)).ValidateOnStart();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IValidateOptions<LHT.Application.Common.SyncLimitOptions>, LHT.Application.Common.SyncLimitOptionsValidator>();
// P1: IP thật sau proxy tin cậy (Network:TrustedProxies / TrustedNetworks) — chỉ dùng cho giới hạn API ẩn danh + nhật ký.
LHT.Api.Common.NetworkSetup.AddTrustedForwarding(builder.Services, config);
// Trần nội dung (P0.3): bài viết / bình luận / tin nhắn / tìm kiếm, đếm theo ký tự hiển thị — mục "ContentLimits"
builder.Services.AddOptions<LHT.Application.Common.ContentLimitOptions>().Bind(config.GetSection(LHT.Application.Common.ContentLimitOptions.Section)).ValidateOnStart();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IValidateOptions<LHT.Application.Common.ContentLimitOptions>, LHT.Application.Common.ContentLimitOptionsValidator>();
// SignalR /hubs/chat: kết nối theo người dùng (gỡ khỏi nhóm phòng khi mất tư cách thành viên) + bộ lọc tần suất theo tài khoản
builder.Services.AddSingleton<ChatConnectionRegistry>();
builder.Services.AddSingleton<ChatHubLimitFilter>();
builder.Services.AddOptions<LHT.Application.Features.Files.Uploads.UploadOptions>()
    .Bind(config.GetSection(LHT.Application.Features.Files.Uploads.UploadOptions.Section))
    .Validate(o => !IsUnderWebRoot(LHT.Application.Features.Files.Uploads.UploadTempArea.ResolveRoot(o)), "Uploads:TempRoot không được nằm trong wwwroot")
    .ValidateOnStart();
builder.Services.AddHostedService<UploadMaintenanceWorker>();
// P1 vận hành: ngưỡng ghi đè lúc chạy (CSDL → IOptionsMonitor, nạp lại 30 giây), đếm từ chối, cảnh báo đĩa. Đăng ký SAU các PostConfigure mặc định.
builder.Services.AddSingleton<LHT.Api.Common.Ops.LimitSettingsStore>();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IOptionsChangeTokenSource<LHT.Application.Features.Files.Uploads.UploadOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IOptionsChangeTokenSource<LHT.Api.Common.Limits.RequestLimitOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IOptionsChangeTokenSource<LHT.Application.Common.ContentLimitOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IOptionsChangeTokenSource<LHT.Api.Common.Limits.AuthLimitOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IPostConfigureOptions<LHT.Application.Features.Files.Uploads.UploadOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IPostConfigureOptions<LHT.Api.Common.Limits.RequestLimitOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IPostConfigureOptions<LHT.Application.Common.ContentLimitOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<Microsoft.Extensions.Options.IPostConfigureOptions<LHT.Api.Common.Limits.AuthLimitOptions>>(sp => sp.GetRequiredService<LHT.Api.Common.Ops.LimitSettingsStore>());
builder.Services.AddSingleton<LHT.Api.Common.Ops.RejectionCounter>();
builder.Services.AddScoped<LHT.Api.Common.Ops.OpsAdminService>();
builder.Services.AddSingleton<LHT.Api.Common.Ops.OpsWorker>();
builder.Services.AddHostedService(sp => sp.GetRequiredService<LHT.Api.Common.Ops.OpsWorker>());
bool IsUnderWebRoot(string dir)
{
    var web = builder.Environment.WebRootPath ?? Path.Combine(builder.Environment.ContentRootPath, "wwwroot");
    var root = Path.GetFullPath(web).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
    return (Path.GetFullPath(dir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar).StartsWith(root, StringComparison.OrdinalIgnoreCase);
}

// Xác thực JWT (dùng cho cả REST và SignalR)
var jwtKey = config["Jwt:Key"];
if (string.IsNullOrWhiteSpace(jwtKey)) throw new InvalidOperationException("Thiếu cấu hình Jwt:Key");
builder.Services
    .AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(o =>
    {
        o.MapInboundClaims = false;
        o.TokenValidationParameters = new TokenValidationParameters
        {
            ValidIssuer = config["Jwt:Issuer"],
            ValidAudience = config["Jwt:Audience"],
            IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(jwtKey)),
            NameClaimType = "name",
        };
        // SignalR gửi token qua query string ?access_token=
        o.Events = new JwtBearerEvents
        {
            OnMessageReceived = ctx =>
            {
                var token = ctx.Request.Query["access_token"];
                if (!string.IsNullOrEmpty(token) && ctx.HttpContext.Request.Path.StartsWithSegments("/hubs"))
                    ctx.Token = token;
                return Task.CompletedTask;
            },
            // Tài khoản vừa bị xoá (mềm): từ chối ngay token còn hạn, không chờ hết hạn
            OnTokenValidated = ctx =>
            {
                if (Guid.TryParse(ctx.Principal?.FindFirst("sub")?.Value, out var uid) && LHT.Application.Features.AccountDeletion.DeletedUsers.Contains(uid))
                    ctx.Fail("Tài khoản đã bị xoá");
                return Task.CompletedTask;
            },
        };
    });

// Phân quyền động theo mã chức năng
builder.Services.AddSingleton<IAuthorizationPolicyProvider, PermissionPolicyProvider>();
builder.Services.AddSingleton<IAuthorizationHandler, PermissionHandler>();
builder.Services.AddAuthorization();

// App Flutter web chạy cổng khác khi dev → cho phép CORS
builder.Services.AddCors(o => o.AddDefaultPolicy(p =>
    p.SetIsOriginAllowed(_ => true).AllowAnyHeader().AllowAnyMethod().AllowCredentials()));

builder.Services.AddControllers()
    .ConfigureApiBehaviorOptions(o => o.InvalidModelStateResponseFactory = ctx =>
    {
        // Body vượt trần chính sách (đọc form / JSON dở dang) → 413 thay vì lỗi bind 422
        if (ctx.HttpContext.Items.ContainsKey(LHT.Api.Common.Limits.RequestLimitMiddleware.BodyLimitHitKey))
        {
            var policy = ctx.HttpContext.GetEndpoint()?.Metadata.GetMetadata<LHT.Api.Common.Limits.RequestPolicyAttribute>()?.Name;
            var limit = policy is null ? 0 : ctx.HttpContext.RequestServices.GetRequiredService<Microsoft.Extensions.Options.IOptionsMonitor<LHT.Api.Common.Limits.RequestLimitOptions>>().CurrentValue.Policies[policy].MaxBodyBytes;
            var tooLarge = LHT.Api.Common.Limits.RequestLimitMiddleware.TooLarge(limit);
            LHT.Api.Common.Ops.RejectionCounter.Mark(ctx.HttpContext, tooLarge.Code);
            return new Microsoft.AspNetCore.Mvc.ObjectResult(LHT.Application.Common.ApiResponse<object>.Fail(tooLarge.Code, tooLarge.Message, tooLarge.Details)) { StatusCode = 413 };
        }
        LHT.Api.Common.Ops.RejectionCounter.Mark(ctx.HttpContext, "VALIDATION_ERROR");
        var errors = ctx.ModelState.Where(x => x.Value?.Errors.Count > 0)
            .ToDictionary(x => x.Key, x => x.Value!.Errors.First().ErrorMessage);
        return new Microsoft.AspNetCore.Mvc.UnprocessableEntityObjectResult(
            LHT.Application.Common.ApiResponse<object>.Fail("VALIDATION_ERROR", "Dữ liệu không hợp lệ", errors));
    });
// Bộ lọc giới hạn CHỈ gắn cho ChatHub; NotificationHub giữ nguyên.
builder.Services.AddSignalR().AddHubOptions<ChatHub>(o => o.AddFilter<ChatHubLimitFilter>());
builder.Services.AddOpenApi();
// /health = tiến trình còn sống (app dùng để biết có mạng tới máy chủ); /health/ready = kèm kiểm tra SQL Server (giám sát, smoke test sau deploy)
builder.Services.AddHealthChecks().AddCheck<DatabaseHealthCheck>("database", tags: ["ready"]);

var app = builder.Build();

// Tự áp migration + seed phân quyền khi khởi động. SQL Server chưa sẵn sàng (vd máy vừa khởi động lại) → chờ và thử lại trong
// Startup:DbWaitSeconds giây (mặc định 90, dưới startupTimeLimit 120s của IIS) thay vì thoát ngay.
{
    var startupLog = app.Services.GetRequiredService<ILoggerFactory>().CreateLogger("Startup");
    var waitUntil = DateTime.UtcNow.AddSeconds(Math.Clamp(config.GetValue("Startup:DbWaitSeconds", 90.0), 0, 600));
    for (var attempt = 1; ; attempt++)
    {
        try
        {
            using var scope = app.Services.CreateScope();
            var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
            await db.Database.MigrateAsync();
            await scope.ServiceProvider.GetRequiredService<PermissionSeeder>().SeedAsync();
            await scope.ServiceProvider.GetRequiredService<LHT.Application.Features.Grocery.GrocerySeeder>().SeedAsync();
            // V3: Grocery:ApprovedHosts → chính sách miền SQL (một lần, idempotent; miền đã thu hồi không được duyệt lại khi khởi động)
            await scope.ServiceProvider.GetRequiredService<LHT.Application.Features.Grocery.GroceryHostPolicyService>()
                .SeedFromSettingsAsync(config.GetSection("Grocery:ApprovedHosts").Get<List<string>>() ?? [], CancellationToken.None);
            break;
        }
        catch (Exception ex) when (DateTime.UtcNow < waitUntil && ex is Microsoft.Data.SqlClient.SqlException or TimeoutException or InvalidOperationException)
        {
            startupLog.LogWarning(ex, "Chưa kết nối / migrate được CSDL (lần {Attempt}), thử lại sau 5 giây", attempt);
            await Task.Delay(TimeSpan.FromSeconds(5));
        }
    }
}

app.UseForwardedHeaders();
app.UseMiddleware<ApiLoggingMiddleware>();
app.UseMiddleware<ExceptionMiddleware>();
app.UseCors();

if (app.Environment.IsDevelopment())
    app.MapOpenApi(); // /openapi/v1.json

// Bản build Flutter web (wwwroot) được phục vụ cùng cổng
app.UseDefaultFiles();
app.UseStaticFiles();

app.UseAuthentication();
app.UseAuthorization();
// Chính sách giới hạn theo endpoint: sau phân quyền (biết User ID), trước khi MVC đọc form / bind DTO
app.UseMiddleware<LHT.Api.Common.Limits.RequestLimitMiddleware>();

app.MapControllers();
app.MapHealthChecks("/health", new HealthCheckOptions { Predicate = _ => false });
app.MapHealthChecks("/health/ready", new HealthCheckOptions
{
    Predicate = r => r.Tags.Contains("ready"),
    ResponseWriter = (ctx, report) => ctx.Response.WriteAsJsonAsync(new
    {
        status = report.Status.ToString(),
        checks = report.Entries.ToDictionary(e => e.Key, e => new { status = e.Value.Status.ToString(), e.Value.Description }),
    }),
});
// Phiên bản đang chạy (kèm mã commit khi build từ git) — để xác minh bản deploy
app.MapGet("/api/v1/version", () => Results.Ok(LHT.Application.Common.ApiResponse<object>.Ok(new
{
    version = typeof(Program).Assembly.GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute), false)
        .OfType<System.Reflection.AssemblyInformationalVersionAttribute>().FirstOrDefault()?.InformationalVersion,
    environment = app.Environment.EnvironmentName,
}))).AllowAnonymous();
app.MapHub<ChatHub>("/hubs/chat");
app.MapHub<NotificationHub>("/hubs/notifications");
// Đường dẫn API / realtime / ảnh không tồn tại → 404 JSON (không trả trang web 200 khiến app cũ/mới hiểu nhầm là thành công)
static Task NotFoundJson(HttpContext ctx)
{
    ctx.Response.StatusCode = StatusCodes.Status404NotFound;
    return ctx.Response.WriteAsJsonAsync(LHT.Application.Common.ApiResponse<object>.Fail(LHT.Application.Common.ErrorCodes.NotFound, "Không tìm thấy chức năng này trên máy chủ"));
}
app.MapFallback("/api/{**path}", NotFoundJson);
app.MapFallback("/hubs/{**path}", NotFoundJson);
app.MapFallback("/files/{**path}", NotFoundJson);
app.MapFallbackToFile("index.html"); // điều hướng của app web

app.Run();

/// <summary>SignalR dùng claim "sub" làm UserIdentifier.</summary>
public class SubUserIdProvider : IUserIdProvider
{
    public string? GetUserId(HubConnectionContext connection) => connection.User?.FindFirst("sub")?.Value;
}
