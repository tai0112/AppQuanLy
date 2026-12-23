namespace LHT.Application.Common;

/// <summary>
/// Ngắt gọi tạm thời khi dịch vụ phụ thuộc lỗi liên tiếp (P1): sau [failureThreshold] lỗi TẠM THỜI liên tiếp → mở (không gọi) trong
/// [openFor]; hết hạn → nửa mở: cho ĐÚNG MỘT lượt thử, thành công thì đóng, lỗi thì mở lại với thời gian gấp đôi (tối đa [maxOpenFor]).
/// Theo TimeProvider (test được bằng đồng hồ giả). Trạng thái trong RAM từng tiến trình (không cần Redis); restart = đóng.
/// </summary>
public sealed class CircuitBreaker(string name, TimeProvider clock, int failureThreshold = 5, TimeSpan? openFor = null, TimeSpan? maxOpenFor = null)
{
    private readonly Lock _gate = new();
    private readonly TimeSpan _baseOpen = openFor ?? TimeSpan.FromSeconds(60);
    private readonly TimeSpan _maxOpen = maxOpenFor ?? TimeSpan.FromMinutes(15);
    private int _failures;
    private int _opens;
    private DateTimeOffset _openUntil = DateTimeOffset.MinValue;
    private bool _trialInFlight;

    public string Name { get; } = name;

    public enum State { Closed, Open, HalfOpen }

    public State Current
    {
        get
        {
            lock (_gate)
            {
                if (_failures < failureThreshold) return State.Closed;
                return clock.GetUtcNow() < _openUntil ? State.Open : State.HalfOpen;
            }
        }
    }

    /// <summary>Số lần đã mở (giám sát).</summary>
    public int TimesOpened { get { lock (_gate) return _opens; } }

    /// <summary>true = được gọi. false → retryAfter = tới khi được thử lại (đang mở, hoặc nửa mở đã có lượt thử đang chạy).</summary>
    public bool TryAcquire(out TimeSpan retryAfter)
    {
        lock (_gate)
        {
            retryAfter = TimeSpan.Zero;
            if (_failures < failureThreshold) return true;
            var now = clock.GetUtcNow();
            if (now < _openUntil)
            {
                retryAfter = _openUntil - now;
                return false;
            }
            if (_trialInFlight)
            {
                retryAfter = TimeSpan.FromSeconds(1);
                return false;
            }
            _trialInFlight = true; // nửa mở: một lượt thử
            return true;
        }
    }

    public void Success()
    {
        lock (_gate)
        {
            _failures = 0;
            _trialInFlight = false;
            _openUntil = DateTimeOffset.MinValue;
            _streak = 0;
        }
    }

    private int _streak; // số lần mở liên tiếp chưa có thành công (để nhân đôi thời gian mở)

    /// <summary>Lỗi TẠM THỜI của phụ thuộc (mạng, timeout, 5xx, 429). Lỗi do dữ liệu yêu cầu thì đừng gọi (không tính).</summary>
    public void Failure()
    {
        lock (_gate)
        {
            _failures++;
            var wasTrial = _trialInFlight;
            _trialInFlight = false;
            if (_failures >= failureThreshold && (wasTrial || _failures == failureThreshold))
            {
                var ticks = Math.Min(_maxOpen.Ticks, _baseOpen.Ticks * (1L << Math.Min(_streak, 10)));
                _openUntil = clock.GetUtcNow() + TimeSpan.FromTicks(ticks);
                _streak++;
                _opens++;
            }
        }
    }

    /// <summary>Lượt thử bị huỷ (không biết phụ thuộc sống hay chết) — trả lượt nửa mở cho lần sau.</summary>
    public void Abandon()
    {
        lock (_gate) _trialInFlight = false;
    }
}
