namespace LHT.Domain.Enums;

// Lưu trong DB dưới dạng số nguyên (tinyint). Không đổi giá trị số đã có, chỉ thêm mới.

/// <summary>Người nhận của phiên chia sẻ vị trí trực tiếp (Map V6): cả phòng chat, hoặc danh sách bạn bè chọn riêng.</summary>
public enum LiveShareTarget : byte { Conversation = 1, Friends = 2 }

/// <summary>Lý do phiên kết thúc.</summary>
public enum LiveShareStopReason : byte
{
    /// <summary>Người chia sẻ bấm Dừng (kể cả yêu cầu dừng gửi lại sau khi có mạng).</summary>
    Stopped = 1,
    /// <summary>Hết hạn (máy chủ, theo UTC).</summary>
    Expired = 2,
    /// <summary>Bắt đầu phiên mới thay phiên cũ.</summary>
    Replaced = 3,
    /// <summary>Người chia sẻ rời / bị xoá khỏi phòng, hoặc phòng bị giải tán.</summary>
    LeftConversation = 4,
    /// <summary>Đăng xuất.</summary>
    Logout = 5,
    /// <summary>Xoá tài khoản.</summary>
    AccountDeleted = 6,
    /// <summary>Máy chủ tắt tính năng (LiveShare:Enabled = false).</summary>
    Disabled = 7,
}

/// <summary>Lý do tạm dừng do app báo (không có điểm mới cho tới khi có lại tín hiệu / mở lại app).</summary>
public enum LiveSharePauseReason : byte { AppInBackground = 1, GpsOff = 2, PermissionDenied = 3, NoSignal = 4 }
