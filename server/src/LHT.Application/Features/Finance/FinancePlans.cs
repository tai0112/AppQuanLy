using System.Globalization;
using LHT.Application.Common;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Finance;

/// <summary>
/// Kế hoạch (đợt C web V4): định mức chi tiêu và hũ tiết kiệm — chỉ đọc. Quy tắc khớp app (logic.dart budgetRange / budgetStatus, jar_ledger.dart):
/// - Khoảng của định mức theo ngày địa phương của mốc <c>at</c>: ngày; tuần bắt đầu thứ Hai; tháng = kỳ tài chính (ngày bắt đầu kỳ của chủ dữ liệu);
///   năm dương lịch. Truy vấn [đầu, cuối) theo múi giờ <c>tz</c>.
/// - Đã chi = khoản CHI (loại 1; chuyển khoản / thu không tính) khớp phạm vi: tổng / danh mục (chính nó hoặc danh mục gốc của khoản chi) / nguồn tiền.
///   Quy đổi sang tiền của định mức theo tỷ giá hiệu lực tới ngày giao dịch; thiếu tỷ giá → không cộng 1:1, đếm riêng (NV05).
/// - Số dư hũ = tổng lịch sử nạp / rút còn hiệu lực (không có số dư nhập tay).
/// </summary>
public sealed partial class FinanceQueryService
{
    /// <summary>Khoảng ngày [First, EndExclusive) của định mức chứa ngày <paramref name="day"/> (khớp logic.dart budgetRange) + khoá kỳ khi chu kỳ tháng.</summary>
    public static (DateOnly First, DateOnly EndExclusive, string? PeriodKey) BudgetRange(BudgetPeriod period, DateOnly day, int startDay)
    {
        switch (period)
        {
            case BudgetPeriod.Day:
                return (day, day.AddDays(1), null);
            case BudgetPeriod.Week:
                var monday = day.AddDays(-(((int)day.DayOfWeek + 6) % 7));
                return (monday, monday.AddDays(7), null);
            case BudgetPeriod.Year:
                return (new DateOnly(day.Year, 1, 1), new DateOnly(day.Year + 1, 1, 1), null);
            default:
                var sd = startDay is >= 1 and <= 28 ? startDay : 1;
                var start = new DateOnly(day.Year, day.Month, sd);
                if (day < start) start = start.AddMonths(-1);
                return (start, start.AddMonths(1), $"{start.Year:D4}-{start.Month:D2}");
        }
    }

    /// <summary>00:00 giờ địa phương của ngày <paramref name="d"/> (an toàn với đổi giờ).</summary>
    public static DateTimeOffset LocalMidnight(DateOnly d, TimeZoneInfo zone)
    {
        var local = d.ToDateTime(TimeOnly.MinValue, DateTimeKind.Unspecified);
        return new DateTimeOffset(local, zone.GetUtcOffset(local));
    }

    private sealed record ExpRow(Guid Id, decimal Amount, string CurrencyCode, DateTimeOffset OccurredAt, Guid? CategoryId, Guid AccountId);

    private static decimal Pct(decimal part, decimal whole) => decimal.Round(part / whole * 100m, 2, MidpointRounding.AwayFromZero);

    private static string V(long version) => version.ToString(CultureInfo.InvariantCulture);

