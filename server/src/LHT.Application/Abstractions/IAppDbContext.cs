using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.ChangeTracking;
using Microsoft.EntityFrameworkCore.Infrastructure;

namespace LHT.Application.Abstractions;

/// <summary>Truy cập DbContext từ tầng Application (cài đặt ở Infrastructure).</summary>
public interface IAppDbContext
{
    DbSet<T> Set<T>() where T : class;
    EntityEntry<T> Entry<T>(T entity) where T : class;
    ChangeTracker ChangeTracker { get; }
    DatabaseFacade Database { get; }
    bool IsRelationalDatabase { get; }
    /// <summary>Khoá ứng dụng theo tài nguyên trong phạm vi transaction hiện tại (SQL Server sp_getapplock).</summary>
    Task AcquireAppLockAsync(string resource, CancellationToken ct = default);
    /// <summary>Như trên, chế độ CHIA SẺ (nhiều người giữ cùng lúc) hoặc độc quyền — vd gắn tệp (chia sẻ) ↔ dọn tệp (độc quyền).</summary>
    Task AcquireAppLockAsync(string resource, bool shared, CancellationToken ct = default)
        => shared ? Task.CompletedTask : AcquireAppLockAsync(resource, ct);
    /// <summary>MIN_ACTIVE_ROWVERSION() (SQL Server): mọi rowversion nhỏ hơn giá trị này đều đã commit. null nếu không phải SQL Server.</summary>
    Task<long?> MinActiveRowVersionAsync(CancellationToken ct = default);
    Task<int> SaveChangesAsync(CancellationToken ct = default);
    /// <summary>Thời gian tối đa cho MỖI lệnh SQL tiếp theo của context này (truy vấn đồng bộ / báo cáo nặng). Không phải SQL → bỏ qua.</summary>
    void SetCommandTimeout(TimeSpan timeout) { }
}
