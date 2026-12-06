using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>"Xoá phía tôi": tin chỉ bị ẩn với đúng người thao tác (mọi thiết bị của họ), người khác vẫn thấy.</summary>
[Description("Tin nhắn đã ẩn phía một người (xoá phía tôi)")]
public class MessageHide : BaseEntity
{
    [Description("Tin nhắn bị ẩn")]
    public Guid MessageId { get; set; }

    [Description("Người đã ẩn tin")]
    public Guid UserId { get; set; }
}
