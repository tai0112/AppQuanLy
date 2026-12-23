using System.Globalization;
using Microsoft.Extensions.Options;

namespace LHT.Application.Common;

/// <summary>
/// Trần nội dung (P0.3) — mục "ContentLimits" (đọc nóng, kiểm tra khi khởi động). Độ dài văn bản tính theo KÝ TỰ HIỂN THỊ
/// (extended grapheme cluster, UAX #29 — <see cref="StringInfo"/> của .NET 5+, cùng quy ước với package `characters` của Flutter và
/// <c>Intl.Segmenter</c> trên web): "ệ" dựng sẵn (NFC) hay tổ hợp (NFD), emoji có ZWJ / màu da / cờ đều là 1 ký tự.
/// Trần byte của request (JSON) nằm ở RequestLimits:Policies và độc lập với độ dài hiển thị.
/// </summary>
public sealed class ContentLimitOptions
{
    public const string Section = "ContentLimits";

    /// <summary>Nội dung bài viết (ký tự hiển thị).</summary>
    public int PostMaxChars { get; set; } = 5000;
    /// <summary>Số ảnh / bài (tính cả Id trùng trong request).</summary>
    public int PostMaxPhotos { get; set; } = 10;
    /// <summary>Tổng byte ảnh / bài, cộng từ dung lượng đã lưu trong CSDL (TepTin.DungLuong), không tin số client gửi.</summary>
    public long PostMaxPhotoBytes { get; set; } = 30L * 1024 * 1024;
    /// <summary>Số Id người xem (bài "chọn người") trong request, tính cả Id trùng.</summary>
    public int PostMaxAudience { get; set; } = 500;
    /// <summary>Số Id gắn thẻ trong request, tính cả Id trùng.</summary>
    public int PostMaxTags { get; set; } = 50;
    /// <summary>Địa điểm (ký tự hiển thị); cột CSDL nvarchar(500) nên cũng chặn ≤ 500 đơn vị UTF-16.</summary>
    public int PostLocationMaxChars { get; set; } = 200;
    /// <summary>Cảm xúc (ký tự hiển thị); cột CSDL nvarchar(100) nên cũng chặn ≤ 100 đơn vị UTF-16.</summary>
    public int PostFeelingMaxChars { get; set; } = 50;
    /// <summary>Bình luận (ký tự hiển thị).</summary>
    public int CommentMaxChars { get; set; } = 1000;
    /// <summary>Tin nhắn văn bản (ký tự hiển thị) — áp trên nội dung CUỐI, kể cả nội dung lấy từ tin chuyển tiếp.</summary>
    public int MessageMaxChars { get; set; } = 4000;
    /// <summary>Từ khoá tìm kiếm (ký tự hiển thị). Vượt → 422; trong trần thì vẫn chỉ so khớp 100 ký tự đầu như trước.</summary>
    public int SearchMaxChars { get; set; } = 200;

    // ── P1: hồ sơ / bạn bè / nhóm
    /// <summary>Tên hiển thị (ký tự hiển thị). Chỉ áp khi tên ĐỔI — tên cũ dài hơn vẫn giữ được khi sửa trường khác.</summary>
    public int DisplayNameMaxChars { get; set; } = 50;
    /// <summary>Tiểu sử (ký tự hiển thị). Chỉ áp khi đổi.</summary>
    public int BioMaxChars { get; set; } = 500;
    /// <summary>Tên nhóm chat (ký tự hiển thị).</summary>
    public int GroupNameMaxChars { get; set; } = 100;
    /// <summary>Số người được thêm trong MỘT lần tạo nhóm / thêm thành viên (tính cả Id trùng).</summary>
    public int GroupMaxMembersPerRequest { get; set; } = 50;
    /// <summary>Lời mời kết bạn mới / ngày Việt Nam / người gửi (đếm bền trong CSDL, kể cả lời mời đã thu hồi).</summary>
    public int FriendInvitesPerDay { get; set; } = 30;
    /// <summary>Nhóm mới / ngày Việt Nam / người tạo (kể cả nhóm đã giải tán).</summary>
    public int GroupsPerDay { get; set; } = 10;

    // ── P1: tài chính / lịch
    /// <summary>Ghi chú giao dịch (ký tự hiển thị).</summary>
    public int TransactionNoteMaxChars { get; set; } = 2000;
    /// <summary>Mô tả lịch trình (ký tự hiển thị).</summary>
    public int EventDescriptionMaxChars { get; set; } = 5000;

    /// <summary>Số cột UTF-16 tối đa của cột Cảm xúc (PostConfig: HasMaxLength(100)).</summary>
    public const int FeelingColumnLength = 100;

    /// <summary>Số cột UTF-16 tối đa của cột Địa điểm (quy ước chuỗi mặc định nvarchar(500) của AppDbContext).</summary>
    public const int LocationColumnLength = 500;
}

