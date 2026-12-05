using LHT.Application.Features.ExchangeRates;

namespace LHT.Api.Services;

/// <summary>
/// Job nền tự cập nhật tỷ giá: chạy sau khi API khởi động ~30 giây rồi cứ mỗi N giờ (mặc định 3).
/// Cấu hình: "ExchangeRates": { "Enabled": true, "IntervalHours": 3 }.
/// </summary>
public sealed class ExchangeRateWorker(IServiceScopeFactory scopeFactory, IConfiguration config, ILogger<ExchangeRateWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!config.GetValue("ExchangeRates:Enabled", true))
        {
            logger.LogInformation("Job tỷ giá tự động đang tắt (ExchangeRates:Enabled = false)");
            return;
        }
        var every = TimeSpan.FromHours(Math.Clamp(config.GetValue("ExchangeRates:IntervalHours", 3.0), 0.25, 24));
        await Task.Delay(TimeSpan.FromSeconds(30), stoppingToken);
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                using var scope = scopeFactory.CreateScope();
                var svc = scope.ServiceProvider.GetRequiredService<AutoExchangeRateService>();
                var r = await svc.RunAsync(stoppingToken);
                if (r.MissingCodes.Count > 0)
                    logger.LogWarning("Tỷ giá tự động: không có tỷ giá cho {Codes}", string.Join(", ", r.MissingCodes));
                logger.LogInformation("Tỷ giá tự động: thêm {Created}, cập nhật {Updated}, giữ tỷ giá nhập tay {Skipped}, {Users} người dùng",
                    r.Created, r.Updated, r.SkippedManual, r.Users);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogError(ex, "Lỗi khi cập nhật tỷ giá tự động");
            }
            await Task.Delay(every, stoppingToken);
        }
    }
}