    /// <summary>
    /// Mức sử dụng mọi định mức của chủ dữ liệu tại mốc <paramref name="at"/> (mặc định: bây giờ), nhóm chi chưa có định mức của kỳ tài chính chứa
    /// mốc đó, tiêu đề còn lại / vượt và 5 khoản chi lớn nhất của kỳ. Một truy vấn khoản chi cho toàn bộ khoảng cần thiết (không truy vấn từng định mức).
    /// </summary>
    public async Task<BudgetOverviewDto> BudgetsAsync(Guid owner, DateTimeOffset? at, string? tz, CancellationToken ct)
    {
        var zone = Money.Zone(tz);
        var settings = await SettingsAsync(owner, ct);
        var baseCode = settings.BaseCurrency;
        var rates = await RatesAsync(owner, ct);
        var when = at ?? clock.GetUtcNow();
        var day = Money.LocalDay(when, zone);
        var (pFirst, pEnd, pKey) = BudgetRange(BudgetPeriod.Month, day, settings.MonthStartDay);
        var pFrom = LocalMidnight(pFirst, zone);
        var pTo = LocalMidnight(pEnd, zone);

        var budgets = await db.Set<Budget>().AsNoTracking().Where(b => b.UserId == owner).OrderBy(b => b.CreatedAt).ThenBy(b => b.Id)
            .Select(b => new { B = b, V = EF.Property<long>(b, SyncService.SyncVersionProperty) }).ToListAsync(ct);
        var ranges = budgets.ToDictionary(x => x.B.Id, x =>
        {
            var (f, e, k) = BudgetRange(x.B.Period, day, settings.MonthStartDay);
            return (First: f, End: e, Key: k, From: LocalMidnight(f, zone), To: LocalMidnight(e, zone));
        });
        var lo = ranges.Values.Select(r => r.From).Append(pFrom).Min();
        var hi = ranges.Values.Select(r => r.To).Append(pTo).Max();

        var rows = await db.Set<Transaction>().AsNoTracking()
            .Where(t => t.UserId == owner && t.Type == TransactionType.Expense && t.OccurredAt >= lo && t.OccurredAt < hi)
            .Select(t => new ExpRow(t.Id, t.Amount, t.CurrencyCode, t.OccurredAt, t.CategoryId, t.AccountId)).ToListAsync(ct);

        var cats = await CategoriesAsync(owner, ct);
        var catRefs = await db.Set<Category>().AsNoTracking().Where(c => c.UserId == owner && c.Type == CategoryType.Expense)
            .OrderBy(c => c.SortOrder).ThenBy(c => c.Name)
            .Select(c => new PlanRefDto(c.Id, c.Name, c.ParentId, c.Icon, c.Color, null, false)).ToListAsync(ct);
        var accRefs = await db.Set<Account>().AsNoTracking().Where(a => a.UserId == owner).OrderBy(a => a.SortOrder).ThenBy(a => a.Name)
            .Select(a => new PlanRefDto(a.Id, a.Name, null, a.Icon, a.Color, a.CurrencyCode, a.IsArchived)).ToListAsync(ct);
        var catById = catRefs.ToDictionary(c => c.Id);
        var accById = accRefs.ToDictionary(a => a.Id);

        var usage = new List<BudgetUsageDto>();
        var spentById = new Dictionary<Guid, decimal>();
        foreach (var x in budgets)
        {
            var b = x.B;
            var r = ranges[b.Id];
            decimal spent = 0;
            int count = 0, missing = 0;
            var pairs = new SortedSet<string>(StringComparer.Ordinal);
            foreach (var t in rows)
            {
                if (t.OccurredAt < r.From || t.OccurredAt >= r.To) continue;
                if (b.Scope == BudgetScope.Category && !(t.CategoryId == b.RefId || (b.RefId is { } rid && RootOf(t.CategoryId, cats) == rid))) continue;
                if (b.Scope == BudgetScope.Account && t.AccountId != b.RefId) continue;
                count++;
                var v = rates.TryConvert(t.Amount, t.CurrencyCode, b.CurrencyCode, Money.LocalDay(t.OccurredAt, zone));
                if (v is null)
                {
                    missing++;
                    pairs.Add($"{t.CurrencyCode.ToUpperInvariant()}→{b.CurrencyCode.ToUpperInvariant()}");
                }
                else spent += v.Value;
            }
            spentById[b.Id] = spent;
            var limit = b.LimitAmount;
            var ratio = limit > 0 ? Pct(spent, limit) : (decimal?)null;
            PlanRefDto? refDto = b.Scope switch
            {
                BudgetScope.Category when b.RefId is { } c => catById.GetValueOrDefault(c),
                BudgetScope.Account when b.RefId is { } a => accById.GetValueOrDefault(a),
                _ => null,
            };
            usage.Add(new BudgetUsageDto(b.Id, b.Name, (int)b.Scope, b.RefId, refDto?.Name, refDto?.Color, refDto?.Icon, (int)b.Period, b.CurrencyCode,
                Money.Format(limit), Money.Format(spent), Money.Format(limit - spent), ratio, IsOver(spent, limit),
                ratio is { } p && p >= b.WarnPercent, b.WarnPercent, b.IsActive, r.From, r.To, r.First, r.End.AddDays(-1), r.Key,
                count, missing, [.. pairs], V(x.V), b.Revision));
        }

        // Nhóm chi của kỳ chưa có định mức danh mục (đang bật) nào: theo danh mục gốc, quy đổi về tiền chính như tổng quan (thiếu tỷ giá → số gốc + cảnh báo).
        var missingBase = new SortedSet<string>();
        var periodRows = rows.Where(t => t.OccurredAt >= pFrom && t.OccurredAt < pTo).ToList();
        var covered = new HashSet<Guid>();
        foreach (var b in budgets.Select(x => x.B).Where(b => b.IsActive && b.Scope == BudgetScope.Category && b.RefId is not null))
        {
            covered.Add(b.RefId!.Value);
            if (RootOf(b.RefId, cats) is { } root) covered.Add(root);
        }
        var groups = new Dictionary<Guid, Agg>();
        var unc = new Agg();
        var inBase = new Dictionary<Guid, decimal>();
        foreach (var t in periodRows)
        {
            var v = ToBase(rates, t.Amount, t.CurrencyCode, baseCode, t.OccurredAt, zone, missingBase);
            inBase[t.Id] = v;
            if (RootOf(t.CategoryId, cats) is { } root)
            {
                if (!covered.Contains(root)) Bump(groups, root, v);
            }
            else { unc.Amount += v; unc.Count++; }
        }
        var unbudgeted = groups.OrderByDescending(g => g.Value.Amount).ThenBy(g => g.Key)
            .Select(g => new UnbudgetedDto(g.Key, cats[g.Key].Name, cats[g.Key].Color, catById.GetValueOrDefault(g.Key)?.Icon, Money.Format(g.Value.Amount), g.Value.Count))
            .ToList();
        if (unc.Count > 0) unbudgeted.Add(new UnbudgetedDto(null, "Chưa phân loại", null, null, Money.Format(unc.Amount), unc.Count));

        // Tiêu đề kỳ: định mức TỔNG theo tháng bằng tiền chính (ưu tiên, bản tạo sớm nhất) — không thì tổng các định mức danh mục theo tháng.
        BudgetHeadlineDto? headline = null;
        var monthly = budgets.Select(x => x.B).Where(b => b.IsActive && b.Period == BudgetPeriod.Month && string.Equals(b.CurrencyCode, baseCode, StringComparison.OrdinalIgnoreCase)).ToList();
        var total = monthly.FirstOrDefault(b => b.Scope == BudgetScope.Total);
        if (total is not null)
        {
            var s = spentById[total.Id];
            headline = new BudgetHeadlineDto("total", Money.Format(total.LimitAmount), Money.Format(s), Money.Format(total.LimitAmount - s), IsOver(s, total.LimitAmount), 1);
        }
        else if (monthly.Where(b => b.Scope == BudgetScope.Category).ToList() is { Count: > 0 } byCat)
        {
            var l = byCat.Sum(b => b.LimitAmount);
            var s = byCat.Sum(b => spentById[b.Id]);
            headline = new BudgetHeadlineDto("categories", Money.Format(l), Money.Format(s), Money.Format(l - s), IsOver(s, l), byCat.Count);
        }

        // 5 khoản chi lớn nhất của kỳ (xếp theo tiền chính, rồi thời điểm mới hơn)
        var topIds = periodRows.OrderByDescending(t => inBase[t.Id]).ThenByDescending(t => t.OccurredAt).ThenByDescending(t => t.Id).Take(5).Select(t => t.Id).ToList();
        var details = await db.Set<Transaction>().AsNoTracking().Where(t => t.UserId == owner && topIds.Contains(t.Id))
            .Select(t => new { t.Id, t.Amount, t.CurrencyCode, t.AccountId, t.CategoryId, t.OccurredAt, t.Note }).ToDictionaryAsync(t => t.Id, ct);
        var top = topIds.Where(details.ContainsKey).Select(id =>
        {
            var t = details[id];
            return new TopExpenseDto(t.Id, Money.Format(t.Amount), t.CurrencyCode, Money.Format(inBase[id]), t.AccountId, accById.GetValueOrDefault(t.AccountId)?.Name,
                t.CategoryId, t.CategoryId is { } c ? cats.GetValueOrDefault(c)?.Name : null, t.OccurredAt, t.Note);
        }).ToList();

        return new BudgetOverviewDto(when, pKey!, pFrom, pTo, baseCode, settings.MonthStartDay, usage, unbudgeted, headline, top, [.. missingBase],
            catRefs, accRefs, clock.GetUtcNow());
    }

