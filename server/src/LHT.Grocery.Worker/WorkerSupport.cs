using System.Globalization;
using System.Text;
using System.Text.Json;
using LHT.Application.Features.Grocery;
using Microsoft.Data.SqlClient;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Grocery.Worker;

public sealed class WorkerOptions
{
    /// <summary>Bật bộ lập lịch (xếp lượt theo giờ VN). Development mặc định TẮT.</summary>
    public bool SchedulerEnabled { get; set; }
    public int PollSeconds { get; set; } = 20;
    public int HeartbeatSeconds { get; set; } = 30;

    /// <summary>CSDL được phép ghi khi chạy lệnh *-dev (sync-dev, run-dev). Production không dùng danh sách này.</summary>
    public List<string> AllowedDevDatabases { get; set; } = ["LinTin_Grocery_Dev"];
}

/// <summary>Nguồn cấu hình cục bộ (grocery-sources.json) cho probe / offline — không cần SQL.</summary>
public sealed class LocalSource
{
    public string Key { get; set; } = "";
    public string Name { get; set; } = "";
    public string AdapterKey { get; set; } = "";
    public bool Fixture { get; set; }
    public SourceConfigDoc Config { get; set; } = new();
}

public static class LocalSources
{
    public static List<LocalSource> Load(string baseDir)
    {
        var path = Path.Combine(baseDir, "grocery-sources.json");
        var list = File.Exists(path)
            ? JsonSerializer.Deserialize<List<LocalSource>>(File.ReadAllText(path, Encoding.UTF8), SourceConfigValidator.Json) ?? []
            : [];
        // Nguồn mặc định chưa khai báo trong tệp → lấy cấu hình nháp của code (đã kiểm tra 13/12/2026)
        foreach (var s in GroceryCatalog.Sources.Where(s => s.AdapterKey != "csv-manual" && list.All(l => l.Key != s.Key)))
            if (GroceryCatalog.DefaultConfig(s.Key) is { } cfg) list.Add(new LocalSource { Key = s.Key, Name = s.Name, AdapterKey = s.AdapterKey, Config = cfg });
        return list;
    }
}

/// <summary>Tải "trang" từ thư mục fixture (manifest.json: URL → tệp). Không gọi mạng. Dùng cho offline, test, sync-dev --fixture.</summary>
public sealed class FixtureFetcher : IGroceryFetcher
{
    private readonly string _dir;
    private readonly Dictionary<string, string> _map;

    public FixtureFetcher(string dir)
    {
        _dir = Path.GetFullPath(dir);
        var manifest = Path.Combine(_dir, "manifest.json");
        if (!File.Exists(manifest)) throw new FileNotFoundException("Thiếu manifest.json trong thư mục fixture", manifest);
        _map = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(manifest, Encoding.UTF8)) ?? [];
    }

    public IReadOnlyCollection<string> Urls => _map.Keys;

    public Task<FetchResult> FetchAsync(Uri url, string? etag, string? lastModified, CancellationToken ct)
    {
        if (!_map.TryGetValue(url.ToString(), out var file)) return Task.FromResult(FetchResult.Error(FetchStatus.NotFound, Err.NotFound, 404));
        if (file.StartsWith("status:", StringComparison.Ordinal))
        {
            var code = int.Parse(file[7..], CultureInfo.InvariantCulture);
            return Task.FromResult(code switch
            {
                429 => FetchResult.Error(FetchStatus.RateLimited, Err.RateLimited, 429, TimeSpan.FromMinutes(45)),
                401 or 403 => FetchResult.Error(FetchStatus.Blocked, Err.Blocked, code),
                >= 500 => FetchResult.Error(FetchStatus.Transient, Err.Transient, code),
                _ => FetchResult.Error(FetchStatus.Failed, Err.Http, code),
            });
        }
        var path = Path.GetFullPath(Path.Combine(_dir, file));
        if (!path.StartsWith(_dir, StringComparison.Ordinal) || !File.Exists(path)) return Task.FromResult(FetchResult.Error(FetchStatus.NotFound, Err.NotFound, 404));
        var body = File.ReadAllText(path, Encoding.UTF8);
        var tag = "\"fx-" + body.Length.ToString(CultureInfo.InvariantCulture) + "\"";
        return Task.FromResult(etag == tag ? new FetchResult(FetchStatus.NotModified, 304, null, tag, null, null, null) : new FetchResult(FetchStatus.Ok, 200, body, tag, null, null, null));
    }
}

