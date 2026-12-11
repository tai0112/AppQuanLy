using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using LHT.Application.Common;
using Microsoft.Extensions.Logging;

namespace LHT.Application.Features.AppUpdates;

/// <summary>Cấu hình mục "AppUpdates" trong appsettings.</summary>
public sealed class AppUpdateOptions
{
    /// <summary>Thư mục lưu APK + manifest (tương đối → tính từ thư mục chạy API). Không đặt trong wwwroot.</summary>
    public string Root { get; set; } = "releases";

    /// <summary>Tiền tố tuyệt đối cho downloadUrl (VD CDN). Rỗng → trả đường dẫn tương đối, app ghép với máy chủ cập nhật của nó.</summary>
    public string? PublicBaseUrl { get; set; }

    /// <summary>Giới hạn dung lượng một APK (byte). Cloudflare gói miễn phí chặn request &gt; 100 MB.</summary>
    public long MaxApkBytes { get; set; } = 100L * 1024 * 1024;
}

/// <summary>Một bản phát Android (lưu ở {Root}/android/{versionCode}/release.json).</summary>
public sealed record AndroidRelease(
    long VersionCode,
    string VersionName,
    string FileName,
    long SizeBytes,
    string Sha256,
    string? ReleaseNotes,
    DateTimeOffset CreatedAt,
    bool Uploaded,
    DateTimeOffset? PublishedAt);

/// <summary>Payload app đọc: GET /api/v1/app-updates/android/latest. Data = null nghĩa là chưa có bản phát nào.</summary>
public sealed record AndroidUpdateDto(
    long VersionCode,
    string VersionName,
    string DownloadUrl,
    long SizeBytes,
    string Sha256,
    DateTimeOffset PublishedAt,
    string? ReleaseNotes);

public sealed record CreateAndroidReleaseRequest(long VersionCode, string VersionName, long SizeBytes, string Sha256, string? ReleaseNotes);

public sealed record AndroidReleaseListItem(AndroidRelease Release, bool IsLatest);

