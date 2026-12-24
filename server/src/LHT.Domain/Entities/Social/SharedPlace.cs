using System.ComponentModel;
using LHT.Domain.Common;
using LHT.Domain.Enums;

namespace LHT.Domain.Entities;

/// <summary>
/// Địa điểm do người dùng CHỦ ĐỘNG chia sẻ (Map V5): ghim tĩnh / điểm hẹn / bình chọn trong phòng chat, check-in gắn bài viết,
/// địa điểm chung của nhóm. Kho riêng — không liên kết giao dịch, nơi quen, chuyến đi hay ảnh; không bao giờ tự sinh từ lịch sử tài chính.
/// Đúng một trong <see cref="ConversationId"/> / <see cref="PostId"/> có giá trị. Xoá / thu hồi = xoá mềm (người nhận mất ngay).
/// </summary>
[Description("Địa điểm chia sẻ (ghim, điểm hẹn, bình chọn, check-in, địa điểm chung)")]
public class SharedPlace : OwnedEntity
{
    [Description("Loại: 1=ghim, 2=điểm hẹn, 3=bình chọn, 4=check-in bài viết, 5=địa điểm chung của nhóm")]
    public SharedPlaceKind Kind { get; set; }

    [Description("Phòng chat (ghim / điểm hẹn / bình chọn / địa điểm chung)")]
    public Guid? ConversationId { get; set; }

    [Description("Bài viết (check-in)")]
    public Guid? PostId { get; set; }

    [Description("Tin nhắn mang địa điểm (ghim / điểm hẹn / bình chọn)")]
    public Guid? MessageId { get; set; }

    [Description("Tên địa điểm / tiêu đề điểm hẹn, bình chọn")]
    public string Name { get; set; } = null!;

    [Description("Địa chỉ do người gửi nhập (tuỳ chọn)")]
    public string? Address { get; set; }

    [Description("Vĩ độ (đã làm tròn theo mức chính xác)")]
    public double? Latitude { get; set; }

    [Description("Kinh độ (đã làm tròn theo mức chính xác)")]
    public double? Longitude { get; set; }

    [Description("Mức chính xác: 1=chính xác, 2=gần đúng (~1 km)")]
    public PlacePrecision Precision { get; set; } = PlacePrecision.Exact;

    [Description("Ghi chú")]
    public string? Note { get; set; }

    [Description("Thời gian hẹn (UTC)")]
    public DateTimeOffset? MeetAt { get; set; }

    [Description("Thời điểm đóng bình chọn (NULL = đang mở)")]
    public DateTimeOffset? ClosedAt { get; set; }
}

/// <summary>Một lựa chọn (một địa điểm) trong bình chọn.</summary>
[Description("Lựa chọn của bình chọn địa điểm")]
public class SharedPlaceOption : BaseEntity
{
    [Description("Bình chọn (ChiaSeDiaDiem)")]
    public Guid SharedPlaceId { get; set; }

    [Description("Người đề xuất")]
    public Guid ProposedByUserId { get; set; }

    [Description("Tên địa điểm")]
    public string Name { get; set; } = null!;

    [Description("Địa chỉ (tuỳ chọn)")]
    public string? Address { get; set; }

    [Description("Vĩ độ (đã làm tròn)")]
    public double? Latitude { get; set; }

    [Description("Kinh độ (đã làm tròn)")]
    public double? Longitude { get; set; }

    [Description("Mức chính xác: 1=chính xác, 2=gần đúng")]
    public PlacePrecision Precision { get; set; } = PlacePrecision.Exact;

    [Description("Thứ tự hiển thị")]
    public int SortOrder { get; set; }
}

/// <summary>Phiếu bầu: mỗi thành viên một phiếu / bình chọn, đổi được khi chưa đóng.</summary>
[Description("Phiếu bình chọn địa điểm")]
public class SharedPlaceVote : BaseEntity
{
    [Description("Bình chọn (ChiaSeDiaDiem)")]
    public Guid SharedPlaceId { get; set; }

    [Description("Lựa chọn đã bầu")]
    public Guid OptionId { get; set; }

    [Description("Người bầu")]
    public Guid VoterUserId { get; set; }
}

/// <summary>Trả lời điểm hẹn của một thành viên phòng.</summary>
[Description("Trả lời điểm hẹn")]
public class SharedPlaceRsvp : BaseEntity
{
    [Description("Điểm hẹn (ChiaSeDiaDiem)")]
    public Guid SharedPlaceId { get; set; }

    [Description("Người trả lời")]
    public Guid ResponderUserId { get; set; }

    [Description("Trả lời: 1=đi, 2=không đi, 3=chưa chắc")]
    public RsvpStatus Status { get; set; }
}
