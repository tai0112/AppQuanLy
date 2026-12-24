using LHT.Application.Features.Auth;
using LHT.Application.Features.Files;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using LHT.Application.Features.Sync;
using Microsoft.Extensions.DependencyInjection;

namespace LHT.Application;

public static class DependencyInjection
{
    public static IServiceCollection AddApplication(this IServiceCollection services)
    {
        services.AddMemoryCache();
        services.AddScoped<IPermissionService, PermissionService>();
        services.AddScoped<AdminService>();
        services.AddScoped<PermissionSeeder>();
        services.AddScoped<AuthService>();
        services.AddScoped<SocialLookup>();
        services.AddScoped<NotificationService>();
        services.AddScoped<FriendService>();
        services.AddScoped<ModerationService>();
        services.AddScoped<LHT.Application.Features.AccountDeletion.AccountService>();
        services.AddScoped<ChatService>();
        services.AddScoped<SharedPlaceService>();
        services.AddScoped<LiveShareService>();
        services.AddScoped<ChatPushDispatcher>();
        services.AddScoped<PostService>();
        services.AddScoped<PostStreakService>();
        services.AddScoped<EventShareService>();
        services.AddScoped<SyncService>();
        services.AddScoped<FileService>();
        // Upload ảnh (P0.2): ngưỡng ở mục "Uploads" (bind + ValidateOnStart ở Program.cs)
        services.AddSingleton<Microsoft.Extensions.Options.IValidateOptions<LHT.Application.Features.Files.Uploads.UploadOptions>,
            LHT.Application.Features.Files.Uploads.UploadOptionsValidator>();
        services.AddSingleton<LHT.Application.Features.Files.Uploads.ImageDecodeBudget>();
        services.AddSingleton<LHT.Application.Features.Files.Uploads.UploadTempArea>();
        services.AddSingleton<LHT.Application.Features.Files.Uploads.ImageValidator>();
        services.AddScoped<LHT.Application.Features.Files.Uploads.StorageQuotaService>();
        services.AddScoped<LHT.Application.Features.Files.Uploads.ImageUploadService>();
        services.AddScoped<LHT.Application.Features.Files.Uploads.StorageMaintenanceService>();
        // Web: đọc / ghi tài chính theo chủ dữ liệu + quản trị dữ liệu người dùng (cờ ở mục "WebData")
        services.AddOptions<LHT.Application.Features.Finance.WebDataOptions>();
        services.AddScoped<LHT.Application.Features.Finance.FinanceQueryService>();
        services.AddScoped<LHT.Application.Features.Finance.TransactionWriteService>();
        services.AddScoped<LHT.Application.Features.Finance.PlanWriteService>();
        services.AddScoped<LHT.Application.Features.Finance.TransactionImageService>();
        services.AddScoped<LHT.Application.Features.DataAccess.DataAccessService>();
        return services;
    }
}
