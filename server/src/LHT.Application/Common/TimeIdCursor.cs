using System.Globalization;

namespace LHT.Application.Common;

/// <summary>
/// Con trỏ phân trang ổn định "ticksUtc_idN" cho danh sách sắp xếp thời điểm giảm dần rồi Id giảm dần (thứ tự uniqueidentifier của SQL Server).
/// Trang sau: thời điểm nhỏ hơn, hoặc cùng thời điểm và Id đứng sau — so sánh Id bằng Guid.CompareTo trong truy vấn (EF dịch sang SQL Server),
/// không so chuỗi. Con trỏ sai định dạng → bỏ qua (như danh sách cảm xúc).
/// </summary>
public static class TimeIdCursor
{
    public static string Encode(DateTimeOffset at, Guid id) => $"{at.UtcTicks.ToString(CultureInfo.InvariantCulture)}_{id:N}";

    public static bool TryParse(string? cursor, out DateTimeOffset at, out Guid id)
    {
        at = default;
        id = default;
        if (string.IsNullOrEmpty(cursor)) return false;
        var parts = cursor.Split('_');
        if (parts.Length != 2 || !long.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out var ticks) || !Guid.TryParse(parts[1], out id)) return false;
        if (ticks < DateTimeOffset.MinValue.UtcTicks || ticks > DateTimeOffset.MaxValue.UtcTicks) return false;
        at = new DateTimeOffset(ticks, TimeSpan.Zero);
        return true;
    }
}