/// <summary>
/// Kho bản phát APK trên ổ đĩa. Quy trình: tạo bản (metadata) → tải APK lên (kiểm tra dung lượng + SHA-256 + chữ ký zip)
/// → thử tải về từ URL công khai → công bố (ghi latest.json bằng thao tác đổi tên nguyên tử).
/// Mỗi versionCode bất biến sau khi tải xong; lượt lỗi ở bất kỳ bước nào giữ nguyên bản latest trước đó.
/// </summary>
public sealed class AndroidReleaseService(AppUpdateOptions options, ILogger<AndroidReleaseService> logger)
{
    public const string ApkMime = "application/vnd.android.package-archive";
    private const long MaxVersionCode = 2_100_000_000; // giới hạn của Android
    private static readonly Regex VersionNameRx = new(@"^[0-9A-Za-z][0-9A-Za-z.+\-]{0,31}$", RegexOptions.Compiled);
    private static readonly Regex Sha256Rx = new("^[0-9a-f]{64}$", RegexOptions.Compiled);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) { WriteIndented = true };

    // Một tiến trình API → một khoá đủ để tạo/công bố không chen nhau
    private readonly SemaphoreSlim _lock = new(1, 1);
    private readonly string _dir = Path.Combine(Path.GetFullPath(options.Root), "android");

    private string LatestPath => Path.Combine(_dir, "latest.json");
    private string VersionDir(long vc) => Path.Combine(_dir, vc.ToString(System.Globalization.CultureInfo.InvariantCulture));
    private string MetaPath(long vc) => Path.Combine(VersionDir(vc), "release.json");

    public static string DownloadPath(AndroidRelease r) => $"/downloads/android/{r.VersionCode}/{r.FileName}";

    public AndroidUpdateDto ToDto(AndroidRelease r) => new(
        r.VersionCode,
        r.VersionName,
        (string.IsNullOrWhiteSpace(options.PublicBaseUrl) ? "" : options.PublicBaseUrl.TrimEnd('/')) + DownloadPath(r),
        r.SizeBytes,
        r.Sha256,
        r.PublishedAt ?? r.CreatedAt,
        r.ReleaseNotes);

    /// <summary>Bản đang phát. Manifest hỏng / thiếu file / sai dung lượng → coi như chưa có bản (app cũ vẫn chạy bình thường).</summary>
    public async Task<AndroidRelease?> GetLatestAsync(CancellationToken ct = default)
    {
        var latest = await ReadAsync(LatestPath, ct);
        if (latest is null) return null;
        var apk = Path.Combine(VersionDir(latest.VersionCode), latest.FileName);
        var info = new FileInfo(apk);
        if (!info.Exists || info.Length != latest.SizeBytes)
        {
            logger.LogError("latest.json trỏ tới APK thiếu hoặc sai dung lượng: {Path}", apk);
            return null;
        }
        return latest;
    }

    public async Task<List<AndroidReleaseListItem>> ListAsync(CancellationToken ct = default)
    {
        var latest = await ReadAsync(LatestPath, ct);
        var list = new List<AndroidReleaseListItem>();
        if (!Directory.Exists(_dir)) return list;
        foreach (var d in Directory.EnumerateDirectories(_dir))
        {
            if (!long.TryParse(Path.GetFileName(d), out var vc)) continue;
            var r = await ReadAsync(MetaPath(vc), ct);
            if (r is not null) list.Add(new(r, latest?.VersionCode == r.VersionCode));
        }
        return [.. list.OrderByDescending(x => x.Release.VersionCode)];
    }

    /// <summary>Bước 1: khai báo bản phát (chưa có file). Gọi lại với cùng nội dung là hợp lệ (chạy lại script).</summary>
    public async Task<AndroidRelease> CreateAsync(CreateAndroidReleaseRequest req, CancellationToken ct = default)
    {
        var sha = (req.Sha256 ?? "").Trim().ToLowerInvariant();
        var errors = new Dictionary<string, string>();
        if (req.VersionCode <= 0 || req.VersionCode > MaxVersionCode) errors["versionCode"] = "versionCode không hợp lệ";
        if (!VersionNameRx.IsMatch(req.VersionName ?? "")) errors["versionName"] = "versionName chỉ gồm chữ, số, . + - (tối đa 32 ký tự)";
        if (!Sha256Rx.IsMatch(sha)) errors["sha256"] = "sha256 phải là 64 ký tự hex";
        if (req.SizeBytes <= 0 || req.SizeBytes > options.MaxApkBytes) errors["sizeBytes"] = $"Dung lượng phải trong khoảng 1..{options.MaxApkBytes} byte";
        if (req.ReleaseNotes is { Length: > 4000 }) errors["releaseNotes"] = "Nội dung cập nhật tối đa 4000 ký tự";
        if (errors.Count > 0) throw AppException.Validation(errors);

        await _lock.WaitAsync(ct);
        try
        {
            var latest = await ReadAsync(LatestPath, ct);
            if (latest is not null && req.VersionCode <= latest.VersionCode)
                throw new AppException(ErrorCodes.Conflict, $"versionCode phải lớn hơn bản đang phát ({latest.VersionCode})", 409);

            var existing = await ReadAsync(MetaPath(req.VersionCode), ct);
            if (existing is { Uploaded: true })
            {
                if (existing.Sha256 == sha && existing.SizeBytes == req.SizeBytes) return existing;
                throw new AppException(ErrorCodes.Conflict, $"versionCode {req.VersionCode} đã có APK khác — hãy tăng versionCode", 409);
            }

            var release = new AndroidRelease(
                req.VersionCode,
                req.VersionName!,
                $"LinTin-{req.VersionName}-{req.VersionCode}.apk",
                req.SizeBytes,
                sha,
                string.IsNullOrWhiteSpace(req.ReleaseNotes) ? null : req.ReleaseNotes.Trim(),
                DateTimeOffset.UtcNow,
                Uploaded: false,
                PublishedAt: null);
            Directory.CreateDirectory(VersionDir(req.VersionCode));
            await WriteAtomicAsync(MetaPath(req.VersionCode), release, ct);
            return release;
        }
        finally
        {
            _lock.Release();
        }
    }

    /// <summary>Bước 2: nhận APK (stream). Ghi ra file tạm, băm trong lúc ghi; sai dung lượng / hash / không phải zip → xoá, báo lỗi.</summary>
    public async Task<AndroidRelease> UploadAsync(long versionCode, Stream body, CancellationToken ct = default)
    {
        var release = await ReadAsync(MetaPath(versionCode), ct) ?? throw AppException.NotFound("Chưa khai báo bản phát này");
        if (release.Uploaded) return release; // đã có — bất biến

        var dir = VersionDir(versionCode);
        var tmp = Path.Combine(dir, $".upload-{Guid.NewGuid():N}.tmp");
        try
        {
            using var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            long total = 0;
            var head = new byte[4];
            await using (var fs = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, useAsync: true))
            {
                var buf = new byte[81920];
                int n;
                while ((n = await body.ReadAsync(buf, ct)) > 0)
                {
                    if (total < 4) Array.Copy(buf, 0, head, (int)total, (int)Math.Min(4 - total, n));
                    total += n;
                    if (total > release.SizeBytes) throw Invalid("APK lớn hơn dung lượng đã khai báo");
                    sha.AppendData(buf, 0, n);
                    await fs.WriteAsync(buf.AsMemory(0, n), ct);
                }
                await fs.FlushAsync(ct);
                fs.Flush(flushToDisk: true);
            }
            if (total != release.SizeBytes) throw Invalid($"Dung lượng nhận được {total} khác khai báo {release.SizeBytes}");
            if (head[0] != 'P' || head[1] != 'K' || head[2] != 3 || head[3] != 4) throw Invalid("Tệp không phải APK (zip)");
            var got = Convert.ToHexStringLower(sha.GetHashAndReset());
            if (got != release.Sha256) throw Invalid("SHA-256 của tệp nhận được không khớp khai báo");

            await _lock.WaitAsync(ct);
            try
            {
                var again = await ReadAsync(MetaPath(versionCode), ct);
                if (again is null) throw AppException.NotFound("Bản phát đã bị xoá");
                if (again.Uploaded) return again;
                File.Move(tmp, Path.Combine(dir, release.FileName), overwrite: true);
                var done = release with { Uploaded = true };
                await WriteAtomicAsync(MetaPath(versionCode), done, ct);
                logger.LogInformation("Đã nhận APK Android {VersionName} ({VersionCode}), {Size} byte", release.VersionName, versionCode, total);
                return done;
            }
            finally
            {
                _lock.Release();
            }
        }
        finally
        {
            TryDelete(tmp);
        }
    }

    /// <summary>Bước 3: công bố. Băm lại file trên đĩa rồi mới đổi latest.json (ghi file tạm + đổi tên nguyên tử).</summary>
    public async Task<AndroidRelease> PublishAsync(long versionCode, CancellationToken ct = default)
    {
        await _lock.WaitAsync(ct);
        try
        {
            var release = await ReadAsync(MetaPath(versionCode), ct) ?? throw AppException.NotFound("Chưa khai báo bản phát này");
            if (!release.Uploaded) throw new AppException(ErrorCodes.Conflict, "APK chưa được tải lên đầy đủ", 409);
            var latest = await ReadAsync(LatestPath, ct);
            if (latest is not null && latest.VersionCode == versionCode) return latest;
            if (latest is not null && versionCode < latest.VersionCode)
                throw new AppException(ErrorCodes.Conflict, $"Không công bố bản cũ hơn bản đang phát ({latest.VersionCode}) — phát bản sửa với versionCode cao hơn", 409);

            var apk = Path.Combine(VersionDir(versionCode), release.FileName);
            if (!File.Exists(apk)) throw new AppException(ErrorCodes.Conflict, "Không thấy file APK trên máy chủ", 409);
            await using (var fs = File.OpenRead(apk))
            {
                if (fs.Length != release.SizeBytes || Convert.ToHexStringLower(await SHA256.HashDataAsync(fs, ct)) != release.Sha256)
                    throw new AppException(ErrorCodes.Conflict, "File APK trên máy chủ không khớp SHA-256 / dung lượng đã khai báo", 409);
            }

            var published = release with { PublishedAt = DateTimeOffset.UtcNow };
            await WriteAtomicAsync(MetaPath(versionCode), published, ct);
            await WriteAtomicAsync(LatestPath, published, ct);
            logger.LogInformation("Đã công bố APK Android {VersionName} ({VersionCode})", published.VersionName, versionCode);
            return published;
        }
        finally
        {
            _lock.Release();
        }
    }

    /// <summary>Đường dẫn vật lý của APK đã tải xong (kể cả bản chưa công bố, để thử tải trước khi công bố). Tên phải khớp đúng.</summary>
    public async Task<string?> ResolveFileAsync(long versionCode, string fileName, CancellationToken ct = default)
    {
        if (versionCode <= 0) return null;
        var r = await ReadAsync(MetaPath(versionCode), ct);
        if (r is not { Uploaded: true } || !string.Equals(r.FileName, fileName, StringComparison.Ordinal)) return null;
        var path = Path.Combine(VersionDir(versionCode), r.FileName);
        return File.Exists(path) ? path : null;
    }

    private static AppException Invalid(string message) => AppException.Validation(new Dictionary<string, string> { ["file"] = message }, message);

    private async Task<AndroidRelease?> ReadAsync(string path, CancellationToken ct)
    {
        if (!File.Exists(path)) return null;
        try
        {
            await using var fs = File.OpenRead(path);
            return await JsonSerializer.DeserializeAsync<AndroidRelease>(fs, Json, ct);
        }
        catch (Exception ex) when (ex is JsonException or IOException)
        {
            logger.LogError(ex, "Không đọc được {Path}", path);
            return null;
        }
    }

    private static async Task WriteAtomicAsync(string path, AndroidRelease value, CancellationToken ct)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = path + $".{Guid.NewGuid():N}.tmp";
        try
        {
            await using (var fs = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write))
            {
                await JsonSerializer.SerializeAsync(fs, value, Json, ct);
                await fs.FlushAsync(ct);
                fs.Flush(flushToDisk: true);
            }
            File.Move(tmp, path, overwrite: true); // đổi tên cùng ổ đĩa: người đọc thấy bản cũ hoặc bản mới, không bao giờ nửa vời
        }
        finally
        {
            TryDelete(tmp);
        }
    }

    private static void TryDelete(string path)
    {
        try
        {
            if (File.Exists(path)) File.Delete(path);
        }
        catch (IOException)
        {
            // để lần sau dọn
        }
    }
}
