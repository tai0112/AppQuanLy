using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Finance;

/// <summary>
/// Đọc dữ liệu tài chính của MỘT chủ dữ liệu (ownerId do tầng gọi xác định: CurrentUserId hoặc route quản trị đã kiểm tra phiên).
/// Mọi truy vấn lọc theo ownerId; bản ghi đã xoá mềm bị loại bởi query filter. Quy tắc tính tổng / số dư khớp app (logic.dart):
/// - Thu / chi: chỉ giao dịch loại 1 (chi) / 2 (thu), quy đổi về tiền chính theo tỷ giá hiệu lực đến ngày giao dịch;
///   thiếu tỷ giá → cộng số gốc như app (convert fallback) và báo trong MissingRateCurrencies.
/// - Chuyển khoản không tính thu / chi; cập nhật hai phía số dư (bên nhận dùng ToAmount, không có thì Amount).
/// - Số dư = số dư đầu + giao dịch + nạp / rút hũ (hũ còn tồn tại) + công nợ + thanh toán công nợ (khoản nợ còn tồn tại).
/// </summary>
public sealed class FinanceQueryService(IAppDbContext db, TimeProvider clock)
{
    public async Task<FinanceSettingsDto> SettingsAsync(Guid owner, CancellationToken ct)
    {
        var s = await db.Set<AppSettings>().AsNoTracking().Where(x => x.UserId == owner).OrderBy(x => x.CreatedAt)
            .Select(x => new { x.BaseCurrencyCode, x.FinanceMonthStartDay }).FirstOrDefaultAsync(ct);
        var day = s?.FinanceMonthStartDay ?? 1;
        return new FinanceSettingsDto(string.IsNullOrWhiteSpace(s?.BaseCurrencyCode) ? "VND" : s.BaseCurrencyCode.ToUpperInvariant(), day is >= 1 and <= 28 ? day : 1);
    }

    public async Task<FinanceLookupsDto> LookupsAsync(Guid owner, CancellationToken ct)
    {
        var settings = await SettingsAsync(owner, ct);
        var accounts = await db.Set<Account>().AsNoTracking().Where(a => a.UserId == owner).OrderBy(a => a.SortOrder).ThenBy(a => a.Name)
            .Select(a => new AccountLookupDto(a.Id, a.Name, (int)a.Type, a.CurrencyCode, a.Icon, a.Color, a.IsArchived, a.IncludeInTotal, a.SortOrder))
            .ToListAsync(ct);
        var categories = await db.Set<Category>().AsNoTracking()
            .Where(c => c.UserId == owner && (c.Type == CategoryType.Expense || c.Type == CategoryType.Income))
            .OrderBy(c => c.Type).ThenBy(c => c.SortOrder).ThenBy(c => c.Name)
            .Select(c => new CategoryLookupDto(c.Id, c.Name, (int)c.Type, c.ParentId, c.Icon, c.Color, c.SortOrder)).ToListAsync(ct);
        var currencies = await db.Set<Currency>().AsNoTracking().Where(c => c.UserId == owner).OrderBy(c => c.Code)
            .Select(c => new CurrencyDto(c.Code, c.Name, c.Symbol, c.Decimals, c.SymbolPosition == SymbolPosition.Before)).ToListAsync(ct);
        return new FinanceLookupsDto(settings, accounts, categories, currencies);
    }

    private async Task<RateTable> RatesAsync(Guid owner, CancellationToken ct)
    {
        var rates = await db.Set<ExchangeRate>().AsNoTracking().Where(r => r.UserId == owner)
            .Select(r => new { r.FromCode, r.ToCode, r.EffectiveDate, r.Rate, r.UpdatedAt }).ToListAsync(ct);
        return new RateTable(rates.Select(r => (r.FromCode, r.ToCode, r.EffectiveDate, r.Rate, r.UpdatedAt)));
    }

