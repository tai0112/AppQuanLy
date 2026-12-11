namespace LHT.Application.Abstractions;

/// <summary>Đánh thức worker gửi thông báo đẩy ngay khi có dòng mới trong hàng đợi (không phải chờ lượt quét định kỳ).</summary>
public interface IPushOutboxSignal
{
    void Notify();
}
