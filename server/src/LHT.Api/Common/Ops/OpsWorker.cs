using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;

namespace LHT.Api.Common.Ops;

/// <summary>
/// Mỗi 30 giây (từng tiến trình): nạp lại ngưỡng ghi đè từ CSDL (đồng bộ nhiều tiến trình / máy), cộng dồn số yêu cầu bị từ chối,
/// đo đĩa kho ảnh và ghi cảnh báo khi vượt 80 / 90 / 95 % (mỗi mức tối đa 1 dòng / giờ; không đo được → cảnh báo riêng).
/// </summary>
public sealed class OpsWorker(IServiceScopeFactory scopes, RejectionCounter counter, IFileStorage storage, UploadTempArea temp, ILogger<OpsWorker> log)
    : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(30);
    private static readonly LogThrottle DiskThrottle = new(TimeProvider.System, TimeSpan.FromHours(1));

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            await RunOnceAsync(stoppingToken);
            try
            {
                await Task.Delay(Interval, stoppingToken);
            }
            catch (OperationCanceledException)
            {
                break;
            }
        }
        // Dừng dịch vụ: cố ghi nốt số đếm còn trong RAM
        await RunOnceAsync(CancellationToken.None, settings: false);
    }

    public async Task RunOnceAsync(CancellationToken ct, bool settings = true)
    {
        using var scope = scopes.CreateScope();
        var ops = scope.ServiceProvider.GetRequiredService<OpsAdminService>();
        if (settings)
        {
            try
            {
                if (await ops.ReloadAsync(ct)) log.LogInformation("ops.settings_reloaded");
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                LogThrottle.Shared.Warn(log, "ops.settings_reload_failed", "ops.settings_reload_failed error={Error}", ex.GetType().Name);
            }
        }
        var counts = counter.Drain();
        if (counts.Count > 0)
        {
            try
            {
                await ops.FlushRejectionsAsync(counts, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                counter.Restore(counts);
                LogThrottle.Shared.Warn(log, "ops.rejections_flush_failed", "ops.rejections_flush_failed error={Error}", ex.GetType().Name);
            }
        }
        CheckDisk();
    }

    private void CheckDisk()
    {
        var disk = OpsAdminService.Disk(storage.LocalRoot ?? temp.Root);
        if (!disk.Measurable)
            DiskThrottle.Warn(log, "ops.disk_unmeasurable", "ops.disk_unmeasurable");
        else if (disk.AlertLevel > 0)
            DiskThrottle.Log(log, disk.AlertLevel >= 95 ? LogLevel.Critical : disk.AlertLevel >= 90 ? LogLevel.Error : LogLevel.Warning,
                $"ops.disk_alert:{disk.AlertLevel}", "ops.disk_alert level={Level} used_percent={Used} free_bytes={Free}", disk.AlertLevel, disk.UsedPercent, disk.FreeBytes);
    }
}
