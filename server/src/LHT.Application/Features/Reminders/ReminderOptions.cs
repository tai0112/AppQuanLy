using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using System.Text.RegularExpressions;

namespace LHT.Application.Features.Reminders;

/// <summary>
/// Cấu hình nhắc CHUNG cho mọi người dùng (appsettings "Reminders", đọc nóng — sửa file không cần khởi động lại).
/// App chỉ đọc qua GET /api/v1/reminders/config và lưu đệm trên máy (offline vẫn dùng bản gần nhất / mặc định).
/// Không có cấu hình riêng từng tài khoản cho các giá trị này.
/// </summary>
public sealed class ReminderOptions
{
    /// <summary>Mốc mặc định (số ngày nhắc trước) khi tạo ngày quan trọng mới.</summary>
    public List<int>? ImportantDefaultDays { get; set; } // null = [7, 1, 0] (không khởi tạo sẵn: binder nối thêm vào list có sẵn)

    /// <summary>Giờ nhắc mặc định "HH:mm" (giờ đồng hồ của máy).</summary>
    public string ImportantDefaultTime { get; set; } = "09:00";

    /// <summary>Các mốc cho chọn trên form.</summary>
    public List<int>? ImportantDayOptions { get; set; } // null = [0, 1, 3, 7, 15, 30]

    /// <summary>Số lần diễn ra tối đa được lập trước cho mỗi ngày quan trọng (luôn gồm lần kế tiếp dù xa).</summary>
    public int ImportantMaxOccurrences { get; set; } = 3;

    /// <summary>Lập thêm lần diễn ra trong khoảng này (ngày).</summary>
    public int ImportantHorizonDays { get; set; } = 400;

    /// <summary>Tổng thông báo chờ tối đa trên một máy (iOS giới hạn 64 → mặc định 60, tính cả lịch ngoài nhóm).</summary>
    public int MaxPending { get; set; } = 60;

    /// <summary>Cửa sổ lập nhắc kiểu cũ của lịch trình (ngày).</summary>
    public int EventWindowDays { get; set; } = 14;

    /// <summary>Cửa sổ lập nhắc tự đặt (ngày).</summary>
    public int CustomWindowDays { get; set; } = 7;

    /// <summary>Độ trễ thông báo thử (giây).</summary>
    public int TestDelaySeconds { get; set; } = 10;

    /// <summary>Giãn cách thử lại khi lập lịch lỗi (giây), hữu hạn.</summary>
    public List<int>? RetryBackoffSeconds { get; set; } // null = [30, 120, 600]

    /// <summary>Chu kỳ tự lập lại lịch khi app đang mở (giờ).</summary>
    public int RefillHours { get; set; } = 6;

    public static readonly int[] DefaultDays = [7, 1, 0], DefaultOptions = [0, 1, 3, 7, 15, 30], DefaultBackoff = [30, 120, 600];
    internal List<int> Days => ImportantDefaultDays ?? [.. DefaultDays];
    internal List<int> Options => ImportantDayOptions ?? [.. DefaultOptions];
    internal List<int> Backoff => RetryBackoffSeconds ?? [.. DefaultBackoff];
}

public sealed record ReminderConfigDto(
    string Version,
    IReadOnlyList<int> ImportantDefaultDays,
    string ImportantDefaultTime,
    IReadOnlyList<int> ImportantDayOptions,
    int ImportantMaxMarks,
    int ImportantMaxOccurrences,
    int ImportantHorizonDays,
    int MaxPending,
    int EventWindowDays,
    int CustomWindowDays,
    int TestDelaySeconds,
    IReadOnlyList<int> RetryBackoffSeconds,
    int RefillHours);

/// <summary>Giữ cấu hình nhắc hợp lệ gần nhất; cấu hình mới sai → ghi log, giữ bản cũ (từ đầu đã sai → dùng mặc định).</summary>
public sealed partial class ReminderConfig
{
    /// <summary>Số mốc tối đa — khớp kiểm tra đồng bộ (SyncService.ValidReminders: ≤ 10 mốc, 0..365 ngày).</summary>
    public const int MaxMarks = 10;

