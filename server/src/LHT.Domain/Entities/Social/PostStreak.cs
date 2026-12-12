using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Kết quả tính chuỗi đăng bài của một người (bản tóm tắt để xem nhanh / quản trị). Nguồn sự thật là bảng Bài viết + Khôi phục chuỗi:
/// bản này luôn tính lại được từ nguồn (đăng / xoá / kiểm duyệt / khôi phục / tính lại toàn bộ đều ghi đè bằng kết quả tính mới).
/// </summary>
[Description("Chuỗi đăng bài (bản tóm tắt tính từ bài viết + khôi phục)")]
public class PostStreak : BaseEntity
{
    [Description("Người dùng")]
    public Guid UserId { get; set; }

    [Description("Số ngày đăng của chuỗi hiện tại")]
    public int CurrentDays { get; set; }

    [Description("Số ngày đăng của chuỗi dài nhất")]
    public int LongestDays { get; set; }

    [Description("Ngày đăng gần nhất (giờ Việt Nam)")]
    public DateOnly? LastPostDay { get; set; }

    [Description("Số ngày có bài hợp lệ (tổng)")]
    public int PostDays { get; set; }

    [Description("Thời điểm tính (UTC)")]
    public DateTimeOffset ComputedAt { get; set; }
}

/// <summary>Một lần dùng lượt khôi phục: nối chuỗi qua đúng một ngày bỏ lỡ. Một người chỉ khôi phục một ngày bỏ lỡ một lần.</summary>
[Description("Khôi phục chuỗi đăng bài")]
public class PostStreakRecovery : BaseEntity
{
    [Description("Người dùng")]
    public Guid UserId { get; set; }

    [Description("Ngày bỏ lỡ được nối (giờ Việt Nam)")]
    public DateOnly MissedDay { get; set; }

    [Description("Ngày bấm khôi phục (giờ Việt Nam)")]
    public DateOnly ClaimDay { get; set; }

    [Description("Tháng trừ lượt (yyyyMM, giờ Việt Nam)")]
    public int MonthKey { get; set; }

    [Description("Mã yêu cầu do app sinh (gửi lại cùng mã không trừ thêm lượt)")]
    public Guid RequestId { get; set; }
}

/// <summary>Nhật ký thao tác quản trị trên chuỗi (tính lại một người / tính lại toàn bộ): ai, lúc nào, lý do, trước / sau.</summary>
[Description("Nhật ký quản trị chuỗi đăng bài")]
public class PostStreakAudit : BaseEntity
{
    [Description("Người dùng bị tác động (NULL = thao tác toàn hệ thống)")]
    public Guid? UserId { get; set; }

    [Description("Người thực hiện")]
    public Guid ActorUserId { get; set; }

    [Description("Thao tác: recompute / backfill / backfill-dry-run")]
    public string Action { get; set; } = "";

    [Description("Lý do")]
    public string? Reason { get; set; }

    [Description("Kết quả trước (JSON)")]
    public string? BeforeJson { get; set; }

    [Description("Kết quả sau (JSON)")]
    public string? AfterJson { get; set; }
}

/// <summary>Một đợt tính lại chuỗi cho toàn bộ người dùng (theo lô, có điểm dừng để chạy tiếp).</summary>
[Description("Đợt tính lại chuỗi đăng bài")]
public class PostStreakBackfillRun : BaseEntity
{
    [Description("Chỉ chạy thử (không ghi kết quả)")]
    public bool DryRun { get; set; }

    [Description("Người khởi chạy")]
    public Guid StartedBy { get; set; }

    [Description("Điểm dừng: Id người dùng cuối đã xử lý")]
    public Guid? CursorUserId { get; set; }

    [Description("Số người đã xử lý")]
    public int Processed { get; set; }

    [Description("Số người có kết quả khác bản đang lưu")]
    public int Changed { get; set; }

    [Description("Hoàn tất lúc (UTC), NULL = chưa xong")]
    public DateTimeOffset? FinishedAt { get; set; }
}
