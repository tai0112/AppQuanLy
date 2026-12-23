using LHT.Application.Common;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Files.Uploads;

/// <summary>
/// Vùng tạm cho upload chưa xác thực: thư mục riêng NGOÀI web root (kiểm tra khi khởi động), tên tệp do server sinh ({guid}.part),
/// không mang tên / đuôi từ client. Nội dung chưa qua bộ giải mã không bao giờ nằm ở nơi phục vụ ảnh.
/// </summary>
public sealed class UploadTempArea
{
    private readonly IOptionsMonitor<UploadOptions> _options;
    private readonly ILogger<UploadTempArea> _log;
    private readonly Func<string, long?> _freeSpace;

    public UploadTempArea(IOptionsMonitor<UploadOptions> options, ILogger<UploadTempArea> log, Func<string, long?>? freeSpaceProbe = null)
    {
        _options = options;
        _log = log;
        _freeSpace = freeSpaceProbe ?? ProbeFreeSpace;
        Root = ResolveRoot(options.CurrentValue);
    }

    public string Root { get; }

    public static string ResolveRoot(UploadOptions o)
        => Path.GetFullPath(string.IsNullOrWhiteSpace(o.TempRoot) ? Path.Combine(Path.GetTempPath(), "lht-upload-tmp") : o.TempRoot);

    /// <summary>Dung lượng trống (byte) của ổ chứa [path]; null = không đo được.</summary>
    public static long? ProbeFreeSpace(string path)
    {
        try
        {
            Directory.CreateDirectory(path);
            return new DriveInfo(path).AvailableFreeSpace;
        }
        catch (Exception)
        {
            return null;
        }
    }

    /// <summary>Thiếu chỗ (hoặc không đo được) ở vùng tạm / kho lưu → 503 có thể thử lại; không ghi gì.</summary>
    public void EnsureWritable(string? storageRoot)
    {
        var min = _options.CurrentValue.MinFreeDiskBytes;
        foreach (var dir in storageRoot is null ? new[] { Root } : new[] { Root, storageRoot })
        {
            var free = _freeSpace(dir);
            if (free is null || free < min)
            {
                _log.LogWarning("Tạm dừng nhận ảnh: dung lượng trống {Free} < {Min} (hoặc không đo được)", free, min);
                throw new LimitException(ErrorCodes.StorageUnavailable, "Kho lưu ảnh tạm thời chưa sẵn sàng, vui lòng thử lại sau", 503, retryAfterSeconds: 60);
            }
        }
    }

    /// <summary>
    /// Chép [source] vào tệp tạm mới, dừng ngay khi vượt [maxBytes] (không tin Content-Length). Vượt → 413 FILE_TOO_LARGE; lỗi / huỷ → xoá tệp tạm.
    /// </summary>
    public async Task<TempUpload> StageAsync(Stream source, long maxBytes, CancellationToken ct)
    {
        Directory.CreateDirectory(Root);
        var path = Path.Combine(Root, Guid.NewGuid().ToString("N") + ".part");
        var temp = new TempUpload(path);
        try
        {
            await using var fs = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, FileOptions.Asynchronous);
            var buffer = new byte[81920];
            long total = 0;
            int n;
            while ((n = await source.ReadAsync(buffer, ct)) > 0)
            {
                total += n;
                if (total > maxBytes)
                    throw new LimitException(ErrorCodes.FileTooLarge, $"Ảnh tối đa {maxBytes / UploadOptions.MiB} MB", 413, "file", maxBytes, "bytes");
                await fs.WriteAsync(buffer.AsMemory(0, n), ct);
            }
            temp.Size = total;
            return temp;
        }
        catch
        {
            temp.Dispose();
            throw;
        }
    }

    /// <summary>Xoá tệp tạm cũ hơn [age] (tiến trình chết giữa chừng). Trả số tệp đã xoá.</summary>
    public int Sweep(TimeSpan age, DateTimeOffset now)
    {
        if (!Directory.Exists(Root)) return 0;
        var removed = 0;
        foreach (var f in Directory.EnumerateFiles(Root, "*.part"))
        {
            try
            {
                if (now - File.GetLastWriteTimeUtc(f) < age) continue;
                File.Delete(f);
                removed++;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        return removed;
    }
}

/// <summary>Một tệp tạm. Dispose = xoá (luôn gọi trong finally).</summary>
public sealed class TempUpload(string path) : IDisposable
{
    public string Path { get; } = path;
    public long Size { get; internal set; }

    public void Dispose()
    {
        try { if (File.Exists(Path)) File.Delete(Path); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
