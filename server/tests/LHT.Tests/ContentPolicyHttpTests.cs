using System.Net;
using System.Security.Claims;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Api.Controllers;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc.ApplicationParts;
using Microsoft.AspNetCore.Mvc.Controllers;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// P0.3 đầu-cuối qua Kestrel thật (PostsController + ConversationsController + RequestLimitMiddleware + ExceptionMiddleware, SQL Server test DB,
/// đồng hồ giả): chính sách mặc định trong mã (posts.write / comments.write / chat.send / chat.forward / reactions) đúng trần và vượt một,
/// trần byte JSON đúng biên, JSON có escape \uXXXX từ client cũ được đếm theo ký tự hiển thị sau khi giải mã.
/// </summary>
public sealed class ContentPolicyHttpTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_P03H_{Guid.NewGuid():N}";
    private readonly FakeClock _clock = new(new DateTimeOffset(2026, 12, 23, 3, 0, 0, TimeSpan.Zero));
    private readonly P03Realtime _rt = new();
    private WebApplication? _app;
    private HttpClient _http = null!;
    private Guid _me, _friend, _group;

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

    /// <summary>Quyền chức năng không phải đối tượng của test này → cho qua mọi PermissionRequirement.</summary>
    private sealed class AllowPerms : AuthorizationHandler<PermissionRequirement>
    {
        protected override Task HandleRequirementAsync(AuthorizationHandlerContext context, PermissionRequirement requirement)
        {
            context.Succeed(requirement);
            return Task.CompletedTask;
        }
    }

    private sealed class OnlySocial : ControllerFeatureProvider
    {
        protected override bool IsController(System.Reflection.TypeInfo t) => t.AsType() == typeof(PostsController) || t.AsType() == typeof(ConversationsController);
    }

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    public async Task InitializeAsync()
    {
        await using (var db = Db())
        {
            await db.Database.MigrateAsync();
            _me = Guid.CreateVersion7();
            _friend = Guid.CreateVersion7();
            foreach (var (id, n) in new[] { (_me, "hme"), (_friend, "hfr") })
                db.Users.Add(new User { Id = id, Email = $"{n}@p03h.local", Username = n, PasswordHash = "x", DisplayName = n });
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = _me, AddresseeId = _friend, Status = FriendshipStatus.Accepted, AcceptedAt = DateTimeOffset.UtcNow });
            _group = Guid.CreateVersion7();
            db.Set<Conversation>().Add(new Conversation { Id = _group, Type = ConversationType.Group, Name = "G", CreatedByUserId = _me });
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = _group, MemberUserId = _me, Role = MemberRole.Owner });
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = _group, MemberUserId = _friend, Role = MemberRole.Editor });
            await db.SaveChangesAsync();
        }

        var dir = Path.Combine(Path.GetTempPath(), $"lht-p03h-{Guid.NewGuid():N}");
        Directory.CreateDirectory(dir);
        var b = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            EnvironmentName = "Production", ContentRootPath = dir, Args = ["--hostBuilder:reloadConfigOnChange=false"],
        });
        b.WebHost.UseUrls("http://127.0.0.1:0");
        b.Logging.ClearProviders();
        var s = b.Services;
        s.AddControllers().ConfigureApplicationPartManager(m =>
        {
            m.ApplicationParts.Clear();
            m.ApplicationParts.Add(new AssemblyPart(typeof(PostsController).Assembly));
            m.FeatureProviders.Clear();
            m.FeatureProviders.Add(new OnlySocial());
        });
        s.AddHttpContextAccessor();
        s.AddScoped<ICurrentUser, CurrentUser>();
        s.AddAuthentication("Test").AddScheme<AuthenticationSchemeOptions, TestAuth>("Test", null);
        s.AddSingleton<IAuthorizationPolicyProvider, PermissionPolicyProvider>();
        s.AddSingleton<IAuthorizationHandler, AllowPerms>();
        s.AddAuthorization();
        // Chính sách = mặc định trong mã (RequestLimitDefaults), không ghi đè → test đúng các con số đã công bố
        s.AddOptions<RequestLimitOptions>();
        s.AddSingleton<IPostConfigureOptions<RequestLimitOptions>, RequestLimitDefaults>();
        s.AddSingleton<IOptionsMonitor<ContentLimitOptions>>(new StaticMonitor<ContentLimitOptions>(new ContentLimitOptions()));
        s.AddSingleton<TimeProvider>(_clock);
        s.AddSingleton<SlidingWindowLimiter>();
        s.AddSingleton<ConcurrencyGate>();
        s.AddSingleton<RequestLimitGuard>();
        s.AddScoped(_ => Db());
        s.AddScoped<IAppDbContext>(sp => sp.GetRequiredService<AppDbContext>());
        s.AddSingleton<IRealtimeNotifier>(_rt);
        s.AddSingleton<IPushSender>(new V5SocialNoopPush());
        s.AddScoped<SocialLookup>();
        s.AddScoped<NotificationService>();
        s.AddScoped<PostStreakService>();
        s.AddScoped<PostService>();
        s.AddScoped<ChatService>();
        _app = b.Build();
        _app.UseMiddleware<ExceptionMiddleware>();
        _app.UseAuthentication();
        _app.UseAuthorization();
        _app.UseMiddleware<RequestLimitMiddleware>();
        _app.MapControllers();
        await _app.StartAsync();
        var addr = _app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.First();
        _http = new HttpClient { BaseAddress = new Uri(addr) };
        _http.DefaultRequestHeaders.Add("X-Test-User", _me.ToString());
    }

    public async Task DisposeAsync()
    {
        _http.Dispose();
        if (_app is not null) await _app.DisposeAsync();
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private static StringContent Json(string raw) => new(raw, Encoding.UTF8, "application/json");

    private async Task<(HttpStatusCode Status, string? Code, string? RetryAfter, JsonElement Root)> Send(HttpMethod m, string url, string raw)
    {
        using var req = new HttpRequestMessage(m, url) { Content = Json(raw) };
        var r = await _http.SendAsync(req);
        var body = await r.Content.ReadAsStringAsync();
        var root = body.TrimStart().StartsWith('{') ? JsonDocument.Parse(body).RootElement : default;
        var code = root.ValueKind == JsonValueKind.Object && root.TryGetProperty("error", out var e) && e.ValueKind == JsonValueKind.Object ? e.GetProperty("code").GetString() : null;
        return (r.StatusCode, code, r.Headers.RetryAfter?.Delta?.TotalSeconds.ToString(), root);
    }

    private static string PostJson(Guid id, string contentJsonLiteral, int pad = 0)
        => $"{{\"id\":\"{id}\",\"content\":{contentJsonLiteral},\"visibility\":1}}" + new string(' ', pad);

    private static string Escaped(string s) => "\"" + string.Concat(s.Select(c => $"\\u{(int)c:x4}")) + "\"";

    [Fact]
    public async Task HP01_PostsWrite_FivePerMinute_SharedByCreateAndEdit_RetryAfter()
    {
        var first = Guid.CreateVersion7();
        Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, "/api/v1/posts", PostJson(first, "\"một\""))).Status);
        for (var i = 0; i < 4; i++)
        {
            var r = i % 2 == 0
                ? await Send(HttpMethod.Put, $"/api/v1/posts/{first}", "{\"content\":\"sửa\",\"visibility\":1}")
                : await Send(HttpMethod.Post, "/api/v1/posts", PostJson(Guid.CreateVersion7(), "\"bài\""));
            Assert.Equal(HttpStatusCode.OK, r.Status);
            _clock.Now = _clock.Now.AddSeconds(1);
        }
        // Lượt thứ 6 (sửa hay tạo đều tính chung) → 429; lượt đầu ở giây 0 rời cửa sổ ở giây 60, giờ là giây 4
        var over = await Send(HttpMethod.Put, $"/api/v1/posts/{first}", "{\"content\":\"lần 6\",\"visibility\":1}");
        Assert.Equal((HttpStatusCode.TooManyRequests, ErrorCodes.RateLimited, "56"), (over.Status, over.Code, over.RetryAfter));
        Assert.Equal(5, over.Root.GetProperty("error").GetProperty("details").GetProperty("limit").GetInt32());
        _clock.Now = _clock.Now.AddSeconds(56);
        Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, "/api/v1/posts", PostJson(Guid.CreateVersion7(), "\"lại được\""))).Status);
        await using var db = Db();
        Assert.Equal("sửa", await db.Set<Post>().Where(p => p.Id == first).Select(p => p.Content).SingleAsync()); // lượt bị chặn không đổi gì
    }

    [Fact]
    public async Task HP02_PostsWrite_Body128KiB_ExactAccepted_OneOver413()
    {
        var baseLen = Encoding.UTF8.GetByteCount(PostJson(Guid.Empty, "\"đúng biên\""));
        var exact = PostJson(Guid.CreateVersion7(), "\"đúng biên\"", 128 * 1024 - baseLen);
        Assert.Equal(128 * 1024, Encoding.UTF8.GetByteCount(exact));
        Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, "/api/v1/posts", exact)).Status);
        var over = PostJson(Guid.CreateVersion7(), "\"đúng biên\"", 128 * 1024 - baseLen + 1);
        var r = await Send(HttpMethod.Post, "/api/v1/posts", over);
        Assert.Equal((HttpStatusCode.RequestEntityTooLarge, ErrorCodes.PayloadTooLarge), (r.Status, r.Code));
        Assert.Equal(128 * 1024, r.Root.GetProperty("error").GetProperty("details").GetProperty("limit").GetInt32());
    }

    [Fact]
    public async Task HP03_OldClientUnicodeEscapes_CountedAsDisplayedCharacters()
    {
        // 5.000 ký tự: "ệ" + emoji (cặp surrogate) viết dạng \uXXXX như JSON của client cũ (~45 KB < 128 KiB)
        var text = string.Concat(Enumerable.Repeat("\u1EC7\U0001F600", 2500));
        var id = Guid.CreateVersion7();
        var ok = await Send(HttpMethod.Post, "/api/v1/posts", PostJson(id, Escaped(text)));
        Assert.Equal(HttpStatusCode.OK, ok.Status);
        await using (var db = Db()) Assert.Equal(text, await db.Set<Post>().Where(p => p.Id == id).Select(p => p.Content).SingleAsync());
        _clock.Now = _clock.Now.AddMinutes(2);
        var over = await Send(HttpMethod.Post, "/api/v1/posts", PostJson(Guid.CreateVersion7(), Escaped(text + "a")));
        Assert.Equal((HttpStatusCode.UnprocessableEntity, ErrorCodes.ContentTooLong), (over.Status, over.Code));
        // Thông điệp lỗi: khoá đầu tiên của details là tên trường → câu báo (app cũ hiển thị giá trị đầu tiên)
        var first = over.Root.GetProperty("error").GetProperty("details").EnumerateObject().First();
        Assert.Equal("content", first.Name);
        Assert.DoesNotContain("\u1EC7", first.Value.GetString()); // không lặp lại nội dung người dùng
    }

    private string MsgJson(string contentLiteral, Guid? forward = null, int pad = 0)
        => $"{{\"id\":\"{Guid.CreateVersion7()}\",\"type\":1,\"content\":{contentLiteral}" + (forward is null ? "" : $",\"forwardFromMessageId\":\"{forward}\"") + "}" + new string(' ', pad);

    [Fact]
    public async Task HC01_ChatSend_FivePerSecond_SixtyPerMinute_Body32KiB()
    {
        var url = $"/api/v1/conversations/{_group}/messages";
        for (var i = 0; i < 5; i++) Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, url, MsgJson($"\"tin {i}\""))).Status);
        var burst = await Send(HttpMethod.Post, url, MsgJson("\"6 trong 1 giây\""));
        Assert.Equal((HttpStatusCode.TooManyRequests, ErrorCodes.RateLimited, "1"), (burst.Status, burst.Code, burst.RetryAfter));
        Assert.Equal(5, burst.Root.GetProperty("error").GetProperty("details").GetProperty("limit").GetInt32());
        // Rải đều: 5 tin mỗi giây → tới tin thứ 60 trong phút thì dừng (lượt bị chặn ở trên không tính)
        var sent = 5;
        while (sent < 60)
        {
            _clock.Now = _clock.Now.AddSeconds(1);
            for (var i = 0; i < 5 && sent < 60; i++, sent++) Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, url, MsgJson("\"x\""))).Status);
        }
        _clock.Now = _clock.Now.AddSeconds(1);
        var minute = await Send(HttpMethod.Post, url, MsgJson("\"61\""));
        Assert.Equal((HttpStatusCode.TooManyRequests, 60), (minute.Status, minute.Root.GetProperty("error").GetProperty("details").GetProperty("limit").GetInt32()));
        await using (var db = Db()) Assert.Equal(60, await db.Set<Message>().CountAsync(m => m.ConversationId == _group));

        // 32 KiB đúng biên (tin ảnh hay văn bản như nhau) / vượt 1 byte
        _clock.Now = _clock.Now.AddMinutes(2);
        var baseLen = Encoding.UTF8.GetByteCount(MsgJson("\"biên\""));
        Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, url, MsgJson("\"biên\"", pad: 32 * 1024 - baseLen))).Status);
        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, (await Send(HttpMethod.Post, url, MsgJson("\"biên\"", pad: 32 * 1024 - baseLen + 1))).Status);
        // 4.000 ký tự tiếng Việt escape \uXXXX (24 KB) vẫn lọt trần byte
        Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, url, MsgJson(Escaped(new string('\u1EC7', 4000))))).Status);
    }

    [Fact]
    public async Task HC02_Forward_TenPerMinute_AlsoCountsTowardSend()
    {
        var url = $"/api/v1/conversations/{_group}/messages";
        var src = (await Send(HttpMethod.Post, url, MsgJson("\"nguồn\""))).Root.GetProperty("data").GetProperty("id").GetGuid();
        var sends = 1;
        for (var i = 0; i < 10; i++)
        {
            if (sends % 5 == 0) _clock.Now = _clock.Now.AddSeconds(1);
            Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, url, MsgJson("null", src))).Status);
            sends++;
        }
        _clock.Now = _clock.Now.AddSeconds(1);
        var over = await Send(HttpMethod.Post, url, MsgJson("null", src));
        Assert.Equal((HttpStatusCode.TooManyRequests, 10), (over.Status, over.Root.GetProperty("error").GetProperty("details").GetProperty("limit").GetInt32()));
        // Lượt chuyển tiếp bị chặn vẫn tính vào chat.send: 12 lượt gửi đã dùng → còn 48 trong phút
        var ok = 0;
        for (var i = 0; i < 60; i++)
        {
            if (i % 5 == 0) _clock.Now = _clock.Now.AddSeconds(1);
            if ((await Send(HttpMethod.Post, url, MsgJson("\"t\""))).Status == HttpStatusCode.OK) ok++;
        }
        Assert.Equal(48, ok);
        await using var db = Db();
        Assert.Equal(10, await db.Set<Message>().CountAsync(m => m.IsForwarded));
    }

    [Fact]
    public async Task HR01_Reactions_ThirtyPerMinute_SharedPostsAndMessages_Comments_Twenty()
    {
        var postId = Guid.CreateVersion7();
        Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, "/api/v1/posts", PostJson(postId, "\"bài\""))).Status);
        var msg = (await Send(HttpMethod.Post, $"/api/v1/conversations/{_group}/messages", MsgJson("\"tin\""))).Root.GetProperty("data").GetProperty("id").GetGuid();
        for (var i = 0; i < 30; i++)
        {
            var r = i % 2 == 0
                ? await Send(HttpMethod.Post, $"/api/v1/posts/{postId}/reactions", $"{{\"kind\":{i % 6 + 1}}}")
                : await Send(HttpMethod.Put, $"/api/v1/conversations/{_group}/messages/{msg}/reaction", $"{{\"kind\":{i % 6 + 1}}}");
            Assert.Equal(HttpStatusCode.OK, r.Status);
        }
        Assert.Equal(HttpStatusCode.TooManyRequests, (await Send(HttpMethod.Post, $"/api/v1/posts/{postId}/reactions", "{\"kind\":1}")).Status);

        for (var i = 0; i < 20; i++)
            Assert.Equal(HttpStatusCode.OK, (await Send(HttpMethod.Post, $"/api/v1/posts/{postId}/comments", $"{{\"id\":\"{Guid.CreateVersion7()}\",\"content\":\"bình luận {i}\"}}")).Status);
        var c = await Send(HttpMethod.Post, $"/api/v1/posts/{postId}/comments", $"{{\"id\":\"{Guid.CreateVersion7()}\",\"content\":\"21\"}}");
        Assert.Equal((HttpStatusCode.TooManyRequests, ErrorCodes.RateLimited), (c.Status, c.Code));
        await using var db = Db();
        Assert.Equal(20, await db.Set<Post>().Where(p => p.Id == postId).Select(p => p.CommentCount).SingleAsync());
    }
}
