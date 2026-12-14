using System.Globalization;
using System.Text;
using LHT.Application.Abstractions;
using LHT.Application.Features.Grocery;
using LHT.Domain.Entities;
using LHT.Grocery.Worker;
using LHT.Infrastructure;
using LHT.Infrastructure.Grocery;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

// LHT.Grocery.Worker — thu thập giá Đi chợ. Một mã nguồn net10.0 cho Linux (dev, thử) và Windows Server (dịch vụ LinTinGrocery).
//   --once --dry-run --source winmart --limit 20      tải thật, KHÔNG tạo DbContext, không ghi hàng đợi (probe)
//   --once --source winmart [--fixture DIR]           một lượt có ghi SQL (lệnh *-dev thêm --require-dev-db)
//   --offline --budget 150000 --fixture DIR           gợi ý giỏ từ fixture, không mạng, không SQL
//   --status                                          chỉ đọc SQL: nguồn, lượt, nhịp sống
//   (không tham số) / --loop                          chạy liên tục: nhịp sống, lịch, nhận lượt (dịch vụ)
// Mã thoát: 0 đạt · 2 cấu hình / tham số sai · 3 nguồn chặn / hoãn · 4 không có bản ghi đạt · 5 lỗi CSDL.

Console.OutputEncoding = Encoding.UTF8;
Cli cli;
try { cli = Cli.Parse(args); }
catch (Exception ex) when (ex is ArgumentException or FormatException or OverflowException)
{
    Console.Error.WriteLine($"Tham số không hợp lệ. {ex.Message}");
    return 2;
}
if (cli.Help) { Console.WriteLine(Cli.Usage); return 0; }

if (cli.Offset < 0 || (cli.Offset > 0 && (!cli.Once || !cli.DryRun || cli.Discover)) || cli.Limit is <= 0)
{
    Console.Error.WriteLine("Cần limit dương. Offset chỉ dành cho probe và phải không âm.");
    return 2;
}
if (cli.Catalog != null && (cli.Source != "winmart" || !cli.Once || !(cli.DryRun || (cli.BootstrapDev && cli.RequireDevDb))))
{
    Console.Error.WriteLine("--catalog chỉ dùng khi probe hoặc sync-dev WinMart.");
    return 2;
}
var settings = new HostApplicationBuilderSettings { Args = cli.HostArgs, ContentRootPath = AppContext.BaseDirectory };
var builder = Host.CreateApplicationBuilder(settings);
builder.Logging.ClearProviders();
builder.Logging.AddSimpleConsole(o => { o.SingleLine = true; o.TimestampFormat = "HH:mm:ss "; o.UseUtcTimestamp = false; });
builder.Logging.AddProvider(new FileLoggerProvider(Path.Combine(AppContext.BaseDirectory, "logs")));
builder.Logging.AddFilter("Microsoft.EntityFrameworkCore", LogLevel.Warning);
builder.Logging.AddFilter("System.Net.Http.HttpClient", LogLevel.Warning);
if (OperatingSystem.IsWindows()) builder.Services.AddWindowsService(o => o.ServiceName = "LinTinGrocery");

var config = builder.Configuration;
builder.Services.Configure<WorkerOptions>(config.GetSection("Grocery:Worker"));
var fetchOpt = config.GetSection("Grocery:Fetch").Get<GroceryFetchOptions>() ?? new GroceryFetchOptions();
fetchOpt.ApprovedHosts = config.GetSection("Grocery:ApprovedHosts").Get<List<string>>() ?? [];
fetchOpt.BlockedHosts = config.GetSection("Grocery:BlockedHosts").Get<List<string>>() ?? [];
var needsDb = !(cli.DryRun || cli.Offline);
// Có SQL: miền chỉ được tải sau khi cổng chính sách miền (SQL, dùng chung mọi worker) cho phép. Probe / offline: danh sách cục bộ.
var hostAllow = new GroceryHostAllowList();
if (needsDb) fetchOpt.AllowList = hostAllow;
builder.Services.AddSingleton(hostAllow);
builder.Services.AddSingleton<IGroceryHtml, AngleSharpGroceryHtml>();
builder.Services.AddSingleton(TimeProvider.System);
builder.Services.AddGroceryAdapters();
builder.Services.AddHttpClient("grocery", c => c.Timeout = Timeout.InfiniteTimeSpan).ConfigurePrimaryHttpMessageHandler(SafeGroceryFetcher.CreateHandler);
builder.Services.AddSingleton<IGroceryFetcher>(sp => cli.Fixture is { } fx
    ? new FixtureFetcher(fx)
    : new SafeGroceryFetcher(sp.GetRequiredService<IHttpClientFactory>().CreateClient("grocery"), fetchOpt, sp.GetRequiredService<TimeProvider>()));
