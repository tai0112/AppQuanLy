using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using AngleSharp.Html.Parser;
using LHT.Application.Features.Grocery;

namespace LHT.Infrastructure.Grocery;

/// <summary>Discovery reads public links only. Product prices always come from the existing detail adapter.</summary>
public static partial class WinMartDiscovery
{
    [GeneratedRegex(@"^/[A-Za-z0-9_-]+--c[0-9]+(\?page=[1-9][0-9]{0,3})?$")]
    private static partial Regex Category();

    public static bool IsIndex(string path) =>
        SourceConfigValidator.PathError(path) is null && (path == "/sitemap.xml" || Category().IsMatch(path));

    public static (List<string> Products, List<string> Categories) Read(string contents)
    {
        var links = new List<string>();
        if (contents.TrimStart().StartsWith("<?xml") || contents.TrimStart().StartsWith("<urlset"))
        {
            using var reader = XmlReader.Create(new StringReader(contents), new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 4_000_000
            });
            links.AddRange(XDocument.Load(reader).Descendants().Where(x => x.Name.LocalName == "loc").Select(x => x.Value.Trim()));
        }
        else if (contents.Contains('<'))
        {
            using var doc = new HtmlParser().ParseDocument(contents);
            links.AddRange(doc.QuerySelectorAll("a[href]").Select(a => a.GetAttribute("href")!));
        }
        else links.AddRange(contents.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries));

        var products = new SourceConfigDoc { Host = "winmart.vn" };
        WinMartCatalog.Extend(products, links);
        var categories = new HashSet<string>(StringComparer.Ordinal);
        foreach (var link in links)
            if (Uri.TryCreate(new Uri("https://winmart.vn/"), link, out var u)
                && u.Scheme == "https" && u.Host == "winmart.vn" && u.IsDefaultPort && u.UserInfo.Length == 0
                && Category().IsMatch(u.PathAndQuery))
                categories.Add(u.PathAndQuery);
        return (products.Paths, categories.Order(StringComparer.Ordinal).ToList());
    }

    public static async Task<int> DiscoverAsync(IGroceryFetcher fetch, string[] inputs,
        string folder, CancellationToken ct)
    {
        var cfg = GroceryCatalog.DefaultConfig("winmart")!;
        var seen = new HashSet<string>();
        var categories = new SortedSet<string>(StringComparer.Ordinal);
        var pending = new Queue<string>();
        int requests = 0, added = 0;
        foreach (var input in inputs)
        {
            if (IsIndex(input)) pending.Enqueue(input);
            else if (File.Exists(input) && new FileInfo(input).Length <= 4_000_000)
                Add(await File.ReadAllTextAsync(input, ct), null);
            else { Console.Error.WriteLine("Cần file HTML/XML/TXT ≤ 4 MB hoặc đường dẫn danh mục hợp lệ."); return 2; }
        }
        while (pending.TryDequeue(out var path) && requests < 20 && cfg.Paths.Count < SourceConfigValidator.MaxPaths)
        {
            if (!seen.Add(path)) continue;
            if (requests++ > 0) await Task.Delay(TimeSpan.FromSeconds(cfg.MinDelaySeconds), ct);
            var result = await fetch.FetchAsync(cfg.UrlFor(path, null), null, null, ct);
            if (result.Status != FetchStatus.Ok || result.Body == null || HtmlBits.LooksCaptcha(result.Body))
            {
                Console.Error.WriteLine($"Dừng tại {path}: {result.Status} {result.ErrorCode ?? "Nội dung bị chặn"}. Giữ danh sách cũ.");
                return 3;
            }
            Add(result.Body, path);
        }

        var bundled = WinMartCatalog.Extend(cfg, WinMartCatalog.Bundled());
        Directory.CreateDirectory(folder);
        await File.WriteAllLinesAsync(Path.Combine(folder, "categories.txt"), categories, ct);
        var json = SourceConfigValidator.Serialize(cfg);
        var output = Path.Combine(folder, "winmart.json");
        await File.WriteAllTextAsync(output + ".tmp", json, ct);
        File.Move(output + ".tmp", output, true);
        Console.WriteLine($"Trang mục đã tải: {requests}. Thêm từ đầu vào: {added}. Từ danh sách đi kèm: {bundled}. Tổng {cfg.Paths.Count} URL ứng viên (tối đa {SourceConfigValidator.MaxPaths}). {output}");
        if (inputs.Length > 0 && added == 0)
            Console.Error.WriteLine("Không tìm thấy URL sản phẩm mới từ đầu vào. Kiểm tra categories.txt hoặc dùng HTML đã hiển thị.");
        return 0;

        void Add(string text, string? path)
        {
            var data = Read(text);
            added += WinMartCatalog.Extend(cfg, data.Products);
            categories.UnionWith(data.Categories);
            // Follow page numbers of the requested category only, never traverse the whole site.
            if (path is null || path == "/sitemap.xml") return;
            foreach (var next in data.Categories)
                if (next.StartsWith(path.Split('?')[0] + "?page=", StringComparison.Ordinal) && seen.Add("queued:" + next))
                    pending.Enqueue(next);
        }
    }
}
