namespace LHT.Domain.Enums;

// Lưu trong DB dưới dạng số nguyên (tinyint/int). Không đổi giá trị số đã có, chỉ thêm mới.

/// <summary>Loại tin nhắn. Location (Map V5): nội dung là câu dự phòng cố định cho app cũ, dữ liệu địa điểm ở bảng ChiaSeDiaDiem.</summary>
public enum MessageType : byte { Text = 1, Image = 2, System = 3, Location = 4 }
