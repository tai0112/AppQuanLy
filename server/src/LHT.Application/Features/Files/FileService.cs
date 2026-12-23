using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Permissions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Files;

public class FileService(IAppDbContext db, IFileStorage storage, IPermissionService? perms = null)
{
    public const long MaxSize = 15 * 1024 * 1024;

    /// <summary>Trần ĐỌC ảnh cũ (15 MiB — ngưỡng ghi của các bản trước). Trần GHI ảnh mới ở Uploads:MaxImageBytes.</summary>
    public const long LegacyReadMaxBytes = 15 * 1024 * 1024;

    private static readonly Dictionary<string, string> AllowedTypes = new()
    {
        ["image/jpeg"] = ".jpg", ["image/png"] = ".png", ["image/webp"] = ".webp", ["image/gif"] = ".gif", ["image/heic"] = ".heic",
    };

    /// <summary>Upload ảnh. Id do app sinh để có thể gắn vào bản ghi trước khi upload (offline). Gửi lại cùng Id không bị trùng.</summary>
    public async Task<FileDto> UploadAsync(Guid me, Guid? fileId, Stream content, string? fileName, string contentType, long length, CancellationToken ct)
    {
        if (length <= 0 || length > MaxSize) throw AppException.Validation(new { file = "Ảnh tối đa 15MB" });
        if (!AllowedTypes.TryGetValue(contentType.ToLowerInvariant(), out var ext))
            throw AppException.Validation(new { file = "Chỉ hỗ trợ ảnh JPG, PNG, WEBP, GIF, HEIC" });

        var id = fileId is { } g && g != Guid.Empty ? g : Guid.CreateVersion7();
        var existing = await db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(f => f.Id == id, ct);
        if (existing is not null)
            return existing.UserId == me ? ToDto(existing) : throw AppException.Forbidden();

        var path = await storage.SaveAsync(me, id, ext, content, ct);
        var file = new StoredFile { Id = id, UserId = me, Path = path, OriginalName = fileName, MimeType = contentType, Size = length };
        db.Set<StoredFile>().Add(file);
        await db.SaveChangesAsync(ct);
        return ToDto(file);
    }

    public async Task<(StoredFile File, Stream Content)?> OpenAsync(Guid id, CancellationToken ct)
    {
        var file = await db.Set<StoredFile>().AsNoTracking().FirstOrDefaultAsync(f => f.Id == id, ct);
        if (file is null) return null;
        var stream = await storage.OpenReadAsync(file.Path, ct);
        return stream is null ? null : (file, stream);
    }

    /// <summary>
    /// Tải ảnh về máy (lưu thư viện / tải xuống) — chỉ khi người dùng có quyền xem ảnh qua một đối tượng còn hiệu lực:
    /// chủ file; tin nhắn ảnh chưa thu hồi trong phòng mình là thành viên; bài viết mình được xem (không bị chặn hai chiều);
    /// ảnh lịch trình mình sở hữu / tham gia; ảnh đại diện. Không có quyền → 404 (không lộ file có tồn tại).
    /// Kiểm tra chữ ký đầu file (magic bytes) để không trả về sai loại khi file hỏng.
    /// </summary>
    public async Task<(StoredFile File, byte[] Bytes, string Mime)> OpenForDownloadAsync(Guid me, Guid id, CancellationToken ct)
    {
        var file = await db.Set<StoredFile>().AsNoTracking().FirstOrDefaultAsync(f => f.Id == id, ct) ?? throw AppException.NotFound("Ảnh không còn tồn tại");
        if (!await CanAccessAsync(me, file, ct)) throw AppException.NotFound("Ảnh không còn tồn tại hoặc bạn không có quyền xem");
        await using var stream = await storage.OpenReadAsync(file.Path, ct) ?? throw AppException.NotFound("Ảnh không còn tồn tại");
        using var ms = new MemoryStream();
        await stream.CopyToAsync(ms, ct);
        if (ms.Length > MaxSize) throw new AppException(ErrorCodes.Validation, "Ảnh vượt quá dung lượng cho phép", 422);
        var bytes = ms.ToArray();
        var mime = SniffImage(bytes) ?? throw new AppException(ErrorCodes.Validation, "File ảnh bị hỏng hoặc không đúng định dạng", 422);
        return (file, bytes, mime);
    }