    /// <summary>Đã vượt định mức: hạn mức &gt; 0 và đã chi ≥ hạn mức (app: budgets.dart <c>pct &gt;= 1</c> → "Vượt …", logic.dart <c>pct &gt;= 100</c> → "Đã vượt").</summary>
    public static bool IsOver(decimal spent, decimal limit) => limit > 0 && spent >= limit;

    /// <summary>Ngày bắt đầu kỳ + tiền tệ của chủ dữ liệu cho màn Kế hoạch (không gồm nguồn tiền / danh mục / giao dịch).</summary>
    public async Task<PlanLookupsDto> PlanLookupsAsync(Guid owner, CancellationToken ct)
    {
        var settings = await SettingsAsync(owner, ct);
        var currencies = await db.Set<Currency>().AsNoTracking().Where(c => c.UserId == owner).OrderBy(c => c.Code)
            .Select(c => new CurrencyDto(c.Code, c.Name, c.Symbol, c.Decimals, c.SymbolPosition == SymbolPosition.Before)).ToListAsync(ct);
        return new PlanLookupsDto(settings, currencies);
    }

    /// <summary>Có dữ liệu cho từng tab quản trị không (đếm, không trả nội dung). Phần không có quyền → null.</summary>
    public async Task<DataAvailabilityDto> AvailabilityAsync(Guid owner, bool budgets, bool jars, CancellationToken ct)
    {
        var tx = await db.Set<Transaction>().AsNoTracking().CountAsync(t => t.UserId == owner, ct);
        int? b = budgets ? await db.Set<Budget>().AsNoTracking().CountAsync(x => x.UserId == owner, ct) : null;
        int? j = jars ? await db.Set<SavingsJar>().AsNoTracking().CountAsync(x => x.UserId == owner, ct) : null;
        return new DataAvailabilityDto(tx, b, j);
    }