builder.Services.AddSingleton(sp => new GroceryRunner(sp.GetRequiredService<IGroceryFetcher>(), sp.GetServices<IGrocerySourceAdapter>(), sp.GetRequiredService<TimeProvider>(),
    cli.Fixture is not null ? (_, _) => Task.CompletedTask : null));

var cs = config.GetConnectionString("Default");
if (needsDb)
{
    if (string.IsNullOrWhiteSpace(cs))
    {
        const string msg = "Thiếu ConnectionStrings:Default — tạo appsettings.Production.json cạnh LHT.Grocery.Worker.exe (hoặc biến môi trường ConnectionStrings__Default).";
        Console.Error.WriteLine(msg);
        StartupLog.Error(msg); // chạy dưới dạng dịch vụ không có console → ghi ra logs để quản trị đọc được
        return 2;
    }
    var allowed = config.GetSection("Grocery:Worker:AllowedDevDatabases").Get<List<string>>() ?? ["LinTin_Grocery_Dev"];
    if (cli.RequireDevDb && DevDbGuard.Check(cs, allowed) is { } why) { Console.Error.WriteLine($"Từ chối: {why}. Lệnh *-dev chỉ ghi vào CSDL dev đã cấu hình."); return 2; }
    builder.Services.AddInfrastructure(config);
    builder.Services.AddGroceryCore(config);
    builder.Services.AddScoped(sp => new GroceryHostGate(sp.GetRequiredService<IAppDbContext>(), sp.GetRequiredService<IOptionsMonitor<GroceryOptions>>(),
        sp.GetRequiredService<TimeProvider>(), sp.GetRequiredService<GroceryHostAllowList>(), cli.Fixture is not null ? (_, _) => Task.CompletedTask : null));
    builder.Services.AddScoped(sp => new GroceryV3Executor(sp.GetRequiredService<IAppDbContext>(), sp.GetRequiredService<GroceryJobQueue>(),
        sp.GetRequiredService<GroceryIngestService>(), sp.GetRequiredService<GroceryRunner>(), sp.GetRequiredService<IGroceryFetcher>(),
        sp.GetRequiredService<GroceryHostGate>(), sp.GetRequiredService<IGroceryHtml>(), sp.GetRequiredService<TimeProvider>()));
    builder.Services.AddScoped(sp => new GroceryJobExecutor(sp.GetRequiredService<IAppDbContext>(), sp.GetRequiredService<GroceryJobQueue>(),
        sp.GetRequiredService<GroceryIngestService>(), sp.GetRequiredService<GroceryRunner>(), sp.GetRequiredService<TimeProvider>())
    {
        DelayOverride = cli.Fixture is not null ? _ => TimeSpan.Zero : null,
        FixtureMode = cli.Fixture is not null,
        V3 = sp.GetRequiredService<GroceryV3Executor>(),
        HostGate = sp.GetRequiredService<GroceryHostGate>(),
        Images = sp.GetRequiredService<GroceryImageService>(),
        Fetcher = sp.GetRequiredService<IGroceryFetcher>(),
    });
    if (cli.Loop) builder.Services.AddHostedService<GroceryWorkerService>();
}

using var host = builder.Build();
var log = host.Services.GetRequiredService<ILoggerFactory>().CreateLogger("Grocery");
using var cts = new CancellationTokenSource();
// Chế độ liên tục: Ctrl+C / SIGTERM do Host xử lý (dừng dịch vụ an toàn). Chế độ một lượt: Ctrl+C huỷ lượt đang chạy.
if (!cli.Loop) Console.CancelKeyPress += (_, e) => { e.Cancel = true; cts.Cancel(); };