    /// <summary>
    /// File chỉ dùng làm ảnh chứng từ công nợ (có liên kết loại 7 / 8, không còn liên kết hiệu lực loại khác): riêng tư hơn ảnh thường —
    /// chỉ chủ file còn quyền Công nợ được xem / tải; không mở cho bạn bè, quản trị hay xem ẩn danh qua /files/{id}.
    /// </summary>
    public async Task<bool> IsDebtOnlyAsync(Guid fileId, CancellationToken ct)
    {
        var links = await db.Set<Attachment>().IgnoreQueryFilters().AsNoTracking().Where(a => a.FileId == fileId)
            .Select(a => new { a.OwnerType, a.DeletedAt }).ToListAsync(ct);
        return links.Any(a => a.OwnerType is AttachmentOwnerType.Debt or AttachmentOwnerType.DebtPayment)
               && !links.Any(a => a.DeletedAt == null && a.OwnerType is not (AttachmentOwnerType.Debt or AttachmentOwnerType.DebtPayment));
    }

    public async Task<bool> CanAccessAsync(Guid me, StoredFile file, CancellationToken ct)
    {
        if (await IsDebtOnlyAsync(file.Id, ct))
            return file.UserId == me && (perms is null || await perms.HasAsync(me, Perm.CongNo, ct));
        if (file.UserId == me) return true;
        var fid = file.Id;
        var text = fid.ToString();
        var blocked = db.Set<Friendship>().Where(f => f.Status == FriendshipStatus.Blocked && (f.RequesterId == me || f.AddresseeId == me))
            .Select(f => f.RequesterId == me ? f.AddresseeId : f.RequesterId);

        // Tin nhắn ảnh còn hiệu lực (chưa thu hồi) trong phòng mình đang là thành viên
        var viaMessage = await (from m in db.Set<Message>()
                                join cm in db.Set<ConversationMember>() on m.ConversationId equals cm.ConversationId
                                where cm.MemberUserId == me && m.Type == MessageType.Image && m.RecalledAt == null && m.Content == text
                                select m.Id).AnyAsync(ct);
        if (viaMessage) return true;

        // Ảnh bài viết: mình xem được bài (tác giả / bạn bè theo quyền xem) và không chặn nhau
        var viaPost = await (from a in db.Set<Attachment>().IgnoreQueryFilters()
                             join p in db.Set<Post>() on a.OwnerId equals p.Id
                             where a.DeletedAt == null && a.OwnerType == AttachmentOwnerType.Post && a.FileId == fid
                                   && (p.AuthorId == me || (!blocked.Contains(p.AuthorId)
                                       && db.Set<Friendship>().Any(f => f.Status == FriendshipStatus.Accepted &&
                                           ((f.RequesterId == me && f.AddresseeId == p.AuthorId) || (f.AddresseeId == me && f.RequesterId == p.AuthorId)))
                                       && (p.Visibility == PostVisibility.Friends ||
                                           (p.Visibility == PostVisibility.Custom && db.Set<PostAudience>().Any(x => x.PostId == p.Id && x.ViewerUserId == me)))))
                             select a.Id).AnyAsync(ct);
        if (viaPost) return true;

        // Ảnh lịch trình / ảnh bìa lịch trình: chủ lịch hoặc người tham gia
        var events = db.Set<Event>().IgnoreQueryFilters().Where(e => e.DeletedAt == null &&
            (e.UserId == me || db.Set<EventParticipant>().Any(p => p.EventId == e.Id && p.ParticipantUserId == me)));
        if (await db.Set<EventPhoto>().AnyAsync(p => p.FileId == fid && events.Any(e => e.Id == p.EventId), ct)) return true;
        if (await events.AnyAsync(e => e.CoverFileId == fid, ct)) return true;

        // Ảnh đại diện người dùng (hiển thị công khai trong app) và ảnh nhóm chat mình tham gia
        if (await db.Set<User>().AnyAsync(u => u.AvatarFileId == fid && !blocked.Contains(u.Id), ct)) return true;
        return await db.Set<Conversation>().AnyAsync(c => c.AvatarFileId == fid &&
            db.Set<ConversationMember>().Any(m => m.ConversationId == c.Id && m.MemberUserId == me), ct);
    }

    /// <summary>Nhận diện ảnh theo chữ ký đầu file. null = không phải ảnh hỗ trợ.</summary>
    public static string? SniffImage(ReadOnlySpan<byte> b)
    {
        if (b.Length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return "image/jpeg";
        if (b.Length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 && b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A) return "image/png";
        if (b.Length >= 6 && b[0] == 'G' && b[1] == 'I' && b[2] == 'F' && b[3] == '8') return "image/gif";
        if (b.Length >= 12 && b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' && b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P') return "image/webp";
        if (b.Length >= 12 && b[4] == 'f' && b[5] == 't' && b[6] == 'y' && b[7] == 'p')
        {
            var brand = System.Text.Encoding.ASCII.GetString(b.Slice(8, 4));
            if (brand is "heic" or "heix" or "hevc" or "hevx" or "mif1" or "msf1" or "heim" or "heis") return "image/heic";
        }
        return null;
    }

    private static FileDto ToDto(StoredFile f) => new(f.Id, $"/files/{f.Id}", f.MimeType, f.Size);
}
