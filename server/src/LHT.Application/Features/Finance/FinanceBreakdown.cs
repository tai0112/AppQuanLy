using System.Linq.Expressions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;
using LHT.Application.Common;

namespace LHT.Application.Features.Finance;

public sealed partial class FinanceQueryService
{
    /// <summary>Khoảng tối đa của finance/breakdown (một kỳ tài chính ≤ 31 ngày; cho phép tới một quý).</summary>
    public const int MaxBreakdownDays = 93;

    /// <summary>Dòng trung gian cho truy vấn nhóm theo đoạn tuần (EF dịch thành CASE WHEN trên SQL Server).</summary>
    private sealed class BucketRow
    {
        public int Bucket { get; set; }
        public TransactionType Type { get; set; }
        public decimal Amount { get; set; }
    }

    /// <summary>
    /// Mốc các đoạn 7 ngày kể từ <paramref name="from"/> (00:00 địa phương mỗi 7 ngày, an toàn với đổi giờ), đoạn cuối kết thúc ở <paramref name="toExclusive"/>.
    /// Trả về n + 1 mốc cho n đoạn.
    /// </summary>
    public static List<DateTimeOffset> WeekBounds(DateTimeOffset from, DateTimeOffset toExclusive, TimeZoneInfo zone)
    {
        var bounds = new List<DateTimeOffset> { from };
        var startLocal = TimeZoneInfo.ConvertTime(from, zone).DateTime.Date;
        for (var k = 1; ; k++)
        {
            var local = DateTime.SpecifyKind(startLocal.AddDays(7 * k), DateTimeKind.Unspecified);
            var at = new DateTimeOffset(local, zone.GetUtcOffset(local));
            if (at >= toExclusive) break;
            bounds.Add(at);
        }
        bounds.Add(toExclusive);
        return bounds;
    }

    /// <summary>t => t.OccurredAt &lt; b1 ? 0 : t.OccurredAt &lt; b2 ? 1 : ... (n đoạn).</summary>
    private static Expression<Func<Transaction, BucketRow>> BucketProjection(List<DateTimeOffset> bounds)
    {
        var t = Expression.Parameter(typeof(Transaction), "t");
        var at = Expression.Property(t, nameof(Transaction.OccurredAt));
        Expression index = Expression.Constant(bounds.Count - 2);
        for (var i = bounds.Count - 3; i >= 0; i--)
        {
            // Tham số hoá mốc (không nhúng hằng chuỗi ngày vào SQL)
            var bound = bounds[i + 1];
            Expression<Func<DateTimeOffset>> boxed = () => bound;
            index = Expression.Condition(Expression.LessThan(at, boxed.Body), Expression.Constant(i), index);
        }
        var body = Expression.MemberInit(Expression.New(typeof(BucketRow)),
            Expression.Bind(typeof(BucketRow).GetProperty(nameof(BucketRow.Bucket))!, index),
            Expression.Bind(typeof(BucketRow).GetProperty(nameof(BucketRow.Type))!, Expression.Property(t, nameof(Transaction.Type))),
            Expression.Bind(typeof(BucketRow).GetProperty(nameof(BucketRow.Amount))!, Expression.Property(t, nameof(Transaction.Amount))));
        return Expression.Lambda<Func<Transaction, BucketRow>>(body, t);
    }

