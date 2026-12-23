using System.Security.Claims;
using System.Text.Json;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// P0.1 — hợp đồng giới hạn chung: chính sách theo endpoint, khoá theo User ID, cửa sổ trượt (đồng hồ giả, ranh giới), đồng thời
/// (trả suất khi huỷ / lỗi), trần byte trước khi đọc body kể cả request chunked, định dạng lỗi ApiResponse + Retry-After, kiểm tra cấu hình.
/// </summary>
public sealed class RequestLimitTests
{
    private readonly FakeClock _clock = new(new DateTimeOffset(2026, 12, 23, 1, 0, 0, TimeSpan.Zero));
    private readonly RequestLimitOptions _opts = new();
    private readonly SlidingWindowLimiter _rate;
    private readonly ConcurrencyGate _gate = new();

    public RequestLimitTests()
    {
        _opts.Policies["files.upload"] = new RequestPolicyOptions { PermitLimit = 20, WindowSeconds = 60, ConcurrencyLimit = 3, MaxBodyBytes = 1000 };
        _opts.Policies["other"] = new RequestPolicyOptions { PermitLimit = 0, WindowSeconds = 60, ConcurrencyLimit = 0, MaxBodyBytes = 50 };
        _rate = new SlidingWindowLimiter(_clock);
    }

    private RequestLimitMiddleware Middleware(RequestDelegate next)
        => new(next, new StaticMonitor<RequestLimitOptions>(_opts), _rate, _gate, NullLogger<RequestLimitMiddleware>.Instance);

    private static DefaultHttpContext Ctx(string user, string? policy = "files.upload", byte[]? body = null, bool chunked = false)
    {
        var c = new DefaultHttpContext();
        c.User = new ClaimsPrincipal(new ClaimsIdentity([new Claim("sub", user)], "test"));
        var meta = policy is null ? new EndpointMetadataCollection() : new EndpointMetadataCollection(new RequestPolicyAttribute(policy));
        c.SetEndpoint(new Endpoint(_ => Task.CompletedTask, meta, "test"));
        c.Request.Method = "POST";
        c.Request.Body = new MemoryStream(body ?? []);
        if (!chunked) c.Request.ContentLength = body?.Length ?? 0;
        c.Response.Body = new MemoryStream();
        return c;
    }

    private static async Task<(int Status, string? RetryAfter, JsonElement Error)> Read(DefaultHttpContext c)
    {
        c.Response.Body.Position = 0;
        var json = await new StreamReader(c.Response.Body).ReadToEndAsync();
        var err = string.IsNullOrEmpty(json) ? default : JsonDocument.Parse(json).RootElement.GetProperty("error");
        return (c.Response.StatusCode, c.Response.Headers.RetryAfter.FirstOrDefault(), err);
    }

    private static readonly RequestDelegate Ok = c => { c.Response.StatusCode = 200; return Task.CompletedTask; };

