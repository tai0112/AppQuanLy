using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace LHT.Application.Features.Grocery;

/// <summary>Xử lý chữ cho Đi chợ: bỏ dấu, đọc giá VND, đọc quy cách gói từ tên. Sai giá → trả null (báo lỗi rõ), không đoán.</summary>
public static partial class GroceryText
{
    /// <summary>Chữ thường, bỏ dấu tiếng Việt (đ → d), gộp khoảng trắng.</summary>
    public static string Fold(string? s)
    {
        if (string.IsNullOrWhiteSpace(s)) return "";
        var norm = s.Trim().ToLowerInvariant().Replace('đ', 'd').Normalize(NormalizationForm.FormD);
        var sb = new StringBuilder(norm.Length);
        foreach (var c in norm)
            if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark) sb.Append(c);
        return Spaces().Replace(sb.ToString().Normalize(NormalizationForm.FormC), " ");
    }

    /// <summary>
    /// Đọc giá VND: "38.700 ₫", "38,700đ", "38700", "38 700 VND". VND không có phần lẻ: nhóm sau dấu phân tách phải đủ 3 chữ số,
    /// "38.70" / "38,5" / âm / 0 / quá 100 triệu → null.
    /// </summary>
    public static long? ParseVnd(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var t = Fold(text).Replace("vnd", "").Replace("₫", "").Replace("dong", "").Trim();
        if (t.EndsWith('d')) t = t[..^1].Trim();
        if (t.Length == 0 || t.StartsWith('-')) return null;
        var m = VndPattern().Match(t);
        if (!m.Success) return null;
        var digits = m.Value.Replace(".", "").Replace(",", "").Replace(" ", "");
        if (!long.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var v)) return null;
        return v is > 0 and < 100_000_000 ? v : null;
    }

    /// <summary>Giá dạng số trong JSON (38700 hoặc 38700.0). Có phần lẻ thật / ≤ 0 → null.</summary>
    public static long? VndFromNumber(decimal? n)
    {
        if (n is not { } d || d <= 0 || d >= 100_000_000 || d != decimal.Truncate(d)) return null;
        return (long)d;
    }

    /// <summary>
    /// Đọc quy cách từ tên + đơn vị bán: "hộp 10 quả" → 10 quả; "túi 5kg" → 5000 g; "500g" → 500 g; "1L" → 1000 ml; "combo 2 hộp" → 2 gói;
    /// đơn vị bán KG → hàng cân ký. Không suy ra khi không có số rõ ràng.
    /// </summary>
    public static PackInfo ParsePack(string name, string? uom = null)
    {
        var f = " " + Fold(name).Replace(",", ".") + " ";
        decimal? pieces = null, grams = null, ml = null;
        var count = 1;

        var mp = PiecesPattern().Match(f);
        if (mp.Success) pieces = decimal.Parse(mp.Groups["n"].Value, CultureInfo.InvariantCulture);
        else
        {
            var mp2 = PiecesAfterPattern().Match(f);
            if (mp2.Success) pieces = decimal.Parse(mp2.Groups["n"].Value, CultureInfo.InvariantCulture);
        }

        // "60g/quả" là khối lượng mỗi quả, không phải khối lượng gói
        var mw = WeightPattern().Matches(f).FirstOrDefault(x => !f[(x.Index + x.Length)..].TrimStart().StartsWith('/'));
        if (mw is not null)
        {
            var n = decimal.Parse(mw.Groups["n"].Value, CultureInfo.InvariantCulture);
            var u = mw.Groups["u"].Value;
            if (u is "kg") grams = n * 1000;
            else if (u is "g" or "gr" or "gram" or "gam") grams = n;
            else if (u is "l" or "lit" or "lít") ml = n * 1000;
            else if (u is "ml") ml = n;
        }

        var mc = MultiPattern().Match(f);
        if (mc.Success) count = Math.Clamp(int.Parse(mc.Groups["n"].Value, CultureInfo.InvariantCulture), 1, 50);
        else
        {
            var mx = TimesPattern().Match(f);
            if (mx.Success) count = Math.Clamp(int.Parse(mx.Groups["n"].Value, CultureInfo.InvariantCulture), 1, 50);
        }

        var u0 = Fold(uom);
        var weighed = u0 is "kg" or "gam" or "g";
        if (weighed)
        {
            // Giá theo 1 kg (hoặc 1 g) — lượng thực tế theo lần cân
            grams = u0 == "kg" ? 1000 : 1;
            pieces = null;
            count = 1;
        }
        var bunch = !weighed && grams is null && (" " + f).Contains(" bo ");
        return new PackInfo(pieces, grams, ml, count, weighed, bunch);
    }

    /// <summary>Khớp từ khoá (đã bỏ dấu, phân tách |) theo ranh giới từ.</summary>
    public static bool MatchesAny(string folded, string? keywords)
    {
        if (string.IsNullOrWhiteSpace(keywords)) return false;
        var hay = " " + folded + " ";
        foreach (var k in keywords.Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            if (hay.Contains(" " + Fold(k) + " ", StringComparison.Ordinal)) return true;
        return false;
    }

    /// <summary>Định dạng 38700 → "38.700đ".</summary>
    public static string Vnd(long v) => v.ToString("#,0", CultureInfo.InvariantCulture).Replace(',', '.') + "đ";

    [GeneratedRegex(@"\s+")] private static partial Regex Spaces();
    [GeneratedRegex(@"^\d{1,3}([., ]\d{3})*$|^\d+$")] private static partial Regex VndPattern();
    [GeneratedRegex(@"\b(?:hop|gio|vi|khay)\s+(?<n>\d{1,3})(?!\s*(?:kg|gr|gram|gam|g|ml|lit|l)\b)(?:\s*(?:qua|trung))?\b")] private static partial Regex PiecesPattern();
    [GeneratedRegex(@"\b(?<n>\d{1,3})\s*(?:qua|trung)\b")] private static partial Regex PiecesAfterPattern();
    [GeneratedRegex(@"(?<![\d.])(?<n>\d+(?:\.\d+)?)\s*(?<u>kg|gr|gram|gam|g|ml|lit|lít|l)(?![a-z])")] private static partial Regex WeightPattern();
    [GeneratedRegex(@"\b(?:combo|bo|loc)\s+(?<n>\d{1,2})\s+(?:hop|goi|tui|chai|lon|vi|khay)\b")] private static partial Regex MultiPattern();
    [GeneratedRegex(@"\b(?<n>\d{1,2})\s*x\s*\d")] private static partial Regex TimesPattern();
}
