using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Files.Uploads;

/// <summary>
/// Ngưỡng upload ảnh (mục "Uploads" trong appsettings). Mặc định = đề xuất trong kế hoạch bảo mật P0.2, KHÔNG phải số đo production.
/// Kiểm tra khi khởi động (ValidateOnStart): cấu hình sai → API không chạy thay vì chạy với giới hạn vô nghĩa.
/// Tần suất / đồng thời / trần byte request nằm ở "RequestLimits:Policies:files.upload" (tầng API).
/// </summary>
public sealed class UploadOptions
{
    public const string Section = "Uploads";
    public const long MiB = 1024 * 1024;

    /// <summary>Trần byte cho MỘT ảnh mới (5 MiB). Ảnh cũ đọc theo <see cref="FileService.LegacyReadMaxBytes"/> (15 MiB).</summary>
    public long MaxImageBytes { get; set; } = 5 * MiB;

    /// <summary>Số tệp ảnh tối đa trong một request upload.</summary>
    public int MaxFilesPerRequest { get; set; } = 1;

    /// <summary>Số trường phụ (ngoài tệp) tối đa trong multipart và độ dài tối đa mỗi giá trị.</summary>
    public int MaxFormFields { get; set; } = 4;
    public int MaxFormFieldLength { get; set; } = 256;

    /// <summary>Hạn mức ngày Việt Nam: số ảnh mới và tổng byte đầu vào. Chạm một trong hai thì dừng nhận thêm tới 0 giờ.</summary>
    public int DailyMaxImages { get; set; } = 200;
    public long DailyMaxBytes { get; set; } = 300 * MiB;

    /// <summary>Tổng byte lưu trữ mỗi tài khoản (byte thực đã lưu + đang giữ chỗ).</summary>
    public long StoredMaxBytes { get; set; } = 5L * 1024 * MiB;

    /// <summary>Vùng tạm (ngoài web root). Trống = {thư mục tạm hệ thống}/lht-upload-tmp.</summary>
    public string TempRoot { get; set; } = "";

    /// <summary>Dung lượng trống tối thiểu ở vùng tạm và kho lưu; thấp hơn (hoặc không đo được) → 503 tạm dừng ghi.</summary>
    public long MinFreeDiskBytes { get; set; } = 512 * MiB;

    /// <summary>Giữ chỗ / tệp tạm quá số phút này coi như mồ côi (tiến trình chết) → bảo trì hoàn lại / xoá.</summary>
    public int ReservationStaleMinutes { get; set; } = 30;

    /// <summary>Chu kỳ tác vụ bảo trì (hoàn giữ chỗ quá hạn, dọn tệp tạm). 0 = tắt.</summary>
    public int MaintenanceIntervalMinutes { get; set; } = 10;

    /// <summary>
    /// true = MIME khai báo khác định dạng thật → 415. Mặc định false: app cũ gán "image/jpeg" cho mọi ảnh chọn từ thư viện (kể cả HEIC/PNG),
    /// nên server nhận và lưu theo định dạng THẬT đã giải mã (MIME khai báo vẫn phải thuộc danh sách hỗ trợ).
    /// </summary>
    public bool RejectMimeMismatch { get; set; }

    public ImageDecodeOptions Image { get; set; } = new();

    /// <summary>Báo cáo tệp chưa dùng: chỉ tệp cũ hơn số giờ này mới là ứng viên. Chỉ báo cáo — không có chế độ xoá thật.</summary>
    public int UnusedCandidateAgeHours { get; set; } = 48;

    /// <summary>P1: quản trị tạm dừng nhận ẢNH MỚI tới thời điểm này (UTC) — đặt qua Web Admin (CauHinhGioiHan), không đặt trong appsettings.
    /// Gửi lại Id đã có vẫn trả kết quả cũ; đọc ảnh vẫn chạy.</summary>
    public DateTimeOffset? PausedUntil { get; set; }

    /// <summary>P1: cho phép quản trị XOÁ THẬT tệp chưa dùng (mặc định TẮT). Chỉ đặt trong appsettings (không sửa qua Web Admin).</summary>
    public bool RealDeleteEnabled { get; set; }

    /// <summary>Số tệp tối đa mỗi lần xoá thật.</summary>
    public int RealDeleteMaxPerRun { get; set; } = 100;

    /// <summary>Xoá thật: thời gian chờ (giờ) giữa đánh dấu (xoá mềm) và xoá byte; kiểm tra lại tham chiếu trước khi xoá. [1, 720].</summary>
    public int RealDeleteGraceHours { get; set; } = 24;
}

/// <summary>Trần cho bộ giải mã ảnh (SkiaSharp + bộ đọc cấu trúc HEIF). Xem lý do chọn số trong HANDOVER.md.</summary>
public sealed class ImageDecodeOptions
{
    public int MaxWidth { get; set; } = 20_000;
    public int MaxHeight { get; set; } = 20_000;
    public long MaxPixels { get; set; } = 64_000_000;
    public int MaxFrames { get; set; } = 300;
    public long MaxTotalFramePixels { get; set; } = 200_000_000;

