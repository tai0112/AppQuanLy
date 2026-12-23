namespace LHT.Application.Abstractions;

/// <summary>Lưu trữ file (ổ đĩa local, sau này MinIO/S3).</summary>
public interface IFileStorage
{
    Task<string> SaveAsync(Guid userId, Guid fileId, string extension, Stream content, CancellationToken ct = default);
    Task<Stream?> OpenReadAsync(string path, CancellationToken ct = default);
    Task DeleteAsync(string path, CancellationToken ct = default);

    /// <summary>Liệt kê đối tượng trong kho (đối soát DB ↔ đĩa, chỉ đọc). Kho không hỗ trợ → rỗng và <see cref="CanList"/> = false.</summary>
    IAsyncEnumerable<StoredObject> ListAsync(CancellationToken ct = default) => AsyncEnumerable.Empty<StoredObject>();

    bool CanList => false;

    /// <summary>Thư mục gốc trên đĩa (đo chỗ trống); null = không phải ổ đĩa.</summary>
    string? LocalRoot => null;
}

/// <summary>Một đối tượng trong kho: đường dẫn tương đối (như cột Path), kích thước, thời điểm ghi.</summary>
public sealed record StoredObject(string Path, long Size, DateTimeOffset LastModifiedUtc);
