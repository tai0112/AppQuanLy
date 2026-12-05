using LHT.Application.Features.MarketPrices;

namespace LHT.Api.Services;

/// <summary>
/// Job nền lấy giá Thị trường: sau khi API khởi động ~45 giây, cứ mỗi phút xét một lần; nguồn nào đã qua MarketPrices:IntervalMinutes
/// (mặc định 30) kể từ lần lấy gần nhất — kể cả lần người dùng bấm "Lấy giá ngay" — thì lấy lại.
/// Mỗi vòng tạo scope mới (không giữ DbContext qua vòng lặp); dừng gọn khi máy chủ tắt.
/// </summary>
public sealed class MarketPriceWorker(IServiceScopeFactory scopeFactory, MarketConfig config, ILogger<MarketPriceWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        try
        {
            await Task.Delay(TimeSpan.FromSeconds(45), stoppingToken);
            while (!stoppingToken.IsCancellationRequested)
            {
                if (config.Current.Enabled)
                {
                    try
                    {
                        using var scope = scopeFactory.CreateScope();
                        var results = await scope.ServiceProvider.GetRequiredService<MarketRefreshService>().RunAsync(stoppingToken);
                        foreach (var r in results.Where(r => r.Status != "skipped"))
                            logger.LogInformation("Thị trường {Source}: {Status}, thêm {Inserted} điểm giá{Error}", r.Source, r.Status, r.Inserted,
                                r.ErrorCode is null ? "" : $" ({r.ErrorCode})");
                    }
                    catch (Exception ex) when (ex is not OperationCanceledException)
                    {
                        logger.LogError(ex, "Lỗi khi cập nhật giá Thị trường");
                    }
                }
                await Task.Delay(TimeSpan.FromMinutes(1), stoppingToken); // chỉ đọc bảng tình trạng nguồn — nhẹ
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
        }
    }
}