    /// <summary>
    /// Phân tích kỳ [from, toExclusive): thu / chi theo đoạn 7 ngày (kể cả đoạn rỗng) và theo nguồn tiền. Chỉ thu (2) và chi (1) — chuyển khoản nội bộ bị loại.
    /// Khoản bằng tiền chính: cộng bằng truy vấn nhóm trên SQL. Khoản ngoại tệ: quy đổi theo tỷ giá hiệu lực tới NGÀY ĐỊA PHƯƠNG của giao dịch như
    /// summary / trends (thiếu tỷ giá → cộng số gốc và báo trong MissingRateCurrencies).
    /// </summary>
    public async Task<FinanceBreakdownDto> BreakdownAsync(Guid owner, DateTimeOffset from, DateTimeOffset toExclusive, string? tz, CancellationToken ct)
    {
        db.SetCommandTimeout(ReportQueryTimeout);
        ValidateRange(from, toExclusive);
        if (toExclusive - from > TimeSpan.FromDays(MaxBreakdownDays)) throw AppException.Validation(new { toExclusive = $"Khoảng phân tích tối đa {MaxBreakdownDays} ngày" });
        var zone = Money.Zone(tz);
        var settings = await SettingsAsync(owner, ct);
        var baseCode = settings.BaseCurrency;
        var missing = new SortedSet<string>();
        var bounds = WeekBounds(from, toExclusive, zone);
        var n = bounds.Count - 1;

        var scope = db.Set<Transaction>().AsNoTracking()
            .Where(t => t.UserId == owner && t.OccurredAt >= from && t.OccurredAt < toExclusive && (t.Type == TransactionType.Income || t.Type == TransactionType.Expense));
        var inBase = scope.Where(t => t.CurrencyCode == baseCode);

        int incCount = 0, expCount = 0;
        var weekInc = new decimal[n];
        var weekExp = new decimal[n];
        var weekCnt = new int[n];
        var byWeek = await inBase.Select(BucketProjection(bounds)).GroupBy(r => new { r.Bucket, r.Type })
            .Select(g => new { g.Key.Bucket, g.Key.Type, Sum = g.Sum(x => x.Amount), N = g.Count() }).ToListAsync(ct);
        foreach (var r in byWeek)
        {
            if (r.Type == TransactionType.Income) { weekInc[r.Bucket] += r.Sum; incCount += r.N; } else { weekExp[r.Bucket] += r.Sum; expCount += r.N; }
            weekCnt[r.Bucket] += r.N;
        }

        var accInc = new Dictionary<Guid, decimal>();
        var accExp = new Dictionary<Guid, decimal>();
        var accCnt = new Dictionary<Guid, int>();
        void AddAcc(Guid id, TransactionType type, decimal v, int count)
        {
            var d = type == TransactionType.Income ? accInc : accExp;
            d[id] = d.GetValueOrDefault(id) + v;
            accCnt[id] = accCnt.GetValueOrDefault(id) + count;
        }
        var byAccount = await inBase.GroupBy(t => new { t.AccountId, t.Type })
            .Select(g => new { g.Key.AccountId, g.Key.Type, Sum = g.Sum(x => x.Amount), N = g.Count() }).ToListAsync(ct);
        foreach (var r in byAccount) AddAcc(r.AccountId, r.Type, r.Sum, r.N);

        // Ngoại tệ: thường rất ít dòng → đọc từng dòng để quy đổi đúng ngày
        var foreign = await scope.Where(t => t.CurrencyCode != baseCode)
            .Select(t => new { t.Type, t.Amount, t.CurrencyCode, t.OccurredAt, t.AccountId }).ToListAsync(ct);
        if (foreign.Count > 0)
        {
            var rates = await RatesAsync(owner, ct);
            foreach (var r in foreign)
            {
                var v = ToBase(rates, r.Amount, r.CurrencyCode, baseCode, r.OccurredAt, zone, missing);
                var i = bounds.FindLastIndex(b => b <= r.OccurredAt);
                i = Math.Clamp(i, 0, n - 1);
                if (r.Type == TransactionType.Income) { weekInc[i] += v; incCount++; } else { weekExp[i] += v; expCount++; }
                weekCnt[i]++;
                AddAcc(r.AccountId, r.Type, v, 1);
            }
        }

        var weeks = Enumerable.Range(0, n).Select(i => new WeekBucketDto(
            Money.LocalDay(bounds[i], zone), Money.LocalDay(bounds[i + 1].AddTicks(-1), zone), bounds[i], bounds[i + 1],
            Money.Format(weekInc[i]), Money.Format(weekExp[i]), weekCnt[i])).ToList();

        // Nguồn tiền: mọi nguồn chưa lưu trữ + nguồn lưu trữ / đã xoá có phát sinh trong kỳ
        var active = accCnt.Keys.ToList();
        var accounts = await db.Set<Account>().IgnoreQueryFilters().AsNoTracking()
            .Where(a => a.UserId == owner && ((a.DeletedAt == null && !a.IsArchived) || active.Contains(a.Id)))
            .OrderBy(a => a.SortOrder).ThenBy(a => a.Name)
            .Select(a => new { a.Id, a.Name, a.Type, a.Icon, a.Color, a.IsArchived, a.IncludeInTotal, a.DeletedAt }).ToListAsync(ct);
        var flows = accounts.Select(a => new AccountFlowDto(a.Id, a.Name, (int)a.Type, a.Icon, a.Color, a.IsArchived || a.DeletedAt != null, a.IncludeInTotal,
            Money.Format(accInc.GetValueOrDefault(a.Id)), Money.Format(accExp.GetValueOrDefault(a.Id)), accCnt.GetValueOrDefault(a.Id))).ToList();

        var income = weekInc.Sum();
        var expense = weekExp.Sum();
        return new FinanceBreakdownDto(from, toExclusive, baseCode, Money.Format(income), Money.Format(expense), Money.Format(income - expense), weekCnt.Sum(),
            weeks, flows, [.. missing], clock.GetUtcNow(), incCount, expCount);
    }
}
