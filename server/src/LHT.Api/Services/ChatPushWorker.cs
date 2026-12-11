using LHT.Application.Abstractions;
using LHT.Application.Features.Social;

namespace LHT.Api.Services;

/// <summary>Đánh thức worker ngay khi có tin mới (cùng máy chủ); máy chủ khác tự quét định kỳ.</summary>
public sealed class PushOutboxSignal : IPushOutboxSignal
{
    private readonly SemaphoreSlim _sem = new(0, 1);

    public void Notify()
    {
        try
        {
            if (_sem.CurrentCount == 0) _sem.Release();
        }
        catch (SemaphoreFullException)
        {
        }
    }

    public Task<bool> WaitAsync(TimeSpan timeout, CancellationToken ct) => _sem.WaitAsync(timeout, ct);
}

/// <summary>
/// Gửi thông báo đẩy tin nhắn từ hàng đợi SQL (<see cref="ChatPushDispatcher"/>): chạy liên tục, còn việc thì xử lý tiếp ngay,
/// hết việc thì chờ tín hiệu hoặc tối đa <see cref="PollInterval"/>. Dừng API giữa chừng an toàn: dòng đang giữ hết hạn rồi được nhận lại.
/// Mỗi giờ dọn dòng đã xong quá 7 ngày.
/// </summary>
public sealed class ChatPushWorker(IServiceScopeFactory scopeFactory, PushOutboxSignal signal, ILogger<ChatPushWorker> logger) : BackgroundService
{
    public static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(5);
    private DateTimeOffset _nextCleanup = DateTimeOffset.UtcNow.AddMinutes(10);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var failures = 0;
        while (!stoppingToken.IsCancellationRequested)
        {
            var handled = 0;
            try
            {
                await using var scope = scopeFactory.CreateAsyncScope();
                var dispatcher = scope.ServiceProvider.GetRequiredService<ChatPushDispatcher>();
                handled = await dispatcher.RunOnceAsync(stoppingToken);
                if (DateTimeOffset.UtcNow >= _nextCleanup)
                {
                    _nextCleanup = DateTimeOffset.UtcNow.AddHours(1);
                    var n = await dispatcher.CleanupAsync(TimeSpan.FromDays(7), stoppingToken);
                    if (n > 0) logger.LogInformation("Dọn hàng đợi thông báo đẩy: xoá {Count} dòng cũ", n);
                }
                failures = 0;
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception ex)
            {
                // CSDL tạm lỗi: chờ lâu dần, không làm dừng API
                failures++;
                logger.LogError(ex, "Lỗi xử lý hàng đợi thông báo đẩy (lần {N})", failures);
            }
            if (handled >= ChatPushDispatcher.BatchSize) continue;
            try
            {
                var wait = failures == 0 ? PollInterval : TimeSpan.FromSeconds(Math.Min(60, 5 * failures));
                await signal.WaitAsync(wait, stoppingToken);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }
}
