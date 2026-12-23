using System.Text.Json;
using FirebaseAdmin;
using FirebaseAdmin.Messaging;
using Google.Apis.Auth.OAuth2;
using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace LHT.Infrastructure.Services;

/// <summary>
/// Gửi Remote Push thực tế qua Firebase Cloud Messaging (HTTP v1 → Android FCM &amp; iOS APNs).
/// Tự động tạo scope riêng để truy vấn Device tokens và dọn token hết hạn (Unregistered).
/// </summary>
public sealed class FcmPushSender(
    IServiceScopeFactory scopeFactory,
    IConfiguration config,
    ILogger<FcmPushSender> logger) : IPushSender
{
    private readonly SemaphoreSlim _gate = new(8);

    /// <summary>
    /// P1: ngắt gọi FCM sau 5 lượt gửi lỗi tạm thời liên tiếp (60 s, gấp đôi tới 15 phút) — trong lúc ngắt, mọi người nhận được báo
    /// "thử lại" (hàng đợi đẩy giữ nguyên, gửi lại sau), không gọi FCM. Mỗi lệnh gửi có thời hạn <see cref="SendTimeout"/>.
    /// </summary>
    public LHT.Application.Common.CircuitBreaker Breaker { get; } = new("push.fcm", TimeProvider.System);

    public static TimeSpan SendTimeout { get; set; } = TimeSpan.FromSeconds(20);
    private readonly object _initLock = new();
    private FirebaseApp? _app;
    private bool _initAttempted;

    private FirebaseMessaging? GetMessaging()
    {
        if (_app is not null) return FirebaseMessaging.GetMessaging(_app);
        if (_initAttempted) return null;
        lock (_initLock)
        {
            if (_app is not null) return FirebaseMessaging.GetMessaging(_app);
            if (_initAttempted) return null;
            _initAttempted = true;
            try
            {
                var json = Environment.GetEnvironmentVariable("FIREBASE_CREDENTIALS_JSON") ?? config["Firebase:CredentialsJson"];
                var path = Environment.GetEnvironmentVariable("FIREBASE_CREDENTIALS_PATH") ?? config["Firebase:CredentialsPath"];
                GoogleCredential? cred = null;
                if (!string.IsNullOrWhiteSpace(json))
                    cred = CredentialFactory.FromJson<ServiceAccountCredential>(json).ToGoogleCredential();
                else if (!string.IsNullOrWhiteSpace(path) && File.Exists(path))
                    cred = CredentialFactory.FromFile<ServiceAccountCredential>(path).ToGoogleCredential();

                if (cred is null)
                {
                    logger.LogWarning("[PUSH] Thiếu Firebase credentials (FIREBASE_CREDENTIALS_JSON / Firebase:CredentialsPath) — chưa thể gửi push thực tế.");
                    return null;
                }

                _app = FirebaseApp.DefaultInstance ?? FirebaseApp.Create(new AppOptions { Credential = cred });
                return FirebaseMessaging.GetMessaging(_app);
            }
            catch (Exception ex)
            {
                logger.LogError(ex, "[PUSH] Khởi tạo FirebaseAdmin thất bại");
                return null;
            }
        }
    }

    public Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default)
    {
        var dict = ToStringMap(data);
        return SendManyAsync([userId], title, body, dict, ct);
    }

    public Task SendManyAsync(
        IReadOnlyCollection<Guid> userIds,
        string title,
        string? body,
        IReadOnlyDictionary<string, string>? data = null,
        CancellationToken ct = default)
        => DeliverAsync(userIds, title, body, data, ct);

    /// <summary>
    /// Gửi tới mọi thiết bị của người nhận. Người nhận cần thử lại = có thiết bị lỗi TẠM THỜI (mạng, Unavailable/Internal/QuotaExceeded)
    /// và không thiết bị nào nhận được. Token hỏng (Unregistered/InvalidArgument) bị xoá, không thử lại.
    /// </summary>
    public async Task<PushDelivery> DeliverAsync(
        IReadOnlyCollection<Guid> userIds,
        string title,
        string? body,
        IReadOnlyDictionary<string, string>? data = null,
        CancellationToken ct = default)
    {
        if (userIds.Count == 0) return PushDelivery.Ok;
        var messaging = GetMessaging();
        if (messaging is null)
        {
            // Máy chủ chưa cấu hình Firebase: không thử lại mãi (cấu hình sau cũng không gửi bù thông báo cũ)
            logger.LogInformation("push.skip_no_credentials users={Count}", userIds.Count); // không ghi tiêu đề / nội dung
            return PushDelivery.Ok;
        }

        List<(Guid Id, string Token, Guid UserId)> targets;
        await using (var scope = scopeFactory.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<IAppDbContext>();
            targets = await db.Set<Device>().AsNoTracking()
                .Where(d => userIds.Contains(d.UserId) && d.FcmToken != null && d.FcmToken != "")
                .Select(d => new ValueTuple<Guid, string, Guid>(d.Id, d.FcmToken!, d.UserId))
                .ToListAsync(ct);
        }

        if (targets.Count == 0) return PushDelivery.Ok;
        var delivered = new HashSet<Guid>();
        var transient = new HashSet<Guid>();
        string? lastError = null;

        var payloadData = data is null ? new Dictionary<string, string>() : new Dictionary<string, string>(data);
        payloadData.TryGetValue("conversationId", out var convId);

        var deadDeviceIds = new List<Guid>();
        foreach (var chunk in targets.Chunk(500))
        {
            var tokens = chunk.Select(x => x.Token).Distinct().ToList();
            if (tokens.Count == 0) continue;

            var msg = new MulticastMessage
            {
                Tokens = tokens,
                Notification = new FirebaseAdmin.Messaging.Notification { Title = title, Body = body ?? string.Empty },
                Data = payloadData,
                Android = new AndroidConfig
                {
                    Priority = Priority.High,
                    Notification = new AndroidNotification
                    {
                        ChannelId = "lht_chat_high",
                        Sound = "default",
                        Tag = string.IsNullOrEmpty(convId) ? null : $"chat_{convId}",
                    },
                },
                Apns = new ApnsConfig
                {
                    Headers = new Dictionary<string, string> { ["apns-priority"] = "10" },
                    Aps = new Aps
                    {
                        Sound = "default",
                        ThreadId = string.IsNullOrEmpty(convId) ? null : convId,
                    },
                },
            };

            if (!Breaker.TryAcquire(out var openFor))
            {
                // Đang ngắt: không gọi FCM, hàng đợi gửi lại sau (không mất thông báo)
                lastError = "CIRCUIT_OPEN";
                transient.UnionWith(chunk.Select(x => x.UserId));
                LHT.Application.Common.LogThrottle.Shared.Warn(logger, "push.circuit_open", "push.circuit_open retry_in_s={Seconds}", (int)openFor.TotalSeconds);
                continue;
            }
            var breakerDone = false;
            await _gate.WaitAsync(ct);
            try
            {
                BatchResponse? res = null;
                using var sendCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                sendCts.CancelAfter(SendTimeout);
                for (var attempt = 0; attempt < 2; attempt++)
                {
                    try
                    {
                        res = await messaging.SendEachForMulticastAsync(msg, sendCts.Token);
                        break;
                    }
                    catch (FirebaseMessagingException fex) when (attempt == 0 && (fex.MessagingErrorCode is MessagingErrorCode.Unavailable or MessagingErrorCode.Internal))
                    {
                        await Task.Delay(250, ct);
                    }
                }
                if (res is null) continue;
                // Mọi thiết bị lỗi tạm thời (không thành công nào) = phụ thuộc lỗi; có ít nhất một thành công / lỗi do token = phụ thuộc sống
                var allTransient = res.Responses.Count > 0 && res.Responses.All(r => !r.IsSuccess && r.Exception?.MessagingErrorCode
                    is null or MessagingErrorCode.Unavailable or MessagingErrorCode.Internal or MessagingErrorCode.QuotaExceeded);
                if (allTransient) Breaker.Failure(); else Breaker.Success();
                breakerDone = true;

                for (var i = 0; i < res.Responses.Count; i++)
                {
                    var r = res.Responses[i];
                    var owners = chunk.Where(x => x.Token == tokens[i]).Select(x => x.UserId);
                    if (r.IsSuccess)
                    {
                        delivered.UnionWith(owners);
                        continue;
                    }
                    var code = r.Exception?.MessagingErrorCode;
                    if (code is MessagingErrorCode.Unregistered or MessagingErrorCode.InvalidArgument)
                    {
                        var badToken = tokens[i];
                        deadDeviceIds.AddRange(chunk.Where(x => x.Token == badToken).Select(x => x.Id));
                    }
                    else
                    {
                        LHT.Application.Common.LogThrottle.Shared.Warn(logger, $"push.send_failed:{code}", "push.send_failed code={Code}", code);
                        lastError = $"{code}";
                        if (code is null or MessagingErrorCode.Unavailable or MessagingErrorCode.Internal or MessagingErrorCode.QuotaExceeded)
                            transient.UnionWith(owners);
                    }
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested)
            {
                if (!breakerDone) { Breaker.Failure(); breakerDone = true; }
                LHT.Application.Common.LogThrottle.Shared.Warn(logger, "push.multicast_error", "push.multicast_error devices={Count} type={Type}", tokens.Count, ex.GetType().Name);
                lastError = ex.GetType().Name;
                transient.UnionWith(chunk.Select(x => x.UserId));
            }
            finally
            {
                if (!breakerDone) Breaker.Abandon();
                _gate.Release();
            }
        }

        if (deadDeviceIds.Count > 0)
        {
            try
            {
                await using var scope = scopeFactory.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<IAppDbContext>();
                var dead = await db.Set<Device>().Where(d => deadDeviceIds.Contains(d.Id)).ToListAsync(CancellationToken.None);
                foreach (var d in dead) d.FcmToken = null;
                await db.SaveChangesAsync(CancellationToken.None);
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "[PUSH] Không dọn được token hỏng");
            }
        }
        transient.ExceptWith(delivered); // một thiết bị đã nhận là đủ — không gửi lại làm thiết bị kia báo trùng
        return transient.Count == 0 ? PushDelivery.Ok : new PushDelivery(transient, lastError);
    }

    private static Dictionary<string, string> ToStringMap(object? data)
    {
        if (data is null) return [];
        if (data is IReadOnlyDictionary<string, string> ro) return new(ro);
        var json = JsonSerializer.Serialize(data);
        using var doc = JsonDocument.Parse(json);
        var dict = new Dictionary<string, string>();
        if (doc.RootElement.ValueKind == JsonValueKind.Object)
        {
            foreach (var p in doc.RootElement.EnumerateObject())
                dict[p.Name] = p.Value.ValueKind == JsonValueKind.String ? (p.Value.GetString() ?? "") : p.Value.ToString();
        }
        return dict;
    }
}
