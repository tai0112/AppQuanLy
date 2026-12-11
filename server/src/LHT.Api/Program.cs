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

// Hàng đợi & xử lý nhật ký API nền
builder.Services.AddSingleton<ApiLogQueue>();
builder.Services.AddSingleton<IApiLogQueue>(sp => sp.GetRequiredService<ApiLogQueue>());
builder.Services.AddHostedService<ApiLogProcessor>();
builder.Services.AddHostedService<RecurringRuleWorker>();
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
// Cập nhật APK Android phân phối trực tiếp — xem Controllers/AppUpdatesController.cs
var appUpdateOptions = config.GetSection("AppUpdates").Get<LHT.Application.Features.AppUpdates.AppUpdateOptions>() ?? new();
builder.Services.AddSingleton(appUpdateOptions);
builder.Services.AddSingleton<LHT.Application.Features.AppUpdates.AndroidReleaseService>();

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
        var errors = ctx.ModelState.Where(x => x.Value?.Errors.Count > 0)
            .ToDictionary(x => x.Key, x => x.Value!.Errors.First().ErrorMessage);
        return new Microsoft.AspNetCore.Mvc.UnprocessableEntityObjectResult(
            LHT.Application.Common.ApiResponse<object>.Fail("VALIDATION_ERROR", "Dữ liệu không hợp lệ", errors));
    });
builder.Services.AddSignalR();
builder.Services.AddOpenApi();
builder.Services.AddHealthChecks();

var app = builder.Build();

// Tự áp migration + seed phân quyền khi khởi động
using (var scope = app.Services.CreateScope())
{
    var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
    await db.Database.MigrateAsync();
    await scope.ServiceProvider.GetRequiredService<PermissionSeeder>().SeedAsync();
}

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

app.MapControllers();
app.MapHealthChecks("/health");
app.MapHub<ChatHub>("/hubs/chat");
app.MapHub<NotificationHub>("/hubs/notifications");
app.MapFallbackToFile("index.html"); // điều hướng của app web

app.Run();

/// <summary>SignalR dùng claim "sub" làm UserIdentifier.</summary>
public class SubUserIdProvider : IUserIdProvider
{
    public string? GetUserId(HubConnectionContext connection) => connection.User?.FindFirst("sub")?.Value;
}