    [Fact]
    public async Task L01_SlidingWindow_ExactLimit_OneOver_Boundary_PerUser_PerPolicy()
    {
        var mw = Middleware(Ok);
        for (var i = 0; i < 20; i++)
        {
            var c = Ctx("A");
            await mw.InvokeAsync(c);
            Assert.Equal(200, c.Response.StatusCode);
            _clock.Now = _clock.Now.AddSeconds(1); // lượt i ở giây i
        }
        var over = Ctx("A");
        await mw.InvokeAsync(over);
        var (st, ra, err) = await Read(over);
        Assert.Equal((429, "40"), (st, ra)); // lượt đầu (giây 0) rời cửa sổ ở giây 60; bây giờ là giây 20
        Assert.Equal(ErrorCodes.RateLimited, err.GetProperty("code").GetString());
        Assert.Equal(20, err.GetProperty("details").GetProperty("limit").GetInt32());
        Assert.Equal(40, err.GetProperty("details").GetProperty("retryAfterSeconds").GetInt32());
        Assert.True(err.GetProperty("details").GetProperty("retryable").GetBoolean());

        // Người khác / endpoint không gắn chính sách không bị ảnh hưởng
        var b = Ctx("B");
        await mw.InvokeAsync(b);
        Assert.Equal(200, b.Response.StatusCode);
        var none = Ctx("A", policy: null);
        await mw.InvokeAsync(none);
        Assert.Equal(200, none.Response.StatusCode);

        // Ranh giới: 59.999 s sau lượt đầu vẫn chặn, đúng 60 s thì lượt đầu rời cửa sổ
        _clock.Now = new DateTimeOffset(2026, 12, 23, 1, 0, 59, 999, TimeSpan.Zero);
        var edge = Ctx("A");
        await mw.InvokeAsync(edge);
        Assert.Equal(429, edge.Response.StatusCode);
        _clock.Now = new DateTimeOffset(2026, 12, 23, 1, 1, 0, TimeSpan.Zero);
        var after = Ctx("A");
        await mw.InvokeAsync(after);
        Assert.Equal(200, after.Response.StatusCode);
    }

    [Fact]
    public async Task L02_Concurrency_PerUser_SlotReleasedOnCompletion_Error_And_Cancel()
    {
        var gate = new TaskCompletionSource();
        var mode = "ok";
        var mw = Middleware(async c =>
        {
            await gate.Task;
            if (mode == "throw") throw new InvalidOperationException("x");
            if (mode == "cancel") throw new OperationCanceledException();
            c.Response.StatusCode = 200;
        });
        var running = Enumerable.Range(0, 3).Select(_ => mw.InvokeAsync(Ctx("A"))).ToList();
        Assert.Equal(3, _gate.InFlight("files.upload|u:A"));
        var fourth = Ctx("A");
        await mw.InvokeAsync(fourth);
        var (st, ra, err) = await Read(fourth);
        Assert.Equal((429, ErrorCodes.TooManyConcurrent), (st, err.GetProperty("code").GetString()));
        Assert.NotNull(ra);
        // Người khác vẫn vào được
        var other = mw.InvokeAsync(Ctx("B"));
        Assert.Equal(1, _gate.InFlight("files.upload|u:B"));

        mode = "throw";
        gate.SetResult();
        foreach (var t in running) await Assert.ThrowsAsync<InvalidOperationException>(() => t);
        await Assert.ThrowsAsync<InvalidOperationException>(() => other);
        Assert.Equal(0, _gate.InFlight("files.upload|u:A"));
        Assert.Equal(0, _gate.InFlight("files.upload|u:B"));

        mode = "cancel";
        await Assert.ThrowsAsync<OperationCanceledException>(() => mw.InvokeAsync(Ctx("A")));
        Assert.Equal(0, _gate.InFlight("files.upload|u:A"));
    }

    private static readonly RequestDelegate Drain = async c =>
    {
        await c.Request.Body.CopyToAsync(Stream.Null);
        c.Response.StatusCode = 200;
    };

    [Fact]
    public async Task L03_BodyLimit_ContentLength_And_Chunked_ExactAndOneOver()
    {
        var called = 0;
        var mw = Middleware(async c => { called++; await Drain(c); });

        var exact = Ctx("A", body: new byte[1000]);
        await mw.InvokeAsync(exact);
        Assert.Equal(200, exact.Response.StatusCode);

        var over = Ctx("A", body: new byte[1001]);
        await mw.InvokeAsync(over);
        var (st, _, err) = await Read(over);
        Assert.Equal((413, ErrorCodes.PayloadTooLarge, 1000L), (st, err.GetProperty("code").GetString(), err.GetProperty("details").GetProperty("limit").GetInt64()));
        Assert.Equal(1, called); // Content-Length vượt → chặn trước khi chạm vào body

        var chunkedOk = Ctx("A", body: new byte[1000], chunked: true);
        await mw.InvokeAsync(chunkedOk);
        Assert.Equal(200, chunkedOk.Response.StatusCode);

        var chunkedOver = Ctx("A", body: new byte[5000], chunked: true);
        await mw.InvokeAsync(chunkedOver);
        Assert.Equal(413, (await Read(chunkedOver)).Status);

        // Khai Content-Length nhỏ nhưng gửi nhiều hơn → đếm byte thực
        var lying = Ctx("A", body: new byte[5000]);
        lying.Request.ContentLength = 10;
        await mw.InvokeAsync(lying);
        Assert.Equal(413, (await Read(lying)).Status);

        // Chính sách khác có trần khác (không có một mức chung)
        var small = Ctx("A", policy: "other", body: new byte[51]);
        await mw.InvokeAsync(small);
        Assert.Equal(413, small.Response.StatusCode);
    }

