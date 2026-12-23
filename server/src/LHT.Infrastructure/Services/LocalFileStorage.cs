using System.Runtime.CompilerServices;
using LHT.Application.Abstractions;
using Microsoft.Extensions.Configuration;

namespace LHT.Infrastructure.Services;

/// <summary>Lưu file trên ổ đĩa: {Storage:Root}/{userId}/{fileId}{ext}. Sau này thay bằng MinIO/S3 cùng interface.</summary>
public class LocalFileStorage(IConfiguration config) : IFileStorage
{
    private readonly string _root = Path.GetFullPath(config["Storage:Root"] ?? "uploads");

    public bool CanList => true;
    public string? LocalRoot => _root;

    public async Task<string> SaveAsync(Guid userId, Guid fileId, string extension, Stream content, CancellationToken ct = default)
    {
        var relative = Path.Combine(userId.ToString("N"), fileId.ToString("N") + extension);
        var full = Path.Combine(_root, relative);
        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        // CreateNew: không bao giờ ghi đè tệp đã có (nội dung tệp cũ bất biến). Tệp mồ côi cùng tên (tiến trình chết trước khi
        // quyết toán) → ghi sang tệp tạm rồi thay, chỉ khi CSDL chưa có dòng nào trỏ tới (tầng gọi đã kiểm tra Id chưa tồn tại).
        var tmp = full + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            await using (var fs = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, FileOptions.Asynchronous))
                await content.CopyToAsync(fs, ct);
            File.Move(tmp, full, overwrite: true);
        }
        finally
        {
            if (File.Exists(tmp)) File.Delete(tmp);
        }
        return relative.Replace('\\', '/');
    }

    public Task<Stream?> OpenReadAsync(string path, CancellationToken ct = default)
    {
        var full = Path.GetFullPath(Path.Combine(_root, path));
        if (!full.StartsWith(_root, StringComparison.Ordinal) || !File.Exists(full)) return Task.FromResult<Stream?>(null);
        return Task.FromResult<Stream?>(File.OpenRead(full));
    }

    public Task DeleteAsync(string path, CancellationToken ct = default)
    {
        var full = Path.GetFullPath(Path.Combine(_root, path));
        if (full.StartsWith(_root, StringComparison.Ordinal) && File.Exists(full)) File.Delete(full);
        return Task.CompletedTask;
    }

    public async IAsyncEnumerable<StoredObject> ListAsync([EnumeratorCancellation] CancellationToken ct = default)
    {
        if (!Directory.Exists(_root)) yield break;
        foreach (var f in Directory.EnumerateFiles(_root, "*", SearchOption.AllDirectories))
        {
            ct.ThrowIfCancellationRequested();
            FileInfo info;
            try { info = new FileInfo(f); }
            catch (IOException) { continue; }
            var rel = Path.GetRelativePath(_root, f).Replace('\\', '/');
            yield return new StoredObject(rel, info.Exists ? info.Length : 0, info.Exists ? info.LastWriteTimeUtc : DateTimeOffset.MinValue);
            await Task.Yield();
        }
    }
}
