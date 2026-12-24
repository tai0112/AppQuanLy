using LHT.Application.Features;
using LHT.Application.Features.Social;
using Microsoft.Extensions.Options;

namespace LHT.Api.Services;

/// <summary>
/// Map V6 — job hết hạn chia sẻ vị trí: dừng phiên quá hạn (xoá điểm mới nhất, báo người nhận), dừng mọi phiên khi LiveShare:Enabled = false,
/// xoá hẳn phiên đã dừng lâu. Chỉ là dọn dẹp: hạn cuối vẫn được kiểm ở mọi lần đọc / ghi nên job trễ không làm lọt cập nhật.
/// </summary>
public sealed class LiveShareWorker(IServiceScopeFactory scopes, IOptionsMonitor<LiveShareOptions> options, ILogger<LiveShareWorker> log) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(20), stoppingToken);
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                using var scope = scopes.CreateScope();
                var n = await scope.ServiceProvider.GetRequiredService<LiveShareService>().SweepAsync(stoppingToken);
                if (n > 0) log.LogInformation("Đã dừng {Count} phiên chia sẻ vị trí hết hạn", n);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                log.LogWarning(ex, "Job hết hạn chia sẻ vị trí lỗi, thử lại ở lượt sau");
            }
            await Task.Delay(TimeSpan.FromSeconds(Math.Clamp(options.CurrentValue.SweepSeconds, 5, 600)), stoppingToken);
        }
    }
}
