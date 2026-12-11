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
    /// <summary>MIN_ACTIVE_ROWVERSION() (SQL Server): mọi rowversion nhỏ hơn giá trị này đều đã commit. null nếu không phải SQL Server.</summary>
    Task<long?> MinActiveRowVersionAsync(CancellationToken ct = default);
    Task<int> SaveChangesAsync(CancellationToken ct = default);
}
