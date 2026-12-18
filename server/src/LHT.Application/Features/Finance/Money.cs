using System.Globalization;

namespace LHT.Application.Features.Finance;

/// <summary>Chuyển đổi tiền / múi giờ dùng chung cho API web.</summary>
public static class Money
{
    /// <summary>Giới hạn số tiền (khớp SyncService.MaxMoney, decimal(19,4)).</summary>
    public const decimal Max = 999_999_999_999_999m;

    public static string Format(decimal v) => decimal.Round(v, 4).ToString("0.####", CultureInfo.InvariantCulture);

    public static string? Format(decimal? v) => v is { } x ? Format(x) : null;

    /// <summary>Đọc số tiền dạng chuỗi bất biến ("120000", "12.5"). Không nhận dấu phân cách nghìn.</summary>
    public static bool TryParse(string? s, out decimal value)
    {
        value = 0;
        if (string.IsNullOrWhiteSpace(s)) return false;
        return decimal.TryParse(s.Trim(), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out value);
    }

    private static readonly TimeZoneInfo Fallback = TimeZoneInfo.CreateCustomTimeZone("UTC+07", TimeSpan.FromHours(7), "UTC+07", "UTC+07");

    /// <summary>Múi giờ IANA (vd Asia/Ho_Chi_Minh). Không nhận ra → +07:00 (múi giờ mặc định của app).</summary>
    public static TimeZoneInfo Zone(string? id)
    {
        if (!string.IsNullOrWhiteSpace(id) && id.Length <= 64)
        {
            try { return TimeZoneInfo.FindSystemTimeZoneById(id); }
            catch (TimeZoneNotFoundException) { }
            catch (InvalidTimeZoneException) { }
        }
        try { return TimeZoneInfo.FindSystemTimeZoneById("Asia/Ho_Chi_Minh"); }
        catch (Exception) { return Fallback; }
    }

    public static DateOnly LocalDay(DateTimeOffset at, TimeZoneInfo zone) => DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(at, zone).DateTime);
}

/// <summary>
/// Bảng tỷ giá của một người dùng — cùng quy tắc với app (logic.dart tryConvert): tỷ giá hiệu lực mới nhất có ngày ≤ ngày giao dịch
/// (theo ngày địa phương), thử chiều thuận rồi chiều ngược; không có → null (không giả định 1:1).
/// </summary>
public sealed class RateTable
{
    private readonly Dictionary<(string, string), List<(DateOnly Date, decimal Rate)>> _pairs = new();

    public RateTable(IEnumerable<(string From, string To, DateOnly Date, decimal Rate, DateTimeOffset UpdatedAt)> rates)
    {
        foreach (var g in rates.Where(r => r.Rate > 0).GroupBy(r => (r.From.ToUpperInvariant(), r.To.ToUpperInvariant())))
            _pairs[g.Key] = g.OrderByDescending(r => r.Date).ThenByDescending(r => r.UpdatedAt).Select(r => (r.Date, r.Rate)).ToList();
    }

    private decimal? Pick(string from, string to, DateOnly day)
        => _pairs.TryGetValue((from, to), out var list) ? list.Where(r => r.Date <= day).Select(r => (decimal?)r.Rate).FirstOrDefault() : null;

    public decimal? TryConvert(decimal amount, string from, string to, DateOnly day)
    {
        from = from.ToUpperInvariant();
        to = to.ToUpperInvariant();
        if (from == to) return amount;
        if (Pick(from, to, day) is { } direct) return amount * direct;
        if (Pick(to, from, day) is { } inverse && inverse != 0) return amount / inverse;
        return null;
    }
}