    /// <summary>Số dư từng tài khoản (chưa lưu trữ và đã lưu trữ), cùng công thức với app.</summary>
    public async Task<List<AccountBalanceDto>> BalancesAsync(Guid owner, string baseCurrency, RateTable rates, DateOnly today, CancellationToken ct)
    {
        var accounts = await db.Set<Account>().AsNoTracking().Where(a => a.UserId == owner).OrderBy(a => a.SortOrder).ThenBy(a => a.Name).ToListAsync(ct);
        var moves = new Dictionary<Guid, decimal>();
        void Add(Guid? id, decimal v)
        {
            if (id is not { } k) return;
            moves[k] = (moves.TryGetValue(k, out var cur) ? cur : 0) + v;
        }

        var tx = await db.Set<Transaction>().AsNoTracking().Where(t => t.UserId == owner)
            .GroupBy(t => new { t.AccountId, t.Type }).Select(g => new { g.Key.AccountId, g.Key.Type, Sum = g.Sum(x => x.Amount) }).ToListAsync(ct);
        foreach (var r in tx) Add(r.AccountId, r.Type == TransactionType.Income ? r.Sum : -r.Sum);
        var transfersIn = await db.Set<Transaction>().AsNoTracking().Where(t => t.UserId == owner && t.Type == TransactionType.Transfer && t.ToAccountId != null)
            .GroupBy(t => t.ToAccountId).Select(g => new { Id = g.Key, Sum = g.Sum(x => x.ToAmount ?? x.Amount) }).ToListAsync(ct);
        foreach (var r in transfersIn) Add(r.Id, r.Sum);

        var jars = db.Set<SavingsJar>().Where(j => j.UserId == owner).Select(j => j.Id);
        var jarMoves = await db.Set<JarTransaction>().AsNoTracking().Where(j => j.UserId == owner && j.AccountId != null && jars.Contains(j.JarId))
            .GroupBy(j => j.AccountId).Select(g => new { Id = g.Key, Sum = g.Sum(x => x.Amount) }).ToListAsync(ct);
        foreach (var r in jarMoves) Add(r.Id, -r.Sum);

        var debts = await db.Set<Debt>().AsNoTracking().Where(d => d.UserId == owner && d.AccountId != null)
            .GroupBy(d => new { d.AccountId, d.Kind }).Select(g => new { g.Key.AccountId, g.Key.Kind, Sum = g.Sum(x => x.Amount) }).ToListAsync(ct);
        foreach (var r in debts) Add(r.AccountId, r.Kind == 1 ? -r.Sum : r.Sum);
        var payments = await (from p in db.Set<DebtPayment>().AsNoTracking()
                              join d in db.Set<Debt>() on p.DebtId equals d.Id
                              where p.UserId == owner && d.UserId == owner && p.AccountId != null
                              group p by new { p.AccountId, d.Kind } into g
                              select new { g.Key.AccountId, g.Key.Kind, Sum = g.Sum(x => x.Amount) }).ToListAsync(ct);
        foreach (var r in payments) Add(r.AccountId, r.Kind == 1 ? r.Sum : -r.Sum);

        return accounts.Select(a =>
        {
            var bal = a.OpeningBalance + (moves.TryGetValue(a.Id, out var m) ? m : 0);
            var inBase = rates.TryConvert(bal, a.CurrencyCode, baseCurrency, today);
            return new AccountBalanceDto(a.Id, a.Name, (int)a.Type, a.CurrencyCode, a.Icon, a.Color, Money.Format(a.OpeningBalance), Money.Format(bal),
                Money.Format(inBase), a.IncludeInTotal, a.IsArchived, a.SortOrder);
        }).ToList();
    }

