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
public sealed partial class FinanceQueryService(IAppDbContext db, TimeProvider clock)
{
    /// <summary>P1: thời gian tối đa mỗi lệnh SQL của báo cáo (giây) — quá thì lỗi tạm thời thay vì giữ kết nối lâu.</summary>
    public static TimeSpan ReportQueryTimeout { get; set; } = TimeSpan.FromSeconds(60);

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
        db.SetCommandTimeout(ReportQueryTimeout);
        ValidateRange(from, toExclusive);
        var zone = Money.Zone(tz);
        var settings = await SettingsAsync(owner, ct);
        var rates = await RatesAsync(owner, ct);
        var missing = new SortedSet<string>();

        var rows = await db.Set<Transaction>().AsNoTracking()
            .Where(t => t.UserId == owner && t.OccurredAt >= from && t.OccurredAt < toExclusive)
            .Select(t => new { t.Type, t.Amount, t.CurrencyCode, t.OccurredAt, t.CategoryId }).ToListAsync(ct);

        decimal income = 0, expense = 0;
        var parents = await CategoriesAsync(owner, ct);
        var expenseGroups = new Dictionary<Guid, Agg>();
        var uncategorized = new Agg();
        var incomeGroups = new Dictionary<Guid, Agg>();
        foreach (var t in rows)
        {
            if (t.Type is not (TransactionType.Income or TransactionType.Expense)) continue;
            var v = ToBase(rates, t.Amount, t.CurrencyCode, settings.BaseCurrency, t.OccurredAt, zone, missing);
            var root = RootOf(t.CategoryId, parents);
            if (t.Type == TransactionType.Income)
            {
                income += v;
                if (root is { } ri) Bump(incomeGroups, ri, v);
            }
            else
            {
                expense += v;
                if (root is { } r) Bump(expenseGroups, r, v);
                else { uncategorized.Amount += v; uncategorized.Count++; }
            }
        }
        var top = Slices(expenseGroups, uncategorized, parents);
        var stats = expenseGroups.Select(x => new CategoryStatDto(x.Key, 1, Money.Format(x.Value.Amount), x.Value.Count))
            .Concat(incomeGroups.Select(x => new CategoryStatDto(x.Key, 2, Money.Format(x.Value.Amount), x.Value.Count))).ToList();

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
            total, balances, top, [.. missing], clock.GetUtcNow(), stats);
    }

    // ------------------------------------------------------------------ Cơ cấu chi (dùng chung cho tổng quan + bộ lọc "Khác")

    /// <summary>Số lát tối đa của biểu đồ cơ cấu chi; nhiều nhóm hơn → (MaxSlices − 1) nhóm lớn nhất + "Khác".</summary>
    public const int MaxSlices = 8;

    private sealed class Agg { public decimal Amount; public int Count; }

    private static void Bump(Dictionary<Guid, Agg> d, Guid k, decimal v)
    {
        if (!d.TryGetValue(k, out var a)) d[k] = a = new Agg();
        a.Amount += v;
        a.Count++;
    }

    internal sealed record CatInfo(Guid Id, Guid? ParentId, string Name, string? Color);

    private Task<Dictionary<Guid, CatInfo>> CategoriesAsync(Guid owner, CancellationToken ct)
        => db.Set<Category>().AsNoTracking().Where(c => c.UserId == owner)
            .Select(c => new CatInfo(c.Id, c.ParentId, c.Name, c.Color)).ToDictionaryAsync(c => c.Id, ct);

    /// <summary>Danh mục gốc (cha còn tồn tại → cha, không thì chính nó); không có / đã xoá → null = "chưa phân loại". Khớp bộ lọc categoryId.</summary>
    private static Guid? RootOf(Guid? categoryId, Dictionary<Guid, CatInfo> cats)
        => categoryId is { } cid && cats.TryGetValue(cid, out var c) ? (c.ParentId is { } p && cats.ContainsKey(p) ? p : c.Id) : null;

    /// <summary>Khoá ổn định của nhóm: danh mục gốc hoặc Guid.Empty (chưa phân loại). Thứ tự: số tiền giảm dần, rồi khoá.</summary>
    private static List<(Guid Key, decimal Amount, int Count)> Ranked(Dictionary<Guid, Agg> groups, Agg uncategorized)
    {
        var all = groups.Select(x => (x.Key, x.Value.Amount, x.Value.Count)).ToList();
        if (uncategorized.Count > 0) all.Add((Guid.Empty, uncategorized.Amount, uncategorized.Count));
        return all.OrderByDescending(x => x.Amount).ThenBy(x => x.Key).ToList();
    }

    private static List<Guid> TopKeys(List<(Guid Key, decimal Amount, int Count)> ranked)
        => ranked.Count <= MaxSlices ? ranked.Select(x => x.Key).ToList() : ranked.Take(MaxSlices - 1).Select(x => x.Key).ToList();

    private static List<CategoryTotalDto> Slices(Dictionary<Guid, Agg> groups, Agg uncategorized, Dictionary<Guid, CatInfo> cats)
    {
        var ranked = Ranked(groups, uncategorized);
        var keys = TopKeys(ranked).ToHashSet();
        var list = ranked.Where(x => keys.Contains(x.Key)).Select(x => x.Key == Guid.Empty
            ? new CategoryTotalDto(null, "Chưa phân loại", null, Money.Format(x.Amount), "uncategorized", x.Count)
            : new CategoryTotalDto(x.Key, cats[x.Key].Name, cats[x.Key].Color, Money.Format(x.Amount), "category", x.Count)).ToList();
        var rest = ranked.Where(x => !keys.Contains(x.Key)).ToList();
        if (rest.Count > 0) list.Add(new CategoryTotalDto(null, "Khác", null, Money.Format(rest.Sum(x => x.Amount)), "other", rest.Sum(x => x.Count)));
        return list;
    }

    // ------------------------------------------------------------------ Xu hướng nhiều kỳ

    /// <summary>Ranh giới kỳ "YYYY-MM" theo ngày bắt đầu kỳ, tại 00:00 giờ địa phương của <paramref name="zone"/> (khớp web: periodOf).</summary>
    public static (DateTimeOffset From, DateTimeOffset ToExclusive) PeriodBounds(int year, int month, int startDay, TimeZoneInfo zone)
    {
        DateTimeOffset At(DateTime local) => new(local, zone.GetUtcOffset(local));
        var first = new DateTime(year, month, 1, 0, 0, 0, DateTimeKind.Unspecified);
        return (At(first.AddDays(startDay - 1)), At(first.AddMonths(1).AddDays(startDay - 1)));
    }

    /// <summary>Thu / chi <paramref name="count"/> kỳ liên tiếp kết thúc ở kỳ <paramref name="end"/> ("YYYY-MM"), kể cả kỳ không phát sinh. Một truy vấn.</summary>
    public async Task<FinanceTrendsDto> TrendsAsync(Guid owner, string? end, int count, string? tz, CancellationToken ct)
    {
        db.SetCommandTimeout(ReportQueryTimeout);
        if (count is < 1 or > 24) throw AppException.Validation(new { count = "Số kỳ từ 1 đến 24" });
        if (end is null || end.Length != 7 || end[4] != '-' || !int.TryParse(end[..4], out var y) || !int.TryParse(end[5..], out var m) || y is < 2000 or > 2100 || m is < 1 or > 12)
            throw AppException.Validation(new { end = "Kỳ không hợp lệ (YYYY-MM)" });
        var zone = Money.Zone(tz);
        var settings = await SettingsAsync(owner, ct);
        var rates = await RatesAsync(owner, ct);
        var missing = new SortedSet<string>();
        var periods = new List<(string Key, DateTimeOffset From, DateTimeOffset To)>();
        var cursor = new DateTime(y, m, 1);
        for (var i = count - 1; i >= 0; i--)
        {
            var d = cursor.AddMonths(-i);
            var (f, t) = PeriodBounds(d.Year, d.Month, settings.MonthStartDay, zone);
            periods.Add(($"{d.Year:D4}-{d.Month:D2}", f, t));
        }
        var from = periods[0].From;
        var to = periods[^1].To;
        var rows = await db.Set<Transaction>().AsNoTracking()
            .Where(t => t.UserId == owner && t.OccurredAt >= from && t.OccurredAt < to && (t.Type == TransactionType.Income || t.Type == TransactionType.Expense))
            .Select(t => new { t.Type, t.Amount, t.CurrencyCode, t.OccurredAt }).ToListAsync(ct);
        var inc = new decimal[count];
        var exp = new decimal[count];
        var cnt = new int[count];
        foreach (var r in rows)
        {
            var i = periods.FindIndex(p => r.OccurredAt >= p.From && r.OccurredAt < p.To);
            if (i < 0) continue;
            var v = ToBase(rates, r.Amount, r.CurrencyCode, settings.BaseCurrency, r.OccurredAt, zone, missing);
            if (r.Type == TransactionType.Income) inc[i] += v; else exp[i] += v;
            cnt[i]++;
        }
        var points = periods.Select((p, i) => new TrendPointDto(p.Key, p.From, p.To, Money.Format(inc[i]), Money.Format(exp[i]), Money.Format(inc[i] - exp[i]), cnt[i])).ToList();
        return new FinanceTrendsDto(settings.BaseCurrency, settings.MonthStartDay, points, [.. missing], clock.GetUtcNow());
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

    /// <summary>Ảnh giao dịch còn hiệu lực: đính kèm loại giao dịch của chủ dữ liệu, tệp còn tồn tại, cùng chủ, MIME ảnh.</summary>
    internal IQueryable<Attachment> TransactionImages(Guid owner)
        => from a in db.Set<Attachment>().AsNoTracking()
           join f in db.Set<StoredFile>().AsNoTracking() on a.FileId equals f.Id
           where a.UserId == owner && a.OwnerType == AttachmentOwnerType.Transaction && f.UserId == owner && f.MimeType.StartsWith("image/")
           select a;

    private IQueryable<Transaction> Filtered(Guid owner, TransactionQuery q, List<Guid>? categoryIds, CategoryGroupFilter? group)
    {
        var x = db.Set<Transaction>().AsNoTracking().Where(t => t.UserId == owner);
        if (!q.AllTime && q.From is { } f) x = x.Where(t => t.OccurredAt >= f);
        if (!q.AllTime && q.ToExclusive is { } to) x = x.Where(t => t.OccurredAt < to);
        if (q.HasImages)
        {
            var images = TransactionImages(owner);
            x = x.Where(t => images.Any(a => a.OwnerId == t.Id));
        }
        if (group is { } g)
        {
            x = x.Where(t => t.Type == TransactionType.Expense);
            var known = g.Known;
            var allowed = g.Allowed;
            x = g.IncludeUncategorized
                ? x.Where(t => t.CategoryId == null || !known.Contains(t.CategoryId.Value) || allowed.Contains(t.CategoryId.Value))
                : x.Where(t => t.CategoryId != null && allowed.Contains(t.CategoryId.Value));
        }
        if (q.Type is { } type) { var tt = (TransactionType)type; x = x.Where(t => t.Type == tt); }
        if (q.AccountId is { } acc) x = x.Where(t => t.AccountId == acc || t.ToAccountId == acc);
        if (categoryIds is not null) x = x.Where(t => t.CategoryId != null && categoryIds.Contains(t.CategoryId.Value));
        if (!string.IsNullOrWhiteSpace(q.Q)) { var s = q.Q.Trim(); x = x.Where(t => t.Note != null && t.Note.Contains(s)); }
        if (q.ExcludeTransfers) x = x.Where(t => t.Type != TransactionType.Transfer);
        return x;
    }

    /// <summary>Bộ lọc nhóm danh mục: Allowed = danh mục (gồm con) được nhận; IncludeUncategorized = nhận cả khoản chưa / mất danh mục.</summary>
    private sealed record CategoryGroupFilter(List<Guid> Known, List<Guid> Allowed, bool IncludeUncategorized);

    /// <summary>
    /// "uncategorized": khoản chi không có / mất danh mục. "other": các nhóm ngoài top của cơ cấu chi CÙNG khoảng thời gian (tính lại đúng
    /// như SummaryAsync, nên tổng danh sách = lát "Khác").
    /// </summary>
    /// <param name="rates">Bảng tỷ giá đã nạp cho CHÍNH request này (dùng chung với ListAsync — không nạp lần hai, không cache giữa người dùng).</param>
    private async Task<CategoryGroupFilter> GroupFilterAsync(Guid owner, TransactionQuery q, FinanceSettingsDto settings, TimeZoneInfo zone, RateTable rates, CancellationToken ct)
    {
        var cats = await CategoriesAsync(owner, ct);
        var known = cats.Keys.ToList();
        if (q.CategoryGroup == "uncategorized") return new CategoryGroupFilter(known, [], true);

        var rows = await Filtered(owner, new TransactionQuery { From = q.From, ToExclusive = q.ToExclusive, AllTime = q.AllTime, Type = 1 }, null, null)
            .Select(t => new { t.Amount, t.CurrencyCode, t.OccurredAt, t.CategoryId }).ToListAsync(ct);
        var groups = new Dictionary<Guid, Agg>();
        var unc = new Agg();
        var ignored = new SortedSet<string>();
        foreach (var r in rows)
        {
            var v = ToBase(rates, r.Amount, r.CurrencyCode, settings.BaseCurrency, r.OccurredAt, zone, ignored);
            if (RootOf(r.CategoryId, cats) is { } root) Bump(groups, root, v);
            else { unc.Amount += v; unc.Count++; }
        }
        var ranked = Ranked(groups, unc);
        var top = TopKeys(ranked).ToHashSet();
        if (ranked.Count <= MaxSlices) return new CategoryGroupFilter(known, [], false); // không có nhóm "Khác"
        var allowed = known.Where(id => RootOf(id, cats) is { } root && !top.Contains(root)).ToList();
        return new CategoryGroupFilter(known, allowed, !top.Contains(Guid.Empty));
    }

    /// <summary>Danh sách giao dịch có phân trang; tổng thu / chi tính trên TOÀN BỘ phạm vi lọc (không chỉ trang hiện tại).</summary>
    public Task<TransactionPageDto> ListAsync(Guid owner, TransactionQuery q, int maxPageSize, CancellationToken ct)
        => ListAsync(owner, q, maxPageSize, true, ct);

    /// <param name="withImages">Kèm số ảnh mỗi dòng (false → ImageCount null, bộ lọc "có ảnh" bị từ chối).</param>
    public async Task<TransactionPageDto> ListAsync(Guid owner, TransactionQuery q, int maxPageSize, bool withImages, CancellationToken ct)
    {
        db.SetCommandTimeout(ReportQueryTimeout);
        if (!q.AllTime && q.From is { } f && q.ToExclusive is { } t0) ValidateRange(f, t0);
        if (q.CategoryGroup is not (null or "" or "uncategorized" or "other")) throw AppException.Validation(new { categoryGroup = "Nhóm danh mục không hợp lệ" });
        if (q.HasImages && !withImages) throw AppException.Forbidden("Bạn chưa được cấp quyền xem ảnh giao dịch");
        if (q.Type is { } ty && ty is < 1 or > 3) throw AppException.Validation(new { type = "Loại giao dịch không hợp lệ" });
        if (q.Q is { Length: > 100 }) throw AppException.Validation(new { q = "Tối đa 100 ký tự" });
        var page = Math.Max(1, q.Page);
        var pageSize = Math.Clamp(q.PageSize, 1, maxPageSize);
        var offset = Paging.Offset(page, pageSize); // kiểm tra trước mọi truy vấn
        var zone = Money.Zone(q.Tz);
        var settings = await SettingsAsync(owner, ct);

        List<Guid>? categoryIds = null;
        if (q.CategoryId is { } cid)
        {
            // Danh mục phải thuộc chủ dữ liệu; danh mục người khác → không có kết quả (không lộ dữ liệu)
            categoryIds = await db.Set<Category>().AsNoTracking().Where(c => c.UserId == owner && (c.Id == cid || c.ParentId == cid)).Select(c => c.Id).ToListAsync(ct);
            if (categoryIds.Count == 0) categoryIds = [Guid.Empty];
        }
        // Một bảng tỷ giá cho cả request: lọc nhóm "Khác" và tổng thu / chi dùng chung (trước đây nạp hai lần khi có categoryGroup).
        var rates = await RatesAsync(owner, ct);
        var group = string.IsNullOrEmpty(q.CategoryGroup) ? null : await GroupFilterAsync(owner, q, settings, zone, rates, ct);
        var query = Filtered(owner, q, categoryIds, group);
        var total = await query.CountAsync(ct);

        var missing = new SortedSet<string>();
        var sums = await query.Where(t => t.Type == TransactionType.Income || t.Type == TransactionType.Expense)
            .Select(t => new { t.Id, t.Type, t.Amount, t.CurrencyCode, t.OccurredAt }).ToListAsync(ct);
        decimal income = 0, expense = 0, incomeConv = 0, expenseConv = 0;
        var missingIds = new HashSet<Guid>();
        foreach (var s in sums)
        {
            var conv = rates.TryConvert(s.Amount, s.CurrencyCode, settings.BaseCurrency, Money.LocalDay(s.OccurredAt, zone));
            var v = conv ?? s.Amount; // thiếu tỷ giá → số gốc (như app), đếm riêng
            if (s.Type == TransactionType.Income) income += v; else expense += v;
            if (conv is null) { missing.Add(s.CurrencyCode.ToUpperInvariant()); missingIds.Add(s.Id); }
            else if (s.Type == TransactionType.Income) incomeConv += conv.Value;
            else expenseConv += conv.Value;
        }

        var rows = await query.OrderByDescending(t => t.OccurredAt).ThenByDescending(t => t.Id)
            .Skip(offset).Take(pageSize)
            .Select(t => new Row(t, EF.Property<long>(t, SyncService.SyncVersionProperty))).ToListAsync(ct);
        var items = await ToDtosAsync(owner, rows, withImages, ct);
        return new TransactionPageDto(items, total, page, pageSize, Money.Format(income), Money.Format(expense), settings.BaseCurrency, [.. missing], Money.Format(income - expense),
            missingIds.Count, Money.Format(incomeConv), Money.Format(expenseConv), items.Where(i => missingIds.Contains(i.Id)).Select(i => i.Id).ToList());
    }

    public async Task<TransactionDto> GetAsync(Guid owner, Guid id, CancellationToken ct)
        => await FindAsync(owner, id, true, ct) ?? throw AppException.NotFound("Không tìm thấy giao dịch");

    public Task<TransactionDto?> FindAsync(Guid owner, Guid id, CancellationToken ct) => FindAsync(owner, id, true, ct);

    /// <summary>Giao dịch của chủ dữ liệu (null nếu không có / thuộc người khác / đã xoá — không phân biệt để không lộ dữ liệu).</summary>
    public async Task<TransactionDto?> FindAsync(Guid owner, Guid id, bool withImages, CancellationToken ct)
    {
        var row = await db.Set<Transaction>().AsNoTracking().Where(t => t.Id == id && t.UserId == owner)
            .Select(t => new Row(t, EF.Property<long>(t, SyncService.SyncVersionProperty))).FirstOrDefaultAsync(ct);
        return row is null ? null : (await ToDtosAsync(owner, [row], withImages, ct))[0];
    }

    internal sealed record Row(Transaction T, long Version);

    private async Task<List<TransactionDto>> ToDtosAsync(Guid owner, List<Row> rows, bool withImages, CancellationToken ct)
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
        // Số ảnh: MỘT truy vấn nhóm cho cả trang (không truy vấn từng dòng, không nhúng nội dung ảnh)
        var images = withImages
            ? await TransactionImages(owner).Where(a => ids.Contains(a.OwnerId)).GroupBy(a => a.OwnerId).Select(g => new { g.Key, N = g.Count() }).ToDictionaryAsync(x => x.Key, x => x.N, ct)
            : null;
        return rows.Select(r =>
        {
            var t = r.T;
            var reason = LockReason(t) ?? (locks.TryGetValue(t.Id, out var l) ? l : null);
            return new TransactionDto(t.Id, (int)t.Type, Money.Format(t.Amount), t.CurrencyCode, t.AccountId, accNames.GetValueOrDefault(t.AccountId),
                t.ToAccountId, t.ToAccountId is { } ta ? accNames.GetValueOrDefault(ta) : null, Money.Format(t.ToAmount),
                t.CategoryId, t.CategoryId is { } c ? catNames.GetValueOrDefault(c) : null, t.OccurredAt, t.Note,
                r.Version.ToString(System.Globalization.CultureInfo.InvariantCulture), t.Revision, reason is null, reason, t.CreatedAt, t.UpdatedAt,
                images is null ? null : images.GetValueOrDefault(t.Id));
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
