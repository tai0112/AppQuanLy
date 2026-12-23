using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Files;

/// <summary>
/// Danh mục DUY NHẤT các nơi tham chiếu tới một tệp (TepTin). Mọi tác vụ dọn tệp phải hỏi qua đây — thêm module mới có cột tệp thì
/// thêm vào đây (test kiểm kê trong FileReferenceTests đối chiếu với mọi thuộc tính *FileId của Domain).
///  - Đính kèm (giao dịch, bài viết, công nợ, thu / trả nợ, hoá đơn điện, hũ…), ảnh lịch trình
///  - Ảnh đại diện người dùng / nhóm chat, ảnh bìa lịch trình / kế hoạch / hũ, đếm ngày yêu (2 ảnh)
///  - Nhà trọ: ảnh công tơ (RentalReading), ảnh hoá đơn (RentalBill)
///  - Tin nhắn ảnh (Id tệp nằm trong nội dung, kể cả tin đã xoá mềm; so khớp không phân biệt hoa thường)
///  - Giữ chỗ upload đang chạy (UploadReservation)
/// </summary>
public static class FileReferences
{
    /// <summary>
    /// Còn tham chiếu HIỆU LỰC (bản ghi chưa xoá mềm) hoặc đang tải lên. Tin nhắn ảnh: mọi tin chưa thu hồi (thu hồi đã xoá nội dung).
    /// Thiếu bằng chứng an toàn → coi là đang dùng (hàm này chỉ trả false khi chắc chắn không còn chỗ nào dùng).
    /// </summary>
    public static async Task<bool> IsReferencedAsync(IAppDbContext db, Guid fid, CancellationToken ct)
    {
        var text = fid.ToString();
        var upper = text.ToUpperInvariant();
        return await db.Set<Attachment>().IgnoreQueryFilters().AnyAsync(a => a.FileId == fid && a.DeletedAt == null, ct)
            || await db.Set<EventPhoto>().IgnoreQueryFilters().AnyAsync(p => p.FileId == fid && p.DeletedAt == null, ct)
            || await db.Set<User>().IgnoreQueryFilters().AnyAsync(u => u.AvatarFileId == fid && u.DeletedAt == null, ct)
            || await db.Set<Conversation>().IgnoreQueryFilters().AnyAsync(c => c.AvatarFileId == fid && c.DeletedAt == null, ct)
            || await db.Set<Event>().IgnoreQueryFilters().AnyAsync(e => e.CoverFileId == fid && e.DeletedAt == null, ct)
            || await db.Set<SavingsJar>().IgnoreQueryFilters().AnyAsync(j => j.CoverFileId == fid && j.DeletedAt == null, ct)
            || await db.Set<Plan>().IgnoreQueryFilters().AnyAsync(p => p.CoverFileId == fid && p.DeletedAt == null, ct)
            || await db.Set<LoveCounter>().IgnoreQueryFilters().AnyAsync(l => (l.MyPhotoFileId == fid || l.PartnerPhotoFileId == fid) && l.DeletedAt == null, ct)
            || await db.Set<RentalReading>().IgnoreQueryFilters().AnyAsync(r => r.FileId == fid && r.DeletedAt == null, ct)
            || await db.Set<RentalBill>().IgnoreQueryFilters().AnyAsync(b => b.FileId == fid && b.DeletedAt == null, ct)
            || await db.Set<Message>().IgnoreQueryFilters().AnyAsync(m => m.Type == MessageType.Image && m.RecalledAt == null && (m.Content == text || m.Content == upper), ct)
            || await db.Set<UploadReservation>().IgnoreQueryFilters().AnyAsync(r => r.Id == fid, ct);
    }

    /// <summary>Còn dấu xoá mềm trỏ khoá ngoại tới tệp (đính kèm / ảnh lịch trình) → chỉ được xoá mềm dòng tệp, không xoá cứng.</summary>
    public static async Task<bool> HasTombstonesAsync(IAppDbContext db, Guid fid, CancellationToken ct)
        => await db.Set<Attachment>().IgnoreQueryFilters().AnyAsync(a => a.FileId == fid, ct)
           || await db.Set<EventPhoto>().IgnoreQueryFilters().AnyAsync(p => p.FileId == fid, ct);
}
