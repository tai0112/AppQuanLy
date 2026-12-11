using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Diagnostics.HealthChecks;

namespace LHT.Api.Common;

/// <summary>Kiểm tra kết nối SQL Server cho /health/ready (giới hạn 5 giây để health không treo theo CSDL).</summary>
public sealed class DatabaseHealthCheck(AppDbContext db) : IHealthCheck
{
    public async Task<HealthCheckResult> CheckHealthAsync(HealthCheckContext context, CancellationToken ct = default)
    {
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(TimeSpan.FromSeconds(5));
        try
        {
            return await db.Database.CanConnectAsync(cts.Token)
                ? HealthCheckResult.Healthy("SQL Server kết nối được")
                : HealthCheckResult.Unhealthy("Không kết nối được SQL Server");
        }
        catch (Exception ex)
        {
            return HealthCheckResult.Unhealthy(ex is OperationCanceledException ? "SQL Server không phản hồi trong 5 giây" : "Lỗi kết nối SQL Server");
        }
    }
}
