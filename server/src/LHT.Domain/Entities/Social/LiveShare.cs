using System.ComponentModel;
using LHT.Domain.Common;
using LHT.Domain.Enums;

namespace LHT.Domain.Entities;

/// <summary>
/// Phiên chia sẻ vị trí trực tiếp có thời hạn (Map V6). Người dùng chủ động bật, chọn người nhận / độ chính xác / thời hạn.
/// CHỈ giữ điểm MỚI NHẤT trên chính dòng này (ghi đè) — không có bảng lịch sử, không dựng đường đi. Dừng / hết hạn → xoá toạ độ.
/// Hạn cuối <see cref="ExpiresAt"/> (UTC) do máy chủ đặt và kiểm ở MỌI lối đọc / ghi (không phụ thuộc job dọn dẹp).
/// </summary>
[Description("Phiên chia sẻ vị trí trực tiếp có thời hạn (chỉ giữ điểm mới nhất, không lưu đường đi)")]
public class LiveShare : OwnedEntity
{
    [Description("Người nhận: 1=cả phòng chat, 2=bạn bè chọn riêng")]
    public LiveShareTarget Target { get; set; }

    [Description("Phòng chat nhận (khi người nhận là phòng)")]
    public Guid? ConversationId { get; set; }

    [Description("Mức chính xác: 1=chính xác, 2=gần đúng (~1 km)")]
    public PlacePrecision Precision { get; set; } = PlacePrecision.Exact;

    [Description("Thời hạn đã chọn (phút)")]
    public int DurationMinutes { get; set; }

    [Description("Người dùng cho phép tiếp tục cập nhật khi thoát app")]
    public bool Background { get; set; }

    [Description("Hạn cuối (UTC) — sau thời điểm này mọi cập nhật bị từ chối")]
    public DateTimeOffset ExpiresAt { get; set; }

    [Description("Thời điểm dừng (UTC), NULL = còn chạy tới hạn")]
    public DateTimeOffset? StoppedAt { get; set; }

    [Description("Lý do dừng: 1=bấm dừng, 2=hết hạn, 3=thay phiên mới, 4=rời phòng, 5=đăng xuất, 6=xoá tài khoản, 7=máy chủ tắt")]
    public LiveShareStopReason? StopReason { get; set; }

    [Description("Vĩ độ điểm mới nhất (đã làm tròn theo mức chính xác); xoá khi dừng")]
    public double? Latitude { get; set; }

    [Description("Kinh độ điểm mới nhất (đã làm tròn theo mức chính xác); xoá khi dừng")]
    public double? Longitude { get; set; }

    [Description("Sai số của điểm mới nhất (mét)")]
    public double? AccuracyMeters { get; set; }

    [Description("Thời điểm đo điểm mới nhất (UTC, theo đồng hồ máy chủ)")]
    public DateTimeOffset? PointAt { get; set; }

    [Description("Số thứ tự điểm mới nhất do app đánh (bỏ gói cũ / sai thứ tự)")]
    public long PointSeq { get; set; }

    [Description("Thời điểm app báo tạm dừng (UTC), NULL = đang cập nhật")]
    public DateTimeOffset? PausedAt { get; set; }

    [Description("Lý do tạm dừng: 1=thoát app, 2=tắt GPS, 3=bị từ chối quyền, 4=mất tín hiệu")]
    public LiveSharePauseReason? PauseReason { get; set; }
}

/// <summary>Bạn bè được chọn làm người nhận (chỉ khi <see cref="LiveShare.Target"/> = bạn bè). Quyền vẫn kiểm lại mỗi lần (còn là bạn, không chặn).</summary>
[Description("Người nhận của phiên chia sẻ vị trí trực tiếp (khi chọn bạn bè)")]
public class LiveShareRecipient : BaseEntity
{
    [Description("Phiên chia sẻ (ChiaSeViTri)")]
    public Guid LiveShareId { get; set; }

    [Description("Người nhận")]
    public Guid RecipientUserId { get; set; }
}
