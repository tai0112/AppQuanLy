using System.Net;
using System.Net.Http.Headers;
using System.Security.Claims;
using System.Text.Encodings.Web;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Api.Controllers;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Files;
using LHT.Application.Features.Files.Uploads;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc.ApplicationParts;
using Microsoft.AspNetCore.Mvc.Controllers;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Đầu-cuối qua Kestrel thật (cổng ngẫu nhiên 127.0.0.1): FilesController đọc multipart theo luồng + RequestLimitMiddleware + ExceptionMiddleware.
/// Kiểm tra request chunked (không Content-Length), 413 / 415 / 422 / 429 đúng ApiResponse + Retry-After, không lộ đường dẫn.
/// </summary>
public sealed class UploadHttpTests : IAsyncLifetime
{
    private readonly UploadTestKit _kit = new();
    private WebApplication? _app;
    private HttpClient _http = null!;
    private Guid _user;
    private const long MaxBody = 400_000;

    private sealed class TestAuth(IOptionsMonitor<AuthenticationSchemeOptions> o, ILoggerFactory l, UrlEncoder e) : AuthenticationHandler<AuthenticationSchemeOptions>(o, l, e)
    {
        protected override Task<AuthenticateResult> HandleAuthenticateAsync()
        {
            var sub = Request.Headers["X-Test-User"].FirstOrDefault();
            if (string.IsNullOrEmpty(sub)) return Task.FromResult(AuthenticateResult.NoResult());
            var id = new ClaimsIdentity([new Claim("sub", sub)], "Test");
            return Task.FromResult(AuthenticateResult.Success(new AuthenticationTicket(new ClaimsPrincipal(id), "Test")));
        }
    }

    private sealed class OnlyFilesController : ControllerFeatureProvider
    {
        protected override bool IsController(System.Reflection.TypeInfo t) => t.AsType() == typeof(FilesController);
    }

