using System.Data.Common;
using LHT.Api.Common;
using LHT.Application.Abstractions;
using LHT.Application.Features;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

internal sealed class HotfixCommandCounter : DbCommandInterceptor
{
    public int Count;
    public override ValueTask<InterceptionResult<DbDataReader>> ReaderExecutingAsync(DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result, CancellationToken ct = default)
    {
        Interlocked.Increment(ref Count);
        return base.ReaderExecutingAsync(command, eventData, result, ct);
    }

    public override InterceptionResult<DbDataReader> ReaderExecuting(DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result)
    {
        Interlocked.Increment(ref Count);
        return base.ReaderExecuting(command, eventData, result);
    }
}

public sealed class FriendsHotfixTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Hotfix_{Guid.NewGuid():N}";
    private readonly V5SocialRecordingRealtime _rt = new();

    private AppDbContext CreateDb(HotfixCommandCounter? counter = null)
    {
        var b = new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System));
        if (counter is not null) b.AddInterceptors(counter);
        return new AppDbContext(b.Options);
    }

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    [Fact]
    public async Task FP08_FP09_ListAsync_IsConstantQueries_And_GetOrCreateDirect_DoesNotLoadAllRooms()
    {
        Guid me;
        var friends = new List<Guid>();
        await using (var db = CreateDb())
        {
            me = Guid.CreateVersion7();
            db.Users.Add(new User { Id = me, Email = "me@test.local", Username = "meuser", PasswordHash = "x", DisplayName = "Me" });
            for (var i = 0; i < 20; i++)
            {
                var fid = Guid.CreateVersion7();
                friends.Add(fid);
                db.Users.Add(new User { Id = fid, Email = $"f{i}@test.local", Username = $"friend{i}", PasswordHash = "x", DisplayName = $"Friend {i}" });
                db.Friendships.Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = me, AddresseeId = fid, Status = FriendshipStatus.Accepted, AcceptedAt = DateTimeOffset.UtcNow });
            }
            await db.SaveChangesAsync();
        }

        // Create 20 direct conversations with messages & unread counts
        await using (var db = CreateDb())
        {
            var lookup = new SocialLookup(db, _rt);
            var chat = new ChatService(db, lookup, _rt, new V5SocialNoopPush());
            for (var i = 0; i < 20; i++)
            {
                var conv = await chat.GetOrCreateDirectAsync(me, friends[i], CancellationToken.None);
                await chat.SendAsync(friends[i], conv.Id, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Text, $"Hi {i}", null, null, null), CancellationToken.None);
            }
        }

        // Measure ListAsync SQL commands for 20 conversations (must be constant, <= 10 commands, NOT 2N+6 = 46+)
        var listCounter = new HotfixCommandCounter();
        await using (var db = CreateDb(listCounter))
        {
            var chat = new ChatService(db, new SocialLookup(db, _rt), _rt, new V5SocialNoopPush());
            var list = await chat.ListAsync(me, CancellationToken.None);
            Assert.Equal(20, list.Count);
            Assert.All(list, c => Assert.Equal(1, c.UnreadCount));
        }
        Assert.InRange(listCounter.Count, 1, 10);

        // Measure GetOrCreateDirectAsync SQL commands for an existing room (must be <= 12, independent of 20 other rooms)
        var directCounter = new HotfixCommandCounter();
        await using (var db = CreateDb(directCounter))
        {
            var chat = new ChatService(db, new SocialLookup(db, _rt), _rt, new V5SocialNoopPush());
            var dto = await chat.GetOrCreateDirectAsync(me, friends[0], CancellationToken.None);
            Assert.Equal(1, dto.UnreadCount);
        }
        Assert.InRange(directCounter.Count, 1, 12);
    }

    [Fact]
    public async Task FP08_Concurrent_GetOrCreateDirect_CreatesOnlyOneConversation()
    {
        Guid a, b;
        await using (var db = CreateDb())
        {
            a = Guid.CreateVersion7();
            b = Guid.CreateVersion7();
            db.Users.AddRange(
                new User { Id = a, Email = "a@test.local", Username = "usera", PasswordHash = "x", DisplayName = "A" },
                new User { Id = b, Email = "b@test.local", Username = "userb", PasswordHash = "x", DisplayName = "B" });
            db.Friendships.Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = a, AddresseeId = b, Status = FriendshipStatus.Accepted, AcceptedAt = DateTimeOffset.UtcNow });
            await db.SaveChangesAsync();
        }

        await Task.WhenAll(
            Task.Run(async () =>
            {
                await using var db = CreateDb();
                await new ChatService(db, new SocialLookup(db, _rt), _rt, new V5SocialNoopPush()).GetOrCreateDirectAsync(a, b, CancellationToken.None);
            }),
            Task.Run(async () =>
            {
                await using var db = CreateDb();
                await new ChatService(db, new SocialLookup(db, _rt), _rt, new V5SocialNoopPush()).GetOrCreateDirectAsync(b, a, CancellationToken.None);
            }));

        await using (var db = CreateDb())
        {
            var count = await db.Conversations.CountAsync(c => c.Type == ConversationType.Direct);
            Assert.Equal(1, count);
        }
    }

    [Fact]
    public async Task FP10_ExceptionMiddleware_ClassifiesClientAbortAs499_AndServerCancelAs504()
    {
        var env = new TestHostEnv();
        var mwClient = new ExceptionMiddleware(_ => throw new OperationCanceledException(), NullLogger<ExceptionMiddleware>.Instance, env);
        var ctx1 = new DefaultHttpContext();
        using var cts = new CancellationTokenSource();
        cts.Cancel();
        ctx1.RequestAborted = cts.Token;

        await mwClient.InvokeAsync(ctx1);
        Assert.Equal("client_aborted", ctx1.Items[ExceptionMiddleware.CancelOutcomeKey]);
        Assert.Equal(499, ctx1.Response.StatusCode);

        var mwServer = new ExceptionMiddleware(_ => throw new OperationCanceledException(), NullLogger<ExceptionMiddleware>.Instance, env);
        var ctx2 = new DefaultHttpContext();
        ctx2.Response.Body = new MemoryStream();
        await mwServer.InvokeAsync(ctx2);
        Assert.Equal("server_canceled", ctx2.Items[ExceptionMiddleware.CancelOutcomeKey]);
        Assert.Equal(504, ctx2.Response.StatusCode);
    }

    private sealed class TestHostEnv : IHostEnvironment
    {
        public string EnvironmentName { get; set; } = Environments.Production;
        public string ApplicationName { get; set; } = "LHT.Tests";
        public string ContentRootPath { get; set; } = AppContext.BaseDirectory;
        public Microsoft.Extensions.FileProviders.IFileProvider ContentRootFileProvider { get; set; } = null!;
    }
}

