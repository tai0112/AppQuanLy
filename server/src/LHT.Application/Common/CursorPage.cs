namespace LHT.Application.Common;

/// <summary>
/// Kết quả phân trang theo con trỏ (feed, chat).
/// <para>NextCursor: định dạng cũ (feed / chat: thời điểm ISO-8601 dùng cho tham số <c>before</c>) — giữ nguyên cho app đã phát hành.</para>
/// <para>NextKey: con trỏ ổn định "ticksUtc_idN" (<see cref="TimeIdCursor"/>) cho tham số <c>cursor</c>; null khi hết trang hoặc API không hỗ trợ.</para>
/// </summary>
public sealed record CursorPage<T>(IReadOnlyList<T> Items, string? NextCursor, string? NextKey = null);
