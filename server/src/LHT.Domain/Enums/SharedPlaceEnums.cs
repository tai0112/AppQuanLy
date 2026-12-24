namespace LHT.Domain.Enums;

// Lưu trong DB dưới dạng số nguyên (tinyint). Không đổi giá trị số đã có, chỉ thêm mới.

/// <summary>Loại địa điểm chia sẻ (Map V5). Không có loại nào lấy từ lịch sử tài chính.</summary>
public enum SharedPlaceKind : byte { Pin = 1, Meeting = 2, Vote = 3, CheckIn = 4, GroupPlace = 5 }

/// <summary>Mức chính xác người gửi chọn: chính xác (~1 m) hoặc gần đúng (làm tròn ~1 km, máy chủ tự làm tròn lại).</summary>
public enum PlacePrecision : byte { Exact = 1, Approximate = 2 }

/// <summary>Trả lời điểm hẹn.</summary>
public enum RsvpStatus : byte { Going = 1, NotGoing = 2, Maybe = 3 }
