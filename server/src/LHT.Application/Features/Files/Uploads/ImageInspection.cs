namespace LHT.Application.Features.Files.Uploads;

/// <summary>Kết quả kiểm tra một ảnh. Error != null → từ chối; Mime = định dạng THẬT (theo bộ giải mã), không phải MIME client khai.</summary>
public sealed record ImageInspection(string? Mime, int Width, int Height, int Frames, ImageRejection? Error)
{
    public static ImageInspection Reject(ImageRejection r) => new(null, 0, 0, 0, r);
}

public enum ImageRejection
{
    /// <summary>Không phải định dạng hỗ trợ (chữ ký lạ).</summary>
    Unsupported,
    /// <summary>Hỏng / cụt / không giải mã được.</summary>
    Corrupt,
    /// <summary>Vượt trần cạnh / điểm ảnh / số khung / tổng điểm ảnh qua mọi khung.</summary>
    TooComplex,
}

/// <summary>
/// Bộ kiểm tra ảnh có giới hạn tài nguyên (cài đặt ở Infrastructure bằng SkiaSharp + bộ đọc cấu trúc HEIF).
/// Đọc kích thước từ phần đầu tệp TRƯỚC khi giải mã; chỉ giải mã khi đã qua trần. Đồng bộ (CPU) — tầng gọi lo ngân sách / thời gian.
/// </summary>
public interface IImageInspector
{
    ImageInspection Inspect(string path, ImageDecodeOptions limits);
}
