using System.Text.RegularExpressions;

namespace LHT.Application.Features.Grocery;

/// <summary>Chỉ lưu đường dẫn ứng viên. Giá và tình trạng hàng phải đọc từ từng trang chi tiết.</summary>
public static partial class WinMartCatalog
{
    [GeneratedRegex(@"^/products/[a-zA-Z0-9._-]+--s([0-9]+)$", RegexOptions.CultureInvariant)]
    private static partial Regex Product();

    public static string? ProductPath(string? link)
    {
        if (string.IsNullOrWhiteSpace(link) || link.Length > 2048 ||
            !Uri.TryCreate(new Uri("https://winmart.vn/"), link, out var u) ||
            u.Scheme != "https" || u.Host != "winmart.vn" || !u.IsDefaultPort || u.UserInfo.Length != 0)
            return null;
        var path = u.AbsolutePath.TrimEnd('/');
        return SourceConfigValidator.PathError(path) == null && Product().IsMatch(path) ? path : null;
    }

    public static IEnumerable<string> Bundled()
    {
        using var input = typeof(WinMartCatalog).Assembly.GetManifestResourceStream("winmart-links.txt")
            ?? throw new InvalidOperationException("Thiếu winmart-links.txt");
        using var reader = new StreamReader(input);
        while (reader.ReadLine() is { } line) yield return line;
    }

    // Không thay đổi danh sách đang chạy. Người quản trị phải duyệt bản nháp mới.
    public static int Extend(SourceConfigDoc cfg, IEnumerable<string> links)
    {
        if (cfg.Host != "winmart.vn") throw new ArgumentException("Chỉ dùng cho winmart.vn");
        var ids = new HashSet<string>(StringComparer.Ordinal);
        foreach (var old in cfg.Paths)
            if (ProductPath(old) is { } p) ids.Add(Product().Match(p).Groups[1].Value);
        int count = 0;
        foreach (var link in links)
        {
            if (cfg.Paths.Count >= SourceConfigValidator.MaxPaths) break;
            if (ProductPath(link) is not { } path || !ids.Add(Product().Match(path).Groups[1].Value)) continue;
            cfg.Paths.Add(path);
            count++;
        }
        cfg.MaxPages = cfg.Paths.Count;
        return count;
    }
}