    public async Task InitializeAsync()
    {
        await _kit.InitAsync();
        _user = await _kit.UserAsync("http");
        var limits = new RequestLimitOptions();
        limits.Policies[RequestPolicies.FilesUpload] = new RequestPolicyOptions { PermitLimit = 8, WindowSeconds = 60, ConcurrencyLimit = 3, MaxBodyBytes = MaxBody };

        Directory.CreateDirectory(_kit.Dir);
        var b = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            EnvironmentName = "Production", ContentRootPath = _kit.Dir,
            Args = ["--hostBuilder:reloadConfigOnChange=false"], // không tạo inotify watcher cho mỗi host test
        });
        b.WebHost.UseUrls("http://127.0.0.1:0");
        b.Logging.ClearProviders();
        var s = b.Services;
        s.AddControllers().ConfigureApplicationPartManager(m =>
        {
            m.ApplicationParts.Clear();
            m.ApplicationParts.Add(new AssemblyPart(typeof(FilesController).Assembly));
            m.FeatureProviders.Clear();
            m.FeatureProviders.Add(new OnlyFilesController());
        });
        s.AddHttpContextAccessor();
        s.AddScoped<ICurrentUser, CurrentUser>();
        s.AddAuthentication("Test").AddScheme<AuthenticationSchemeOptions, TestAuth>("Test", null);
        s.AddAuthorization();
        s.AddSingleton<IOptionsMonitor<RequestLimitOptions>>(new StaticMonitor<RequestLimitOptions>(limits));
        s.AddSingleton<IOptionsMonitor<UploadOptions>>(new StaticMonitor<UploadOptions>(_kit.Options));
        s.AddSingleton<TimeProvider>(_kit.Clock);
        s.AddSingleton<SlidingWindowLimiter>();
        s.AddSingleton<ConcurrencyGate>();
        s.AddScoped(_ => _kit.Create());
        s.AddScoped(sp => sp.GetRequiredService<UploadTestKit.Services>().Uploads);
        s.AddScoped(sp => sp.GetRequiredService<UploadTestKit.Services>().Files);
        _app = b.Build();
        _app.UseMiddleware<ExceptionMiddleware>();
        _app.UseAuthentication();
        _app.UseAuthorization();
        _app.UseMiddleware<RequestLimitMiddleware>();
        _app.MapControllers();
        await _app.StartAsync();
        var addr = _app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.First();
        _http = new HttpClient { BaseAddress = new Uri(addr) };
        _http.DefaultRequestHeaders.Add("X-Test-User", _user.ToString());
    }

    public async Task DisposeAsync()
    {
        _http.Dispose();
        if (_app is not null) await _app.DisposeAsync();
        await _kit.DisposeAsync();
    }

    private static MultipartFormDataContent Form(Guid? id, params (byte[] Bytes, string Mime)[] files)
    {
        var form = new MultipartFormDataContent();
        if (id is not null) form.Add(new StringContent(id.ToString()!), "id");
        foreach (var (bytes, mime) in files)
        {
            var part = new ByteArrayContent(bytes);
            part.Headers.ContentType = new MediaTypeHeaderValue(mime);
            form.Add(part, "file", "photo.jpg");
        }
        return form;
    }

    /// <summary>Gửi body dạng chunked (không Content-Length) bằng cách bọc nội dung vào luồng không biết độ dài.</summary>
    private sealed class UnknownLengthContent(HttpContent inner) : HttpContent
    {
        protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context) => inner.CopyToAsync(stream);
        protected override bool TryComputeLength(out long length) { length = 0; return false; }
        public void CopyHeaders() { foreach (var h in inner.Headers) if (h.Key != "Content-Length") Headers.TryAddWithoutValidation(h.Key, h.Value); }
    }

    private static HttpContent Chunked(HttpContent inner)
    {
        var c = new UnknownLengthContent(inner);
        c.CopyHeaders();
        return c;
    }

    private static async Task<(HttpStatusCode Status, JsonElement Root, string Raw, string? RetryAfter)> Send(HttpResponseMessage r)
    {
        var raw = await r.Content.ReadAsStringAsync();
        var root = raw.Length > 0 && raw.TrimStart().StartsWith('{') ? JsonDocument.Parse(raw).RootElement : default;
        return (r.StatusCode, root, raw, r.Headers.RetryAfter?.Delta?.TotalSeconds.ToString());
    }

    [Fact]
    public async Task H01_ValidUpload_Then_Resend_SameId_Chunked()
    {
        var id = Guid.CreateVersion7();
        var img = UploadTestKit.Jpeg(50, 40);
        var (st, root, dbg, _) = await Send(await _http.PostAsync("/api/v1/files", Form(id, (img, "image/jpeg"))));
        Assert.True(st == HttpStatusCode.OK, dbg);
        Assert.True(root.GetProperty("success").GetBoolean());
        Assert.Equal(id, root.GetProperty("data").GetProperty("id").GetGuid());
        Assert.Equal($"/files/{id}", root.GetProperty("data").GetProperty("url").GetString());

        var again = await Send(await _http.PostAsync("/api/v1/files", Chunked(Form(id, (UploadTestKit.Png(), "image/png")))));
        Assert.Equal(HttpStatusCode.OK, again.Status);
        Assert.Equal(img.Length, again.Root.GetProperty("data").GetProperty("size").GetInt64());
        var stt = await _kit.StateAsync(_user);
        Assert.Equal((1, (long)img.Length, 0, 0), (stt.Files, stt.QuotaStored, stt.Reservations, stt.TempFiles));
    }

    [Fact]
    public async Task H02_Chunked_OverRequestLimit_413Json_NoLeak()
    {
        var big = UploadTestKit.Pad(UploadTestKit.Jpeg(), (int)MaxBody + 10);
        var (st, root, raw, _) = await Send(await _http.PostAsync("/api/v1/files", Chunked(Form(Guid.CreateVersion7(), (big, "image/jpeg")))));
        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, st);
        var code = root.GetProperty("error").GetProperty("code").GetString();
        Assert.Contains(code, new[] { ErrorCodes.PayloadTooLarge, ErrorCodes.FileTooLarge }); // trần tệp 300 KB chạm trước trần request 400 KB
        Assert.DoesNotContain(_kit.Dir, raw);
        Assert.DoesNotContain("   at ", raw);

        // Content-Length vượt trần request → 413 PAYLOAD_TOO_LARGE trước khi đọc body
        var huge = UploadTestKit.Pad(UploadTestKit.Jpeg(), (int)MaxBody + 1);
        var r2 = await Send(await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), (huge, "image/jpeg"))));
        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, r2.Status);
        Assert.Equal(ErrorCodes.PayloadTooLarge, r2.Root.GetProperty("error").GetProperty("code").GetString());
        var s = await _kit.StateAsync(_user);
        Assert.Equal((0, 0L, 0, 0), (s.Files, s.QuotaReserved, s.Reservations, s.TempFiles));
    }

    [Fact]
    public async Task H03_TwoFiles_422_NonMultipart_415_BadType_415_Unauthenticated_401()
    {
        var two = await Send(await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), (UploadTestKit.Jpeg(), "image/jpeg"), (UploadTestKit.Jpeg(), "image/jpeg"))));
        Assert.Equal((HttpStatusCode.UnprocessableEntity, ErrorCodes.TooManyFiles), (two.Status, two.Root.GetProperty("error").GetProperty("code").GetString()));
        Assert.Equal("file", two.Root.GetProperty("error").GetProperty("details").GetProperty("field").GetString());

        var json = await Send(await _http.PostAsync("/api/v1/files", new StringContent("{}", System.Text.Encoding.UTF8, "application/json")));
        Assert.Equal((HttpStatusCode.UnsupportedMediaType, ErrorCodes.UnsupportedMediaType), (json.Status, json.Root.GetProperty("error").GetProperty("code").GetString()));

        var html = await Send(await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), ("<html></html>"u8.ToArray(), "text/html"))));
        Assert.Equal(HttpStatusCode.UnsupportedMediaType, html.Status);

        var badId = new MultipartFormDataContent { { new StringContent("not-a-guid"), "id" } };
        Assert.Equal(HttpStatusCode.UnprocessableEntity, (await _http.PostAsync("/api/v1/files", badId)).StatusCode);

        using var anon = new HttpClient { BaseAddress = _http.BaseAddress };
        Assert.Equal(HttpStatusCode.Unauthorized, (await anon.PostAsync("/api/v1/files", Form(null, (UploadTestKit.Jpeg(), "image/jpeg")))).StatusCode);
        var s = await _kit.StateAsync(_user);
        Assert.Equal((0, 0, 0), (s.Files, s.Reservations, s.TempFiles));
    }

    [Fact]
    public async Task H04_RateLimit_CountsEveryAttempt_429_RetryAfter()
    {
        var id = Guid.CreateVersion7();
        for (var i = 0; i < 8; i++)
            Assert.Equal(HttpStatusCode.OK, (await _http.PostAsync("/api/v1/files", Form(id, (UploadTestKit.Jpeg(), "image/jpeg")))).StatusCode);
        var r = await Send(await _http.PostAsync("/api/v1/files", Form(id, (UploadTestKit.Jpeg(), "image/jpeg"))));
        Assert.Equal(HttpStatusCode.TooManyRequests, r.Status);
        Assert.Equal(ErrorCodes.RateLimited, r.Root.GetProperty("error").GetProperty("code").GetString());
        Assert.Equal("60", r.RetryAfter);
        _kit.Clock.Now = _kit.Clock.Now.AddSeconds(60);
        Assert.Equal(HttpStatusCode.OK, (await _http.PostAsync("/api/v1/files", Form(id, (UploadTestKit.Jpeg(), "image/jpeg")))).StatusCode);
        Assert.Equal(1, (await _kit.StateAsync(_user)).Files);
    }

    [Fact]
    public async Task H05_StorageQuotaFull_422_DailyQuota_429_RetryAfter_TempUnknown_503()
    {
        _kit.Options.DailyMaxImages = 1;
        Assert.Equal(HttpStatusCode.OK, (await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), (UploadTestKit.Jpeg(), "image/jpeg")))).StatusCode);
        var daily = await Send(await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), (UploadTestKit.Jpeg(9, 9), "image/jpeg"))));
        Assert.Equal((HttpStatusCode.TooManyRequests, ErrorCodes.DailyQuotaExceeded), (daily.Status, daily.Root.GetProperty("error").GetProperty("code").GetString()));
        Assert.NotNull(daily.RetryAfter);

        _kit.Options.DailyMaxImages = 100;
        _kit.Options.StoredMaxBytes = 1;
        var full = await Send(await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), (UploadTestKit.Jpeg(9, 9), "image/jpeg"))));
        Assert.Equal((HttpStatusCode.UnprocessableEntity, ErrorCodes.StorageQuotaExceeded), (full.Status, full.Root.GetProperty("error").GetProperty("code").GetString()));
        Assert.False(full.Root.GetProperty("error").GetProperty("details").GetProperty("retryable").GetBoolean());

        _kit.FreeSpace = null;
        var unavailable = await Send(await _http.PostAsync("/api/v1/files", Form(Guid.CreateVersion7(), (UploadTestKit.Jpeg(9, 9), "image/jpeg"))));
        Assert.Equal((HttpStatusCode.ServiceUnavailable, ErrorCodes.StorageUnavailable), (unavailable.Status, unavailable.Root.GetProperty("error").GetProperty("code").GetString()));
        Assert.NotNull(unavailable.RetryAfter);
        var s = await _kit.StateAsync(_user);
        Assert.Equal((1, 0, 0, 0L), (s.Files, s.Reservations, s.TempFiles, s.QuotaReserved));
    }
}
