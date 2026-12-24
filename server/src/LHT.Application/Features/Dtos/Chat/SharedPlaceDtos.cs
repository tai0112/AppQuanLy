using LHT.Domain.Enums;

namespace LHT.Application.Features;

/// <summary>
/// Địa điểm chia sẻ (Map V5) như một người xem cụ thể được thấy. Chỉ gồm dữ liệu người gửi tự chọn (tên, địa chỉ tự nhập, toạ độ đã làm
/// tròn theo mức chính xác) — không có số tiền, giao dịch, ảnh, nơi quen hay khoá nào khác. Các trường "My…" / <see cref="CanManage"/>
/// tính riêng cho người xem. Phiếu bầu ẩn danh (chỉ số phiếu); danh sách trả lời điểm hẹn bỏ người có chặn với người xem.
/// </summary>
public sealed record SharedPlaceDto(
    Guid Id, SharedPlaceKind Kind, Guid OwnerId, Guid? ConversationId, Guid? PostId, Guid? MessageId,
    string Name, string? Address, double? Latitude, double? Longitude, PlacePrecision Precision, string? Note,
    DateTimeOffset? MeetAt, DateTimeOffset? ClosedAt, DateTimeOffset CreatedAt, DateTimeOffset UpdatedAt,
    bool CanManage = false,
    IReadOnlyList<SharedPlaceOptionDto>? Options = null, Guid? MyVoteOptionId = null, int TotalVotes = 0,
    IReadOnlyList<SharedPlaceRsvpDto>? Rsvps = null, RsvpStatus? MyRsvp = null);

public sealed record SharedPlaceOptionDto(Guid Id, string Name, string? Address, double? Latitude, double? Longitude, PlacePrecision Precision, int Votes);

public sealed record SharedPlaceRsvpDto(Guid UserId, RsvpStatus Status);

/// <summary>Một địa điểm (ghim, điểm hẹn, địa điểm chung, check-in, lựa chọn bình chọn) — người gửi tự chọn và tự đặt mức chính xác.</summary>
public sealed record PlaceInput(string? Name, string? Address = null, double? Latitude = null, double? Longitude = null, PlacePrecision Precision = PlacePrecision.Exact);

/// <param name="Id">Mã do app sinh (idempotent: gửi lại cùng Id trả về bản đã tạo, không tạo trùng / không phát lại sự kiện).</param>
/// <param name="Name">Tên địa điểm (ghim / địa điểm chung / check-in) hoặc tiêu đề (điểm hẹn / bình chọn).</param>
/// <param name="Options">Chỉ cho bình chọn: 2–10 địa điểm.</param>
public sealed record SharePlaceRequest(
    Guid Id, string? Name, string? Address = null, double? Latitude = null, double? Longitude = null,
    PlacePrecision Precision = PlacePrecision.Exact, string? Note = null, DateTimeOffset? MeetAt = null,
    List<PlaceInput>? Options = null, DateTimeOffset? ClientSentAt = null);

/// <summary>Sửa điểm hẹn (người tạo hoặc trưởng nhóm / quản trị viên). Trường null = giữ nguyên; ClearCoordinates bỏ toạ độ.</summary>
public sealed record UpdateMeetingRequest(
    string? Name = null, string? Address = null, double? Latitude = null, double? Longitude = null, PlacePrecision? Precision = null,
    string? Note = null, DateTimeOffset? MeetAt = null, bool ClearCoordinates = false);

/// <summary>Trả lời điểm hẹn; Status = null để bỏ trả lời.</summary>
public sealed record RsvpRequest(RsvpStatus? Status);

/// <summary>Bầu / đổi phiếu; OptionId = null để rút phiếu.</summary>
public sealed record CastVoteRequest(Guid? OptionId);

/// <summary>
/// Một điểm trên "Bản đồ bạn bè": CHỈ từ kho địa điểm chia sẻ (bạn bè chủ động gửi vào phòng mình đang ở, hoặc check-in trên bài mình
/// đang được xem). Không bao giờ có dữ liệu suy ra từ giao dịch, nơi quen, chuyến đi hay vùng.
/// </summary>
public sealed record FriendMapItemDto(
    Guid Id, SharedPlaceKind Kind, UserSummary Owner, string Name, string? Address, double Latitude, double Longitude,
    PlacePrecision Precision, DateTimeOffset? MeetAt, DateTimeOffset CreatedAt, Guid? ConversationId, Guid? PostId);
