using System.Collections.Concurrent;
using Microsoft.Extensions.Logging;

namespace LHT.Application.Common;

/// <summary>
/// Giới hạn dòng log LẶP (P1): mỗi khoá sự kiện (vd "ratelimit:files.upload", "push.send_failed:Unavailable") ghi tối đa một dòng /
/// <see cref="Interval"/>; các lần bị nuốt được cộng dồn và báo một lần ở dòng kế tiếp ("log.suppressed key=… count=…").
/// Khoá phải là mã sự kiện / mã chính sách — KHÔNG chứa nội dung, token, email, số tiền. Trong RAM từng tiến trình, tối đa 10.000 khoá.
/// </summary>
public sealed class LogThrottle(TimeProvider clock, TimeSpan interval)
{
    public static LogThrottle Shared { get; } = new(TimeProvider.System, TimeSpan.FromSeconds(60));

    public TimeSpan Interval { get; } = interval;

    private sealed class Slot
    {
        public DateTimeOffset Next;
        public int Suppressed;
    }

    private readonly ConcurrentDictionary<string, Slot> _slots = new(StringComparer.Ordinal);

    /// <summary>true = được ghi (kèm số dòng đã nuốt kể từ lần ghi trước).</summary>
    public bool ShouldLog(string key, out int suppressed)
    {
        suppressed = 0;
        var now = clock.GetUtcNow();
        if (_slots.Count > 10_000)
            foreach (var (k, v) in _slots)
                if (v.Next < now) _slots.TryRemove(k, out _);
        var slot = _slots.GetOrAdd(key, _ => new Slot { Next = DateTimeOffset.MinValue });
        lock (slot)
        {
            if (now < slot.Next)
            {
                slot.Suppressed++;
                return false;
            }
            suppressed = slot.Suppressed;
            slot.Suppressed = 0;
            slot.Next = now + Interval;
            return true;
        }
    }

    public void Log(ILogger logger, LogLevel level, string key, string message, params object?[] args)
    {
        if (!logger.IsEnabled(level) || !ShouldLog(key, out var suppressed)) return;
#pragma warning disable CA2254 // mẫu do tầng gọi truyền (hằng số)
        logger.Log(level, message, args);
#pragma warning restore CA2254
        if (suppressed > 0) logger.Log(level, "log.suppressed key={Key} count={Count}", key, suppressed);
    }

    public void Warn(ILogger logger, string key, string message, params object?[] args) => Log(logger, LogLevel.Warning, key, message, args);

    public void Info(ILogger logger, string key, string message, params object?[] args) => Log(logger, LogLevel.Information, key, message, args);
}
