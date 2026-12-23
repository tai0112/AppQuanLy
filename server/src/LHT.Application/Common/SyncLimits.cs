using Microsoft.Extensions.Options;

namespace LHT.Application.Common;

/// <summary>
/// Trần đồng bộ / báo cáo (P1) — mục "SyncLimits" (đọc nóng, kiểm tra khi khởi động). Trần byte toàn lô nằm ở
/// RequestLimits:Policies:sync.push (8 MiB). App gửi lô 200 bản ghi; nhóm nghiệp vụ (chi từ hũ…) vài bản ghi.
/// </summary>
public sealed class SyncLimitOptions
{
    public const string Section = "SyncLimits";

    /// <summary>Số bản ghi tối đa / lượt đẩy — vượt → 422 TOO_MANY_ITEMS cho cả lô (app gửi lại theo lô nhỏ hơn).</summary>
    public int MaxChangesPerPush { get; set; } = 500;
    /// <summary>Byte JSON tối đa của MỘT bản ghi — vượt → riêng bản ghi đó bị từ chối "too_large", phần còn lại vẫn lưu.</summary>
    public int MaxRecordBytes { get; set; } = 256 * 1024;
    /// <summary>Số bản ghi tối đa / trang khi app xin kéo theo trang (?limit=). Không gửi limit (app cũ) → không chia trang như trước.</summary>
    public int PullPageMax { get; set; } = 5000;
    /// <summary>Thời gian tối đa của MỘT lệnh SQL khi kéo dữ liệu / báo cáo (giây). Quá → lỗi tạm thời, app thử lại từ đúng cursor.</summary>
    public int QueryTimeoutSeconds { get; set; } = 60;
}

public sealed class SyncLimitOptionsValidator : IValidateOptions<SyncLimitOptions>
{
    public ValidateOptionsResult Validate(string? name, SyncLimitOptions o)
    {
        var e = new List<string>();
        if (o.MaxChangesPerPush is < 200 or > 10_000) e.Add("SyncLimits:MaxChangesPerPush phải trong [200, 10000] (app gửi lô 200)");
        if (o.MaxRecordBytes is < 16 * 1024 or > 4 * 1024 * 1024) e.Add("SyncLimits:MaxRecordBytes phải trong [16 KiB, 4 MiB]");
        if (o.PullPageMax is < 100 or > 100_000) e.Add("SyncLimits:PullPageMax phải trong [100, 100000]");
        if (o.QueryTimeoutSeconds is < 5 or > 600) e.Add("SyncLimits:QueryTimeoutSeconds phải trong [5, 600]");
        return e.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(e);
    }
}
