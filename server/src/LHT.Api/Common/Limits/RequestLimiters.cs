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
        /// <summary>Cửa sổ dài nhất từng dùng với khoá này — khoá rảnh chỉ bị dọn sau max(cửa sổ, 1 giờ).</summary>
        public TimeSpan Span;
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
            var w = Get(key, window);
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
                var w = Get(key, window);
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

    /// <summary>
    /// Đếm SỰ KIỆN đã xảy ra (vd đăng nhập sai) — khác <see cref="TryAcquire"/>: luôn ghi nhận, giữ tối đa [limit] mốc gần nhất.
    /// </summary>
    public void Record(string key, int limit, TimeSpan window)
    {
        if (limit <= 0) return;
        var now = clock.GetUtcNow();
        lock (_gate)
        {
            Sweep(now, window);
            var w = Get(key, window);
            while (w.Hits.Count > 0 && (now - w.Hits.Peek() >= window || w.Hits.Count >= limit)) w.Hits.Dequeue();
            w.Hits.Enqueue(now);
            w.LastSeen = now;
        }
    }

    /// <summary>Đã đủ [limit] sự kiện trong cửa sổ? (không ghi nhận). retryAfter = tới khi sự kiện cũ nhất rời cửa sổ.</summary>
    public bool IsFull(string key, int limit, TimeSpan window, out TimeSpan retryAfter)
    {
        retryAfter = TimeSpan.Zero;
        if (limit <= 0) return false;
        var now = clock.GetUtcNow();
        lock (_gate)
        {
            if (!_windows.TryGetValue(key, out var w)) return false;
            while (w.Hits.Count > 0 && now - w.Hits.Peek() >= window) w.Hits.Dequeue();
            if (w.Hits.Count < limit) return false;
            retryAfter = w.Hits.ElementAt(w.Hits.Count - limit) + window - now;
            return true;
        }
    }

    /// <summary>Xoá bộ đếm của khoá (vd đăng nhập đúng → xoá số lần sai của cặp tài khoản + IP đó).</summary>
    public void Clear(string key)
    {
        lock (_gate) _windows.Remove(key);
    }

    public int TrackedKeys { get { lock (_gate) return _windows.Count; } }

    private Window Get(string key, TimeSpan window)
    {
        if (!_windows.TryGetValue(key, out var w)) _windows[key] = w = new Window();
        if (window > w.Span) w.Span = window;
        return w;
    }

    private void Sweep(DateTimeOffset now, TimeSpan window)
    {
        if (now < _nextSweep) return;
        _nextSweep = now.AddMinutes(1);
        var hour = TimeSpan.FromHours(1);
        foreach (var k in _windows.Where(kv => now - kv.Value.LastSeen > (kv.Value.Span > hour ? kv.Value.Span : hour)).Select(kv => kv.Key).ToList())
            _windows.Remove(k);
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