public sealed class ContentLimitOptionsValidator : IValidateOptions<ContentLimitOptions>
{
    public ValidateOptionsResult Validate(string? name, ContentLimitOptions o)
    {
        var e = new List<string>();
        void Range(string key, long v, long min, long max)
        {
            if (v < min || v > max) e.Add($"ContentLimits:{key} phải trong [{min}, {max}]");
        }
        Range(nameof(o.PostMaxChars), o.PostMaxChars, 1, 100_000);
        Range(nameof(o.PostMaxPhotos), o.PostMaxPhotos, 1, 100);
        Range(nameof(o.PostMaxPhotoBytes), o.PostMaxPhotoBytes, 1024 * 1024, 1024L * 1024 * 1024);
        Range(nameof(o.PostMaxAudience), o.PostMaxAudience, 1, 10_000);
        Range(nameof(o.PostMaxTags), o.PostMaxTags, 1, 1_000);
        Range(nameof(o.PostLocationMaxChars), o.PostLocationMaxChars, 1, 2_000);
        Range(nameof(o.PostFeelingMaxChars), o.PostFeelingMaxChars, 1, ContentLimitOptions.FeelingColumnLength);
        Range(nameof(o.CommentMaxChars), o.CommentMaxChars, 1, 20_000);
        Range(nameof(o.MessageMaxChars), o.MessageMaxChars, 1, 50_000);
        Range(nameof(o.SearchMaxChars), o.SearchMaxChars, 1, 2_000);
        Range(nameof(o.DisplayNameMaxChars), o.DisplayNameMaxChars, 1, 200);
        Range(nameof(o.BioMaxChars), o.BioMaxChars, 1, 5_000);
        Range(nameof(o.GroupNameMaxChars), o.GroupNameMaxChars, 1, 500);
        Range(nameof(o.GroupMaxMembersPerRequest), o.GroupMaxMembersPerRequest, 1, 1_000);
        Range(nameof(o.FriendInvitesPerDay), o.FriendInvitesPerDay, 1, 10_000);
        Range(nameof(o.GroupsPerDay), o.GroupsPerDay, 1, 1_000);
        Range(nameof(o.TransactionNoteMaxChars), o.TransactionNoteMaxChars, 1, 20_000);
        Range(nameof(o.EventDescriptionMaxChars), o.EventDescriptionMaxChars, 1, 100_000);
        return e.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(e);
    }
}

/// <summary>Đếm / kiểm tra độ dài hiển thị và số phần tử, ném <see cref="LimitException"/> 422 với details chuẩn.</summary>
public static class ContentRules
{
    /// <summary>Số ký tự hiển thị (extended grapheme cluster). null / rỗng = 0.</summary>
    public static int Graphemes(string? s) => string.IsNullOrEmpty(s) ? 0 : new StringInfo(s).LengthInTextElements;

    /// <summary>
    /// Văn bản ≤ <paramref name="max"/> ký tự hiển thị. Chuỗi dài hơn 4 × max đơn vị UTF-16 chắc chắn vượt nhưng vẫn đếm (đã có trần byte
    /// của request chặn trước); không cắt chữ, không tự chia tin.
    /// </summary>
    public static void MaxChars(string? s, int max, string field, string label)
    {
        if (s is null || s.Length <= max) return; // mỗi ký tự hiển thị ≥ 1 đơn vị UTF-16
        if (Graphemes(s) > max)
            throw new LimitException(ErrorCodes.ContentTooLong, $"{label} tối đa {Fmt(max)} ký tự", 422, field, max, "chars", retryable: false);
    }

    /// <summary>Độ rộng cột CSDL (đơn vị UTF-16) — chặn trước khi SQL Server báo lỗi cắt chuỗi (500).</summary>
    public static void MaxColumn(string? s, int columnLength, string field, string label)
    {
        if (s is null || s.Length <= columnLength) return;
        throw new LimitException(ErrorCodes.ContentTooLong, $"{label} quá dài", 422, field, columnLength, "utf16", retryable: false);
    }

    /// <summary>Danh sách đầu vào ≤ <paramref name="max"/> phần tử, TÍNH CẢ Id TRÙNG — kiểm tra trước mọi truy vấn.</summary>
    public static void MaxItems<T>(IReadOnlyCollection<T>? items, int max, string field, string label, string code = ErrorCodes.TooManyItems)
    {
        if (items is null || items.Count <= max) return;
        throw new LimitException(code, $"{label} tối đa {Fmt(max)} mục", 422, field, max, "items", retryable: false);
    }

    /// <summary>0 giờ ngày Việt Nam (UTC+7, không DST) chứa [now] — mốc đếm hạn mức ngày.</summary>
    public static DateTimeOffset VnDayStart(DateTimeOffset now)
    {
        var local = now.ToOffset(TimeSpan.FromHours(7));
        return new DateTimeOffset(local.Date, TimeSpan.FromHours(7));
    }

    /// <summary>429 DAILY_LIMIT_EXCEEDED, Retry-After = tới 0 giờ ngày Việt Nam kế tiếp.</summary>
    public static LimitException DailyLimit(string field, string message, int limit, DateTimeOffset now)
    {
        var wait = Math.Max(1, (int)Math.Ceiling((VnDayStart(now).AddDays(1) - now).TotalSeconds));
        return new LimitException(ErrorCodes.DailyLimitExceeded, message, 429, field, limit, "per_day", wait);
    }

    /// <summary>1.000 / 5.000 (dấu chấm phân cách nghìn, không phụ thuộc culture của máy chủ).</summary>
    public static string Fmt(long n) => n.ToString("N0", CultureInfo.InvariantCulture).Replace(',', '.');

    public static ContentLimitOptions Current(IOptionsMonitor<ContentLimitOptions>? o) => o?.CurrentValue ?? Defaults;

    private static readonly ContentLimitOptions Defaults = new();
}
