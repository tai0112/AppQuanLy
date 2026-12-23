using LHT.Application.Features.Files;
using LHT.Application.Features.Files.Uploads;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using LHT.Infrastructure.Services;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using SkiaSharp;

namespace LHT.Tests;

internal sealed class StaticMonitor<T>(T value) : IOptionsMonitor<T>
{
    public T CurrentValue => value;
    public T Get(string? name) => value;
    public IDisposable? OnChange(Action<T, string?> listener) => null;
}

/// <summary>
/// Bộ dựng dịch vụ upload thật (SQL Server test DB, kho đĩa + vùng tạm trong thư mục tạm riêng, đồng hồ giả, hạn mức nhỏ).
/// Mỗi lần <see cref="Create"/> = "tiến trình mới" (DbContext / dịch vụ mới) để kiểm tra trạng thái bền qua restart.
/// Ngân sách giải mã là singleton của kit (như trong một tiến trình).
/// </summary>
internal sealed class UploadTestKit : IAsyncDisposable
{
    public readonly string DbName = $"LHT_UploadSec_{Guid.NewGuid():N}";
    public readonly string Dir = Path.Combine(Path.GetTempPath(), $"lht-upload-test-{Guid.NewGuid():N}");
    public readonly FakeClock Clock = new(new DateTimeOffset(2026, 12, 23, 3, 0, 0, TimeSpan.Zero));
    public readonly UploadOptions Options;
    public long? FreeSpace = long.MaxValue;
    public IImageInspector Inspector = new SkiaImageInspector();
    public ImageDecodeBudget Budget;

    public UploadTestKit(Action<UploadOptions>? configure = null)
    {
        Options = new UploadOptions
        {
            MaxImageBytes = 300_000,
            DailyMaxImages = 50,
            DailyMaxBytes = 20_000_000,
            StoredMaxBytes = 50_000_000,
            TempRoot = Path.Combine(Dir, "tmp"),
            MinFreeDiskBytes = 1,
        };
        configure?.Invoke(Options);
        Budget = new ImageDecodeBudget(Microsoft.Extensions.Options.Options.Create(Options));
    }

    public string StorageRoot => Path.Combine(Dir, "store");
    public string TempRoot => Options.TempRoot;

    public AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(DbName)).AddInterceptors(new AuditInterceptor(Clock)).Options);

    public LocalFileStorage Storage() => new(new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> { ["Storage:Root"] = StorageRoot }).Build());

    public sealed record Services(AppDbContext Db, ImageUploadService Uploads, StorageQuotaService Quota, StorageMaintenanceService Maintenance, FileService Files, LocalFileStorage Storage) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    public Services Create()
    {
        var db = Db();
        var monitor = new StaticMonitor<UploadOptions>(Options);
        var storage = Storage();
        var temp = new UploadTempArea(monitor, NullLogger<UploadTempArea>.Instance, _ => FreeSpace);
        var validator = new ImageValidator(Inspector, Budget, monitor, NullLogger<ImageValidator>.Instance);
        var quota = new StorageQuotaService(db, monitor, Clock, NullLogger<StorageQuotaService>.Instance);
        var uploads = new ImageUploadService(db, storage, quota, validator, temp, monitor, Clock, NullLogger<ImageUploadService>.Instance);
        var maint = new StorageMaintenanceService(db, storage, quota, temp, monitor, Clock, NullLogger<StorageMaintenanceService>.Instance);
        return new Services(db, uploads, quota, maint, new FileService(db, storage), storage);
    }

    public async Task InitAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
    }

    public async ValueTask DisposeAsync()
    {
        await using (var db = Db()) await db.Database.EnsureDeletedAsync();
        try { Directory.Delete(Dir, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }

    public async Task<Guid> UserAsync(string tag)
    {
        var id = Guid.CreateVersion7();
        await using var db = Db();
        db.Users.Add(new User { Id = id, Email = $"{tag}{id:N}@up.local", Username = $"u{id:N}"[..20], PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        return id;
    }

    // ── Trạng thái sau mỗi ca: số dòng tệp, byte đã tính, giữ chỗ, tệp tạm, tệp trên đĩa
    public sealed record State(int Files, long QuotaStored, long QuotaReserved, int ReservedCount, int DayImages, long DayBytes, int Reservations, int TempFiles, int DiskFiles);

    public async Task<State> StateAsync(Guid user)
    {
        await using var db = Db();
        var q = await db.StorageQuotas.AsNoTracking().FirstOrDefaultAsync(x => x.UserId == user);
        var files = await db.StoredFiles.CountAsync(f => f.UserId == user);
        var res = await db.UploadReservations.CountAsync(r => r.UserId == user);
        var tmp = Directory.Exists(TempRoot) ? Directory.GetFiles(TempRoot).Length : 0;
        var userDir = Path.Combine(StorageRoot, user.ToString("N"));
        var disk = Directory.Exists(userDir) ? Directory.GetFiles(userDir).Length : 0;
        return new State(files, q?.StoredBytes ?? 0, q?.ReservedBytes ?? 0, q?.ReservedCount ?? 0, q?.DayImages ?? 0, q?.DayBytes ?? 0, res, tmp, disk);
    }

    // ── Ảnh mẫu
    public static byte[] Encode(int w, int h, SKEncodedImageFormat format, int quality = 80, bool noise = false)
    {
        using var bmp = new SKBitmap(w, h);
        if (noise)
        {
            var rnd = new Random(w * 31 + h);
            for (var y = 0; y < h; y++)
            for (var x = 0; x < w; x++)
                bmp.SetPixel(x, y, new SKColor((byte)rnd.Next(256), (byte)rnd.Next(256), (byte)rnd.Next(256)));
        }
        else bmp.Erase(SKColors.Coral);
        using var img = SKImage.FromBitmap(bmp);
        using var data = img.Encode(format, quality);
        return data.ToArray();
    }

    public static byte[] Jpeg(int w = 64, int h = 48) => Encode(w, h, SKEncodedImageFormat.Jpeg);
    public static byte[] Png(int w = 64, int h = 48) => Encode(w, h, SKEncodedImageFormat.Png);
    public static byte[] Webp(int w = 64, int h = 48) => Encode(w, h, SKEncodedImageFormat.Webp);

    /// <summary>GIF89a viết tay: canvas w×h, [frames] khung 1×1 (có NETSCAPE2.0 khi động).</summary>
    public static byte[] Gif(int frames, int w = 1, int h = 1)
    {
        var b = new List<byte>();
        b.AddRange("GIF89a"u8.ToArray());
        b.AddRange([(byte)w, (byte)(w >> 8), (byte)h, (byte)(h >> 8), 0x80, 0, 0]);
        b.AddRange([0, 0, 0, 255, 255, 255]);
        if (frames > 1) b.AddRange([0x21, 0xFF, 0x0B, .. "NETSCAPE2.0"u8.ToArray(), 0x03, 0x01, 0, 0, 0]);
        for (var i = 0; i < frames; i++)
        {
            b.AddRange([0x21, 0xF9, 0x04, 0x00, 0x0A, 0x00, 0x00, 0x00]);
            b.AddRange([0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0]);
            b.AddRange([0x02, 0x02, 0x44, 0x01, 0x00]);
        }
        b.Add(0x3B);
        return b.ToArray();
    }

    public static byte[] Fixture(string name) => File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "Images", name));

    public static byte[] Pad(byte[] img, int total)
    {
        var r = new byte[total];
        img.CopyTo(r, 0);
        return r;
    }
}
