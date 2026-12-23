namespace LHT.Api.Common.Limits;

/// <summary>
/// Cửa sổ trượt CHÍNH XÁC (lưu mốc thời gian từng lượt, tối đa PermitLimit mốc / khoá) theo TimeProvider → test được bằng đồng hồ giả.
/// Mọi lượt gửi tới endpoint đều bị tính (kể cả gửi lại cùng Id). Bộ nhớ trong tiến trình; khoá rảnh được dọn định kỳ.
/// </summary>
public sealed class SlidingWindowLimiter(TimeProvider clock)
{
    private sealed class Window
    {
        public readonly Queue<DateTimeOffset> Hits = new();
        public DateTimeOffset LastSeen;
    }

    private readonly Dictionary<string, Window> _windows = new(StringComparer.Ordinal);
    private readonly Lock _gate = new();
    private DateTimeOffset _nextSweep = DateTimeOffset.MinValue;

    /// <summary>true = được phép (đã ghi nhận lượt). false → retryAfter = thời gian tới khi lượt cũ nhất rời cửa sổ.</summary>
    public bool TryAcquire(string key, int limit, TimeSpan window, out TimeSpan retryAfter)
    {
        retryAfter = TimeSpan.Zero;
        if (limit <= 0) return true;
        var now = clock.GetUtcNow();
        lock (_gate)
        {
            Sweep(now, window);
            if (!_windows.TryGetValue(key, out var w)) _windows[key] = w = new Window();
            while (w.Hits.Count > 0 && now - w.Hits.Peek() >= window) w.Hits.Dequeue();
            w.LastSeen = now;
            if (w.Hits.Count < limit)
            {
                w.Hits.Enqueue(now);
                return true;
            }
            retryAfter = w.Hits.Peek() + window - now;
            return false;
        }
    }

    /// <summary>
    /// Nhiều cửa sổ cho cùng một lượt (vd 60 / phút và 5 / giây): chỉ ghi nhận khi TẤT CẢ còn chỗ (không tiêu suất cửa sổ này khi
    /// cửa sổ kia từ chối). retryAfter = lâu nhất trong các cửa sổ đang đầy.
    /// </summary>
    public bool TryAcquireAll(IReadOnlyList<(string Key, int Limit, TimeSpan Window)> windows, out TimeSpan retryAfter)
    {
        retryAfter = TimeSpan.Zero;
        var now = clock.GetUtcNow();
        lock (_gate)
        {
            var maxWindow = windows.Count == 0 ? TimeSpan.Zero : windows.Max(w => w.Window);
            Sweep(now, maxWindow);
            var blocked = false;
            var states = new List<(Window W, int Limit)>(windows.Count);
            foreach (var (key, limit, window) in windows)
            {
                if (limit <= 0) continue;
                if (!_windows.TryGetValue(key, out var w)) _windows[key] = w = new Window();
                while (w.Hits.Count > 0 && now - w.Hits.Peek() >= window) w.Hits.Dequeue();
                w.LastSeen = now;
                if (w.Hits.Count >= limit)
                {
                    blocked = true;
                    var wait = w.Hits.ElementAt(w.Hits.Count - limit) + window - now;
                    if (wait > retryAfter) retryAfter = wait;
                }
                states.Add((w, limit));
            }
            if (blocked) return false;
            foreach (var (w, _) in states) w.Hits.Enqueue(now);
            return true;
        }
    }

    public int TrackedKeys { get { lock (_gate) return _windows.Count; } }

    private void Sweep(DateTimeOffset now, TimeSpan window)
    {
        if (now < _nextSweep) return;
        _nextSweep = now.AddMinutes(1);
        var keep = TimeSpan.FromTicks(Math.Max(window.Ticks, TimeSpan.FromHours(1).Ticks));
        foreach (var k in _windows.Where(kv => now - kv.Value.LastSeen > keep).Select(kv => kv.Key).ToList()) _windows.Remove(k);
    }
}

/// <summary>Số request đang xử lý theo khoá. Luôn Exit trong finally (huỷ / lỗi cũng trả suất).</summary>
public sealed class ConcurrencyGate
{
    private readonly Dictionary<string, int> _inFlight = new(StringComparer.Ordinal);
    private readonly Lock _gate = new();

    public bool TryEnter(string key, int limit)
    {
        lock (_gate)
        {
            var n = _inFlight.GetValueOrDefault(key);
            if (limit > 0 && n >= limit) return false;
            _inFlight[key] = n + 1;
            return true;
        }
    }

    public void Exit(string key)
    {
        lock (_gate)
        {
            var n = _inFlight.GetValueOrDefault(key) - 1;
            if (n <= 0) _inFlight.Remove(key);
            else _inFlight[key] = n;
        }
    }

    public int InFlight(string key) { lock (_gate) return _inFlight.GetValueOrDefault(key); }
}
