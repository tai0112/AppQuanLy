using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace LHT.Api.Common;

/// <summary>
/// Dọn nhật ký API trong CSDL (bảng NhatKyApi), chạy nền mỗi <see cref="ApiLogOptions.CleanupIntervalHours"/> giờ:
/// 1. Xoá dòng cũ hơn <see cref="ApiLogOptions.RetentionDays"/> ngày, theo lô nhỏ — bảng không phình mãi (SQL Express giới hạn 10 GB).
/// 2. Xoá nội dung yêu cầu / phản hồi đã lỡ lưu ở các đường dẫn nhạy cảm (<see cref="ApiLogOptions.NoBodyPaths"/>) —
///    vd token đăng nhập, dữ liệu đồng bộ do bản cũ ghi lại.
/// Lỗi một lượt chỉ ghi log, không làm dừng API.
/// </summary>
public sealed class ApiLogRetentionWorker(IServiceScopeFactory scopeFactory, IOptionsMonitor<ApiLogOptions> options, TimeProvider clock,
    ILogger<ApiLogRetentionWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        try
        {
            await Task.Delay(TimeSpan.FromMinutes(2), stoppingToken);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var (deleted, scrubbed) = await CleanupAsync(stoppingToken);
                if (deleted > 0 || scrubbed > 0)
                    logger.LogInformation("Dọn nhật ký API: xoá {Deleted} dòng cũ, xoá nội dung nhạy cảm của {Scrubbed} dòng", deleted, scrubbed);
            }
            catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
            {
                logger.LogError(ex, "Lỗi khi dọn nhật ký API");
            }
            var every = TimeSpan.FromHours(Math.Clamp(options.CurrentValue.CleanupIntervalHours, 1, 168));
            try
            {
                await Task.Delay(every, stoppingToken);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    public async Task<(int Deleted, int Scrubbed)> CleanupAsync(CancellationToken ct)
    {
        var o = options.CurrentValue;
        var cutoff = clock.GetUtcNow().AddDays(-Math.Clamp(o.RetentionDays, 1, 365));
        var batch = Math.Clamp(o.DeleteBatchSize, 100, 50_000);

        using var scope = scopeFactory.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();

        var deleted = 0;
        while (!ct.IsCancellationRequested)
        {
            var n = await db.Set<ApiLog>().Where(x => x.CreatedAt < cutoff).OrderBy(x => x.CreatedAt).Take(batch).ExecuteDeleteAsync(ct);
            deleted += n;
            if (n < batch) break;
        }

        var scrubbed = 0;
        foreach (var raw in o.EffectiveNoBodyPaths)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            var p = raw.TrimEnd('/');
            var sub = p + "/";
            scrubbed += await db.Set<ApiLog>()
                .Where(x => (x.Path == p || x.Path.StartsWith(sub)) && (x.RequestBody != null || x.ResponseBody != null))
                .ExecuteUpdateAsync(s => s.SetProperty(x => x.RequestBody, (string?)null).SetProperty(x => x.ResponseBody, (string?)null), ct);
        }
        return (deleted, scrubbed);
    }
}
