using System.Globalization;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using Microsoft.Extensions.Options;
using Microsoft.Extensions.Primitives;

namespace LHT.Api.Common.Ops;

/// <summary>
/// Danh mục ngưỡng Web Admin được sửa lúc chạy (P1). CHỈ các khoá ở đây sửa được; mỗi khoá có biên [Min, Max] chặt hơn hoặc bằng
/// validator khởi động. Giá trị ghi đè lưu ở bảng CauHinhGioiHan, áp lên IOptionsMonitor (đọc nóng) qua PostConfigure; không có dòng
/// = theo appsettings. Không sửa được: TempRoot, trần giải mã, MaxConcurrentDecodes, RealDeleteEnabled (an toàn / cần khởi động lại).
/// </summary>
public static class LimitSettingCatalog
{
    public sealed record Entry(string Key, string Group, string Label, string Unit, long Min, long Max);

    private const long MiB = 1024 * 1024;

    /// <summary>Khoá đặc biệt (không sửa qua PUT): thời điểm hết tạm dừng upload, ISO-8601 UTC.</summary>
    public const string UploadsPausedUntil = "Uploads.PausedUntil";

    private static readonly string[] RatePolicies =
        [RequestPolicies.FilesUpload, RequestPolicies.PostsWrite, RequestPolicies.CommentsWrite, RequestPolicies.ChatSend, RequestPolicies.Reactions,
         RequestPolicies.AuthLogin, RequestPolicies.AuthRegister, RequestPolicies.SyncPush];

    public static readonly IReadOnlyList<Entry> Entries = Build();

    private static List<Entry> Build()
    {
        var l = new List<Entry>
        {
            new("Uploads.MaxImageBytes", "upload", "Dung lượng tối đa / ảnh mới", "bytes", 1 * MiB, 15 * MiB),
            new("Uploads.DailyMaxImages", "upload", "Ảnh mới / ngày / tài khoản", "images", 1, 10_000),
            new("Uploads.DailyMaxBytes", "upload", "Byte ảnh mới / ngày / tài khoản", "bytes", 1 * MiB, 10L * 1024 * MiB),
            new("Uploads.StoredMaxBytes", "upload", "Dung lượng lưu trữ / tài khoản", "bytes", 100 * MiB, 1024L * 1024 * MiB),
        };
        foreach (var p in RatePolicies)
        {
            l.Add(new($"RequestLimits.{p}.PermitLimit", "rate", $"{p}: số lượt / cửa sổ", "requests", 1, 100_000));
            l.Add(new($"RequestLimits.{p}.MaxBodyBytes", "rate", $"{p}: byte tối đa / request", "bytes", 1024, 64 * MiB));
        }
        l.Add(new($"RequestLimits.{RequestPolicies.FilesUpload}.ConcurrencyLimit", "rate", "files.upload: đang xử lý cùng lúc / tài khoản", "requests", 1, 50));
        foreach (var (k, label, max) in new (string, string, long)[]
                 {
                     (nameof(ContentLimitOptions.PostMaxChars), "Bài viết: ký tự", 100_000), (nameof(ContentLimitOptions.CommentMaxChars), "Bình luận: ký tự", 20_000),
                     (nameof(ContentLimitOptions.MessageMaxChars), "Tin nhắn: ký tự", 50_000), (nameof(ContentLimitOptions.DisplayNameMaxChars), "Tên hiển thị: ký tự", 100),
                     (nameof(ContentLimitOptions.BioMaxChars), "Tiểu sử: ký tự", 500), (nameof(ContentLimitOptions.GroupNameMaxChars), "Tên nhóm: ký tự", 100),
                     (nameof(ContentLimitOptions.GroupMaxMembersPerRequest), "Thêm thành viên / lần", 1_000), (nameof(ContentLimitOptions.FriendInvitesPerDay), "Lời mời kết bạn / ngày", 10_000),
                     (nameof(ContentLimitOptions.GroupsPerDay), "Nhóm mới / ngày", 1_000), (nameof(ContentLimitOptions.TransactionNoteMaxChars), "Ghi chú giao dịch: ký tự", 20_000),
                     (nameof(ContentLimitOptions.EventDescriptionMaxChars), "Mô tả lịch trình: ký tự", 100_000),
                 })
            l.Add(new($"ContentLimits.{k}", "content", label, k.EndsWith("Chars") ? "chars" : "items", 1, max));
        l.Add(new("AuthLimits.FailuresPerLoginIp", "auth", "Đăng nhập sai / phút / tài khoản + IP trước khi giãn", "failures", 3, 100));
        return l;
    }