try
{
    if (cli.Discover)
        return await WinMartDiscovery.DiscoverAsync(host.Services.GetRequiredService<IGroceryFetcher>(),
            cli.Inputs.ToArray(), cli.ReportDir ?? "discovery", cts.Token);
    if (cli.Loop)
    {
        log.LogInformation("Chế độ liên tục — CSDL {Db}. Ctrl+C để dừng.", DevDbGuard.Describe(cs));
        await host.RunAsync();
        return 0;
    }
    if (cli.Offline) return await Commands.OfflineAsync(host.Services, cli, cts.Token);
    if (cli.Status) return await Commands.StatusAsync(host.Services, cts.Token);
    if (cli.Once && cli.DryRun) return await Commands.ProbeAsync(host.Services, cli, cts.Token);
    if (cli.Once) return await Commands.SyncAsync(host.Services, cli, cts.Token);
    Console.Error.WriteLine(Cli.Usage);
    return 2;
}
catch (Exception ex) when (ex is IOException or InvalidDataException or System.Xml.XmlException or System.Text.Json.JsonException or UnauthorizedAccessException)
{
    Console.Error.WriteLine($"Không đọc/ghi được dữ liệu: {ex.Message}");
    return 2;
}
catch (LHT.Application.Common.AppException ex)
{
    Console.Error.WriteLine($"Từ chối ({ex.Code}): {ex.Message}");
    return 2;
}
catch (Microsoft.Data.SqlClient.SqlException ex)
{
    Console.Error.WriteLine($"Lỗi CSDL ({ex.Number}): {ex.Message}");
    return 5;
}
catch (OperationCanceledException)
{
    Console.Error.WriteLine("Đã dừng theo yêu cầu.");
    return 130;
}

public sealed class Cli
{
    public bool Discover;
    public string? Catalog;
    public List<string> Inputs = [];
    public bool Once, DryRun, Offline, Status, Loop, RequireDevDb, BootstrapDev, Help;
    public string? Source, Fixture, ReportDir, Store, RunKey;
    public int? Limit;
    public int Offset;
    public long Budget;
    public int People = 2, Meals = 1, Reserve = 10;
    public string[] HostArgs = [];

    public const string Usage = """
        LHT.Grocery.Worker
          --discover-winmart [--input <file hoặc /sitemap.xml hoặc /...--c123>] [--report-dir DIR]
          --once --dry-run --source <mã> [--catalog FILE] [--offset N] [--limit N] [--store <mã>] [--fixture DIR] [--report-dir DIR]
          --once --source <mã> [--catalog FILE] [--limit N] [--fixture DIR] [--run-key K] [--require-dev-db] [--bootstrap-dev] [--report-dir DIR]
          --offline --budget <VND> --fixture DIR [--people N] [--meals N] [--reserve P] [--report-dir DIR]
          --status
          --loop                    (mặc định khi không có tham số — dùng cho dịch vụ)
        """;

    public static Cli Parse(string[] args)
    {
        var c = new Cli();
        var rest = new List<string>();
        for (var i = 0; i < args.Length; i++)
        {
            string Next() => i + 1 < args.Length ? args[++i] : throw new ArgumentException($"Thiếu giá trị cho {args[i]}");
            switch (args[i])
            {
                case "--discover-winmart": c.Discover = c.Once = c.DryRun = true; break;
                case "--input": c.Inputs.Add(Next()); break;
                case "--catalog": c.Catalog = Next(); break;
                case "--once": c.Once = true; break;
                case "--dry-run": c.DryRun = true; break;
                case "--offline": c.Offline = true; break;
                case "--status": c.Status = true; break;
                case "--loop": c.Loop = true; break;
                case "--require-dev-db": c.RequireDevDb = true; break;
                case "--bootstrap-dev": c.BootstrapDev = true; break;
                case "--help" or "-h": c.Help = true; break;
                case "--source": c.Source = Next(); break;
                case "--fixture": c.Fixture = Path.GetFullPath(Next()); break;
                case "--report-dir": c.ReportDir = Path.GetFullPath(Next()); break;
                case "--store": c.Store = Next(); break;
                case "--run-key": c.RunKey = Next(); break;
                case "--limit": c.Limit = int.Parse(Next(), CultureInfo.InvariantCulture); break;
                case "--offset": c.Offset = int.Parse(Next(), CultureInfo.InvariantCulture); break;
                case "--budget": c.Budget = long.Parse(Next(), CultureInfo.InvariantCulture); break;
                case "--people": c.People = int.Parse(Next(), CultureInfo.InvariantCulture); break;
                case "--meals": c.Meals = int.Parse(Next(), CultureInfo.InvariantCulture); break;
                case "--reserve": c.Reserve = int.Parse(Next(), CultureInfo.InvariantCulture); break;
                default: rest.Add(args[i]); break;
            }
        }
        if (!c.Once && !c.Offline && !c.Status && !c.Help) c.Loop = true;
        c.HostArgs = [.. rest];
        return c;
    }
}