    /// <summary>Tổng quan kỳ [from, toExclusive): thu, chi, chênh lệch, số giao dịch, top danh mục chi; kèm số dư nếu <paramref name="includeBalances"/>.</summary>
    public async Task<FinanceSummaryDto> SummaryAsync(Guid owner, DateTimeOffset from, DateTimeOffset toExclusive, string? tz, bool includeBalances, CancellationToken ct)
    {
        ValidateRange(from, toExclusive);
        var zone = Money.Zone(tz);
        var settings = await SettingsAsync(owner, ct);
        var rates = await RatesAsync(owner, ct);
        var missing = new SortedSet<string>();

        var rows = await db.Set<Transaction>().AsNoTracking()
            .Where(t => t.UserId == owner && t.OccurredAt >= from && t.OccurredAt < toExclusive)
            .Select(t => new { t.Type, t.Amount, t.CurrencyCode, t.OccurredAt, t.CategoryId }).ToListAsync(ct);

        decimal income = 0, expense = 0;
        var byCat = new Dictionary<Guid, decimal>();
        var uncategorized = 0m;
        var parents = await db.Set<Category>().AsNoTracking().Where(c => c.UserId == owner)
            .Select(c => new { c.Id, c.ParentId, c.Name, c.Color }).ToDictionaryAsync(c => c.Id, ct);
        foreach (var t in rows)
        {
            if (t.Type is not (TransactionType.Income or TransactionType.Expense)) continue;
            var v = ToBase(rates, t.Amount, t.CurrencyCode, settings.BaseCurrency, t.OccurredAt, zone, missing);
            if (t.Type == TransactionType.Income) income += v;
            else
            {
                expense += v;
                var root = t.CategoryId is { } cid && parents.TryGetValue(cid, out var c) ? (c.ParentId is { } p && parents.ContainsKey(p) ? p : c.Id) : (Guid?)null;
                if (root is { } r) byCat[r] = (byCat.TryGetValue(r, out var cur) ? cur : 0) + v;
                else uncategorized += v;
            }
        }
        var top = byCat.OrderByDescending(x => x.Value).Take(8)
            .Select(x => new CategoryTotalDto(x.Key, parents[x.Key].Name, parents[x.Key].Color, Money.Format(x.Value))).ToList();
        if (uncategorized > 0 && top.Count < 8) top.Add(new CategoryTotalDto(null, "Chưa phân loại", null, Money.Format(uncategorized)));

        List<AccountBalanceDto>? balances = null;
        string? total = null;
        if (includeBalances)
        {
            var today = Money.LocalDay(clock.GetUtcNow(), zone);
            balances = await BalancesAsync(owner, settings.BaseCurrency, rates, today, ct);
            decimal sum = 0;
            foreach (var a in balances.Where(a => a.IncludeInTotal && !a.IsArchived))
            {
                Money.TryParse(a.Balance, out var bal);
                var conv = rates.TryConvert(bal, a.CurrencyCode, settings.BaseCurrency, today);
                if (conv is null) missing.Add(a.CurrencyCode.ToUpperInvariant());
                sum += conv ?? bal; // như app: thiếu tỷ giá → cộng số gốc
            }
            total = Money.Format(sum);
        }

        var count = rows.Count;
        return new FinanceSummaryDto(from, toExclusive, settings.BaseCurrency, Money.Format(income), Money.Format(expense), Money.Format(income - expense), count,
            total, balances, top, [.. missing], clock.GetUtcNow());
    }

    private static decimal ToBase(RateTable rates, decimal amount, string currency, string baseCurrency, DateTimeOffset at, TimeZoneInfo zone, ISet<string> missing)
    {
        var conv = rates.TryConvert(amount, currency, baseCurrency, Money.LocalDay(at, zone));
        if (conv is null) missing.Add(currency.ToUpperInvariant());
        return conv ?? amount;
    }

    private static void ValidateRange(DateTimeOffset from, DateTimeOffset toExclusive)
    {
        if (toExclusive <= from) throw AppException.Validation(new { toExclusive = "Phải sau thời điểm bắt đầu" });
        if (toExclusive - from > TimeSpan.FromDays(3700)) throw AppException.Validation(new { from = "Khoảng thời gian tối đa 10 năm" });
    }

