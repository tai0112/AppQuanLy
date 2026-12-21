namespace LHT.Application.Features.Finance;

// Hợp đồng API tài chính cho web (cá nhân /api/v1/me/... và quản trị /api/v1/admin/data/users/{userId}/...).
// Số tiền trả về dạng CHUỖI thập phân (vd "120000", "12.5"): decimal(19,4) có thể vượt độ chính xác số JavaScript.

/// <summary>Cờ tính năng web (mục "WebData" trong appsettings, đọc nóng).</summary>
public sealed class WebDataOptions
{
    /// <summary>Người dùng tự thêm / sửa / xoá mềm giao dịch đơn giản trên web.</summary>
    public bool PersonalWriteEnabled { get; set; } = true;

    /// <summary>Quản trị viên sửa giao dịch của người dùng. MẶC ĐỊNH TẮT — chỉ bật khi app di động đã xử lý revision_conflict.</summary>
    public bool AdminWriteEnabled { get; set; }

    /// <summary>Thời hạn phiên truy cập dữ liệu của quản trị viên (phút, 5..240).</summary>
    public int AccessMinutes { get; set; } = 30;

    /// <summary>Số dòng tối đa mỗi trang danh sách giao dịch (10..200).</summary>
    public int MaxPageSize { get; set; } = 100;

    public int EffectiveAccessMinutes => Math.Clamp(AccessMinutes, 5, 240);
    public int EffectiveMaxPageSize => Math.Clamp(MaxPageSize, 10, 200);
}

public sealed record FinanceSettingsDto(string BaseCurrency, int MonthStartDay);

public sealed record CurrencyDto(string Code, string Name, string Symbol, int Decimals, bool SymbolBefore);

public sealed record AccountLookupDto(Guid Id, string Name, int Type, string CurrencyCode, string? Icon, string? Color, bool IsArchived, bool IncludeInTotal, int SortOrder);

public sealed record CategoryLookupDto(Guid Id, string Name, int Type, Guid? ParentId, string? Icon, string? Color, int SortOrder);

/// <summary>Dữ liệu tối thiểu cho form + bộ lọc (không gồm số dư).</summary>
public sealed record FinanceLookupsDto(FinanceSettingsDto Settings, List<AccountLookupDto> Accounts, List<CategoryLookupDto> Categories, List<CurrencyDto> Currencies);

public sealed record AccountBalanceDto(Guid Id, string Name, int Type, string CurrencyCode, string? Icon, string? Color, string OpeningBalance, string Balance,
    string? BalanceInBase, bool IncludeInTotal, bool IsArchived, int SortOrder);

/// <summary>
/// Một lát cơ cấu chi theo danh mục gốc. Kind: "category" (CategoryId = danh mục gốc), "uncategorized" (chưa / mất danh mục),
/// "other" (gộp các nhóm ngoài top — lọc danh sách bằng categoryGroup=other cùng khoảng thời gian). Tổng các lát = tổng chi kỳ.
/// </summary>
public sealed record CategoryTotalDto(Guid? CategoryId, string Name, string? Color, string Amount, string Kind = "category", int Count = 0);

/// <summary>Thống kê từng danh mục gốc trong kỳ (cả thu và chi) cho màn Danh mục.</summary>
public sealed record CategoryStatDto(Guid CategoryId, int Type, string Amount, int Count);

/// <summary>Thu / chi / chênh lệch của một kỳ (kể cả kỳ không phát sinh).</summary>
public sealed record TrendPointDto(string Key, DateTimeOffset From, DateTimeOffset ToExclusive, string Income, string Expense, string Net, int Count);

/// <summary>Xu hướng nhiều kỳ liền nhau, kỳ cuối = <c>End</c> (khoá "YYYY-MM" theo ngày bắt đầu kỳ của chủ dữ liệu).</summary>
public sealed record FinanceTrendsDto(string BaseCurrency, int MonthStartDay, List<TrendPointDto> Points, List<string> MissingRateCurrencies, DateTimeOffset ComputedAt);

/// <summary>Ảnh đính kèm giao dịch (metadata). Không có đường dẫn ổ đĩa / id tệp; tải nội dung qua .../images/{id}.</summary>
public sealed record TransactionImageDto(Guid Id, string MimeType, long Size, int SortOrder, string? Caption, bool Available);

/// <summary>
/// Một đoạn 7 ngày của kỳ (đoạn cuối có thể ngắn hơn), tính từ mốc đầu kỳ theo giờ địa phương. FirstDay / LastDay: ngày địa phương (gồm cả hai đầu)
/// để ghi nhãn và mở danh sách; From / ToExclusive: khoảng thời điểm thật [From, ToExclusive).
/// </summary>
public sealed record WeekBucketDto(DateOnly FirstDay, DateOnly LastDay, DateTimeOffset From, DateTimeOffset ToExclusive, string Income, string Expense, int Count);

/// <summary>Thu / chi trong kỳ của một nguồn tiền (chuyển khoản nội bộ không tính). Nguồn đã lưu trữ / đã xoá chỉ có mặt khi có phát sinh.</summary>
public sealed record AccountFlowDto(Guid AccountId, string Name, int Type, string? Icon, string? Color, bool IsArchived, bool IncludeInTotal, string Income, string Expense, int Count);

