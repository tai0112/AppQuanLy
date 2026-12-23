using System.Collections.Concurrent;
using System.Reflection;
using System.Security.Claims;
using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Api.Hubs;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Files;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>Logger ghi lại mọi dòng (kiểm tra log không chứa nội dung riêng tư).</summary>
internal sealed class CapturingLogger<T> : ILogger<T>
{
    public readonly ConcurrentQueue<string> Lines = new();
    public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
    public bool IsEnabled(LogLevel logLevel) => true;
    public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        => Lines.Enqueue(formatter(state, exception) + exception);
}

/// <summary>
/// P0.3 — SignalR (giới hạn theo tài khoản qua mọi kết nối, bỏ lặng lẽ "đang gõ" dư, kiểm tra thành viên trước khi phát, gỡ người bị xoá khỏi
/// nhóm), quyền quản trị (người thao tác ≠ tài khoản được quản lý), danh mục tham chiếu tệp + dọn tệp mồ côi không xoá tệp còn dùng,
/// nhật ký API không chứa nội dung riêng tư.
/// </summary>
public sealed class RealtimeAndPermissionTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_P03R_{Guid.NewGuid():N}";
    private readonly FakeClock _clock = new(new DateTimeOffset(2026, 12, 23, 3, 0, 0, TimeSpan.Zero));
    private readonly P03Realtime _rt = new();

    private AppDbContext Db() => new(new Microsoft.EntityFrameworkCore.DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
        await new PermissionSeeder(db).SeedAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private async Task<Guid> UserAsync(string tag, Guid? role = null)
    {
        await using var db = Db();
        var id = Guid.CreateVersion7();
        var name = $"{tag}{id.ToString("N")[^8..]}";
        db.Users.Add(new User { Id = id, Email = $"{name}@p03r.local", Username = name, PasswordHash = "x", DisplayName = name });
        if (role is { } r) db.UserRoles.Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = id, RoleId = r });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task<Guid> GroupAsync(Guid owner, params Guid[] members)
    {
        await using var db = Db();
        var id = Guid.CreateVersion7();
        db.Set<Conversation>().Add(new Conversation { Id = id, Type = ConversationType.Group, Name = "G", CreatedByUserId = owner });
        foreach (var (m, role) in members.Select(m => (m, MemberRole.Editor)).Prepend((owner, MemberRole.Owner)))
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = m, Role = role });
        await db.SaveChangesAsync();
        return id;
    }

    // ───────────── SignalR

    private sealed class FakeCaller(string user, string conn) : HubCallerContext
    {
        public bool Aborted;
        public override string ConnectionId => conn;
        public override string? UserIdentifier => user;
        public override ClaimsPrincipal? User { get; } = new(new ClaimsIdentity([new Claim("sub", user)], "test"));
        public override IDictionary<object, object?> Items { get; } = new Dictionary<object, object?>();
        public override IFeatureCollection Features { get; } = new FeatureCollection();
        public override CancellationToken ConnectionAborted => CancellationToken.None;
        public override void Abort() => Aborted = true;
    }

    private sealed class Recorder : IClientProxy, IGroupManager
    {
        public readonly ConcurrentQueue<(string Target, string Method)> Sent = new();
        public readonly ConcurrentQueue<(string Conn, string Group, bool Added)> Groups = new();
        public string Target = "";
        public Task SendCoreAsync(string method, object?[] args, CancellationToken ct = default)
        {
            Sent.Enqueue((Target, method));
            return Task.CompletedTask;
        }
        public Task AddToGroupAsync(string connectionId, string groupName, CancellationToken ct = default) { Groups.Enqueue((connectionId, groupName, true)); return Task.CompletedTask; }
        public Task RemoveFromGroupAsync(string connectionId, string groupName, CancellationToken ct = default) { Groups.Enqueue((connectionId, groupName, false)); return Task.CompletedTask; }
    }

    private sealed class FakeClients(Recorder r) : IHubCallerClients
    {
        private IClientProxy P(string t) { r.Target = t; return r; }
        public IClientProxy Caller => P("caller");
        public IClientProxy Others => P("others");
        public IClientProxy OthersInGroup(string groupName) => P($"othersInGroup:{groupName}");
        public IClientProxy All => P("all");
        public IClientProxy AllExcept(IReadOnlyList<string> excludedConnectionIds) => P("allExcept");
        public IClientProxy Client(string connectionId) => P($"client:{connectionId}");
        public IClientProxy Clients(IReadOnlyList<string> connectionIds) => P("clients");
        public IClientProxy Group(string groupName) => P($"group:{groupName}");
        public IClientProxy GroupExcept(string groupName, IReadOnlyList<string> excludedConnectionIds) => P($"groupExcept:{groupName}");
        public IClientProxy Groups(IReadOnlyList<string> groupNames) => P("groups");
        public IClientProxy User(string userId) => P($"user:{userId}");
        public IClientProxy Users(IReadOnlyList<string> userIds) => P("users");
    }

    private (RequestLimitGuard Guard, ChatHubLimitFilter Filter, CapturingLogger<ChatHubLimitFilter> Log) Limits()
    {
        var opts = new RequestLimitOptions();
        new RequestLimitDefaults().PostConfigure(null, opts);
        var guard = new RequestLimitGuard(new StaticMonitor<RequestLimitOptions>(opts), new SlidingWindowLimiter(_clock));
        var log = new CapturingLogger<ChatHubLimitFilter>();
        return (guard, new ChatHubLimitFilter(guard, log), log);
    }

    private ValueTask<object?> Invoke(ChatHubLimitFilter filter, ChatHub hub, FakeCaller caller, string method, params object?[] args)
    {
        var mi = typeof(ChatHub).GetMethod(method)!;
        var ctx = new HubInvocationContext(caller, new ServiceCollection().BuildServiceProvider(), hub, mi, args);
        return filter.InvokeMethodAsync(ctx, c => new ValueTask<object?>(InvokeHub(c)));

        static async Task<object?> InvokeHub(HubInvocationContext c)
        {
            await (Task)c.HubMethod.Invoke(c.Hub, [.. c.HubMethodArguments])!;
            return null;
        }
    }

    private ChatHub Hub(AppDbContext db, FakeCaller caller, Recorder rec, ChatConnectionRegistry reg)
        => new(new ChatService(db, new SocialLookup(db, _rt), _rt), reg) { Context = caller, Clients = new FakeClients(rec), Groups = rec };

    [Fact]
    public async Task S01_Typing_TwoPerSecondPerAccount_AcrossConnections_ExtrasDroppedSilently_ConnectionKept()
    {
        var a = await UserAsync("sa");
        var b = await UserAsync("sb");
        var g = await GroupAsync(a, b);
        var (_, filter, log) = Limits();
        var rec = new Recorder();
        var reg = new ChatConnectionRegistry();
        await using var db = Db();
        var phone = new FakeCaller(a.ToString(), "c-phone");
        var web = new FakeCaller(a.ToString(), "c-web");
        // 2 sự kiện từ 2 kết nối khác nhau của cùng tài khoản → đủ 2 / giây; sự kiện thứ 3, 4 bị bỏ (không lỗi, không ngắt kết nối)
        Assert.Null(await Invoke(filter, Hub(db, phone, rec, reg), phone, nameof(ChatHub.Typing), g, true));
        Assert.Null(await Invoke(filter, Hub(db, web, rec, reg), web, nameof(ChatHub.Typing), g, true));
        Assert.Null(await Invoke(filter, Hub(db, phone, rec, reg), phone, nameof(ChatHub.Typing), g, false));
        Assert.Null(await Invoke(filter, Hub(db, web, rec, reg), web, nameof(ChatHub.Typing), g, false));
        Assert.Equal(2, rec.Sent.Count(x => x.Method == "Typing"));
        Assert.False(phone.Aborted || web.Aborted);
        // Người khác không bị ảnh hưởng; sang giây sau lại được
        var bc = new FakeCaller(b.ToString(), "c-b");
        await Invoke(filter, Hub(db, bc, rec, reg), bc, nameof(ChatHub.Typing), g, true);
        _clock.Now = _clock.Now.AddSeconds(1);
        await Invoke(filter, Hub(db, phone, rec, reg), phone, nameof(ChatHub.Typing), g, false);
        Assert.Equal(4, rec.Sent.Count(x => x.Method == "Typing"));
        Assert.All(rec.Sent, x => Assert.Equal($"othersInGroup:{HubGroups.Conversation(g)}", x.Target));
        Assert.Empty(log.Lines); // bỏ lặng lẽ, không ghi log theo từng phím
    }

    [Fact]
    public async Task S02_Typing_And_Join_CheckMembership_RemovedMemberDetachedFromGroup()
    {
        var a = await UserAsync("ma");
        var b = await UserAsync("mb");
        var outsider = await UserAsync("mo");
        var g = await GroupAsync(a, b);
        var (_, filter, _) = Limits();
        var rec = new Recorder();
        var reg = new ChatConnectionRegistry();
        await using var db = Db();
        var o = new FakeCaller(outsider.ToString(), "c-o");
        // Người ngoài: không vào được nhóm phòng, "đang gõ" không được phát
        await Assert.ThrowsAsync<AppException>(async () => await Invoke(filter, Hub(db, o, rec, reg), o, nameof(ChatHub.JoinConversation), g));
        await Invoke(filter, Hub(db, o, rec, reg), o, nameof(ChatHub.Typing), g, true);
        Assert.Empty(rec.Sent);
        Assert.DoesNotContain(rec.Groups, x => x.Conn == "c-o" && x.Added);

        // b vào phòng, rồi bị xoá khỏi nhóm: kết nối của b bị gỡ khỏi nhóm realtime (qua RealtimeNotifier + registry); gõ tiếp → bỏ
        var bc = new FakeCaller(b.ToString(), "c-b");
        var hubB = Hub(db, bc, rec, reg);
        await hubB.OnConnectedAsync();
        await Invoke(filter, hubB, bc, nameof(ChatHub.JoinConversation), g);
        Assert.Contains(rec.Groups, x => x == ("c-b", HubGroups.Conversation(g), true));
        Assert.Equal(["c-b"], reg.Connections(b));
        await using (var db2 = Db()) await new ChatService(db2, new SocialLookup(db2, _rt), _rt).RemoveMemberAsync(a, g, b, default);
        Assert.Contains(_rt.Removed, x => x == (b, g));
        await Invoke(filter, Hub(db, bc, rec, reg), bc, nameof(ChatHub.Typing), g, true);
        Assert.DoesNotContain(rec.Sent, x => x.Method == "Typing");
        Assert.Contains(rec.Groups, x => x == ("c-b", HubGroups.Conversation(g), false));
        await hubB.OnDisconnectedAsync(null);
        Assert.Empty(reg.Connections(b));
    }

    [Fact]
    public async Task S03_Join_RateLimitedPerAccount_HubException_NotDisconnect_HubHasNoSendMethod()
    {
        var a = await UserAsync("ja");
        var g = await GroupAsync(a);
        var (_, filter, log) = Limits();
        var rec = new Recorder();
        var reg = new ChatConnectionRegistry();
        await using var db = Db();
        var c = new FakeCaller(a.ToString(), "c-1");
        for (var i = 0; i < 60; i++) await Invoke(filter, Hub(db, c, rec, reg), c, nameof(ChatHub.JoinConversation), g);
        var ex = await Assert.ThrowsAsync<HubException>(async () => await Invoke(filter, Hub(db, c, rec, reg), c, nameof(ChatHub.JoinConversation), g));
        Assert.StartsWith(ErrorCodes.RateLimited, ex.Message);
        Assert.False(c.Aborted);
        Assert.All(log.Lines, l => Assert.DoesNotContain(g.ToString(), l)); // log chỉ mã chính sách + người dùng
        // Gửi tin chỉ qua REST: hub chat không có phương thức gửi tin
        var methods = typeof(ChatHub).GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.DeclaredOnly).Select(m => m.Name).ToHashSet();
        Assert.Equal(new HashSet<string> { "OnConnectedAsync", "OnDisconnectedAsync", "JoinConversation", "LeaveConversation", "Typing" }, methods);
        // NotificationHub không gắn chính sách giới hạn nào
        Assert.DoesNotContain(typeof(NotificationHub).GetMethods(), m => m.GetCustomAttribute<HubRatePolicyAttribute>() is not null);
    }

    // ───────────── Quản trị: tách quyền người thao tác khỏi tài khoản được quản lý

    private static AdminService Admin(AppDbContext db) => new(db, new PermissionService(db, new MemoryCache(new MemoryCacheOptions())),
        new LHT.Application.Features.Auth.AuthService(db, null!, TimeProvider.System, new NoopRealtime()), null!);

    [Fact]
    public async Task A01_UserManager_CannotResetLockDeleteOrDemote_Admin_ButCanManageNormalUser_AdminCan()
    {
        Guid adminRole, userRole, mgrRole;
        await using (var db = Db())
        {
            adminRole = await db.Roles.Where(r => r.Code == Perm.RoleAdmin).Select(r => r.Id).FirstAsync();
            userRole = await db.Roles.Where(r => r.Code == Perm.RoleUser).Select(r => r.Id).FirstAsync();
            var mgr = new Role { Id = Guid.CreateVersion7(), Code = "MGR_P03", Name = "Quản lý tài khoản" };
            db.Roles.Add(mgr);
            db.RoleOperations.Add(new RoleOperation { Id = Guid.CreateVersion7(), RoleId = mgr.Id, OperationId = await db.Operations.Where(o => o.Code == Perm.QuanTriNguoiDung).Select(o => o.Id).FirstAsync() });
            await db.SaveChangesAsync();
            mgrRole = mgr.Id;
        }
        var admin1 = await UserAsync("ad1", adminRole);
        var admin2 = await UserAsync("ad2", adminRole);
        var manager = await UserAsync("mgr", mgrRole);
        var normal = await UserAsync("usr", userRole);
        string hashBefore;
        await using (var db = Db()) hashBefore = await db.Users.Where(u => u.Id == admin1).Select(u => u.PasswordHash).SingleAsync();

        await using (var db = Db())
        {
            Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => Admin(db).ResetPasswordAsync(admin1, "MatKhauMoi123", default, manager))).StatusCode);
            Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => Admin(db).SetLockedAsync(manager, admin1, true, default))).StatusCode);
            Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => Admin(db).DeleteUserAsync(manager, admin1, default))).StatusCode);
            Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => Admin(db).SetUserRolesAsync(admin1, [userRole], default, manager))).StatusCode);
        }
        await using (var db = Db())
        {
            var u = await db.Users.AsNoTracking().SingleAsync(x => x.Id == admin1);
            Assert.Equal((hashBefore, false), (u.PasswordHash, u.IsLocked));
            Assert.True(await db.UserRoles.AnyAsync(x => x.MemberUserId == admin1 && x.RoleId == adminRole));
        }
        // Người dùng thường: người quản lý tài khoản vẫn làm được như trước
        await using (var db = Db()) await Admin(db).SetLockedAsync(manager, normal, true, default);
        await using (var db = Db()) Assert.True(await db.Users.Where(x => x.Id == normal).Select(x => x.IsLocked).SingleAsync());
        // Quản trị viên (có quyền Vai trò) thao tác được trên quản trị viên khác
        await using (var db = Db()) await Admin(db).SetLockedAsync(admin2, admin1, true, default);
        await using (var db = Db()) Assert.True(await db.Users.Where(x => x.Id == admin1).Select(x => x.IsLocked).SingleAsync());
    }

    [Fact]
    public void A02_EveryAdminRoute_HasServerSidePermission()
    {
        // Mọi action dưới /api/v1/admin/... hoặc .../admin/... phải có [HasPermission] ở action hoặc controller (trừ đóng phiên truy cập của chính mình,
        // dịch vụ tự kiểm tra người mở phiên).
        var allowed = new HashSet<string> { "AdminDataController.Close", "AdminDataController.Capabilities" };
        var missing = new List<string>();
        foreach (var t in typeof(LHT.Api.Controllers.AdminController).Assembly.GetTypes().Where(t => typeof(Microsoft.AspNetCore.Mvc.ControllerBase).IsAssignableFrom(t) && !t.IsAbstract))
        {
            var route = string.Join("|", t.GetCustomAttributes<Microsoft.AspNetCore.Mvc.RouteAttribute>(true).Select(r => r.Template));
            var classPerm = t.GetCustomAttributes<HasPermissionAttribute>().Any();
            foreach (var m in t.GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.DeclaredOnly))
            {
                var http = m.GetCustomAttributes<Microsoft.AspNetCore.Mvc.Routing.HttpMethodAttribute>().FirstOrDefault();
                if (http is null) continue;
                var full = $"{route}/{http.Template}";
                if (!full.Contains("admin", StringComparison.OrdinalIgnoreCase)) continue;
                if (classPerm || m.GetCustomAttributes<HasPermissionAttribute>().Any() || allowed.Contains($"{t.Name}.{m.Name}")) continue;
                missing.Add($"{t.Name}.{m.Name} {full}");
            }
        }
        Assert.Empty(missing);
    }

    // ───────────── Tham chiếu tệp: dọn tệp mồ côi không được xoá tệp còn dùng (P0.3 / CleanOrphanFiles)

    [Fact]
    public void F01_FileReferenceCatalogue_CoversEveryFileColumnInDomain()
    {
        var found = typeof(StoredFile).Assembly.GetTypes()
            .SelectMany(t => t.GetProperties(BindingFlags.Public | BindingFlags.Instance | BindingFlags.DeclaredOnly)
                .Where(p => (p.PropertyType == typeof(Guid) || p.PropertyType == typeof(Guid?)) && p.Name.EndsWith("FileId", StringComparison.Ordinal))
                .Select(p => $"{t.Name}.{p.Name}"))
            .ToHashSet();
        // Nếu test này hỏng: có module mới tham chiếu tệp → thêm vào FileReferences.IsReferencedAsync VÀ StorageMaintenanceService.UnusedFilesReportAsync
        var catalogued = new HashSet<string>
        {
            "Attachment.FileId", "EventPhoto.FileId", "User.AvatarFileId", "Conversation.AvatarFileId", "Event.CoverFileId", "SavingsJar.CoverFileId",
            "Plan.CoverFileId", "LoveCounter.MyPhotoFileId", "LoveCounter.PartnerPhotoFileId", "RentalReading.FileId", "RentalBill.FileId",
        };
        Assert.Equal(catalogued.OrderBy(x => x), found.OrderBy(x => x));
    }

    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, (byte)'J', (byte)'F', (byte)'I', (byte)'F', 0, 1, 1, 0, 0, 1];

    [Fact]
    public async Task F02_CleanOrphanFiles_KeepsRentalChatAndPendingReferences_RejectedChangeNeverDeletes()
    {
        var me = await UserAsync("fo");
        var other = await UserAsync("fx");
        var storage = new DebtPhotoFileStorage();
        Guid fReading, fBill, fChat, fPending, fFree, fRejected, propId, periodId, meterId;
        await using (var db = Db())
        {
            fReading = await LegacyFiles.SeedAsync(db, storage, me, Jpeg);
            fBill = await LegacyFiles.SeedAsync(db, storage, me, Jpeg);
            fChat = await LegacyFiles.SeedAsync(db, storage, me, Jpeg);
            fPending = await LegacyFiles.SeedAsync(db, storage, me, Jpeg);
            fFree = await LegacyFiles.SeedAsync(db, storage, me, Jpeg);
            fRejected = await LegacyFiles.SeedAsync(db, storage, me, Jpeg);
            propId = Guid.CreateVersion7(); meterId = Guid.CreateVersion7(); periodId = Guid.CreateVersion7();
            db.Add(new RentalProperty { Id = propId, UserId = me, Name = "Nhà" });
            db.Add(new RentalMeter { Id = meterId, UserId = me, PropertyId = propId, Name = "Công tơ" });
            db.Add(new RentalReading { Id = Guid.CreateVersion7(), UserId = me, MeterId = meterId, ReadOn = new DateOnly(2026, 12, 1), Value = 10, FileId = fReading });
            db.Add(new RentalPeriod { Id = periodId, UserId = me, PropertyId = propId, Period = new DateOnly(2026, 12, 1), StartDate = new DateOnly(2026, 12, 1), EndDate = new DateOnly(2026, 12, 31) });
            db.Add(new RentalBill { Id = Guid.CreateVersion7(), UserId = me, PeriodId = periodId, FeeGroup = 1, Amount = 1, FileId = fBill });
            await db.SaveChangesAsync();
        }
        var g = await GroupAsync(me);
        await using (var db = Db())
        {
            db.Add(new Message { Id = Guid.CreateVersion7(), ConversationId = g, SenderId = me, Type = MessageType.Image, Content = fChat.ToString().ToUpperInvariant(), ClientSentAt = DateTimeOffset.UtcNow, ServerReceivedAt = DateTimeOffset.UtcNow });
            db.Add(new UploadReservation { Id = fPending, UserId = me, ReservedSize = 1, DayKey = 20261223, ExpiresAt = DateTimeOffset.UtcNow.AddMinutes(5) });
            // Đính kèm giao dịch cũng trỏ tới các tệp trên (đã đồng bộ trước đó)
            foreach (var f in new[] { fReading, fBill, fChat, fPending, fFree })
                db.Add(new Attachment { Id = Guid.CreateVersion7(), UserId = me, OwnerType = AttachmentOwnerType.Transaction, OwnerId = Guid.CreateVersion7(), FileId = f });
            // Đính kèm của NGƯỜI KHÁC (Id trùng) — lượt đẩy của me bị từ chối, không được kéo theo xoá tệp fRejected của me
            db.Add(new Attachment { Id = Guid.CreateVersion7(), UserId = other, OwnerType = AttachmentOwnerType.Transaction, OwnerId = Guid.CreateVersion7(), FileId = await LegacyFiles.SeedAsync(db, storage, other, Jpeg) });
            await db.SaveChangesAsync();
        }
        List<Attachment> mine;
        Guid otherAtt;
        await using (var db = Db())
        {
            mine = await db.Set<Attachment>().AsNoTracking().Where(a => a.UserId == me).ToListAsync();
            otherAtt = await db.Set<Attachment>().Where(a => a.UserId == other).Select(a => a.Id).SingleAsync();
        }
        var changes = mine.Select(a => new SyncChange("attachments", System.Text.Json.JsonSerializer.SerializeToElement(
                new { id = a.Id, ownerType = 1, ownerId = a.OwnerId, fileId = a.FileId, sortOrder = 0, deletedAt = DateTimeOffset.UtcNow }, System.Text.Json.JsonSerializerOptions.Web)))
            .Append(new SyncChange("attachments", System.Text.Json.JsonSerializer.SerializeToElement(
                new { id = otherAtt, ownerType = 1, ownerId = Guid.CreateVersion7(), fileId = fRejected, sortOrder = 0 }, System.Text.Json.JsonSerializerOptions.Web)))
            .ToList();
        await using (var db = Db())
            await new SyncService(db, TimeProvider.System, new NoopRealtime(), storage, new FakePerms(Perm.GiaoDich)).PushAsync(me, new SyncPushRequest(changes), default);

        await using (var db = Db())
        {
            foreach (var kept in new[] { fReading, fBill, fChat, fPending, fRejected })
                Assert.True(await db.Set<StoredFile>().AnyAsync(f => f.Id == kept), $"tệp {kept} bị xoá dù còn tham chiếu / thuộc lượt bị từ chối");
            Assert.False(await db.Set<StoredFile>().AnyAsync(f => f.Id == fFree)); // không còn tham chiếu nào → được dọn (hành vi cũ giữ nguyên)
            foreach (var f in new[] { fReading, fBill, fChat, fPending, fRejected })
                Assert.True(await FileReferences.IsReferencedAsync(db, f, default) || f == fRejected);
        }
        Assert.Single(storage.Deleted);
    }

    // ───────────── Nhật ký không chứa nội dung riêng tư

    [Fact]
    public void L01_ApiLogs_NeverStorePostOrChatBodies_SearchTermRedacted_EvenWhenConfigOverrides()
    {
        var o = new ApiLogOptions { NoBodyPaths = ["/api/v1/auth"] }; // cấu hình máy chủ ghi đè danh sách
        foreach (var p in new[] { "/api/v1/posts", "/api/v1/posts/abc/comments", "/api/v1/conversations/x/messages", "/api/v1/conversations/x/messages/search" })
            Assert.True(o.IsNoBody(p), p);
        Assert.False(o.IsNoBody("/api/v1/postsX"));
        var q = new QueryCollection(new Dictionary<string, Microsoft.Extensions.Primitives.StringValues> { ["q"] = "bí mật riêng", ["limit"] = "30" });
        var red = ApiLoggingMiddleware.RedactQuery(q);
        Assert.DoesNotContain("bí", Uri.UnescapeDataString(red));
        Assert.Contains("q=***", red);
        Assert.Contains("limit=30", red);
    }
}