internal static class Commands
{
    private static void ApplyCatalog(Cli cli, LocalSource src)
    {
        if (cli.Catalog is not { } file) return;
        if (new FileInfo(file).Length > 1_000_000) throw new InvalidDataException("Danh mục quá lớn");
        var cfg = SourceConfigValidator.Parse(File.ReadAllText(file));
        if (cfg is null || cfg.Host != "winmart.vn" || cfg.Paths is not { Count: > 0 and <= SourceConfigValidator.MaxPaths }
            || cfg.Paths.Any(p => p == null || WinMartCatalog.ProductPath(p) != p))
            throw new InvalidDataException("Danh mục không hợp lệ");
        // Chỉ lấy danh sách URL; không nhập cấu hình miền, chi nhánh hay quyền từ tệp.
        src.Config.Paths = [];
        WinMartCatalog.Extend(src.Config, cfg.Paths);
    }

    private static string Commit => Environment.GetEnvironmentVariable("LINTIN_COMMIT") ?? "unknown";

    /// <summary>Probe: tải thật (hoặc fixture), KHÔNG tạo DbContext, không ghi hàng đợi.</summary>
    public static async Task<int> ProbeAsync(IServiceProvider sp, Cli cli, CancellationToken ct)
    {
        var src = LocalSources.Load(AppContext.BaseDirectory).FirstOrDefault(s => s.Key == cli.Source);
        if (src is null) { Console.Error.WriteLine($"Không có nguồn '{cli.Source}' trong grocery-sources.json"); return 2; }
        ApplyCatalog(cli, src);
        var hosts = sp.GetRequiredService<IConfiguration>().GetSection("Grocery:ApprovedHosts").Get<List<string>>() ?? [];
        var errors = SourceConfigValidator.Validate(src.AdapterKey, src.Config, hosts, new AngleSharpSelectorChecker());
        if (errors.Count > 0) { foreach (var (k, v) in errors) Console.Error.WriteLine($"  {k}: {v}"); return 2; }
        var runner = sp.GetRequiredService<GroceryRunner>();
        var store = src.Config.StoreOrDefault(cli.Store);
        var urls = src.Config.Paths.Take(src.Config.MaxPages).Skip(cli.Offset).Select(p => src.Config.UrlFor(p, store)).ToList();
        if (urls.Count == 0) throw new InvalidDataException("Offset vượt danh sách sản phẩm.");
        var label = cli.Fixture is null ? "live" : "fixture";
        var delay = cli.Fixture is null ? TimeSpan.FromSeconds(Math.Max(5, src.Config.MinDelaySeconds)) : TimeSpan.Zero;
        Console.WriteLine($"PROBE [{label}] nguồn {src.Key} ({src.AdapterKey}) · {Math.Min(urls.Count, cli.Limit ?? urls.Count)} URL · giãn cách {delay.TotalSeconds:0}s · không ghi SQL");
        var report = await runner.RunAsync(new RunRequest(src.Key, src.AdapterKey, src.Config, urls, 0, cli.Limit, delay, label, $"probe:{DateTime.UtcNow:yyyyMMddHHmmss}"),
            new MemoryRunSink(), ct);
        Print(report, store);
        if (cli.ReportDir is { } dir) Console.WriteLine("Báo cáo: " + ReportWriter.Write(dir, report, src.Config, store, $"--once --dry-run --source {src.Key} --offset {cli.Offset} --limit {cli.Limit}", Commit));
        return ExitCode(report);
    }

    private static int ExitCode(RunReport r) => r.Outcome switch
    {
        "blocked" or "deferred" => 3,
        _ when r.StopCode == GroceryConst.Err.AdapterMissing => 2,
        _ when r.Ok == 0 => 4,
        _ => 0,
    };

