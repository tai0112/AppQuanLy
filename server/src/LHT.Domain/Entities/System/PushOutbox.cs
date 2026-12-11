using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Hàng đợi thông báo đẩy (SQL Outbox): ghi CÙNG giao dịch với tin nhắn, mỗi người nhận một dòng.
/// Worker nhận việc bằng "thuê" có hạn (<see cref="ClaimToken"/> + <see cref="ClaimedUntil"/>) nên chạy nhiều máy chủ vẫn an toàn;
/// worker chết giữa chừng → hết hạn thuê, lượt sau nhận lại (giao ít nhất một lần, có thể trùng — xem docs).
/// </summary>
[Description("Hàng đợi thông báo đẩy tin nhắn (ghi cùng giao dịch với tin nhắn, worker gửi FCM/APNs)")]
public class PushOutbox : BaseEntity
{
    [Description("Tin nhắn cần báo")]
    public Guid MessageId { get; set; }

    [Description("Người nhận thông báo")]
    public Guid RecipientUserId { get; set; }

    [Description("Số lần đã nhận việc gửi")]
    public int Attempts { get; set; }

    [Description("Thời điểm sớm nhất được gửi / thử lại (UTC)")]
    public DateTimeOffset NextAttemptAt { get; set; }

    [Description("Mã lượt worker đang giữ việc, NULL = chưa ai nhận")]
    public Guid? ClaimToken { get; set; }

    [Description("Hạn giữ việc (UTC): quá hạn mà chưa xong thì worker khác được nhận lại")]
    public DateTimeOffset? ClaimedUntil { get; set; }

    [Description("Thời điểm hoàn tất (đã gửi hoặc bỏ qua theo cài đặt người nhận), NULL = chưa xong")]
    public DateTimeOffset? SentAt { get; set; }

    [Description("Thời điểm bỏ cuộc sau quá số lần thử, NULL = chưa")]
    public DateTimeOffset? GaveUpAt { get; set; }

    [Description("Lỗi gần nhất hoặc lý do bỏ qua")]
    public string? LastError { get; set; }
}
