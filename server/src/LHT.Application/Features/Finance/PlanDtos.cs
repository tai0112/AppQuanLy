namespace LHT.Application.Features.Finance;

// Hợp đồng API Kế hoạch (ngân sách / hũ tiết kiệm) cho web: /api/v1/me/finance/budgets, /me/jars ... và bản chỉ đọc
// /api/v1/admin/data/users/{userId}/finance/budgets, .../jars. Số tiền là CHUỖI thập phân như các API tài chính khác.

/// <summary>
/// Dữ liệu tối thiểu cho màn Kế hoạch (ngày bắt đầu kỳ, tiền chính, định dạng tiền tệ) — cấp theo quyền Định mức / Hũ, KHÔNG cần quyền Giao dịch
/// và không chứa danh sách nguồn tiền / danh mục / giao dịch.
/// </summary>
public sealed record PlanLookupsDto(FinanceSettingsDto Settings, List<CurrencyDto> Currencies);

/// <summary>
/// Tab nào của trang quản trị dữ liệu có nội dung: số giao dịch (mọi thời gian) và — CHỈ khi người xem có quyền riêng — số định mức / số hũ.
/// Null = không có quyền xem phần đó (không tiết lộ là có hay không).
/// </summary>
public sealed record DataAvailabilityDto(int TransactionCount, int? BudgetCount, int? JarCount);

/// <summary>Đối tượng tham chiếu của định mức (danh mục chi / nguồn tiền) để dựng form và nhãn.</summary>
public sealed record PlanRefDto(Guid Id, string Name, Guid? ParentId, string? Icon, string? Color, string? CurrencyCode = null, bool IsArchived = false);

/// <summary>
/// Mức sử dụng một định mức trong khoảng của nó (ngày / tuần thứ Hai / kỳ tài chính / năm dương lịch chứa mốc <c>at</c>) — cùng quy tắc app
/// (logic.dart budgetStatus): chỉ khoản CHI (chuyển khoản không tính), quy đổi sang tiền của định mức theo tỷ giá hiệu lực tới ngày địa phương
/// của giao dịch; khoản thiếu tỷ giá KHÔNG cộng 1:1 mà đếm riêng (MissingCount / MissingPairs).
/// Ratio = Spent / Limit × 100 (null khi hạn mức ≤ 0). Over = đã chi ĐẠT / VƯỢT hạn mức (≥ 100%, như app: budgets.dart pct &gt;= 1). Warning = đạt ngưỡng cảnh báo.
/// FirstDay / LastDay: ngày địa phương (gồm hai đầu); PeriodKey: kỳ "YYYY-MM" khi chu kỳ là tháng → danh sách khoản chi tính vào hạn mức.
/// </summary>
public sealed record BudgetUsageDto(
    Guid Id, string Name, int Scope, Guid? RefId, string? RefName, string? RefColor, string? RefIcon, int Period, string CurrencyCode,
    string Limit, string Spent, string Remaining, decimal? Ratio, bool Over, bool Warning, int WarnPercent, bool IsActive,
    DateTimeOffset From, DateTimeOffset ToExclusive, DateOnly FirstDay, DateOnly LastDay, string? PeriodKey,
    int Count, int MissingCount, List<string> MissingPairs, string Version, int Revision);

/// <summary>Nhóm chi (danh mục gốc / chưa phân loại) trong kỳ chưa có định mức danh mục nào — hiển thị riêng, không có tỷ lệ.</summary>
public sealed record UnbudgetedDto(Guid? CategoryId, string Name, string? Color, string? Icon, string Spent, int Count);

/// <summary>Tiêu đề "Ngân sách còn lại / Vượt ngân sách" của kỳ: định mức tổng theo tháng (ưu tiên) hoặc tổng các định mức danh mục theo tháng.</summary>
public sealed record BudgetHeadlineDto(string Kind, string Limit, string Spent, string Remaining, bool Over, int BudgetCount);

/// <summary>Khoản chi lớn của kỳ (đã quy đổi về tiền chính để xếp hạng).</summary>
public sealed record TopExpenseDto(Guid Id, string Amount, string CurrencyCode, string AmountInBase, Guid AccountId, string? AccountName,
    Guid? CategoryId, string? CategoryName, DateTimeOffset OccurredAt, string? Note);

public sealed record BudgetOverviewDto(
    DateTimeOffset At, string PeriodKey, DateTimeOffset From, DateTimeOffset ToExclusive, string BaseCurrency, int MonthStartDay,
    List<BudgetUsageDto> Budgets, List<UnbudgetedDto> Unbudgeted, BudgetHeadlineDto? Headline, List<TopExpenseDto> TopExpenses,
    List<string> MissingRateCurrencies, List<PlanRefDto> Categories, List<PlanRefDto> Accounts, DateTimeOffset ComputedAt);

/// <summary>Hũ: số dư = tổng lịch sử nạp (+) / rút (−) còn hiệu lực (không nhập đè), Ratio = Balance / Target × 100 (null khi mục tiêu ≤ 0).</summary>
public sealed record JarDto(
    Guid Id, string Name, string? Icon, string? Color, string CurrencyCode, string Target, string Balance, decimal? Ratio, DateOnly? Deadline,
    bool IsClosed, DateTimeOffset? CompletedAt, string? Note, int MoveCount, DateTimeOffset? LastMoveAt, string Version, int Revision, DateTimeOffset CreatedAt);

/// <summary>Nguồn tiền dùng được cho nạp / rút (cùng tiền tệ với hũ, chưa lưu trữ — kiểm tra lại ở máy chủ).</summary>
public sealed record JarListDto(string BaseCurrency, List<JarDto> Jars, List<PlanRefDto> Accounts, DateTimeOffset ComputedAt);

/// <summary>Một lần nạp (+) / rút (−). Running = số dư hũ sau lần này (theo thời gian). Linked = thuộc nghiệp vụ chi mục tiêu của app.</summary>
public sealed record JarMoveDto(Guid Id, string Amount, Guid? AccountId, string? AccountName, string? Note, DateTimeOffset OccurredAt, bool Linked, string Running);

public sealed record JarLedgerDto(JarDto Jar, List<JarMoveDto> Moves);

public sealed record JarMoveResultDto(JarDto Jar, JarMoveDto Move);

// ---- Ghi (chỉ cá nhân)

/// <summary>Tạo định mức. Id do web sinh (gửi lại cùng nội dung không tạo trùng). Tiền tệ = tiền chính (như app).</summary>
public sealed record CreateBudgetRequest(Guid? Id, string? Name, int Scope, Guid? RefId, int Period, string LimitAmount, int? WarnPercent);

/// <summary>Sửa định mức: cần Version (rowversion) đang xem; lệch → 409 kèm bản mới.</summary>
public sealed record UpdateBudgetRequest(string Version, string? Name, int Scope, Guid? RefId, int Period, string LimitAmount, int? WarnPercent, bool IsActive);

public sealed record CreateJarRequest(Guid? Id, string Name, string TargetAmount, string? CurrencyCode, DateOnly? Deadline, string? Note, string? Color, string? Icon);

public sealed record UpdateJarRequest(string Version, string Name, string TargetAmount, DateOnly? Deadline, string? Note, string? Color, string? Icon, bool IsClosed);

/// <summary>Nạp / rút: Id do web sinh MỘT lần cho mỗi lần mở form → gửi lại / bấm hai lần không tạo bản ghi thứ hai.</summary>
public sealed record JarMoveRequest(Guid Id, string Kind, string Amount, Guid AccountId, string? Note, DateTimeOffset? OccurredAt);
