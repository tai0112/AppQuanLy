using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record RunRequest(
    string SourceKey,
    string AdapterKey,
    SourceConfigDoc Config,
    IReadOnlyList<Uri> Urls,
    int StartIndex,
    int? Limit,
    TimeSpan MinDelay,
    string Label, // live | fixture
    string RunKey,
    int MaxRetries = 2,
    int ParserBrokenThreshold = 5,
    Func<Uri, CancellationToken, Task<string?>>? Gate = null);

public sealed record PageResult(
    int Index,
    string Url,
    string Status, // ok | not_modified | error
    string? ErrorCode,
    string? Detail,
    IReadOnlyList<ParsedListing> Listings,
    int HttpStatus,
    DateTimeOffset At,
    string? Etag,
    string? LastModified,
    IReadOnlyList<ItemError>? ItemErrors = null)
{
    public ParsedListing? Listing => Listings.Count > 0 ? Listings[0] : null;
}

public sealed record RunReport(
    string SourceKey,
    string Label,
    string RunKey,
    string ParserVersion,
    DateTimeOffset StartedAt,
    DateTimeOffset FinishedAt,
    IReadOnlyList<PageResult> Pages,
    string Outcome, // succeeded | partial | failed | deferred | blocked | parser_broken | lease_lost | canceled
    string? StopCode,
    DateTimeOffset? PauseUntil,
    int NextCheckpoint)
{
    public int Ok => Pages.Count(p => p.Status is "ok" or "not_modified");
    public int Failed => Pages.Count(p => p.Status == "error");
}

/// <summary>Nơi nhận kết quả từng trang: bộ nhớ (dry-run, không SQL) hoặc SQL (ghi trong transaction có kiểm chủ giữ việc).</summary>
public interface IGroceryRunSink
{
    (string? Etag, string? LastModified) Validators(Uri url);

    /// <summary>Ghi kết quả trang + checkpoint. false = mất quyền giữ việc (dừng, không ghi tiếp).</summary>
    Task<bool> OnPageAsync(PageResult page, int nextCheckpoint, RunCounters counters, CancellationToken ct);
}

public sealed class RunCounters
{
    public int Read, Ok, Failed, Skipped;
    public JobProgress ToProgress(int checkpoint, int urlCount, string parser) => new(checkpoint, urlCount, Read, Ok, Failed, Skipped, parser);
}

/// <summary>Dry-run: chỉ giữ trong bộ nhớ (không DbContext, không hàng đợi).</summary>
public sealed class MemoryRunSink : IGroceryRunSink
{
    public (string?, string?) Validators(Uri url) => (null, null);
    public Task<bool> OnPageAsync(PageResult page, int nextCheckpoint, RunCounters counters, CancellationToken ct) => Task.FromResult(true);
}

/// <summary>
/// Chạy một lượt thu thập tuần tự: mỗi host một yêu cầu, cách nhau tối thiểu MinDelay. Chính sách:
///  • lỗi mạng / 5xx: thử lại tối đa MaxRetries lần, chờ tăng dần;
///  • 429: dừng lượt, tạm dừng nguồn theo Retry-After (tối thiểu 30 phút);
///  • 401 / 403 / CAPTCHA: dừng lượt, tạm dừng nguồn, báo quản trị;
///  • ParserBrokenThreshold trang liên tiếp thiếu trường trọng yếu: dừng, tạm dừng nguồn (PARSER_BROKEN);
///  • lỗi tải KHÔNG bao giờ được hiểu là hết hàng.
/// </summary>
public sealed class GroceryRunner(IGroceryFetcher fetcher, IEnumerable<IGrocerySourceAdapter> adapters, TimeProvider clock, Func<TimeSpan, CancellationToken, Task>? delay = null)
{
    public static readonly TimeSpan MinRateLimitPause = TimeSpan.FromMinutes(30);
    public static readonly TimeSpan BlockedPause = TimeSpan.FromDays(30);
    public static readonly TimeSpan ParserBrokenPause = TimeSpan.FromDays(1);

