using LHT.Application.Features.Grocery;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;

namespace LHT.Infrastructure.Grocery;

/// <summary>Đăng ký Đi chợ. API: chỉ phần đọc / quản trị / CSV (KHÔNG tải website). Worker: thêm bộ tải, bộ đọc, bộ chạy lượt.</summary>
public static class GroceryRegistration
{
    /// <summary>Bộ đọc đã đăng ký trong code — tra theo adapterKey. Thêm website khác cơ chế = thêm lớp ở đây + test, rồi publish worker.</summary>
    /// Mọi bộ đọc được bọc <see cref="ImageFieldAdapter"/> để đọc URL ảnh theo mục "Hình ảnh" của cấu hình (không đổi bộ đọc).
    public static IReadOnlyList<IGrocerySourceAdapter> Adapters { get; } =
        [.. new IGrocerySourceAdapter[] { new WinMartNextAdapter(), new JsonLdAdapter(), new CssSelectorAdapter(), new GenericRulesAdapter() }.Select(a => new ImageFieldAdapter(a))];

    public static IServiceCollection AddGroceryCore(this IServiceCollection services, IConfiguration config)
    {
        services.Configure<GroceryOptions>(config.GetSection("Grocery"));
        services.AddSingleton<ICssSelectorChecker, AngleSharpSelectorChecker>();
        services.AddScoped<GrocerySeeder>();
        services.AddScoped<GroceryJobQueue>();
        services.AddScoped(sp => new GroceryIngestService(sp.GetRequiredService<LHT.Application.Abstractions.IAppDbContext>(), sp.GetRequiredService<TimeProvider>())
        {
            MaxChangePercent = sp.GetRequiredService<IOptionsMonitor<GroceryOptions>>().CurrentValue.MaxChangePercent,
            UseDbSettings = true,
        });
        services.AddScoped<GrocerySettingsService>();
        services.AddScoped<GroceryQueryService>();
        services.AddScoped<ShoppingPlanService>();
        services.AddScoped<GroceryAdminService>();
        services.AddScoped<GroceryHostPolicyService>();
        services.AddScoped<GroceryCsvImportService>();
        services.AddSingleton<IGroceryImageProcessor, SkiaImageProcessor>();
        services.AddScoped<GroceryImageService>();
        return services;
    }

    public static IServiceCollection AddGroceryAdapters(this IServiceCollection services)
    {
        foreach (var a in Adapters) services.AddSingleton(a);
        return services;
    }
}