    private IQueryable<Transaction> Filtered(Guid owner, TransactionQuery q, List<Guid>? categoryIds)
    {
        var x = db.Set<Transaction>().AsNoTracking().Where(t => t.UserId == owner);
        if (q.From is { } f) x = x.Where(t => t.OccurredAt >= f);
        if (q.ToExclusive is { } to) x = x.Where(t => t.OccurredAt < to);
        if (q.Type is { } type) { var tt = (TransactionType)type; x = x.Where(t => t.Type == tt); }
        if (q.AccountId is { } acc) x = x.Where(t => t.AccountId == acc || t.ToAccountId == acc);
        if (categoryIds is not null) x = x.Where(t => t.CategoryId != null && categoryIds.Contains(t.CategoryId.Value));
        if (!string.IsNullOrWhiteSpace(q.Q)) { var s = q.Q.Trim(); x = x.Where(t => t.Note != null && t.Note.Contains(s)); }
        return x;
    }

    /// <summary>Danh sách giao dịch có phân trang; tổng thu / chi tính trên TOÀN BỘ phạm vi lọc (không chỉ trang hiện tại).</summary>
    public async Task<TransactionPageDto> ListAsync(Guid owner, TransactionQuery q, int maxPageSize, CancellationToken ct)
    {
        if (q.From is { } f && q.ToExclusive is { } t0) ValidateRange(f, t0);
        if (q.Type is { } ty && ty is < 1 or > 3) throw AppException.Validation(new { type = "Loại giao dịch không hợp lệ" });
        if (q.Q is { Length: > 100 }) throw AppException.Validation(new { q = "Tối đa 100 ký tự" });
        var page = Math.Max(1, q.Page);
        var pageSize = Math.Clamp(q.PageSize, 1, maxPageSize);
        var zone = Money.Zone(q.Tz);
        var settings = await SettingsAsync(owner, ct);

        List<Guid>? categoryIds = null;
        if (q.CategoryId is { } cid)
        {
            // Danh mục phải thuộc chủ dữ liệu; danh mục người khác → không có kết quả (không lộ dữ liệu)
            categoryIds = await db.Set<Category>().AsNoTracking().Where(c => c.UserId == owner && (c.Id == cid || c.ParentId == cid)).Select(c => c.Id).ToListAsync(ct);
            if (categoryIds.Count == 0) categoryIds = [Guid.Empty];
        }
        var query = Filtered(owner, q, categoryIds);
        var total = await query.CountAsync(ct);

        var rates = await RatesAsync(owner, ct);
        var missing = new SortedSet<string>();
        var sums = await query.Where(t => t.Type == TransactionType.Income || t.Type == TransactionType.Expense)
            .Select(t => new { t.Type, t.Amount, t.CurrencyCode, t.OccurredAt }).ToListAsync(ct);
        decimal income = 0, expense = 0;
        foreach (var s in sums)
        {
            var v = ToBase(rates, s.Amount, s.CurrencyCode, settings.BaseCurrency, s.OccurredAt, zone, missing);
            if (s.Type == TransactionType.Income) income += v; else expense += v;
        }

        var rows = await query.OrderByDescending(t => t.OccurredAt).ThenByDescending(t => t.Id)
            .Skip((page - 1) * pageSize).Take(pageSize)
            .Select(t => new Row(t, EF.Property<long>(t, SyncService.SyncVersionProperty))).ToListAsync(ct);
        var items = await ToDtosAsync(owner, rows, ct);
        return new TransactionPageDto(items, total, page, pageSize, Money.Format(income), Money.Format(expense), settings.BaseCurrency, [.. missing]);
    }

    public async Task<TransactionDto> GetAsync(Guid owner, Guid id, CancellationToken ct)
        => await FindAsync(owner, id, ct) ?? throw AppException.NotFound("Không tìm thấy giao dịch");

    /// <summary>Giao dịch của chủ dữ liệu (null nếu không có / thuộc người khác / đã xoá — không phân biệt để không lộ dữ liệu).</summary>
    public async Task<TransactionDto?> FindAsync(Guid owner, Guid id, CancellationToken ct)
    {
        var row = await db.Set<Transaction>().AsNoTracking().Where(t => t.Id == id && t.UserId == owner)
            .Select(t => new Row(t, EF.Property<long>(t, SyncService.SyncVersionProperty))).FirstOrDefaultAsync(ct);
        return row is null ? null : (await ToDtosAsync(owner, [row], ct))[0];
    }