    private readonly Func<TimeSpan, CancellationToken, Task> _delay = delay ?? ((t, ct) => t <= TimeSpan.Zero ? Task.CompletedTask : Task.Delay(t, clock, ct));

    /// <summary>Bộ đọc theo adapterKey; null = chưa đăng ký (báo lỗi riêng nguồn đó, worker vẫn chạy).</summary>
    public IGrocerySourceAdapter? AdapterFor(string adapterKey) => adapters.FirstOrDefault(a => a.AdapterKey == adapterKey);

    public async Task<RunReport> RunAsync(RunRequest req, IGroceryRunSink sink, CancellationToken ct)
    {
        var started = clock.GetUtcNow();
        var adapter = AdapterFor(req.AdapterKey);
        if (adapter is null)
            return new RunReport(req.SourceKey, req.Label, req.RunKey, "-", started, started, [], "failed", Err.AdapterMissing, null, req.StartIndex);
        var pages = new List<PageResult>();
        var counters = new RunCounters();
        var end = req.Limit is { } lim ? Math.Min(req.Urls.Count, Math.Max(0, lim)) : req.Urls.Count;
        var consecutiveCritical = 0;
        string outcome = "succeeded";
        string? stop = null;
        DateTimeOffset? pause = null;
        var next = req.StartIndex;

        for (var i = req.StartIndex; i < end; i++)
        {
            if (ct.IsCancellationRequested) { outcome = "canceled"; break; }
            if (i > req.StartIndex) await _delay(req.MinDelay, ct);
            var url = req.Urls[i];
            PageResult page;
            var stopAfter = false;

            if (!adapter.IsProductUrl(url, req.Config))
            {
                page = new PageResult(i, url.ToString(), "error", Err.NotProductUrl, null, [], 0, clock.GetUtcNow(), null, null);
                counters.Skipped++;
            }
            else
            {
                var (etag, lastMod) = sink.Validators(url);
                var fr = await FetchWithRetryAsync(url, etag, lastMod, req.MaxRetries, ct, req.Gate);
                counters.Read++;
                var at = clock.GetUtcNow();
                switch (fr.Status)
                {
                    case FetchStatus.Ok:
                        ParseOutcome po;
                        try { po = adapter.Parse(fr.Body ?? "", url, req.Config); }
                        catch (Exception ex) when (ex is not OperationCanceledException) { po = ParseOutcome.Fail(Err.ParseError, ex.GetType().Name); }
                        if (po.Listings.Count > 0)
                        {
                            var items = po.Listings.Take(Math.Max(1, req.Config.MaxItemsPerPage)).ToList();
                            page = new PageResult(i, url.ToString(), "ok", null, null, items, fr.HttpStatus, at, fr.Etag, fr.LastModified, po.ItemErrors);
                            counters.Ok++;
                            consecutiveCritical = 0;
                        }
                        else
                        {
                            page = new PageResult(i, url.ToString(), "error", po.ErrorCode, po.ErrorDetail, [], fr.HttpStatus, at, null, null, po.ItemErrors);
                            counters.Failed++;
                            if (po.ErrorCode == Err.Captcha)
                            {
                                outcome = "blocked"; stop = Err.Captcha; pause = at + BlockedPause; stopAfter = true;
                            }
                            else if (po.CriticalMissing && ++consecutiveCritical >= req.ParserBrokenThreshold)
                            {
                                outcome = "parser_broken"; stop = Err.ParserBroken; pause = at + ParserBrokenPause; stopAfter = true;
                            }
                        }
                        break;
                    case FetchStatus.NotModified:
                        page = new PageResult(i, url.ToString(), "not_modified", null, null, [], 304, at, etag, lastMod);
                        counters.Ok++;
                        break;
                    case FetchStatus.RateLimited:
                        page = new PageResult(i, url.ToString(), "error", Err.RateLimited, null, [], fr.HttpStatus, at, null, null);
                        counters.Failed++;
                        outcome = "deferred"; stop = Err.RateLimited;
                        pause = at + (fr.RetryAfter is { } ra && ra > MinRateLimitPause ? ra : MinRateLimitPause);
                        stopAfter = true;
                        break;
                    case FetchStatus.Blocked:
                        page = new PageResult(i, url.ToString(), "error", fr.ErrorCode ?? Err.Blocked, null, [], fr.HttpStatus, at, null, null);
                        counters.Failed++;
                        outcome = "blocked"; stop = fr.ErrorCode ?? Err.Blocked; pause = at + BlockedPause; stopAfter = true;
                        break;
                    case FetchStatus.Failed when GateStop(fr.ErrorCode) is { } gs:
                        // Cổng chặn TRƯỚC khi gửi yêu cầu: trang chưa xử lý, dừng đúng lý do (không tạm dừng nguồn, không đổi giá)
                        page = new PageResult(i, url.ToString(), "error", fr.ErrorCode, null, [], 0, at, null, null);
                        counters.Read--;
                        outcome = gs; stop = fr.ErrorCode; stopAfter = true;
                        break;
                    case FetchStatus.Failed when fr.ErrorCode is Err.RobotsUnavailable or Err.RobotsDisallow:
                        page = new PageResult(i, url.ToString(), "error", fr.ErrorCode, null, [], fr.HttpStatus, at, null, null);
                        counters.Failed++;
                        stop = fr.ErrorCode;
                        outcome = stop == Err.RobotsUnavailable ? "deferred" : "blocked";
                        pause = at + (outcome == "deferred" ? MinRateLimitPause : TimeSpan.FromDays(1));
                        stopAfter = true;
                        break;
                    default:
                        page = new PageResult(i, url.ToString(), "error", fr.ErrorCode ?? Err.Http, null, [], fr.HttpStatus, at, null, null);
                        counters.Failed++;
                        break;
                }
            }

            pages.Add(page);
            // Trang dừng nguồn (429 / 403 / CAPTCHA / cổng chặn) chưa được xử lý xong → lần sau chạy lại từ trang này
            next = stopAfter && outcome is "deferred" or "blocked" or "stopped" or "canceled" or "blocked_policy" ? i : i + 1;
            if (stopAfter && outcome is "stopped" or "canceled" or "blocked_policy") break; // không ghi trang chưa tải
            if (!await sink.OnPageAsync(page, next, counters, ct))
            {
                outcome = "lease_lost"; stop = Err.LeaseLost;
                break;
            }
            if (stopAfter) break;
        }

        if (outcome == "succeeded")
        {
            if (pages.Count == 0 || counters.Ok == 0) { outcome = "failed"; stop = "NO_VALID_RECORD"; }
            else if (counters.Failed + counters.Skipped > 0) outcome = "partial";
        }
        return new RunReport(req.SourceKey, req.Label, req.RunKey, adapter.ParserVersion, started, clock.GetUtcNow(), pages, outcome, stop, pause, next);
    }