    // ------------------------------------------------------------------ Hũ tiết kiệm

    private sealed record JarStat(Guid JarId, decimal Sum, int Count, DateTimeOffset? Last);

    private static JarDto ToJarDto(SavingsJar j, long version, JarStat? s)
    {
        var bal = s?.Sum ?? 0;
        return new JarDto(j.Id, j.Name, j.Icon, j.Color, j.CurrencyCode, Money.Format(j.TargetAmount), Money.Format(bal),
            j.TargetAmount > 0 ? Pct(bal, j.TargetAmount) : null, j.Deadline, j.IsClosed, j.CompletedAt, j.Note, s?.Count ?? 0, s?.Last, V(version), j.Revision, j.CreatedAt);
    }

    private async Task<Dictionary<Guid, JarStat>> JarStatsAsync(Guid owner, List<Guid> jarIds, CancellationToken ct)
        => await db.Set<JarTransaction>().AsNoTracking().Where(t => t.UserId == owner && jarIds.Contains(t.JarId)).GroupBy(t => t.JarId)
            .Select(g => new JarStat(g.Key, g.Sum(x => x.Amount), g.Count(), g.Max(x => (DateTimeOffset?)x.OccurredAt))).ToDictionaryAsync(x => x.JarId, ct);

    /// <summary>Mọi hũ (chưa xoá) kèm số dư theo sổ; hũ đang mở trước. Kèm nguồn tiền chưa lưu trữ cho form nạp / rút.</summary>
    public async Task<JarListDto> JarsAsync(Guid owner, CancellationToken ct)
    {
        var settings = await SettingsAsync(owner, ct);
        var jars = await db.Set<SavingsJar>().AsNoTracking().Where(j => j.UserId == owner).OrderBy(j => j.IsClosed).ThenBy(j => j.CreatedAt).ThenBy(j => j.Id)
            .Select(j => new { J = j, V = EF.Property<long>(j, SyncService.SyncVersionProperty) }).ToListAsync(ct);
        var stats = await JarStatsAsync(owner, jars.Select(x => x.J.Id).ToList(), ct);
        var accounts = await db.Set<Account>().AsNoTracking().Where(a => a.UserId == owner && !a.IsArchived).OrderBy(a => a.SortOrder).ThenBy(a => a.Name)
            .Select(a => new PlanRefDto(a.Id, a.Name, null, a.Icon, a.Color, a.CurrencyCode, a.IsArchived)).ToListAsync(ct);
        return new JarListDto(settings.BaseCurrency, jars.Select(x => ToJarDto(x.J, x.V, stats.GetValueOrDefault(x.J.Id))).ToList(), accounts, clock.GetUtcNow());
    }