    [Fact]
    public async Task L04_ServerBodySizeFeature_IsSetPerEndpoint()
    {
        var feature = new SizeFeature();
        var mw = Middleware(Ok);
        var c = Ctx("A", body: new byte[10]);
        c.Features.Set<IHttpMaxRequestBodySizeFeature>(feature);
        await mw.InvokeAsync(c);
        Assert.Equal(1000 + 64 * 1024, feature.MaxRequestBodySize);
    }

    private sealed class SizeFeature : IHttpMaxRequestBodySizeFeature
    {
        public bool IsReadOnly => false;
        public long? MaxRequestBodySize { get; set; } = 30_000_000;
    }

    [Fact]
    public void L05_Options_Validated_DefaultsFilled()
    {
        var o = new RequestLimitOptions();
        new RequestLimitDefaults().PostConfigure(null, o);
        var p = o.Policies["files.upload"];
        Assert.Equal((20, 60, 3, 6L * 1024 * 1024), (p.PermitLimit, p.WindowSeconds, p.ConcurrencyLimit, p.MaxBodyBytes));
        Assert.True(new RequestLimitOptionsValidator().Validate(null, o).Succeeded);
        p.MaxBodyBytes = 0;
        p.WindowSeconds = 0;
        var bad = new RequestLimitOptionsValidator().Validate(null, o);
        Assert.True(bad.Failed);
        Assert.Equal(2, bad.Failures!.Count());

        var u = new UploadOptions();
        Assert.Equal((5L * 1024 * 1024, 1, 200, 300L * 1024 * 1024, 5L * 1024 * 1024 * 1024), (u.MaxImageBytes, u.MaxFilesPerRequest, u.DailyMaxImages, u.DailyMaxBytes, u.StoredMaxBytes));
        Assert.True(new UploadOptionsValidator().Validate(null, u).Succeeded);
        u.MaxImageBytes = 16L * 1024 * 1024; // trần ghi không được vượt trần đọc ảnh cũ 15 MiB
        u.Image.MaxConcurrentDecodes = 0;
        u.UnusedCandidateAgeHours = 1;
        Assert.Equal(3, new UploadOptionsValidator().Validate(null, u).Failures!.Count());
    }

    [Fact]
    public void L06_LimitException_Details_FirstEntryIsMessage_ForOldClients()
    {
        var e = new LimitException(ErrorCodes.FileTooLarge, "Ảnh tối đa 5 MB", 413, "file", 5 * 1024 * 1024, "bytes");
        var json = JsonSerializer.Serialize(ApiResponse<object>.Fail(e.Code, e.Message, e.Details), new JsonSerializerOptions(JsonSerializerDefaults.Web));
        var details = JsonDocument.Parse(json).RootElement.GetProperty("error").GetProperty("details");
        var first = details.EnumerateObject().First();
        Assert.Equal(("file", "Ảnh tối đa 5 MB"), (first.Name, first.Value.GetString()));
        Assert.False(details.GetProperty("retryable").GetBoolean());
        Assert.False(details.TryGetProperty("retryAfterSeconds", out _));
    }
}