    public static Entry? Find(string key) => Entries.FirstOrDefault(e => string.Equals(e.Key, key, StringComparison.Ordinal));

    public static bool TryParse(Entry e, string? raw, out long value)
        => long.TryParse(raw, NumberStyles.None, CultureInfo.InvariantCulture, out value) && value >= e.Min && value <= e.Max;

    // ── Áp giá trị ghi đè (hàm thuần: dùng cả khi kiểm tra ứng viên trước khi lưu)
    public static void Apply(UploadOptions o, IReadOnlyDictionary<string, string> s)
    {
        if (Get(s, "Uploads.MaxImageBytes") is { } a) o.MaxImageBytes = a;
        if (Get(s, "Uploads.DailyMaxImages") is { } b) o.DailyMaxImages = (int)b;
        if (Get(s, "Uploads.DailyMaxBytes") is { } c) o.DailyMaxBytes = c;
        if (Get(s, "Uploads.StoredMaxBytes") is { } d) o.StoredMaxBytes = d;
        if (s.TryGetValue(UploadsPausedUntil, out var p) && DateTimeOffset.TryParse(p, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var until))
            o.PausedUntil = until;
    }

    public static void Apply(RequestLimitOptions o, IReadOnlyDictionary<string, string> s)
    {
        foreach (var p in RatePolicies)
        {
            if (!o.Policies.TryGetValue(p, out var pol)) continue;
            if (Get(s, $"RequestLimits.{p}.PermitLimit") is { } n) pol.PermitLimit = (int)n;
            if (Get(s, $"RequestLimits.{p}.MaxBodyBytes") is { } m) pol.MaxBodyBytes = m;
            if (Get(s, $"RequestLimits.{p}.ConcurrencyLimit") is { } c) pol.ConcurrencyLimit = (int)c;
        }
    }

    public static void Apply(ContentLimitOptions o, IReadOnlyDictionary<string, string> s)
    {
        foreach (var prop in typeof(ContentLimitOptions).GetProperties().Where(p => p.PropertyType == typeof(int) && p.CanWrite))
            if (Get(s, $"ContentLimits.{prop.Name}") is { } v) prop.SetValue(o, (int)v);
    }

    public static void Apply(AuthLimitOptions o, IReadOnlyDictionary<string, string> s)
    {
        if (Get(s, "AuthLimits.FailuresPerLoginIp") is { } v) o.FailuresPerLoginIp = (int)v;
    }

    /// <summary>Chỉ áp giá trị nằm trong danh mục và trong biên (dòng hỏng trong CSDL bị bỏ qua, không làm hỏng cấu hình).</summary>
    private static long? Get(IReadOnlyDictionary<string, string> s, string key)
        => s.TryGetValue(key, out var raw) && Find(key) is { } e && TryParse(e, raw, out var v) ? v : null;

    /// <summary>Giá trị hiện hành của khoá trong bộ cấu hình đã áp (để hiển thị / ghi "trước").</summary>
    public static long? Current(string key, UploadOptions u, RequestLimitOptions r, ContentLimitOptions c, AuthLimitOptions a)
    {
        var parts = key.Split('.');
        switch (parts[0])
        {
            case "Uploads":
                return parts[1] switch
                {
                    "MaxImageBytes" => u.MaxImageBytes, "DailyMaxImages" => u.DailyMaxImages, "DailyMaxBytes" => u.DailyMaxBytes,
                    "StoredMaxBytes" => u.StoredMaxBytes, _ => null,
                };
            case "RequestLimits":
                var policy = string.Join('.', parts[1..^1]);
                if (!r.Policies.TryGetValue(policy, out var p)) return null;
                return parts[^1] switch { "PermitLimit" => p.PermitLimit, "MaxBodyBytes" => p.MaxBodyBytes, "ConcurrencyLimit" => p.ConcurrencyLimit, _ => null };
            case "ContentLimits":
                return typeof(ContentLimitOptions).GetProperty(parts[1])?.GetValue(c) is int i ? i : null;
            case "AuthLimits":
                return parts[1] == "FailuresPerLoginIp" ? a.FailuresPerLoginIp : null;
            default:
                return null;
        }
    }
}

