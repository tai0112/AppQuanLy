using LHT.Domain.Enums;

namespace LHT.Application.Features;

/// <summary>
/// Cấu hình chia sẻ vị trí trực tiếp (mục "LiveShare", đọc nóng). <see cref="Enabled"/> = false là công tắc tắt từ xa: không bắt đầu được
/// phiên mới, mọi cập nhật bị từ chối (410) và job dọn dẹp dừng các phiên đang chạy. <see cref="BackgroundAllowed"/> = false → app ẩn
/// lựa chọn "Tiếp tục cập nhật khi thoát app" và máy chủ ghi nhận mọi phiên là foreground.
/// </summary>
public sealed class LiveShareOptions
{
    public const string Section = "LiveShare";

    public bool Enabled { get; set; } = true;
    public bool BackgroundAllowed { get; set; } = true;

    /// <summary>Các thời hạn được chọn (phút). Mặc định 15 phút / 1 giờ / 8 giờ theo plan §7.</summary>
    public int[] DurationsMinutes { get; set; } = [15, 60, 480];

    /// <summary>Khoảng tối thiểu app nên chờ giữa hai lần gửi (giây) — gợi ý cho app; máy chủ còn có giới hạn tần suất riêng.</summary>
    public int MinIntervalSeconds { get; set; } = 15;

    /// <summary>Điểm đo cũ hơn mức này (theo tuổi app báo) bị bỏ — không phát lại hàng đợi toạ độ cũ.</summary>
    public int StaleAfterSeconds { get; set; } = 120;

    /// <summary>Người nhận coi là "Tạm dừng" khi không có điểm mới quá lâu (app hiện "Cập nhật lần cuối …").</summary>
    public int PausedAfterSeconds { get; set; } = 300;

    /// <summary>Tối đa bạn bè được chọn trong một phiên.</summary>
    public int MaxRecipients { get; set; } = 50;

    /// <summary>Giữ dòng phiên đã dừng (không còn toạ độ) bao lâu trước khi xoá hẳn.</summary>
    public int RetainEndedDays { get; set; } = 7;

    /// <summary>Chu kỳ job hết hạn / dọn dẹp (giây).</summary>
    public int SweepSeconds { get; set; } = 30;

    public IReadOnlyList<int> EffectiveDurations => DurationsMinutes is { Length: > 0 } d ? d.Where(x => x is > 0 and <= 24 * 60).Distinct().Order().ToArray() : [15, 60, 480];
}

/// <summary>Cấu hình app cần trước khi mở bảng bắt đầu chia sẻ.</summary>
public sealed record LiveShareConfigDto(bool Enabled, bool BackgroundAllowed, IReadOnlyList<int> DurationsMinutes, int MinIntervalSeconds, int StaleAfterSeconds, int PausedAfterSeconds);

/// <param name="Id">Mã do app sinh (gửi lại cùng Id khi phiên còn chạy → trả về phiên đó, không tạo trùng).</param>
/// <param name="ConversationId">Chia sẻ với cả phòng chat (thành viên hiện tại, trừ người có chặn).</param>
/// <param name="RecipientIds">Hoặc: chia sẻ với các bạn bè chọn riêng (vẫn kiểm còn là bạn / không chặn ở mọi lần đọc, mọi lần phát).</param>
/// <param name="Background">Người dùng cho phép tiếp tục cập nhật khi thoát app (chỉ ghi nhận khi máy chủ cho phép).</param>
public sealed record StartLiveShareRequest(
    Guid Id, Guid? ConversationId = null, List<Guid>? RecipientIds = null, PlacePrecision Precision = PlacePrecision.Exact, int DurationMinutes = 0, bool Background = false);

/// <param name="Seq">Số thứ tự tăng dần do app đánh trong phiên — gói có Seq ≤ gói đã nhận bị bỏ (sai thứ tự / gửi lại).</param>
/// <param name="AgeMs">Tuổi của điểm đo so với đồng hồ app lúc gửi (ms) — máy chủ tính thời điểm theo đồng hồ của mình (không lệ thuộc giờ máy).</param>
public sealed record LiveSharePointRequest(long Seq, double? Latitude, double? Longitude, double? AccuracyMeters = null, long AgeMs = 0);

public sealed record LiveSharePauseRequest(LiveSharePauseReason Reason);

/// <summary>Kết quả gửi điểm. Accepted = false: gói bị bỏ (Reason "stale" / "out_of_order") — app KHÔNG gửi lại gói đó.</summary>
public sealed record LiveSharePointResult(bool Accepted, string? Reason, DateTimeOffset ExpiresAt, DateTimeOffset? PointAt, DateTimeOffset ServerNow);

/// <summary>
/// Phiên chia sẻ như một người xem được thấy. Toạ độ chỉ là điểm MỚI NHẤT (đã làm tròn theo mức chính xác), null khi chưa có điểm.
/// <see cref="RecipientIds"/> chỉ có ở bản của người chia sẻ. <see cref="ServerNow"/> để app tính thời gian còn lại không lệ thuộc giờ máy.
/// </summary>
public sealed record LiveShareDto(
    Guid Id, UserSummary Owner, LiveShareTarget Target, Guid? ConversationId, PlacePrecision Precision, int DurationMinutes, bool Background,
    DateTimeOffset StartedAt, DateTimeOffset ExpiresAt, double? Latitude, double? Longitude, double? AccuracyMeters, DateTimeOffset? PointAt,
    DateTimeOffset? PausedAt, LiveSharePauseReason? PauseReason, DateTimeOffset ServerNow, IReadOnlyList<Guid>? RecipientIds = null);
