using System.Security.Cryptography;
using LHT.Application.Features.Grocery;
using SkiaSharp;
using E = LHT.Application.Features.Grocery.GroceryImages.Err;

namespace LHT.Infrastructure.Grocery;

/// <summary>
/// Ảnh → WebP thu nhỏ (SkiaSharp, MIT):
///  • định dạng THẬT theo byte đầu (jpeg / png / webp / gif), không tin Content-Type;
///  • đọc kích thước từ phần đầu tệp TRƯỚC khi giải mã: cạnh &gt; 6000 px hoặc &gt; 25 triệu điểm ảnh → từ chối (chống "bom giải nén");
///  • giải mã có thu nhỏ sẵn (sample size) → vừa khung 192×192 giữ tỉ lệ, nền trong;
///  • WebP chất lượng giảm dần 80 → 40 tới khi ≤ 40 KB; vẫn &gt; 64 KB → từ chối.
/// </summary>
public sealed class SkiaImageProcessor : IGroceryImageProcessor
{
    public (ImageThumb? Thumb, string? Error) Process(byte[] input)
    {
        if (input.Length == 0 || input.Length > GroceryImages.MaxDownloadBytes) return (null, E.TooLarge);
        if (GroceryImages.Sniff(input) is null) return (null, E.NotImage);
        try
        {
            using var data = SKData.CreateCopy(input);
            using var codec = SKCodec.Create(data);
            if (codec is null) return (null, E.BadFormat);
            var info = codec.Info;
            if (info.Width <= 0 || info.Height <= 0) return (null, E.BadFormat);
            if (info.Width > GroceryImages.MaxSourceSide || info.Height > GroceryImages.MaxSourceSide
                || (long)info.Width * info.Height > GroceryImages.MaxSourcePixels) return (null, E.TooManyPixels);

            // Giải mã ở cỡ nhỏ nhất bộ giải mã hỗ trợ mà vẫn ≥ khung đích (jpeg / webp giảm được 1/2, 1/4, 1/8)
            var target = GroceryImages.ThumbSize;
            var scale = Math.Min(1f, Math.Max((float)target / info.Width, (float)target / info.Height));
            var dims = codec.GetScaledDimensions(scale);
            if (dims.Width < 1 || dims.Height < 1) dims = info.Size;
            var decodeInfo = new SKImageInfo(dims.Width, dims.Height, SKColorType.Rgba8888, SKAlphaType.Premul);
            using var decoded = new SKBitmap(decodeInfo);
            var r = codec.GetPixels(decodeInfo, decoded.GetPixels());
            if (r is not (SKCodecResult.Success or SKCodecResult.IncompleteInput))
            {
                // Bộ giải mã không thu nhỏ được ở cỡ này → giải mã cỡ gốc (đã chặn số điểm ảnh ở trên)
                using var full = SKBitmap.Decode(codec);
                if (full is null) return (null, E.DecodeFailed);
                return Encode(full, target);
            }
            return Encode(decoded, target);
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidOperationException or OutOfMemoryException)
        {
            return (null, E.DecodeFailed);
        }
    }

    private static (ImageThumb?, string?) Encode(SKBitmap src, int target)
    {
        var k = Math.Min(1f, Math.Min((float)target / src.Width, (float)target / src.Height));
        var w = Math.Max(1, (int)Math.Round(src.Width * k));
        var h = Math.Max(1, (int)Math.Round(src.Height * k));
        using var resized = w == src.Width && h == src.Height ? src.Copy() : src.Resize(new SKImageInfo(w, h, SKColorType.Rgba8888, SKAlphaType.Premul), SKFilterQuality.High);
        if (resized is null) return (null, E.DecodeFailed);
        using var image = SKImage.FromBitmap(resized);
        byte[]? best = null;
        foreach (var q in new[] { 80, 70, 60, 50, 40 })
        {
            using var enc = image.Encode(SKEncodedImageFormat.Webp, q);
            if (enc is null) continue;
            best = enc.ToArray();
            if (best.Length <= GroceryImages.TargetMaxBytes) break;
        }
        if (best is null) return (null, E.EncodeFailed);
        if (best.Length > GroceryImages.HardMaxBytes) return (null, E.TooLarge);
        return (new ImageThumb(best, w, h, Convert.ToHexStringLower(SHA256.HashData(best))), null);
    }
}
