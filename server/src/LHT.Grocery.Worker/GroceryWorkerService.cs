using System.Reflection;
using LHT.Application.Abstractions;
using LHT.Application.Features.Grocery;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace LHT.Grocery.Worker;

/// <summary>
/// Chế độ chạy liên tục (dịch vụ). Mỗi vòng: ghi nhịp sống → (nếu bật) xếp lượt theo lịch → nhận một lượt và chạy.
/// Cấu hình nguồn đọc từ SQL theo từng lượt — đổi cấu hình không cần khởi động lại. Lỗi một nguồn / một vòng chỉ ghi log, không dừng tiến trình.
/// Ctrl+C / SIGTERM / dừng dịch vụ → huỷ token: lượt đang chạy dừng giữa chừng, lease hết hạn, lần sau chạy tiếp từ checkpoint.
/// </summary>
public sealed class GroceryWorkerService(IServiceScopeFactory scopes, IOptions<WorkerOptions> options, TimeProvider clock, ILogger<GroceryWorkerService> log) : BackgroundService
{
    public static readonly string InstanceId = MakeId();
    private static string MakeId() { var id = $"{Environment.MachineName}:{Environment.ProcessId}:{Guid.NewGuid():N}"; return id.Length > 80 ? id[^80..] : id; }
    private DateTimeOffset _lastBeat = DateTimeOffset.MinValue;

    protected override async Task ExecuteAsync(CancellationToken stop)
    {
        var o = options.Value;
        log.LogInformation("Worker Đi chợ bắt đầu {Instance} — lịch {Scheduler}, chu kỳ {Poll}s", InstanceId, o.SchedulerEnabled ? "BẬT" : "TẮT", o.PollSeconds);
        while (!stop.IsCancellationRequested)
        {
            var didWork = false;
            try
            {
                await HeartbeatAsync("loop", stop);
                using var scope = scopes.CreateScope();
                var queue = scope.ServiceProvider.GetRequiredService<GroceryJobQueue>();
                if (o.SchedulerEnabled)
                {
                    var n = await queue.EnqueueDueAsync(stop);
                    if (n > 0) log.LogInformation("Lịch: đã xếp {Count} lượt", n);
                }
                var job = await queue.ClaimAsync(InstanceId, null, stop);
                if (job is not null)
                {
                    didWork = true;
                    log.LogInformation("Nhận lượt {Job} ({Kind}) nguồn {Source} phạm vi {Scope} v{Version}", job.Id, job.Kind, job.SourceId, job.ScopeKey, job.ConfigVersion);
                    var exec = scope.ServiceProvider.GetRequiredService<GroceryJobExecutor>();
                    // Nhịp sống vẫn được ghi trong lúc chạy lượt dài (scope riêng, không dùng chung DbContext với lượt)
                    using var beatCts = CancellationTokenSource.CreateLinkedTokenSource(stop);
                    var beat = Task.Run(async () =>
                    {
                        while (!beatCts.IsCancellationRequested)
                        {
                            try { await Task.Delay(TimeSpan.FromSeconds(Math.Max(10, o.HeartbeatSeconds)), clock, beatCts.Token); await HeartbeatAsync("loop", beatCts.Token); }
                            catch (OperationCanceledException) { break; }
                            catch (Exception ex) { log.LogWarning("Không ghi được nhịp sống: {Type}", ex.GetType().Name); }
                        }
                    });
                    JobExecution r;
                    try { r = await exec.ExecuteAsync(job, InstanceId, stop); }
                    finally { beatCts.Cancel(); await beat; }
                    log.LogInformation("Lượt {Job} kết thúc: {Status} {Code} ({Ok} đạt / {Failed} lỗi)", r.JobId, r.Status, r.ErrorCode, r.Report?.Ok, r.Report?.Failed);
                }
            }
            catch (OperationCanceledException) when (stop.IsCancellationRequested) { break; }
            catch (Exception ex)
            {
                // Lỗi SQL / mạng của một vòng: ghi log (không kèm nội dung trang / chuỗi kết nối), thử lại vòng sau
                log.LogError("Vòng worker lỗi: {Type}: {Message}", ex.GetType().Name, ex.Message);
            }
            if (!didWork)
            {
                try { await Task.Delay(TimeSpan.FromSeconds(Math.Max(5, o.PollSeconds)), clock, stop); }
                catch (OperationCanceledException) { break; }
            }
        }
        log.LogInformation("Worker Đi chợ dừng an toàn {Instance}", InstanceId);
    }

    private async Task HeartbeatAsync(string mode, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        if (now - _lastBeat < TimeSpan.FromSeconds(Math.Max(10, options.Value.HeartbeatSeconds))) return;
        using var scope = scopes.CreateScope();
        await WriteHeartbeatAsync(scope.ServiceProvider.GetRequiredService<IAppDbContext>(), mode, now, ct);
        _lastBeat = now;
    }

    /// <summary>Khả năng của bản worker này (bộ đọc đã đăng ký, schema, kiểu khám phá...) — API dùng để cảnh báo "worker thiếu bộ đọc".</summary>
    public static string CapabilitiesJson { get; set; } = System.Text.Json.JsonSerializer.Serialize(
        GroceryV3.Capabilities(LHT.Infrastructure.Grocery.GroceryRegistration.Adapters.Select(a => a.AdapterKey)), SourceConfigValidator.Json);

    public static async Task WriteHeartbeatAsync(IAppDbContext db, string mode, DateTimeOffset now, CancellationToken ct)
    {
        var caps = CapabilitiesJson;
        var n = await db.Set<GroceryWorker>().Where(w => w.InstanceId == InstanceId)
            .ExecuteUpdateAsync(s => s.SetProperty(w => w.HeartbeatAt, now).SetProperty(w => w.Mode, mode).SetProperty(w => w.UpdatedAt, now)
                .SetProperty(w => w.CapabilitiesJson, caps), ct);
        if (n > 0) return;
        db.Set<GroceryWorker>().Add(new GroceryWorker
        {
            Id = Guid.CreateVersion7(), InstanceId = InstanceId, HostName = Environment.MachineName.Length > 120 ? Environment.MachineName[..120] : Environment.MachineName,
            Version = Assembly.GetExecutingAssembly().GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion is { } v ? v[..Math.Min(60, v.Length)] : null,
            Os = System.Runtime.InteropServices.RuntimeInformation.OSDescription is { } os ? os[..Math.Min(60, os.Length)] : null,
            Mode = mode, StartedAt = now, HeartbeatAt = now, CapabilitiesJson = caps,
        });
        await db.SaveChangesAsync(ct);
    }
}
