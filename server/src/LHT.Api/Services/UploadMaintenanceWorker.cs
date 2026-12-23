using LHT.Application.Features.Files.Uploads;
using Microsoft.Extensions.Options;

namespace LHT.Api.Services;

/// <summary>Định kỳ hoàn giữ chỗ upload quá hạn và xoá tệp tạm mồ côi (Uploads:MaintenanceIntervalMinutes, 0 = tắt). Không xoá tệp đã công bố.</summary>
public sealed class UploadMaintenanceWorker(IServiceScopeFactory scopes, IOptionsMonitor<UploadOptions> options, ILogger<UploadMaintenanceWorker> log) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromMinutes(1), stoppingToken);
        while (!stoppingToken.IsCancellationRequested)
        {
            var minutes = options.CurrentValue.MaintenanceIntervalMinutes;
            if (minutes > 0)
            {
                try
                {
                    using var scope = scopes.CreateScope();
                    await scope.ServiceProvider.GetRequiredService<StorageMaintenanceService>().RunHousekeepingAsync(stoppingToken);
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    log.LogWarning(ex, "Bảo trì upload lỗi, thử lại ở lượt sau");
                }
            }
            await Task.Delay(TimeSpan.FromMinutes(minutes > 0 ? minutes : 10), stoppingToken);
        }
    }
}
