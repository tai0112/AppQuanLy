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

public sealed record CategoryTotalDto(Guid? CategoryId, string Name, string? Color, string Amount);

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
    DateTimeOffset ComputedAt);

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
    DateTimeOffset UpdatedAt);

public sealed record TransactionPageDto(
    List<TransactionDto> Items,
    int TotalCount,
    int Page,
    int PageSize,
    string Income,
    string Expense,
    string BaseCurrency,
    List<string> MissingRateCurrencies);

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
    public int Page { get; set; } = 1;
    public int PageSize { get; set; } = 30;
    /// <summary>Múi giờ IANA của người xem (vd Asia/Ho_Chi_Minh) — chọn tỷ giá theo ngày địa phương.</summary>
    public string? Tz { get; set; }
}

public sealed record CreateTransactionRequest(Guid? Id, int Type, string Amount, Guid AccountId, Guid CategoryId, DateTimeOffset OccurredAt, string? Note);

/// <summary>Sửa giao dịch đơn giản: gửi đủ các trường sửa được + version đã đọc. Quản trị viên bắt buộc có lý do.</summary>
public sealed record UpdateTransactionRequest(string Version, int Type, string Amount, Guid AccountId, Guid CategoryId, DateTimeOffset OccurredAt, string? Note, string? Reason);

public sealed record DeleteTransactionRequest(string Version, string? Reason);

/// <summary>Ai đang ghi: chủ dữ liệu (AccessId null) hay quản trị viên qua phiên truy cập.</summary>
public sealed record WriteContext(Guid ActorId, Guid? AccessId, string? Reason, string? RequestId)
{
    public bool IsAdmin => AccessId is not null;
}