/// <summary>Phân tích một kỳ [From, ToExclusive): theo tuần và theo nguồn tiền. Tổng Income / Expense khớp finance/summary cùng khoảng.</summary>
public sealed record FinanceBreakdownDto(
    DateTimeOffset From,
    DateTimeOffset ToExclusive,
    string BaseCurrency,
    string Income,
    string Expense,
    string Net,
    int Count,
    List<WeekBucketDto> Weeks,
    List<AccountFlowDto> Accounts,
    List<string> MissingRateCurrencies,
    DateTimeOffset ComputedAt,
    int IncomeCount = 0,
    int ExpenseCount = 0);

public sealed record FinanceSummaryDto(
    DateTimeOffset From,
    DateTimeOffset ToExclusive,
    string BaseCurrency,
    string Income,
    string Expense,
    string Net,
    int TransactionCount,
    string? TotalBalance,
    List<AccountBalanceDto>? Accounts,
    List<CategoryTotalDto> TopExpenseCategories,
    List<string> MissingRateCurrencies,
    DateTimeOffset ComputedAt,
    List<CategoryStatDto>? CategoryStats = null);

public sealed record TransactionDto(
    Guid Id,
    int Type,
    string Amount,
    string CurrencyCode,
    Guid AccountId,
    string? AccountName,
    Guid? ToAccountId,
    string? ToAccountName,
    string? ToAmount,
    Guid? CategoryId,
    string? CategoryName,
    DateTimeOffset OccurredAt,
    string? Note,
    string Version,
    int Revision,
    bool Editable,
    string? LockedReason,
    DateTimeOffset CreatedAt,
    DateTimeOffset UpdatedAt,
    int? ImageCount = null);

/// <summary>
/// Một trang danh sách + tổng trên TOÀN BỘ kết quả lọc. Income / Expense: khoản thiếu tỷ giá cộng theo số gốc (như app — giữ tương thích).
/// MissingRateCount: số khoản thu / chi thiếu tỷ giá; IncomeConverted / ExpenseConverted: tổng CHỈ gồm khoản quy đổi được (cùng quy tắc định mức:
/// khớp "Đã chi" của thẻ ngân sách); MissingRateIds: khoản thiếu tỷ giá trên trang này (để gắn nhãn).
/// </summary>
public sealed record TransactionPageDto(
    List<TransactionDto> Items,
    int TotalCount,
    int Page,
    int PageSize,
    string Income,
    string Expense,
    string BaseCurrency,
    List<string> MissingRateCurrencies,
    string Net = "0",
    int MissingRateCount = 0,
    string? IncomeConverted = null,
    string? ExpenseConverted = null,
    List<Guid>? MissingRateIds = null);

/// <summary>Bộ lọc danh sách giao dịch. Thời điểm có múi giờ (ISO 8601); khoảng [from, toExclusive).</summary>
public sealed class TransactionQuery
{
    public DateTimeOffset? From { get; set; }
    public DateTimeOffset? ToExclusive { get; set; }
    /// <summary>1 = chi, 2 = thu, 3 = chuyển khoản.</summary>
    public int? Type { get; set; }
    public Guid? AccountId { get; set; }
    /// <summary>Danh mục (gồm cả danh mục con).</summary>
    public Guid? CategoryId { get; set; }
    /// <summary>Tìm trong ghi chú.</summary>
    public string? Q { get; set; }
    /// <summary>Toàn bộ lịch sử: bỏ qua From / ToExclusive (không tự gán tháng hiện tại hay khoảng giả).</summary>
    public bool AllTime { get; set; }
    /// <summary>Chỉ giao dịch có ảnh đính kèm còn hiệu lực.</summary>
    public bool HasImages { get; set; }
    /// <summary>
    /// Nhóm danh mục của biểu đồ cơ cấu chi: "uncategorized" (chưa / mất danh mục) hoặc "other" (các nhóm ngoài top của CÙNG khoảng
    /// From / ToExclusive / AllTime). Chỉ áp dụng cho khoản chi.
    /// </summary>
    public string? CategoryGroup { get; set; }
    /// <summary>Bỏ chuyển khoản nội bộ (danh sách "toàn bộ thu và chi" của biểu đồ tỷ lệ còn lại). Mặc định false — tương thích ngược.</summary>
    public bool ExcludeTransfers { get; set; }
    public int Page { get; set; } = 1;
    public int PageSize { get; set; } = 30;
    /// <summary>Múi giờ IANA của người xem (vd Asia/Ho_Chi_Minh) — chọn tỷ giá theo ngày địa phương.</summary>
    public string? Tz { get; set; }
}

/// <summary>Thêm giao dịch thu / chi đơn giản. Reason: bắt buộc khi quản trị viên thêm thay người dùng (bỏ qua với cá nhân).</summary>
public sealed record CreateTransactionRequest(Guid? Id, int Type, string Amount, Guid AccountId, Guid CategoryId, DateTimeOffset OccurredAt, string? Note, string? Reason = null);

/// <summary>Sửa giao dịch đơn giản: gửi đủ các trường sửa được + version đã đọc. Quản trị viên bắt buộc có lý do.</summary>
public sealed record UpdateTransactionRequest(string Version, int Type, string Amount, Guid AccountId, Guid CategoryId, DateTimeOffset OccurredAt, string? Note, string? Reason);

public sealed record DeleteTransactionRequest(string Version, string? Reason);

/// <summary>Ai đang ghi: chủ dữ liệu (AccessId null) hay quản trị viên qua phiên truy cập.</summary>
public sealed record WriteContext(Guid ActorId, Guid? AccessId, string? Reason, string? RequestId)
{
    public bool IsAdmin => AccessId is not null;
}