    /// <summary>Một hũ của chủ dữ liệu (null nếu không có / của người khác / đã xoá — không phân biệt).</summary>
    public async Task<JarDto?> FindJarAsync(Guid owner, Guid jarId, CancellationToken ct)
    {
        var x = await db.Set<SavingsJar>().AsNoTracking().Where(j => j.Id == jarId && j.UserId == owner)
            .Select(j => new { J = j, V = EF.Property<long>(j, SyncService.SyncVersionProperty) }).FirstOrDefaultAsync(ct);
        if (x is null) return null;
        var stats = await JarStatsAsync(owner, [jarId], ct);
        return ToJarDto(x.J, x.V, stats.GetValueOrDefault(jarId));
    }

    /// <summary>Lịch sử nạp / rút của hũ (mới nhất trước) với số dư chạy theo thời gian — cùng thứ tự đối soát của app (jar_ledger.dart audit).</summary>
    public async Task<JarLedgerDto> JarLedgerAsync(Guid owner, Guid jarId, CancellationToken ct)
    {
        var jar = await FindJarAsync(owner, jarId, ct) ?? throw AppException.NotFound("Không tìm thấy hũ tiết kiệm");
        var moves = await db.Set<JarTransaction>().AsNoTracking().Where(t => t.UserId == owner && t.JarId == jarId)
            .OrderBy(t => t.OccurredAt).ThenBy(t => t.CreatedAt).ThenBy(t => t.Id)
            .Select(t => new { t.Id, t.Amount, t.AccountId, t.Note, t.OccurredAt, t.OperationId }).ToListAsync(ct);
        var accIds = moves.Where(m => m.AccountId != null).Select(m => m.AccountId!.Value).Distinct().ToList();
        var names = await db.Set<Account>().IgnoreQueryFilters().AsNoTracking().Where(a => a.UserId == owner && accIds.Contains(a.Id)).ToDictionaryAsync(a => a.Id, a => a.Name, ct);
        decimal running = 0;
        var list = new List<JarMoveDto>(moves.Count);
        foreach (var m in moves)
        {
            running += m.Amount;
            list.Add(new JarMoveDto(m.Id, Money.Format(m.Amount), m.AccountId, m.AccountId is { } a ? names.GetValueOrDefault(a) : null, m.Note, m.OccurredAt,
                m.OperationId is not null, Money.Format(running)));
        }
        list.Reverse();
        return new JarLedgerDto(jar, list);
    }
}
