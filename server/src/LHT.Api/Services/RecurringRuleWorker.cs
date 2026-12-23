using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Api.Services;

/// <summary>
/// Background service chạy mỗi giờ để tự động sinh giao dịch từ các quy tắc định kỳ đến hạn.
/// Dùng UUID v5 tất định theo (rule.Id, ngày) khớp hoàn toàn với Flutter client để chống trùng lặp tuyệt đối.
/// </summary>
public sealed class RecurringRuleWorker(IServiceScopeFactory scopeFactory, ILogger<RecurringRuleWorker> logger) : BackgroundService
{
    private static readonly Guid OidNamespace = Guid.Parse("6ba7b812-9dad-11d1-80b4-00c04fd430c8");

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Chờ ngắn lúc khởi động rồi chạy định kỳ mỗi 1 giờ
        try
        {
            await Task.Delay(TimeSpan.FromSeconds(15), stoppingToken);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await ProcessDueRulesAsync(stoppingToken);
            }
            // Lỗi của một lượt (kể cả timeout SQL) không được làm dừng API; chỉ thoát khi máy chủ đang dừng.
            catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
            {
                logger.LogError(ex, "Lỗi khi chạy RecurringRuleWorker");
            }
            try
            {
                await Task.Delay(TimeSpan.FromHours(1), stoppingToken);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    /// <summary>
    /// Sinh giao dịch cho mọi quy tắc đến hạn. Mỗi quy tắc xử lý và lưu RIÊNG (DbContext riêng): một quy tắc hỏng
    /// (tài khoản / danh mục chưa có trên máy chủ, dữ liệu mẫu sai…) chỉ bỏ qua chính nó, không chặn quy tắc của người khác.
    /// </summary>
    public async Task<int> ProcessDueRulesAsync(CancellationToken ct)
    {
        var now = DateTimeOffset.UtcNow;
        List<Guid> ruleIds;
        using (var scope = scopeFactory.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<IAppDbContext>();
            ruleIds = await db.Set<RecurringRule>().AsNoTracking()
                .Where(r => r.DeletedAt == null && r.IsActive && r.NextRunAt <= now)
                .Select(r => r.Id)
                .ToListAsync(ct);
        }

        var created = 0;
        foreach (var ruleId in ruleIds)
        {
            try
            {
                created += await ProcessRuleAsync(ruleId, now, ct);
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                logger.LogWarning(ex, "Bỏ qua quy tắc định kỳ {RuleId} ở lượt này do lỗi", ruleId);
            }
        }
        return created;
    }

    private async Task<int> ProcessRuleAsync(Guid ruleId, DateTimeOffset now, CancellationToken ct)
    {
        using var scope = scopeFactory.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<IAppDbContext>();
        var rule = await db.Set<RecurringRule>().FirstOrDefaultAsync(r => r.Id == ruleId && r.DeletedAt == null && r.IsActive && r.NextRunAt <= now, ct);
        if (rule is null || string.IsNullOrWhiteSpace(rule.RRule)) return 0;

        JsonElement tpl;
        try
        {
            tpl = JsonSerializer.Deserialize<JsonElement>(rule.TemplateJson);
        }
        catch
        {
            return 0;
        }

        if (!tpl.TryGetProperty("amount", out var amtEl) || !amtEl.TryGetDecimal(out var amount) || amount <= 0) return 0;
        if (!tpl.TryGetProperty("accountId", out var accEl) || accEl.ValueKind != JsonValueKind.String || !Guid.TryParse(accEl.GetString(), out var accountId)) return 0;

        // Tài khoản phải là của chính chủ quy tắc và đã có trên máy chủ (chưa đồng bộ lên → để lượt sau, không làm hỏng cả lô).
        var uid = rule.UserId;
        var fromCurrency = await db.Set<Account>().Where(a => a.Id == accountId && a.UserId == uid).Select(a => a.CurrencyCode).FirstOrDefaultAsync(ct);
        if (fromCurrency is null)
        {
            logger.LogInformation("Quy tắc định kỳ {RuleId}: tài khoản {AccountId} chưa có trên máy chủ, chờ lượt sau", rule.Id, accountId);
            return 0;
        }

        var txType = tpl.TryGetProperty("type", out var typeEl) && typeEl.TryGetInt32(out var tInt)
            ? (TransactionType)tInt
            : TransactionType.Expense;
        var currency = tpl.TryGetProperty("currencyCode", out var curEl) && curEl.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(curEl.GetString())
            ? curEl.GetString()!
            : fromCurrency; // mẫu không ghi tiền tệ → theo tài khoản nguồn
        Guid? toAccountId = tpl.TryGetProperty("toAccountId", out var toAccEl) && toAccEl.ValueKind == JsonValueKind.String && Guid.TryParse(toAccEl.GetString(), out var ta) ? ta : null;
        Guid? categoryId = tpl.TryGetProperty("categoryId", out var catEl) && catEl.ValueKind == JsonValueKind.String && Guid.TryParse(catEl.GetString(), out var cid) ? cid : null;
        // Tham chiếu không thuộc chủ quy tắc / chưa có trên máy chủ → bỏ tham chiếu đó (không vi phạm khoá ngoại).
        string? toCurrency = null;
        if (toAccountId is { } toId)
        {
            toCurrency = await db.Set<Account>().Where(a => a.Id == toId && a.UserId == uid).Select(a => a.CurrencyCode).FirstOrDefaultAsync(ct);
            if (toCurrency is null)
            {
                if (txType == TransactionType.Transfer) return 0; // chuyển khoản thiếu tài khoản nhận → chờ lượt sau
                toAccountId = null;
            }
        }
        if (txType == TransactionType.Transfer)
        {
            // NV02: tài khoản nhận phải có, khác tài khoản nguồn; tiền tệ mẫu phải khớp tài khoản nguồn → sai thì kỳ đứng chờ.
            if (toAccountId is null || toAccountId == accountId || !string.Equals(currency, fromCurrency, StringComparison.OrdinalIgnoreCase)) return 0;
        }
        var crossCurrency = txType == TransactionType.Transfer && toCurrency is not null && !string.Equals(fromCurrency, toCurrency, StringComparison.OrdinalIgnoreCase);
        int toDecimals = 4;
        if (crossCurrency)
        {
            var dec = await db.Set<Currency>().Where(c => c.UserId == uid && c.Code == toCurrency).Select(c => (int?)c.Decimals).FirstOrDefaultAsync(ct);
            toDecimals = dec ?? 4;
        }
        if (categoryId is { } catId && !await db.Set<Category>().AnyAsync(c => c.Id == catId && c.UserId == uid, ct)) categoryId = null;

        var note = tpl.TryGetProperty("note", out var noteEl) && noteEl.ValueKind == JsonValueKind.String ? noteEl.GetString() : null;
        var (location, latitude, longitude) = TemplateLocation(tpl);

        var created = 0;
        var due = rule.NextRunAt;
        var guard = 0;
        while (due <= now && guard++ < 60)
        {
            var dateKey = due.ToString("yyyy-MM-dd");
            var txId = CreateUuidV5(OidNamespace, $"recurring:{rule.Id.ToString().ToLowerInvariant()}:{dateKey}");

            var exists = await db.Set<Transaction>().IgnoreQueryFilters().AnyAsync(x => x.Id == txId, ct);
            if (!exists)
            {
                // NV02: chuyển khác tiền tệ → số tiền nhận theo tỷ giá hiệu lực tới NGÀY ĐẾN HẠN; thiếu tỷ giá thì kỳ này chờ
                // (không ghi nửa vời, không bỏ qua kỳ, không chạy tiếp các kỳ sau).
                decimal? toAmount = null;
                if (crossCurrency)
                {
                    toAmount = await ConvertAtAsync(db, uid, amount, fromCurrency, toCurrency!, DateOnly.FromDateTime(due.DateTime), toDecimals, ct);
                    if (toAmount is null)
                    {
                        logger.LogInformation("Quy tắc định kỳ {RuleId}: chờ tỷ giá {From}->{To} ngày {Due}", rule.Id, fromCurrency, toCurrency, dateKey);
                        break;
                    }
                }
                db.Set<Transaction>().Add(new Transaction
                {
                    Id = txId,
                    UserId = rule.UserId,
                    Type = txType,
                    Amount = amount,
                    CurrencyCode = currency,
                    AccountId = accountId,
                    ToAccountId = txType == TransactionType.Transfer ? toAccountId : null,
                    ToAmount = toAmount,
                    CategoryId = txType != TransactionType.Transfer ? categoryId : null,
                    OccurredAt = due,
                    Note = string.IsNullOrWhiteSpace(note) ? rule.Name : note,
                    Location = location,
                    Latitude = latitude,
                    Longitude = longitude,
                    RecurringRuleId = rule.Id,
                    UpdatedAt = now,
                });
                created++;
            }

            due = NextOccurrence(rule.RRule, due);
        }

        if (due != rule.NextRunAt || created > 0)
        {
            rule.NextRunAt = due;
            rule.UpdatedAt = now;
            await db.SaveChangesAsync(ct);
        }
        return created;
    }

    /// <summary>
    /// Map V2b — địa điểm cố định của mẫu, CÙNG quy tắc với app (<c>recurringTemplateLocation</c> trong app/lib/data/logic.dart; fixture chung
    /// tests/LHT.Tests/Fixtures/recurring_location_parity.json). Mẫu chỉ có địa điểm khi người dùng chủ động gắn; kỳ sinh ra mang đúng địa điểm đó.
    /// Tên cắt khoảng trắng (rỗng → không tên). Toạ độ (số hoặc chuỗi số) chỉ khi đủ hai trục, hữu hạn, trong −90…90 / −180…180 và khác (0,0);
    /// sai thì bỏ toạ độ, giữ tên. Không sửa giao dịch đã sinh trước đây.
    /// </summary>
    public static (string? Location, double? Latitude, double? Longitude) TemplateLocation(JsonElement tpl)
    {
        string? name = tpl.ValueKind == JsonValueKind.Object && tpl.TryGetProperty("location", out var locEl) && locEl.ValueKind == JsonValueKind.String
            ? locEl.GetString()!.Trim() : null;
        if (string.IsNullOrEmpty(name)) name = null;
        static double? Read(JsonElement t, string key)
        {
            if (t.ValueKind != JsonValueKind.Object || !t.TryGetProperty(key, out var el)) return null;
            if (el.ValueKind == JsonValueKind.Number && el.TryGetDouble(out var d)) return d;
            if (el.ValueKind == JsonValueKind.String && el.GetString() is { } s && !string.IsNullOrWhiteSpace(s))
                return double.TryParse(s.Trim(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var p) ? p : double.NaN;
            return null;
        }
        var lat = Read(tpl, "latitude");
        var lng = Read(tpl, "longitude");
        var ok = lat is { } a && lng is { } b && double.IsFinite(a) && double.IsFinite(b) && a is >= -90 and <= 90 && b is >= -180 and <= 180 && !(a == 0 && b == 0);
        return ok ? (name, lat, lng) : (name, null, null);
    }

    /// <summary>
    /// Quy đổi theo tỷ giá của người dùng hiệu lực tới hết ngày <paramref name="day"/> (không dùng tỷ giá tương lai);
    /// ưu tiên chiều thuận, sau đó chiều ngược — giống Finance.tryConvert phía app. Không có → null (không coi 1:1).
    /// </summary>
    public static async Task<decimal?> ConvertAtAsync(IAppDbContext db, Guid uid, decimal amount, string from, string to, DateOnly day, int decimals, CancellationToken ct)
    {
        var direct = await db.Set<ExchangeRate>().AsNoTracking()
            .Where(r => r.UserId == uid && r.FromCode == from && r.ToCode == to && r.Rate > 0 && r.EffectiveDate <= day)
            .OrderByDescending(r => r.EffectiveDate).Select(r => (decimal?)r.Rate).FirstOrDefaultAsync(ct);
        decimal? value = direct is { } d ? amount * d : null;
        if (value is null)
        {
            var inverse = await db.Set<ExchangeRate>().AsNoTracking()
                .Where(r => r.UserId == uid && r.FromCode == to && r.ToCode == from && r.Rate > 0 && r.EffectiveDate <= day)
                .OrderByDescending(r => r.EffectiveDate).Select(r => (decimal?)r.Rate).FirstOrDefaultAsync(ct);
            if (inverse is { } i) value = amount / i;
        }
        if (value is not { } v || v <= 0) return null;
        return Math.Round(v, Math.Clamp(decimals, 0, 8), MidpointRounding.AwayFromZero);
    }

    public static DateTimeOffset NextOccurrence(string rrule, DateTimeOffset from)
    {
        var parts = rrule.Split(';', StringSplitOptions.RemoveEmptyEntries)
            .Select(p => p.Split('=', 2))
            .Where(kv => kv.Length == 2)
            .ToDictionary(kv => kv[0].Trim().ToUpperInvariant(), kv => kv[1].Trim().ToUpperInvariant());

        var freq = parts.GetValueOrDefault("FREQ", "MONTHLY");
        var interval = parts.TryGetValue("INTERVAL", out var iv) && int.TryParse(iv, out var n) ? Math.Clamp(n, 1, 365) : 1;

        return freq switch
        {
            "DAILY" => from.AddDays(interval),
            "WEEKLY" => NextWeekly(from, parts.GetValueOrDefault("BYDAY"), interval),
            "MONTHLY" => AddMonthsClamped(from, interval, Anchor(parts)),
            "YEARLY" => AddMonthsClamped(from, 12 * interval, Anchor(parts)),
            _ => AddMonthsClamped(from, 1),
        };
    }

    /// <summary>NV06: ngày neo BYMONTHDAY (1–31); quy tắc cũ không có → null (giữ cách tính cũ, không đoán).</summary>
    private static int? Anchor(Dictionary<string, string> parts) =>
        parts.TryGetValue("BYMONTHDAY", out var v) && int.TryParse(v, out var d) && d is >= 1 and <= 31 ? d : null;

    private static DateTimeOffset NextWeekly(DateTimeOffset from, string? byDay, int interval)
    {
        if (string.IsNullOrWhiteSpace(byDay)) return from.AddDays(7 * interval);
        var map = new Dictionary<string, DayOfWeek>
        {
            ["MO"] = DayOfWeek.Monday,
            ["TU"] = DayOfWeek.Tuesday,
            ["WE"] = DayOfWeek.Wednesday,
            ["TH"] = DayOfWeek.Thursday,
            ["FR"] = DayOfWeek.Friday,
            ["SA"] = DayOfWeek.Saturday,
            ["SU"] = DayOfWeek.Sunday,
        };
        var days = byDay.Split(',').Select(s => map.GetValueOrDefault(s.Trim())).ToHashSet();
        if (days.Count == 0) return from.AddDays(7 * interval);

        static int IsoWeekday(DayOfWeek d) => d == DayOfWeek.Sunday ? 7 : (int)d;
        var fromIso = IsoWeekday(from.DayOfWeek);

        for (var offset = 1; offset <= 7; offset++)
        {
            var cand = from.AddDays(offset);
            var candIso = IsoWeekday(cand.DayOfWeek);
            if (candIso > fromIso && days.Contains(cand.DayOfWeek)) return cand;
            if (candIso <= fromIso)
            {
                var jump = cand.AddDays(7 * (interval - 1));
                for (var d = 0; d < 7; d++)
                {
                    var next = jump.AddDays(d);
                    if (days.Contains(next.DayOfWeek)) return next;
                }
            }
        }
        return from.AddDays(7 * interval);
    }

    private static DateTimeOffset AddMonthsClamped(DateTimeOffset from, int months, int? anchor = null)
    {
        var totalMonths = (from.Year * 12 + from.Month - 1) + months;
        var year = totalMonths / 12;
        var month = (totalMonths % 12) + 1;
        // Ngày đến hạn = min(ngày neo, ngày cuối tháng đích); giữ giờ và độ lệch múi giờ của kỳ trước (giờ địa phương).
        var day = Math.Min(anchor ?? from.Day, DateTime.DaysInMonth(year, month));
        return new DateTimeOffset(year, month, day, from.Hour, from.Minute, from.Second, from.Offset);
    }

    private static Guid CreateUuidV5(Guid namespaceId, string name)
    {
        var nsBytes = namespaceId.ToByteArray();
        SwapByteOrder(nsBytes);
        var nameBytes = Encoding.UTF8.GetBytes(name);
        var data = new byte[nsBytes.Length + nameBytes.Length];
        Buffer.BlockCopy(nsBytes, 0, data, 0, nsBytes.Length);
        Buffer.BlockCopy(nameBytes, 0, data, nsBytes.Length, nameBytes.Length);

        var hash = SHA1.HashData(data);
        var newGuid = new byte[16];
        Array.Copy(hash, 0, newGuid, 0, 16);
        newGuid[6] = (byte)((newGuid[6] & 0x0F) | (5 << 4));
        newGuid[8] = (byte)((newGuid[8] & 0x3F) | 0x80);
        SwapByteOrder(newGuid);
        return new Guid(newGuid);
    }

    private static void SwapByteOrder(byte[] guid)
    {
        (guid[0], guid[3]) = (guid[3], guid[0]);
        (guid[1], guid[2]) = (guid[2], guid[1]);
        (guid[4], guid[5]) = (guid[5], guid[4]);
        (guid[6], guid[7]) = (guid[7], guid[6]);
    }
}