    private static void Print(RunReport r, StoreScopeDoc store)
    {
        Console.WriteLine($"Phạm vi: {store.Code} ({store.Name}) · chi nhánh đã xác minh: {(store.BranchVerified ? "có" : "KHÔNG — giá tham khảo")}");
        foreach (var p in r.Pages)
        {
            if (p.HttpStatus == 304) { Console.WriteLine($"  = {p.Url}  [304] không đổi — chỉ cập nhật thời điểm xác nhận"); continue; }
            if (p.Status != "ok") { Console.WriteLine($"  ✗ {p.Url}  [{p.HttpStatus}] {p.ErrorCode} {p.Detail}"); continue; }
            foreach (var l in p.Listings)
            {
                var (q, u) = l.Pack.For(null);
                Console.WriteLine($"  ✓ {l.Sku,-14} {Trim(l.Name, 44),-44} {GroceryText.Vnd(l.PriceVnd),12}{(l.ListPriceVnd is { } lp ? " (gốc " + GroceryText.Vnd(lp) + ")" : "")} · {l.Availability} · {(l.Pack.IsWeighed ? "cân ký/kg" : q is null ? "?" : $"{q:0.##} {u}")} · {l.Evidence}");
            }
        }
        Console.WriteLine($"Kết quả: {r.Outcome}{(r.StopCode is null ? "" : " (" + r.StopCode + ")")} · {r.Ok} trang đạt / {r.Failed} lỗi · {r.StartedAt:u} → {r.FinishedAt:u}");
    }

    private static string Trim(string s, int n) => s.Length <= n ? s : s[..(n - 1)] + "…";

    /// <summary>Một lượt ghi SQL qua đúng hàng đợi + executor như dịch vụ (dev: --require-dev-db; --bootstrap-dev = nháp → chạy thử → kích hoạt cấu hình cục bộ).</summary>
    public static async Task<int> SyncAsync(IServiceProvider root, Cli cli, CancellationToken ct)
    {
        using var scope = root.CreateScope();
        var sp = scope.ServiceProvider;
        var db = sp.GetRequiredService<IAppDbContext>();
        if (!await db.Database.CanConnectAsync(ct)) { Console.Error.WriteLine("Không kết nối được CSDL"); return 5; }
        if (cli.RequireDevDb)
        {
            await sp.GetRequiredService<GrocerySeeder>().SeedAsync(ct);
            // Dev: miền trong cấu hình cục bộ → chính sách SQL (idempotent; miền đã thu hồi KHÔNG được duyệt lại)
            var seedHosts = sp.GetRequiredService<IConfiguration>().GetSection("Grocery:ApprovedHosts").Get<List<string>>() ?? [];
            await sp.GetRequiredService<GroceryHostPolicyService>().SeedFromSettingsAsync(seedHosts, ct);
        }
        var source = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(s => s.Key == cli.Source, ct);
        if (source is null && cli.BootstrapDev && cli.RequireDevDb && LocalSources.Load(AppContext.BaseDirectory).FirstOrDefault(s => s.Key == cli.Source) is { } loc)
        {
            // Dev: nguồn mới chỉ có trong cấu hình cục bộ (vd. fixture-a) → tạo nháp đúng như quản trị bấm "Thêm nguồn"
            var created = await sp.GetRequiredService<GroceryAdminService>().CreateAsync(Guid.Empty,
                new CreateSourceRequest { Key = loc.Key, Name = loc.Name, AdapterKey = loc.AdapterKey, Config = loc.Config, ChangeNote = "bootstrap-dev (CLI)" }, ct);
            Console.WriteLine($"Đã tạo nguồn nháp {created.Key}.");
            source = await db.Set<GrocerySource>().AsNoTracking().FirstAsync(s => s.Key == cli.Source, ct);
        }
        if (source is null) { Console.Error.WriteLine($"Không có nguồn '{cli.Source}' trong CSDL"); return 2; }
        var queue = sp.GetRequiredService<GroceryJobQueue>();
        var exec = sp.GetRequiredService<GroceryJobExecutor>();
        var owner = GroceryWorkerService.InstanceId;
        await GroceryWorkerService.WriteHeartbeatAsync(db, "once", DateTimeOffset.UtcNow, ct);

        if (cli.BootstrapDev)
        {
            if (!cli.RequireDevDb) { Console.Error.WriteLine("--bootstrap-dev chỉ dùng cùng --require-dev-db"); return 2; }
            var rc = await BootstrapAsync(sp, source, cli, owner, ct);
            if (rc != 0) return rc;
            source = await db.Set<GrocerySource>().AsNoTracking().FirstAsync(s => s.Id == source.Id, ct);
        }
        if (source.ActiveConfigVersion is null) { Console.Error.WriteLine($"Nguồn {source.Key} chưa có cấu hình đang chạy (cần cấu hình: nháp → chạy thử → kích hoạt)."); return 2; }
        if (!source.CollectEnabled) { Console.Error.WriteLine($"Nguồn {source.Key} đang tắt thu thập."); return 2; }
        var version = await db.Set<GrocerySourceVersion>().AsNoTracking().FirstAsync(v => v.SourceId == source.Id && v.Version == source.ActiveConfigVersion, ct);
        var cfg = SourceConfigValidator.Parse(version.ConfigJson)!;
        var store = cfg.StoreOrDefault(cli.Store);
        var runKey = cli.RunKey ?? $"cli:{DateTime.UtcNow:yyyyMMddHHmmss}";
        var enq = await queue.EnqueueAsync(source.Id, store.Code, runKey, "cli", null, cli.Limit, cli.Fixture is not null, ct, "crawl", version.Version);
        Console.WriteLine($"Lượt {enq.JobId} ({(enq.Created ? "mới" : "đã có: " + enq.Status)}) · nguồn {source.Key} v{version.Version} · phạm vi {store.Code} · {(cli.Fixture is null ? "live" : "fixture")}");
        var job = await queue.ClaimAsync(owner, source.Id, ct);
        if (job is null) { Console.Error.WriteLine("Không nhận được lượt (worker khác đang chạy nguồn này, hoặc lượt đã xong)."); return 3; }
        var before = await Counts(db, ct);
        var r = await exec.ExecuteAsync(job, owner, ct);
        var after = await Counts(db, ct);
        Console.WriteLine($"Lượt {r.JobId}: {r.Status} {r.ErrorCode}");
        if (r.Report is { } rep)
        {
            Print(rep, store);
            if (cli.ReportDir is { } dir) Console.WriteLine("Báo cáo: " + ReportWriter.Write(dir, rep, cfg, store, $"--once --source {source.Key} --limit {cli.Limit} {(cli.Fixture is null ? "" : "--fixture")}", Commit));
        }
        Console.WriteLine($"SQL: sản phẩm {before.Listings}→{after.Listings} · giá hiện hành {before.Offers}→{after.Offers} · lịch sử giá {before.History}→{after.History} (+{after.History - before.History})");
        return r.Status is "succeeded" or "partial" ? 0 : r.Status == "deferred" ? 3 : r.ErrorCode == GroceryConst.Err.AdapterMissing ? 2 : 4;
    }

    private static async Task<(int Listings, int Offers, int History)> Counts(IAppDbContext db, CancellationToken ct) =>
        (await db.Set<GroceryListing>().CountAsync(ct), await db.Set<GroceryOffer>().CountAsync(ct), await db.Set<GroceryPriceHistory>().CountAsync(ct));

    /// <summary>Dev: đưa cấu hình cục bộ vào CSDL đúng luồng quản trị (phiên bản nháp → job preview → kích hoạt khi đạt → bật thu thập).</summary>
    private static async Task<int> BootstrapAsync(IServiceProvider sp, GrocerySource source, Cli cli, string owner, CancellationToken ct)
    {
        var local = LocalSources.Load(AppContext.BaseDirectory).FirstOrDefault(s => s.Key == source.Key);
        if (local is null) { Console.Error.WriteLine($"Không có cấu hình cục bộ cho {source.Key}"); return 2; }
        ApplyCatalog(cli, local);
        var admin = sp.GetRequiredService<GroceryAdminService>();
        var queue = sp.GetRequiredService<GroceryJobQueue>();
        var exec = sp.GetRequiredService<GroceryJobExecutor>();
        var dto = await admin.PatchAsync(source.Id, Guid.Empty, new PatchSourceRequest { AdapterKey = local.AdapterKey, Config = local.Config, ChangeNote = "bootstrap-dev (CLI)" }, ct);
        var latest = dto.Latest!;
        if (latest.Status == "active" && dto.ActiveConfigVersion == latest.Version)
        {
            Console.WriteLine($"Cấu hình v{latest.Version} đã đang chạy.");
        }
        else
        {
            var pv = await admin.PreviewAsync(source.Id, latest.Version, Guid.Empty, ct);
            var job = await queue.ClaimAsync(owner, source.Id, ct);
            if (job is null || job.Id != pv.JobIds[0]) { Console.Error.WriteLine("Không nhận được lượt chạy thử"); return 3; }
            var r = await exec.ExecuteAsync(job, owner, ct);
            Console.WriteLine($"Chạy thử v{latest.Version}: {r.Status} {r.ErrorCode} ({r.Report?.Ok} trang đạt)");
            if (r.Status != GroceryConst.JobStatus.Succeeded) { Console.Error.WriteLine("Chạy thử không đạt — không kích hoạt."); return 4; }
            await admin.ActivateAsync(source.Id, latest.Version, Guid.Empty, ct);
            Console.WriteLine($"Đã kích hoạt v{latest.Version}.");
        }
        if (!dto.CollectEnabled) await admin.PatchAsync(source.Id, Guid.Empty, new PatchSourceRequest { CollectEnabled = true }, ct);
        return 0;
    }

    public static async Task<int> StatusAsync(IServiceProvider root, CancellationToken ct)
    {
        using var scope = root.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<IAppDbContext>();
        var now = DateTimeOffset.UtcNow;
        Console.WriteLine("NGUỒN");
        foreach (var s in await db.Set<GrocerySource>().AsNoTracking().OrderBy(s => s.Key).ToListAsync(ct))
            Console.WriteLine($"  {s.Key,-12} {s.AdapterKey,-12} v{s.ActiveConfigVersion?.ToString() ?? "-",-3} thu thập {(s.CollectEnabled ? "BẬT" : "tắt"),-4} hiển thị {(s.DisplayEnabled ? "BẬT" : "tắt"),-4} " +
                $"lịch {(s.ScheduleEnabled ? s.ScheduleTime : "tắt"),-5} {s.CollectStatus,-12} lần chạy {s.LastRunAt:u} lỗi {s.LastErrorCode ?? "-"}{(s.PausedUntil > now ? $" TẠM DỪNG tới {s.PausedUntil:u} ({s.PauseReason})" : "")}");
        Console.WriteLine("LƯỢT GẦN NHẤT");
        foreach (var j in await db.Set<GroceryJob>().AsNoTracking().OrderByDescending(j => j.CreatedAt).Take(8).ToListAsync(ct))
            Console.WriteLine($"  {j.CreatedAt:u} {j.Kind,-7} {j.Status,-9} {j.RunKey,-28} v{j.ConfigVersion} {j.OkCount}/{j.ReadCount} đạt {j.ErrorCode}");
        Console.WriteLine("TIẾN TRÌNH");
        foreach (var w in await db.Set<GroceryWorker>().AsNoTracking().OrderByDescending(w => w.HeartbeatAt).Take(5).ToListAsync(ct))
            Console.WriteLine($"  {w.HostName} {w.Mode,-5} nhịp sống {w.HeartbeatAt:u} ({(now - w.HeartbeatAt).TotalSeconds:0}s trước)");
        Console.WriteLine($"SỐ LIỆU  sản phẩm {await db.Set<GroceryListing>().CountAsync(ct)} · giá hiện hành {await db.Set<GroceryOffer>().CountAsync(ct)} · lịch sử {await db.Set<GroceryPriceHistory>().CountAsync(ct)} · chờ duyệt {await db.Set<GroceryOffer>().CountAsync(o => o.PendingPriceVnd != null, ct)}");
        return 0;
    }

    /// <summary>Gợi ý giỏ hoàn toàn cục bộ từ fixture: không mạng, không SQL.</summary>
    public static async Task<int> OfflineAsync(IServiceProvider sp, Cli cli, CancellationToken ct)
    {
        if (cli.Fixture is null) { Console.Error.WriteLine("offline cần --fixture DIR"); return 2; }
        if (cli.Budget <= 0) { Console.Error.WriteLine("offline cần --budget"); return 2; }
        var runner = sp.GetRequiredService<GroceryRunner>();
        var fetcher = (FixtureFetcher)sp.GetRequiredService<IGroceryFetcher>();
        // Chỉ nguồn fixture (Chợ mẫu A/B) — không gắn giá giả lập vào tên cửa hàng thật
        var sources = LocalSources.Load(AppContext.BaseDirectory).Where(s => s.Fixture).ToList();
        var stores = new List<StoreInfo>();
        var offers = new List<OfferCandidate>();
        var products = GroceryCatalog.Products.Select(p => (p.Key, (string?)p.Keywords, p.Exclude)).ToList();
        var now = DateTimeOffset.UtcNow;
        foreach (var src in sources)
            foreach (var st in src.Config.Stores)
            {
                var urls = src.Config.Paths.Select(p => src.Config.UrlFor(p, st)).Where(u => fetcher.Urls.Contains(u.ToString())).ToList();
                if (urls.Count == 0) continue;
                var rep = await runner.RunAsync(new RunRequest(src.Key, src.AdapterKey, src.Config, urls, 0, null, TimeSpan.Zero, "fixture", "offline"), new MemoryRunSink(), ct);
                var sid = Guid.CreateVersion7();
                stores.Add(new StoreInfo(sid, $"{src.Name} · {st.Name}", src.Key, src.Name, st.Channel, st.BranchVerified, st.Region));
                foreach (var p in rep.Pages.Where(p => p.Status == "ok"))
                    foreach (var l in p.Listings)
                    {
                        var key = GroceryCatalog.AutoMatch(l.Name, products);
                        if (key is null) continue;
                        var (q, u) = l.Pack.For(GroceryCatalog.ProductByKey[key].BaseUnit);
                        offers.Add(new OfferCandidate(Guid.CreateVersion7(), Guid.CreateVersion7(), sid, key, l.Name, q, u, l.Pack.IsWeighed, l.PriceVnd, l.ListPriceVnd,
                            l.Availability, GroceryConst.PriceTypes.Regular, now, null, null, p.Url, "crawl"));
                    }
            }
        var tpl = MealTemplate.Default;
        var needs = tpl.Items.Select(i => new NeedLine(i.ProductKey, GroceryCatalog.ProductByKey[i.ProductKey].Name, i.PerPersonMeal * cli.People * cli.Meals, i.Unit, !i.Optional)).ToList();
        var result = BasketOptimizer.Suggest(new BasketRequest(cli.Budget, cli.Reserve, needs, now, TimeSpan.FromHours(24)), stores, offers);
        Console.WriteLine($"OFFLINE [fixture — dữ liệu GIẢ LẬP] ngân sách {GroceryText.Vnd(cli.Budget)}, dự phòng {cli.Reserve}% = {GroceryText.Vnd(result.ReserveVnd)}, {cli.People} người × {cli.Meals} bữa");
        Console.WriteLine($"Mẫu: {tpl.Name} — {tpl.Note}");
        foreach (var b in result.Stores)
        {
            Console.WriteLine($"\n■ {b.Store.StoreName}: {(b.Complete ? "đủ món" : $"THIẾU {b.RequiredMissing} món")} · dự chi {GroceryText.Vnd(b.EstimateTotalVnd)} (chắc chắn {GroceryText.Vnd(b.CertainTotalVnd)}) · còn {GroceryText.Vnd(b.RemainingVnd)}{(b.IsReference ? " · THAM KHẢO: " + string.Join("; ", b.ReferenceReasons) : "")}");
            foreach (var l in b.Lines)
            {
                var picks = string.Join(" + ", l.Picks.Select(p => $"{p.Packs}× {p.ListingName} @ {GroceryText.Vnd(p.UnitPriceVnd)}"));
                Console.WriteLine($"   - {l.Name} cần {l.Need:0.##} {BasketOptimizer.UnitLabel(l.Unit)}: {l.Status} {picks} = {GroceryText.Vnd(l.CostVnd)} {string.Join(" ", l.Notes)}");
            }
            if (b.Complete)
            {
                var max = BasketOptimizer.MaxMealsAffordable(m => new BasketRequest(cli.Budget, cli.Reserve,
                    tpl.Items.Select(i => new NeedLine(i.ProductKey, i.ProductKey, i.PerPersonMeal * cli.People * m, i.Unit, true)).ToList(), now, TimeSpan.FromHours(24)),
                    b.Store, offers.Where(o => o.StoreId == b.Store.StoreId).ToList());
                Console.WriteLine($"   → Ngân sách đủ cho tối đa {max} bữa theo mẫu tại cửa hàng này");
            }
        }
        Console.WriteLine($"\nKết luận: {result.Verdict}{(result.MinShortfallVnd is { } sf ? $" · thiếu tối thiểu {GroceryText.Vnd(sf)}" : "")}");
        if (cli.ReportDir is { } dir)
        {
            Directory.CreateDirectory(dir);
            var file = Path.Combine(dir, $"offline-{DateTime.UtcNow:yyyyMMddTHHmmssZ}-{cli.Budget}.json");
            await File.WriteAllTextAsync(file, System.Text.Json.JsonSerializer.Serialize(new { label = "fixture", budget = cli.Budget, cli.People, cli.Meals, result },
                new System.Text.Json.JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }), ct);
            Console.WriteLine("Báo cáo: " + file);
        }
        return result.Stores.Count == 0 ? 4 : 0;
    }
}

internal static class StartupLog
{
    public static void Error(string message)
    {
        try
        {
            var dir = Path.Combine(AppContext.BaseDirectory, "logs");
            Directory.CreateDirectory(dir);
            File.AppendAllText(Path.Combine(dir, "startup-error.log"), $"{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss zzz} {message}{Environment.NewLine}");
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