    /// <summary>Định dạng không giải mã thu nhỏ / theo dòng được thì phải giải mã đủ khung: trần riêng để giới hạn RAM (~4 byte / điểm).</summary>
    public long MaxFullDecodePixels { get; set; } = 25_000_000;

    /// <summary>Số mục tối đa trong tệp HEIF (ô lưới + ảnh thu nhỏ + metadata).</summary>
    public int MaxHeifItems { get; set; } = 2_000;

    public int DecodeTimeoutSeconds { get; set; } = 10;

    /// <summary>Ngân sách giải mã của CẢ tiến trình (mọi người dùng): số ảnh giải mã cùng lúc và thời gian chờ suất.</summary>
    public int MaxConcurrentDecodes { get; set; } = 2;
    public int DecodeQueueWaitSeconds { get; set; } = 5;
}

public sealed class UploadOptionsValidator : IValidateOptions<UploadOptions>
{
    public ValidateOptionsResult Validate(string? name, UploadOptions o)
    {
        var e = new List<string>();
        if (o.MaxImageBytes is < 64 * 1024 or > FileService.LegacyReadMaxBytes) e.Add($"Uploads:MaxImageBytes phải trong [64 KiB, {FileService.LegacyReadMaxBytes}]");
        if (o.MaxFilesPerRequest is < 1 or > 10) e.Add("Uploads:MaxFilesPerRequest phải trong [1, 10]");
        if (o.MaxFormFields is < 1 or > 32) e.Add("Uploads:MaxFormFields phải trong [1, 32]");
        if (o.MaxFormFieldLength is < 40 or > 4096) e.Add("Uploads:MaxFormFieldLength phải trong [40, 4096]");
        if (o.DailyMaxImages < 1) e.Add("Uploads:DailyMaxImages phải ≥ 1");
        if (o.DailyMaxBytes < o.MaxImageBytes) e.Add("Uploads:DailyMaxBytes phải ≥ MaxImageBytes");
        if (o.StoredMaxBytes < o.MaxImageBytes) e.Add("Uploads:StoredMaxBytes phải ≥ MaxImageBytes");
        if (o.MinFreeDiskBytes < 0) e.Add("Uploads:MinFreeDiskBytes phải ≥ 0");
        if (o.ReservationStaleMinutes is < 5 or > 24 * 60) e.Add("Uploads:ReservationStaleMinutes phải trong [5, 1440]");
        if (o.MaintenanceIntervalMinutes is < 0 or > 24 * 60) e.Add("Uploads:MaintenanceIntervalMinutes phải trong [0, 1440]");
        if (o.UnusedCandidateAgeHours < 48) e.Add("Uploads:UnusedCandidateAgeHours phải ≥ 48");
        var i = o.Image;
        if (i is null) e.Add("Uploads:Image bắt buộc");
        else
        {
            if (i.MaxWidth is < 256 or > 65_535 || i.MaxHeight is < 256 or > 65_535) e.Add("Uploads:Image:MaxWidth/MaxHeight phải trong [256, 65535]");
            if (i.MaxPixels < 1_000_000 || i.MaxPixels > (long)i.MaxWidth * i.MaxHeight) e.Add("Uploads:Image:MaxPixels phải trong [1e6, MaxWidth×MaxHeight]");
            if (i.MaxFrames is < 1 or > 10_000) e.Add("Uploads:Image:MaxFrames phải trong [1, 10000]");
            if (i.MaxTotalFramePixels < i.MaxPixels) e.Add("Uploads:Image:MaxTotalFramePixels phải ≥ MaxPixels");
            if (i.MaxFullDecodePixels < 1_000_000 || i.MaxFullDecodePixels > i.MaxPixels) e.Add("Uploads:Image:MaxFullDecodePixels phải trong [1e6, MaxPixels]");
            if (i.MaxHeifItems is < 1 or > 100_000) e.Add("Uploads:Image:MaxHeifItems phải trong [1, 100000]");
            if (i.DecodeTimeoutSeconds is < 1 or > 120) e.Add("Uploads:Image:DecodeTimeoutSeconds phải trong [1, 120]");
            if (i.MaxConcurrentDecodes is < 1 or > 64) e.Add("Uploads:Image:MaxConcurrentDecodes phải trong [1, 64]");
            if (i.DecodeQueueWaitSeconds is < 0 or > 60) e.Add("Uploads:Image:DecodeQueueWaitSeconds phải trong [0, 60]");
        }
        if (o.RealDeleteMaxPerRun is < 1 or > 1000) e.Add("Uploads:RealDeleteMaxPerRun phải trong [1, 1000]");
        if (o.RealDeleteGraceHours is < 1 or > 720) e.Add("Uploads:RealDeleteGraceHours phải trong [1, 720]");
        return e.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(e);
    }
}