    private readonly ILogger<ReminderConfig>? _log;

    public ReminderConfig(IOptionsMonitor<ReminderOptions> monitor, ILogger<ReminderConfig> log) : this(monitor.CurrentValue, log)
    {
        monitor.OnChange(o => Apply(o));
    }

    public ReminderConfig(ReminderOptions options, ILogger<ReminderConfig>? log = null)
    {
        _log = log;
        Current = ToDto(new ReminderOptions());
        if (!Apply(options)) _log?.LogWarning("Reminders: dùng cấu hình mặc định");
    }

    public ReminderConfigDto Current { get; private set; }
    public IReadOnlyList<string> LastErrors { get; private set; } = [];

    public bool Apply(ReminderOptions o)
    {
        var errors = Validate(o);
        LastErrors = errors;
        if (errors.Count > 0)
        {
            _log?.LogError("Cấu hình Reminders không hợp lệ, giữ cấu hình trước đó: {Errors}", string.Join("; ", errors));
            return false;
        }
        Current = ToDto(o);
        return true;
    }

    [GeneratedRegex(@"^([01]?\d|2[0-3]):[0-5]\d$")]
    private static partial Regex TimeRe();

    public static List<string> Validate(ReminderOptions o)
    {
        var e = new List<string>();
        var def = o.Days;
        var opts = o.Options;
        if (def.Count > MaxMarks) e.Add($"ImportantDefaultDays tối đa {MaxMarks} mốc");
        if (def.Any(d => d is < 0 or > 365)) e.Add("ImportantDefaultDays phải trong 0..365");
        if (opts.Count is 0 or > 20) e.Add("ImportantDayOptions cần 1..20 mốc");
        if (opts.Any(d => d is < 0 or > 365)) e.Add("ImportantDayOptions phải trong 0..365");
        if (def.Except(opts).Any()) e.Add("ImportantDefaultDays phải nằm trong ImportantDayOptions");
        if (!TimeRe().IsMatch(o.ImportantDefaultTime ?? "")) e.Add("ImportantDefaultTime phải dạng HH:mm");
        if (o.ImportantMaxOccurrences is < 1 or > 10) e.Add("ImportantMaxOccurrences phải trong 1..10");
        if (o.ImportantHorizonDays is < 30 or > 3650) e.Add("ImportantHorizonDays phải trong 30..3650");
        if (o.MaxPending is < 10 or > 60) e.Add("MaxPending phải trong 10..60 (iOS giữ tối đa 64 thông báo chờ)");
        if (o.EventWindowDays is < 1 or > 60) e.Add("EventWindowDays phải trong 1..60");
        if (o.CustomWindowDays is < 1 or > 60) e.Add("CustomWindowDays phải trong 1..60");
        if (o.TestDelaySeconds is < 5 or > 300) e.Add("TestDelaySeconds phải trong 5..300");
        var rb = o.Backoff;
        if (rb.Count > 5 || rb.Any(s => s is < 5 or > 3600)) e.Add("RetryBackoffSeconds tối đa 5 lần, mỗi lần 5..3600 giây");
        if (o.RefillHours is < 1 or > 24) e.Add("RefillHours phải trong 1..24");
        return e;
    }

    private static ReminderConfigDto ToDto(ReminderOptions o)
    {
        var dto = new ReminderConfigDto(
            "",
            o.Days.Distinct().OrderBy(x => x).ToList(),
            (o.ImportantDefaultTime ?? "09:00").Length == 4 ? "0" + o.ImportantDefaultTime : o.ImportantDefaultTime,
            o.Options.Distinct().OrderBy(x => x).ToList(),
            MaxMarks,
            o.ImportantMaxOccurrences,
            o.ImportantHorizonDays,
            o.MaxPending,
            o.EventWindowDays,
            o.CustomWindowDays,
            o.TestDelaySeconds,
            o.Backoff.ToList(),
            o.RefillHours);
        var raw = System.Text.Json.JsonSerializer.Serialize(dto);
        var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(raw)))[..12].ToLowerInvariant();
        return dto with { Version = hash };
    }
}