/// <summary>Ghi báo cáo lượt chạy: summary.json, offers.csv, errors.csv trong artifacts/grocery/reports/&lt;run-id&gt;/ (tách nhãn live / fixture).</summary>
public static class ReportWriter
{
    public static string Write(string root, RunReport r, SourceConfigDoc cfg, StoreScopeDoc store, string input, string commit)
    {
        var dir = Path.Combine(root, $"{r.StartedAt:yyyyMMddTHHmmssZ}-{r.SourceKey}-{r.Label}");
        Directory.CreateDirectory(dir);
        var ok = r.Pages.Where(p => p.Status == "ok").SelectMany(p => p.Listings.Select(l => (p, l))).ToList();
        var uniqueSku = ok.Select(x => x.l.Sku + "|" + x.l.Variant).Distinct().Count();
        var complete = ok.Where(x => x.l.Pack.For(null).Qty is not null || x.l.Pack.IsWeighed).Select(x => x.l.Sku).Distinct().Count();
        var groups = ok.Select(x => GroceryCatalog.AutoMatch(x.l.Name, GroceryCatalog.Products.Select(p => (p.Key, (string?)p.Keywords, p.Exclude))))
            .Where(k => k is not null).Distinct().ToList();
        var summary = new
        {
            label = r.Label,
            source = r.SourceKey,
            runKey = r.RunKey,
            parser = r.ParserVersion,
            commit,
            input,
            startedAtUtc = r.StartedAt,
            finishedAtUtc = r.FinishedAt,
            outcome = r.Outcome,
            stopCode = r.StopCode,
            pauseUntilUtc = r.PauseUntil,
            store = new { store.Code, store.Name, store.Region, store.Channel, store.BranchVerified },
            urlsTried = r.Pages.Count,
            urlsReachable = r.Pages.Count(p => p.HttpStatus is 200 or 304),
            pagesWithProduct = r.Pages.Count(p => p.Status == "ok"),
            uniqueSkus = uniqueSku,
            completeNamePricePack = complete,
            branchVerified = store.BranchVerified ? uniqueSku : 0,
            inStock = ok.Count(x => x.l.Availability == Avail.InStock),
            outOfStock = ok.Count(x => x.l.Availability == Avail.OutOfStock),
            availabilityUnknown = ok.Count(x => x.l.Availability == Avail.Unknown),
            unknownPrice = r.Pages.Count(p => p.ErrorCode is Err.PriceInvalid or Err.PriceMissing or Err.Placeholder),
            ingredientGroups = groups,
            errorsByCode = r.Pages.Where(p => p.ErrorCode is not null).GroupBy(p => p.ErrorCode!).ToDictionary(g => g.Key, g => g.Count()),
            note = r.Label == "fixture" ? "Dữ liệu GIẢ LẬP (fixture) — không phải kết quả crawl thật" : "Kết quả tải thật từ nguồn — mẫu nhỏ, chạy một lần, chưa chứng minh ổn định nhiều ngày",
        };
        File.WriteAllText(Path.Combine(dir, "summary.json"), JsonSerializer.Serialize(summary, new JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }), new UTF8Encoding(false));

        var csv = new StringBuilder("label,url,sku,variant,name,brand,price_vnd,list_price_vnd,availability,pack_qty,pack_unit,weighed,store_code,branch_verified,store_evidence,fetched_at_utc\n");
        foreach (var (p, l) in ok)
        {
            var (q, u) = l.Pack.For(null);
            csv.AppendJoin(',', [r.Label, Q(p.Url), Q(l.Sku), Q(l.Variant), Q(l.Name), Q(l.Brand), l.PriceVnd.ToString(CultureInfo.InvariantCulture),
                l.ListPriceVnd?.ToString(CultureInfo.InvariantCulture) ?? "", l.Availability, q?.ToString(CultureInfo.InvariantCulture) ?? "", u ?? "", l.Pack.IsWeighed ? "1" : "0",
                store.Code, store.BranchVerified ? "1" : "0", Q(l.Evidence), p.At.ToString("O", CultureInfo.InvariantCulture)]).Append('\n');
        }
        File.WriteAllText(Path.Combine(dir, "offers.csv"), csv.ToString(), new UTF8Encoding(true));

