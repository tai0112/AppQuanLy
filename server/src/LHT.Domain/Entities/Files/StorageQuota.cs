using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Số dư lưu trữ ảnh của một tài khoản (một dòng / người). Ghi bằng lệnh UPDATE có điều kiện (nguyên tử) — không cộng SUM rồi ghi rời.
/// StoredBytes = byte thực đã lưu (đã quyết toán); ReservedBytes = phần đang giữ chỗ cho upload chưa xong.
/// Hạn mức ngày (DayImages / DayBytes) gắn với DayKey = ngày Việt Nam (yyyyMMdd, UTC+7); sang ngày mới thì tính lại từ 0.
/// </summary>
[Description("Hạn mức lưu trữ ảnh theo tài khoản")]
public class StorageQuota : OwnedEntity
{
    [Description("Tổng byte ảnh đã lưu (đã quyết toán)")]
    public long StoredBytes { get; set; }

    [Description("Tổng byte đang giữ chỗ cho upload chưa hoàn tất")]
    public long ReservedBytes { get; set; }

    [Description("Số upload đang giữ chỗ")]
    public int ReservedCount { get; set; }

    [Description("Ngày Việt Nam của bộ đếm ngày (yyyyMMdd)")]
    public int DayKey { get; set; }

    [Description("Số ảnh mới đã nhận trong ngày Việt Nam DayKey")]
    public int DayImages { get; set; }

    [Description("Tổng byte đầu vào đã nhận trong ngày Việt Nam DayKey")]
    public long DayBytes { get; set; }

    [Description("Lần gần nhất tính lại StoredBytes từ bảng tệp (UTC)")]
    public DateTimeOffset? RecalculatedAt { get; set; }
}

/// <summary>
/// Giữ chỗ cho MỘT upload đang xử lý. Khoá chính = Id tệp (do app sinh) → hai lần gửi cùng Id đồng thời chỉ một lần giữ chỗ được.
/// Dòng bị xoá khi quyết toán (tệp đã công bố) hoặc khi hoàn giữ chỗ (lỗi / huỷ). Dòng còn lại quá hạn = tiến trình chết giữa chừng →
/// tác vụ bảo trì hoàn lại.
/// </summary>
[Description("Giữ chỗ hạn mức cho upload đang xử lý")]
public class UploadReservation : OwnedEntity
{
    [Description("Số byte đang giữ chỗ")]
    public long ReservedSize { get; set; }

    [Description("Ngày Việt Nam đã cộng vào bộ đếm ngày (yyyyMMdd)")]
    public int DayKey { get; set; }

    [Description("Giữ chỗ quá thời điểm này (UTC) mà chưa xong thì được hoàn lại")]
    public DateTimeOffset ExpiresAt { get; set; }
}