    /// <summary>Mã lỗi do cổng trả về → kết quả lượt (null = không phải lỗi cổng).</summary>
    public static string? GateStop(string? code) => code switch
    {
        GroceryV3.Err.Canceled => "canceled",
        GroceryV3.Err.HostRevoked or GroceryV3.Err.HostPending or GroceryV3.Err.HostBlocked or GroceryV3.Err.PathOutOfScope => "blocked_policy",
        GroceryV3.Err.DailyBudget => "deferred",
        Err.SourceDisabled or Err.ConfigChanged or GroceryV3.Err.SourcePaused => "stopped",
        _ => null,
    };

    private async Task<FetchResult> FetchWithRetryAsync(Uri url, string? etag, string? lastMod, int maxRetries, CancellationToken ct,
        Func<Uri, CancellationToken, Task<string?>>? gate = null)
    {
        for (var attempt = 0; ; attempt++)
        {
            // Mọi lần tải (kể cả thử lại) đi qua cổng chính sách miền / ngân sách / huỷ
            if (gate is not null && await gate(url, ct) is { } stop) return FetchResult.Error(FetchStatus.Failed, stop);
            var r = await fetcher.FetchAsync(url, etag, lastMod, ct);
            if (r.Status != FetchStatus.Transient || attempt >= maxRetries) return r;
            await _delay(TimeSpan.FromSeconds(2 * Math.Pow(2, attempt)), ct);
        }
    }
}
