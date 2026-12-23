using System.Text.Json;

namespace LHT.Application.Features;

/// <param name="Cursor">Cursor đã commit (rowversion). App mới gửi lại ở lượt sau (?cursor=); app cũ bỏ qua, vẫn dùng ServerTime.</param>
/// <param name="Reset">true = đây là ảnh chụp đầy đủ do cursor không còn hợp lệ (VD CSDL được khôi phục từ bản sao lưu).</param>
public sealed record SyncPullResponse(Dictionary<string, List<JsonElement>> Changes, DateTimeOffset ServerTime, string? Cursor = null, bool Reset = false,
    bool HasMore = false);
