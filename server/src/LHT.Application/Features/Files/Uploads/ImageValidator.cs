using LHT.Application.Common;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Files.Uploads;

/// <summary>
/// Ngân sách giải mã CHUNG cho cả tiến trình (singleton): tối đa N ảnh giải mã cùng lúc. Hết suất trong thời gian chờ → 503 BUSY + Retry-After.
/// Quá thời gian xử lý → 422 IMAGE_TOO_COMPLEX; suất chỉ trả khi bộ giải mã (mã gốc, không huỷ được) thực sự xong,
/// nên ngân sách luôn phản ánh đúng số luồng đang giải mã.
/// </summary>
public sealed class ImageDecodeBudget
{
    private readonly SemaphoreSlim _slots;

    public ImageDecodeBudget(IOptions<UploadOptions> options)
    {
        Capacity = options.Value.Image.MaxConcurrentDecodes;
        _slots = new SemaphoreSlim(Capacity, Capacity);
    }

    public int Capacity { get; }
    public int InUse => Capacity - _slots.CurrentCount;

    internal Task<bool> WaitAsync(TimeSpan wait, CancellationToken ct) => _slots.WaitAsync(wait, ct);
    internal void Release() => _slots.Release();
}

public sealed class ImageValidator(IImageInspector inspector, ImageDecodeBudget budget, IOptionsMonitor<UploadOptions> options, ILogger<ImageValidator> log)
{
    public static readonly IReadOnlyDictionary<string, string> Extensions = new Dictionary<string, string>
    {
        ["image/jpeg"] = ".jpg", ["image/png"] = ".png", ["image/webp"] = ".webp", ["image/gif"] = ".gif", ["image/heic"] = ".heic",
    };

    /// <summary>MIME client được phép khai (kể cả biệt danh cũ). Khác danh sách → 415 trước khi đọc nội dung.</summary>
    public static string? NormalizeDeclared(string? contentType)
    {
        var m = (contentType ?? "").Split(';')[0].Trim().ToLowerInvariant();
        return m switch
        {
            "image/jpg" or "image/pjpeg" => "image/jpeg",
            "image/heif" or "image/heic-sequence" or "image/heif-sequence" => "image/heic",
            _ => Extensions.ContainsKey(m) ? m : null,
        };
    }

    /// <summary>Kiểm tra ảnh ở [path] (đã nằm trong vùng tạm, đã qua trần byte). Trả định dạng thật; lỗi → LimitException.</summary>
    public async Task<ImageInspection> ValidateAsync(string path, string declaredMime, CancellationToken ct)
    {
        var o = options.CurrentValue;
        var limits = o.Image;

        // Chữ ký đầu tệp phải là định dạng hỗ trợ (đọc 32 byte, không giải mã)
        var head = new byte[32];
        int read;
        await using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1, FileOptions.Asynchronous))
            read = await fs.ReadAtLeastAsync(head, head.Length, throwOnEndOfStream: false, ct);
        var sniffed = FileService.SniffImage(head.AsSpan(0, read))
                      ?? throw new LimitException(ErrorCodes.UnsupportedMediaType, "Tệp không phải ảnh JPG, PNG, WEBP, GIF hoặc HEIC", 415, "file");
        if (sniffed != declaredMime && o.RejectMimeMismatch)
            throw new LimitException(ErrorCodes.UnsupportedMediaType, "Kiểu tệp khai báo không khớp nội dung ảnh", 415, "file");

        if (!await budget.WaitAsync(TimeSpan.FromSeconds(limits.DecodeQueueWaitSeconds), ct))
            throw new LimitException(ErrorCodes.Busy, "Máy chủ đang xử lý nhiều ảnh, vui lòng thử lại sau giây lát", 503, retryAfterSeconds: 2);

        var work = Task.Run(() => inspector.Inspect(path, limits), CancellationToken.None);
        // Trả suất khi bộ giải mã THỰC SỰ xong (kể cả khi request đã thôi chờ vì quá giờ / bị huỷ)
        _ = work.ContinueWith(_ => budget.Release(), CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);

        ImageInspection result;
        try
        {
            result = await work.WaitAsync(TimeSpan.FromSeconds(limits.DecodeTimeoutSeconds), ct);
        }
        catch (TimeoutException)
        {
            log.LogWarning("Giải mã ảnh quá {Seconds}s ({Mime})", limits.DecodeTimeoutSeconds, sniffed);
            throw new LimitException(ErrorCodes.ImageTooComplex, "Ảnh quá phức tạp để xử lý", 422, "file", limits.DecodeTimeoutSeconds, "seconds");
        }

        switch (result.Error)
        {
            case ImageRejection.Unsupported:
                throw new LimitException(ErrorCodes.UnsupportedMediaType, "Định dạng ảnh không được hỗ trợ", 415, "file");
            case ImageRejection.Corrupt:
                throw new LimitException(ErrorCodes.FileInvalid, "Tệp ảnh bị hỏng hoặc không đúng định dạng", 422, "file");
            case ImageRejection.TooComplex:
                throw new LimitException(ErrorCodes.ImageTooComplex,
                    $"Ảnh vượt giới hạn kích thước (tối đa {limits.MaxWidth}×{limits.MaxHeight}, {limits.MaxPixels / 1_000_000} triệu điểm ảnh, {limits.MaxFrames} khung)",
                    422, "file", limits.MaxPixels, "pixels");
        }
        // Chữ ký và bộ giải mã phải cùng nói một định dạng
        if (result.Mime != sniffed)
            throw new LimitException(ErrorCodes.FileInvalid, "Tệp ảnh bị hỏng hoặc không đúng định dạng", 422, "file");
        if (sniffed != declaredMime)
            log.LogInformation("Ảnh khai {Declared} nhưng thực là {Actual} — lưu theo định dạng thật", declaredMime, sniffed);
        return result;
    }
}
