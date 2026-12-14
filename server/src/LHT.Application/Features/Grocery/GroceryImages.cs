using System.Text.RegularExpressions;

namespace LHT.Application.Features.Grocery;

/// <summary>Mục "Hình ảnh" trong cấu hình nguồn (phiên bản hoá như mọi quy tắc khác: nháp → chạy thử → kích hoạt).</summary>
public sealed class ImagesDoc
{
    /// <summary>
    /// Quy tắc lấy URL ảnh CẤP TRANG — chỉ áp dụng khi trang ra đúng MỘT mặt hàng (trang chi tiết):
    ///  • "jsonld" — trường image của Product JSON-LD;
    ///  • "meta:og:image" — thẻ meta property / name;
    ///  • "css:selector@attr" — vd "css:.product-gallery img@src";
    ///  • "json:đường.dẫn" — JSON nhúng script#__NEXT_DATA__ (vd "json:props.pageProps.product.mediaUrl").
    /// Trang danh sách dùng trường "image" trong extract.fields (đọc theo TỪNG mặt hàng).
    /// </summary>
    public string? Field { get; set; }
}

/// <summary>Quy tắc ảnh sản phẩm: chuẩn hoá URL, kích thước thu nhỏ, mã lỗi, trạng thái.</summary>
public static partial class GroceryImages
{
    public const int ThumbSize = 192;
    public const int TargetMaxBytes = 40 * 1024;
    public const int HardMaxBytes = 64 * 1024;
    public const int MaxDownloadBytes = 3 * 1024 * 1024;
    public const int MaxSourceSide = 6000;
    public const long MaxSourcePixels = 25_000_000;
    public const int MaxPerRun = 40;

    public static class Status
    {
        public const string Queued = "queued";
        public const string Pending = "pending";
        public const string Approved = "approved";
        public const string Hidden = "hidden";
        public const string Failed = "failed";
        public const string Revoked = "revoked";
    }

    public static class Err
    {
        public const string Unsupported = "IMAGE_UNSUPPORTED";
        public const string NotImage = "IMAGE_NOT_IMAGE";
        public const string BadFormat = "IMAGE_BAD_FORMAT";
        public const string TooLarge = "IMAGE_TOO_LARGE";
        public const string TooManyPixels = "IMAGE_TOO_MANY_PIXELS";
        public const string DecodeFailed = "IMAGE_DECODE_FAILED";
        public const string EncodeFailed = "IMAGE_ENCODE_FAILED";
        public const string BadUrl = "IMAGE_BAD_URL";
    }

    /// <summary>URL ảnh hợp lệ để lưu: https tuyệt đối (tương đối → theo trang), không data:/javascript:, ≤ 1000 ký tự. Sai → null.</summary>
    public static string? NormalizeUrl(string? raw, Uri page)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var v = raw.Trim();
        // srcset "a.jpg 1x, b.jpg 2x" → lấy mục đầu
        if (v.Contains(' ') && !v.StartsWith("data:", StringComparison.OrdinalIgnoreCase)) v = v.Split(',')[0].Trim().Split(' ')[0];
        if (v.StartsWith("//", StringComparison.Ordinal)) v = "https:" + v;
        if (!Uri.TryCreate(page, v, out var u)) return null;
        if (u.Scheme != Uri.UriSchemeHttps || !u.IsDefaultPort || string.IsNullOrEmpty(u.Host) || u.UserInfo.Length > 0) return null;
        var s = u.GetComponents(UriComponents.HttpRequestUrl, UriFormat.UriEscaped);
        return s.Length > 1000 ? null : s;
    }

    /// <summary>Kiểm quy tắc images.field. null = hợp lệ.</summary>
    public static string? FieldError(string? field, ICssSelectorChecker? css)
    {
        if (string.IsNullOrWhiteSpace(field)) return null;
        if (field.Length > 200) return "≤ 200 ký tự";
        if (field == "jsonld") return null;
        if (field.StartsWith("meta:", StringComparison.Ordinal))
            return MetaName().IsMatch(field[5..]) ? null : "meta: cần tên thẻ (vd meta:og:image)";
        if (field.StartsWith("json:", StringComparison.Ordinal))
            return JsonPath().IsMatch(field[5..]) ? null : "json: cần đường dẫn dạng a.b[0].c";
        if (field.StartsWith("css:", StringComparison.Ordinal))
        {
            var e = new Dictionary<string, string>();
            SourceConfigValidator.SelPublic(e, "f", field[4..], css);
            return e.Values.FirstOrDefault();
        }
        return "Dùng jsonld, meta:…, css:selector@attr hoặc json:đường.dẫn";
    }

    /// <summary>Đường dẫn tương đối của ảnh đã duyệt (app ghép với địa chỉ API). Phiên bản trong URL → đổi ảnh = URL mới.</summary>
    public static string PublicPath(Guid imageId, int version) => $"/api/v1/grocery/images/{imageId:N}/{version}.webp";

    /// <summary>Định dạng thật theo byte đầu (không tin Content-Type / đuôi tệp).</summary>
    public static string? Sniff(ReadOnlySpan<byte> b)
    {
        if (b.Length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return "jpeg";
        if (b.Length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 && b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A) return "png";
        if (b.Length >= 12 && b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' && b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P') return "webp";
        if (b.Length >= 6 && b[0] == 'G' && b[1] == 'I' && b[2] == 'F' && b[3] == '8') return "gif";
        return null;
    }

    [GeneratedRegex(@"^[A-Za-z][A-Za-z0-9:_.-]{0,60}$")] private static partial Regex MetaName();
    [GeneratedRegex(@"^[A-Za-z_$][A-Za-z0-9_$]*(\[\d{1,3}\])?(\.[A-Za-z_$][A-Za-z0-9_$]*(\[\d{1,3}\])?){0,15}$")] private static partial Regex JsonPath();
}

public sealed record ImageThumb(byte[] Bytes, int Width, int Height, string Hash);

/// <summary>Giải mã ảnh (đúng định dạng thật, giới hạn kích thước / số điểm ảnh trước khi giải mã) → WebP ~192 px.</summary>
public interface IGroceryImageProcessor
{
    /// <summary>Thành công → (thumb, null); lỗi → (null, mã lỗi GroceryImages.Err).</summary>
    (ImageThumb? Thumb, string? Error) Process(byte[] input);
}
