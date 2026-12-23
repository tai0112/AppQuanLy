using System.Runtime.InteropServices;
using LHT.Application.Features.Files;
using LHT.Application.Features.Files.Uploads;
using SkiaSharp;

namespace LHT.Infrastructure.Services;

/// <summary>
/// Kiểm tra ảnh upload bằng SkiaSharp (đã có sẵn trong dự án) với trần tài nguyên:
///  1. Mở codec chỉ đọc phần đầu → kích thước, số khung, định dạng (CHƯA giải mã điểm ảnh).
///  2. Từ chối nếu vượt cạnh / tổng điểm ảnh / số khung / tổng điểm ảnh qua mọi khung (khung × canvas, ước lượng trên).
///  3. Giải mã khung đầu để chứng minh dữ liệu đọc được, theo thứ tự ít RAM nhất:
///     thu nhỏ sẵn ở bộ giải mã (JPEG / WebP: 1/8) → giải mã theo dòng (một dòng đệm) → giải mã đủ khung (trần MaxFullDecodePixels).
///     Dữ liệu cụt (IncompleteInput) = hỏng.
///  HEIC/HEIF: không có bộ giải mã HEVC trên Windows / Linux → kiểm tra cấu trúc bằng <see cref="HeifProbe"/> với cùng trần kích thước.
/// Thời gian xử lý và số luồng giải mã đồng thời do <see cref="ImageValidator"/> / <see cref="ImageDecodeBudget"/> giới hạn.
/// </summary>
public sealed class SkiaImageInspector : IImageInspector
{
    public ImageInspection Inspect(string path, ImageDecodeOptions limits)
    {
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        var head = new byte[32];
        var n = fs.ReadAtLeast(head, head.Length, throwOnEndOfStream: false);
        var sniffed = FileService.SniffImage(head.AsSpan(0, n));
        if (sniffed is null) return ImageInspection.Reject(ImageRejection.Unsupported);
        fs.Position = 0;
        return sniffed == "image/heic" ? InspectHeif(fs, limits) : InspectSkia(fs, limits);
    }

    private static ImageInspection InspectHeif(Stream fs, ImageDecodeOptions l)
    {
        var r = HeifProbe.Read(fs);
        if (r is null) return ImageInspection.Reject(ImageRejection.Corrupt);
        if (r.Width > l.MaxWidth || r.Height > l.MaxHeight || (long)r.Width * r.Height > l.MaxPixels
            || r.Items > l.MaxHeifItems || r.TotalPixels > l.MaxTotalFramePixels)
            return ImageInspection.Reject(ImageRejection.TooComplex);
        return new ImageInspection("image/heic", r.Width, r.Height, 1, null);
    }

    private static ImageInspection InspectSkia(Stream fs, ImageDecodeOptions l)
    {
        try
        {
            using var codec = SKCodec.Create(fs, out var createResult);
            if (codec is null) return ImageInspection.Reject(ImageRejection.Corrupt);
            var mime = codec.EncodedFormat switch
            {
                SKEncodedImageFormat.Jpeg => "image/jpeg",
                SKEncodedImageFormat.Png => "image/png",
                SKEncodedImageFormat.Gif => "image/gif",
                SKEncodedImageFormat.Webp => "image/webp",
                _ => null,
            };
            if (mime is null) return ImageInspection.Reject(ImageRejection.Unsupported);

            var info = codec.Info;
            if (info.Width <= 0 || info.Height <= 0) return ImageInspection.Reject(ImageRejection.Corrupt);
            var pixels = (long)info.Width * info.Height;
            var frames = Math.Max(1, codec.FrameCount);
            if (info.Width > l.MaxWidth || info.Height > l.MaxHeight || pixels > l.MaxPixels
                || frames > l.MaxFrames || pixels * frames > l.MaxTotalFramePixels)
                return ImageInspection.Reject(ImageRejection.TooComplex);

            var decoded = DecodeFirstFrame(codec, info, l);
            return decoded switch
            {
                null => ImageInspection.Reject(ImageRejection.TooComplex),
                false => ImageInspection.Reject(ImageRejection.Corrupt),
                true => new ImageInspection(mime, info.Width, info.Height, frames, null),
            };
        }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException or OutOfMemoryException or IOException)
        {
            return ImageInspection.Reject(ImageRejection.Corrupt);
        }
    }

    /// <summary>true = giải mã trọn khung đầu; false = hỏng / cụt; null = cần giải mã đủ khung nhưng vượt trần RAM.</summary>
    private static bool? DecodeFirstFrame(SKCodec codec, SKImageInfo info, ImageDecodeOptions l)
    {
        // 1. Thu nhỏ ở bộ giải mã (JPEG / WebP hỗ trợ) — vẫn đọc hết dữ liệu nén
        var scaled = codec.GetScaledDimensions(1f / 8);
        if (scaled.Width > 0 && scaled.Height > 0 && (long)scaled.Width * scaled.Height < (long)info.Width * info.Height)
        {
            var si = new SKImageInfo(scaled.Width, scaled.Height, SKColorType.Rgba8888, SKAlphaType.Premul);
            var r = Decode(codec, si);
            if (r is SKCodecResult.Success) return true;
            if (r is SKCodecResult.IncompleteInput or SKCodecResult.ErrorInInput or SKCodecResult.InvalidInput) return false;
        }

        // 2. Theo dòng: mỗi lần một dòng đệm
        var line = new SKImageInfo(info.Width, info.Height, SKColorType.Rgba8888, SKAlphaType.Premul);
        var start = codec.StartScanlineDecode(line);
        if (start == SKCodecResult.Success)
        {
            var buf = Marshal.AllocHGlobal(line.RowBytes);
            try
            {
                for (var y = 0; y < info.Height; y++)
                    if (codec.GetScanlines(buf, 1, line.RowBytes) != 1) return false;
                return true;
            }
            finally
            {
                Marshal.FreeHGlobal(buf);
            }
        }
        if (start is SKCodecResult.IncompleteInput or SKCodecResult.ErrorInInput or SKCodecResult.InvalidInput) return false;

        // 3. Đủ khung — chỉ khi dưới trần RAM
        if ((long)info.Width * info.Height > l.MaxFullDecodePixels) return null;
        return Decode(codec, line) is SKCodecResult.Success;
    }

    private static SKCodecResult Decode(SKCodec codec, SKImageInfo target)
    {
        var size = (long)target.RowBytes * target.Height;
        var buf = Marshal.AllocHGlobal((nint)size);
        try
        {
            return codec.GetPixels(target, buf, new SKCodecOptions(0));
        }
        finally
        {
            Marshal.FreeHGlobal(buf);
        }
    }
}