        var err = new StringBuilder("label,url,status,http,error_code,detail,at_utc\n");
        foreach (var p in r.Pages.Where(p => p.Status == "error" || (p.ItemErrors?.Count ?? 0) > 0))
        {
            err.AppendJoin(',', [r.Label, Q(p.Url), p.Status, p.HttpStatus.ToString(CultureInfo.InvariantCulture), p.ErrorCode ?? "", Q(p.Detail), p.At.ToString("O", CultureInfo.InvariantCulture)]).Append('\n');
            foreach (var ie in p.ItemErrors ?? [])
                err.AppendJoin(',', [r.Label, Q(p.Url), "item#" + ie.Index, "", ie.Code, Q(ie.Detail), p.At.ToString("O", CultureInfo.InvariantCulture)]).Append('\n');
        }
        File.WriteAllText(Path.Combine(dir, "errors.csv"), err.ToString(), new UTF8Encoding(true));
        return dir;
    }

    private static string Q(string? s) => s is null ? "" : "\"" + s.Replace("\"", "\"\"") + "\"";
}

public static class DevDbGuard
{
    /// <summary>Chỉ cho ghi khi DB nằm trong danh sách dev và máy chủ là máy cục bộ. Không in mật khẩu.</summary>
    public static string? Check(string? connectionString, IReadOnlyCollection<string> allowed)
    {
        if (string.IsNullOrWhiteSpace(connectionString)) return "Thiếu ConnectionStrings__Default";
        SqlConnectionStringBuilder b;
        try { b = new SqlConnectionStringBuilder(connectionString); }
        catch (ArgumentException) { return "Chuỗi kết nối không hợp lệ"; }
        var host = b.DataSource.Split(',')[0].Trim().ToLowerInvariant().Replace("tcp:", "");
        if (host is not ("localhost" or "127.0.0.1" or "(local)" or "." or "::1")) return $"Máy chủ SQL '{host}' không phải máy dev cục bộ";
        if (!allowed.Contains(b.InitialCatalog, StringComparer.OrdinalIgnoreCase)) return $"CSDL '{b.InitialCatalog}' không nằm trong Grocery:Worker:AllowedDevDatabases";
        if (b.UserID.Equals("sa", StringComparison.OrdinalIgnoreCase)) return "Không dùng tài khoản sa cho worker — dùng login riêng (scripts/grocery.sh setup-dev-db)";
        return null;
    }

    public static string Describe(string? cs)
    {
        try { var b = new SqlConnectionStringBuilder(cs); return $"{b.DataSource}/{b.InitialCatalog} (user {b.UserID})"; }
        catch (ArgumentException) { return "?"; }
    }
}

/// <summary>Ghi log ra tệp theo ngày (logs/grocery-yyyyMMdd.log), giữ 14 ngày. Nhẹ: một khoá, mở-ghi-đóng theo dòng; không ghi nội dung trang hay bí mật.</summary>
public sealed class FileLoggerProvider : ILoggerProvider
{
    private readonly string _dir;
    private readonly object _gate = new();
    private bool _broken;

    public FileLoggerProvider(string dir)
    {
        _dir = dir;
        try
        {
            Directory.CreateDirectory(dir);
            foreach (var f in Directory.GetFiles(dir, "grocery-*.log").Where(f => File.GetLastWriteTimeUtc(f) < DateTime.UtcNow.AddDays(-14))) File.Delete(f);
        }
        catch { _broken = true; }
    }

    public ILogger CreateLogger(string categoryName) => new FileLogger(this, categoryName);
    public void Dispose() { }

    private void Write(string line)
    {
        if (_broken) return;
        lock (_gate)
        {
            try { File.AppendAllText(Path.Combine(_dir, $"grocery-{DateTime.Now:yyyyMMdd}.log"), line + Environment.NewLine); }
            catch { _broken = true; }
        }
    }

    private sealed class FileLogger(FileLoggerProvider p, string cat) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel level) => level >= LogLevel.Information;
        public void Log<TState>(LogLevel level, EventId id, TState state, Exception? ex, Func<TState, Exception?, string> fmt)
        {
            if (!IsEnabled(level)) return;
            var short_ = cat[(cat.LastIndexOf('.') + 1)..];
            p.Write($"{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss zzz} {level.ToString()[..4].ToUpperInvariant()} {short_}: {fmt(state, ex)}{(ex is null ? "" : " | " + ex.GetType().Name + ": " + ex.Message)}");
        }
    }
}
