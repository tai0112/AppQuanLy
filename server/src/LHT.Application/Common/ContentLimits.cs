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

    /// <summary>Danh sách đầu vào ≤ <paramref name="max"/> phần tử, TÍNH CẢ Id TRÙNG — kiểm tra trước mọi truy vấn.</summary>
    public static void MaxItems<T>(IReadOnlyCollection<T>? items, int max, string field, string label, string code = ErrorCodes.TooManyItems)
    {
        if (items is null || items.Count <= max) return;
        throw new LimitException(code, $"{label} tối đa {Fmt(max)} mục", 422, field, max, "items", retryable: false);
    }

    /// <summary>1.000 / 5.000 (dấu chấm phân cách nghìn, không phụ thuộc culture của máy chủ).</summary>
    public static string Fmt(long n) => n.ToString("N0", CultureInfo.InvariantCulture).Replace(',', '.');

    public static ContentLimitOptions Current(IOptionsMonitor<ContentLimitOptions>? o) => o?.CurrentValue ?? Defaults;

    private static readonly ContentLimitOptions Defaults = new();
}