/// <summary>
/// Giá trị ghi đè hiện hành (bản chụp bất biến) + tín hiệu đổi cấu hình cho IOptionsMonitor. Nạp lại từ CSDL định kỳ (OpsWorker, 30 giây)
/// và ngay sau khi quản trị sửa → nhiều tiến trình / máy đồng bộ trong ≤ 30 giây.
/// </summary>
public sealed class LimitSettingsStore :
    IOptionsChangeTokenSource<UploadOptions>, IOptionsChangeTokenSource<RequestLimitOptions>,
    IOptionsChangeTokenSource<ContentLimitOptions>, IOptionsChangeTokenSource<AuthLimitOptions>,
    IPostConfigureOptions<UploadOptions>, IPostConfigureOptions<RequestLimitOptions>,
    IPostConfigureOptions<ContentLimitOptions>, IPostConfigureOptions<AuthLimitOptions>
{
    private readonly Lock _gate = new();
    private IReadOnlyDictionary<string, string> _values = new Dictionary<string, string>(StringComparer.Ordinal);
    private CancellationTokenSource _cts = new();

    public IReadOnlyDictionary<string, string> Values => Volatile.Read(ref _values);

    /// <summary>Bộ ghi đè ứng viên chỉ trong luồng async hiện tại (kiểm tra bằng IOptionsFactory trước khi lưu); không ảnh hưởng request khác.</summary>
    private static readonly AsyncLocal<IReadOnlyDictionary<string, string>?> PreviewValues = new();

    public IDisposable Preview(IReadOnlyDictionary<string, string> candidate)
    {
        PreviewValues.Value = candidate;
        return new PreviewScope();
    }

    private sealed class PreviewScope : IDisposable
    {
        public void Dispose() => PreviewValues.Value = null;
    }

    private IReadOnlyDictionary<string, string> Effective => PreviewValues.Value ?? Values;

    public string? Name => Options.DefaultName;

    public IChangeToken GetChangeToken()
    {
        lock (_gate) return new CancellationChangeToken(_cts.Token);
    }

    /// <summary>Thay bản chụp; khác bản cũ → báo đổi cấu hình (IOptionsMonitor tính lại, validator chạy lại).</summary>
    public bool Replace(IReadOnlyDictionary<string, string> next)
    {
        CancellationTokenSource old;
        lock (_gate)
        {
            var cur = _values;
            if (cur.Count == next.Count && cur.All(kv => next.TryGetValue(kv.Key, out var v) && v == kv.Value)) return false;
            _values = new Dictionary<string, string>(next, StringComparer.Ordinal);
            old = _cts;
            _cts = new CancellationTokenSource();
        }
        try
        {
            old.Cancel();
        }
        catch (AggregateException)
        {
            // Một bộ nghe lỗi không được làm hỏng luồng nạp lại; giá trị mới đã có hiệu lực cho lần đọc kế tiếp
        }
        old.Dispose();
        return true;
    }

    public void PostConfigure(string? name, UploadOptions options) => LimitSettingCatalog.Apply(options, Effective);
    public void PostConfigure(string? name, RequestLimitOptions options) => LimitSettingCatalog.Apply(options, Effective);
    public void PostConfigure(string? name, ContentLimitOptions options) => LimitSettingCatalog.Apply(options, Effective);
    public void PostConfigure(string? name, AuthLimitOptions options) => LimitSettingCatalog.Apply(options, Effective);
}