    internal sealed record Row(Transaction T, long Version);

    private async Task<List<TransactionDto>> ToDtosAsync(Guid owner, List<Row> rows, CancellationToken ct)
    {
        if (rows.Count == 0) return [];
        var ids = rows.Select(r => r.T.Id).ToList();
        var accIds = rows.Select(r => r.T.AccountId).Concat(rows.Where(r => r.T.ToAccountId != null).Select(r => r.T.ToAccountId!.Value)).Distinct().ToList();
        var catIds = rows.Where(r => r.T.CategoryId != null).Select(r => r.T.CategoryId!.Value).Distinct().ToList();
        var accNames = await db.Set<Account>().IgnoreQueryFilters().AsNoTracking().Where(a => a.UserId == owner && accIds.Contains(a.Id))
            .ToDictionaryAsync(a => a.Id, a => a.Name, ct);
        var catNames = await db.Set<Category>().IgnoreQueryFilters().AsNoTracking().Where(c => c.UserId == owner && catIds.Contains(c.Id))
            .ToDictionaryAsync(c => c.Id, c => c.Name, ct);
        var locks = await LinkedAsync(owner, ids, ct);
        return rows.Select(r =>
        {
            var t = r.T;
            var reason = LockReason(t) ?? (locks.TryGetValue(t.Id, out var l) ? l : null);
            return new TransactionDto(t.Id, (int)t.Type, Money.Format(t.Amount), t.CurrencyCode, t.AccountId, accNames.GetValueOrDefault(t.AccountId),
                t.ToAccountId, t.ToAccountId is { } ta ? accNames.GetValueOrDefault(ta) : null, Money.Format(t.ToAmount),
                t.CategoryId, t.CategoryId is { } c ? catNames.GetValueOrDefault(c) : null, t.OccurredAt, t.Note,
                r.Version.ToString(System.Globalization.CultureInfo.InvariantCulture), t.Revision, reason is null, reason, t.CreatedAt, t.UpdatedAt);
        }).ToList();
    }

    /// <summary>Lý do không cho sửa trên web từ chính bản ghi (nghiệp vụ đi kèm chưa hỗ trợ trọn vẹn).</summary>
    internal static string? LockReason(Transaction t) => t switch
    {
        { Type: TransactionType.Transfer } => "Chuyển khoản — sửa trên ứng dụng",
        { JarId: not null } or { OperationId: not null } => "Gắn với hũ tiết kiệm — sửa trên ứng dụng",
        { RecurringRuleId: not null } => "Sinh từ giao dịch định kỳ — sửa trên ứng dụng",
        _ => null,
    };

    /// <summary>Giao dịch được nghiệp vụ khác tham chiếu (nhà cho thuê, hoá đơn điện, kế hoạch đi chợ).</summary>
    internal async Task<Dictionary<Guid, string>> LinkedAsync(Guid owner, List<Guid> ids, CancellationToken ct)
    {
        var result = new Dictionary<Guid, string>();
        foreach (var id in await db.Set<RentalAllocation>().AsNoTracking().Where(a => a.UserId == owner && ids.Contains(a.TransactionId)).Select(a => a.TransactionId).Distinct().ToListAsync(ct))
            result[id] = "Gắn với phiếu thu / hoá đơn nhà cho thuê — sửa trên ứng dụng";
        foreach (var id in await db.Set<ElectricityBill>().AsNoTracking().Where(b => b.UserId == owner && b.TransactionId != null && ids.Contains(b.TransactionId.Value)).Select(b => b.TransactionId!.Value).Distinct().ToListAsync(ct))
            result.TryAdd(id, "Gắn với hoá đơn điện — sửa trên ứng dụng");
        foreach (var id in await db.Set<ShoppingPlan>().AsNoTracking().Where(p => p.UserId == owner && p.TransactionId != null && ids.Contains(p.TransactionId.Value)).Select(p => p.TransactionId!.Value).Distinct().ToListAsync(ct))
            result.TryAdd(id, "Gắn với kế hoạch đi chợ — sửa trên ứng dụng");
        return result;
    }
}
