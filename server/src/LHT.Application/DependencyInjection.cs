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
        services.AddScoped<ChatPushDispatcher>();
        services.AddScoped<PostService>();
        services.AddScoped<PostStreakService>();
        services.AddScoped<EventShareService>();
        services.AddScoped<SyncService>();
        services.AddScoped<FileService>();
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
