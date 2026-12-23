using System.Globalization;
using LHT.Application.Common;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.Extensions.Options;

namespace LHT.Api.Common.Limits;

/// <summary>
/// Áp chính sách <see cref="RequestPolicyAttribute"/> của endpoint SAU xác thực / phân quyền, TRƯỚC khi MVC đọc form / bind DTO:
///  1. Tần suất (cửa sổ trượt) theo tài khoản → 429 RATE_LIMITED + Retry-After.
///  2. Số request đang xử lý theo tài khoản → 429 TOO_MANY_CONCURRENT; suất trả trong finally (huỷ / lỗi đều trả).
///  3. Trần byte body: Content-Length lớn hơn → 413 ngay; body chunked / không khai báo → đếm byte thực khi đọc, vượt → 413.
/// Lỗi luôn theo ApiResponse (không stack trace / đường dẫn).
/// </summary>
public sealed class RequestLimitMiddleware(RequestDelegate next, IOptionsMonitor<RequestLimitOptions> options, SlidingWindowLimiter rate,
    ConcurrencyGate gate, ILogger<RequestLimitMiddleware> log)
{
    private readonly RequestLimitGuard _guard = new(options, rate);

    /// <summary>HttpContext.Items: body đã vượt trần (để chuyển lỗi bind form / JSON thành 413 thay vì 422).</summary>
    public const string BodyLimitHitKey = "LHT.BodyLimitHit";

    public async Task InvokeAsync(HttpContext context)
    {
        var attr = context.GetEndpoint()?.Metadata.GetMetadata<RequestPolicyAttribute>();
        if (attr is null)
        {
            await next(context);
            return;
        }
        if (!options.CurrentValue.Policies.TryGetValue(attr.Name, out var p))
            throw new InvalidOperationException($"Thiếu chính sách giới hạn {attr.Name}");

        var who = RequestLimitGuard.Who(context.User, context.Connection.RemoteIpAddress?.ToString());
        var key = $"{attr.Name}|{who}";

        if (_guard.TryAcquire(attr.Name, who) is { } limited)
        {
            // Dòng lặp (một client spam) bị gộp: tối đa 1 dòng / phút / chính sách + đối tượng, kèm số dòng đã gộp
            LHT.Application.Common.LogThrottle.Shared.Info(log, $"rate:{key}", "limit.rate_limited policy={Policy} who={Who}", attr.Name, who);
            await WriteAsync(context, limited);
            return;
        }
        if (!gate.TryEnter(key, p.ConcurrencyLimit))
        {
            await WriteAsync(context, new LimitException(ErrorCodes.TooManyConcurrent, "Đang xử lý quá nhiều yêu cầu cùng lúc, vui lòng thử lại sau", 429, null, p.ConcurrencyLimit, "concurrent", 2));
            return;
        }
        try
        {
            if (context.Request.ContentLength > p.MaxBodyBytes)
            {
                await WriteAsync(context, TooLarge(p.MaxBodyBytes));
                return;
            }
            // Lưới an toàn của máy chủ (Kestrel / IIS in-process) cao hơn trần một chút để lỗi do ta trả (đúng định dạng)
            var sizeFeature = context.Features.Get<IHttpMaxRequestBodySizeFeature>();
            if (sizeFeature is { IsReadOnly: false }) sizeFeature.MaxRequestBodySize = p.MaxBodyBytes + 64 * 1024;
            context.Request.Body = new LimitedReadStream(context.Request.Body, p.MaxBodyBytes, () => context.Items[BodyLimitHitKey] = true);
            try
            {
                await next(context);
            }
            catch (Exception e) when (IsBodyTooLarge(context, e) && !context.Response.HasStarted)
            {
                await WriteAsync(context, TooLarge(p.MaxBodyBytes));
            }
        }
        finally
        {
            gate.Exit(key);
        }
    }

    private static bool IsBodyTooLarge(HttpContext context, Exception e)
        => e is RequestBodyTooLargeException || context.Items.ContainsKey(BodyLimitHitKey)
           || e is BadHttpRequestException { StatusCode: StatusCodes.Status413PayloadTooLarge }
           || e.InnerException is RequestBodyTooLargeException;

    public static LimitException TooLarge(long limit)
        => new(ErrorCodes.PayloadTooLarge, $"Dữ liệu gửi lên vượt quá {FormatBytes(limit)}", 413, null, limit, "bytes");

    private static string FormatBytes(long b) => b >= 1024 * 1024 ? $"{b / (1024.0 * 1024):0.#} MB" : $"{b / 1024.0:0.#} KB";

    public static Task WriteAsync(HttpContext context, LimitException ex)
    {
        if (context.Response.HasStarted) return Task.CompletedTask;
        Ops.RejectionCounter.Mark(context, ex.Code);
        context.Response.StatusCode = ex.StatusCode;
        if (ex.RetryAfterSeconds is { } s) context.Response.Headers.RetryAfter = s.ToString(CultureInfo.InvariantCulture);
        return context.Response.WriteAsJsonAsync(ApiResponse<object>.Fail(ex.Code, ex.Message, ex.Details));
    }
}

/// <summary>Body vượt trần của chính sách. KHÔNG kế thừa IOException để MVC không nuốt thành lỗi bind 422.</summary>
public sealed class RequestBodyTooLargeException(long limit) : Exception($"Request body vượt {limit} byte")
{
    public long Limit { get; } = limit;
}

/// <summary>Bọc body request: đếm byte thực đọc, vượt trần thì ném <see cref="RequestBodyTooLargeException"/>.</summary>
public sealed class LimitedReadStream(Stream inner, long limit, Action onLimit) : Stream
{
    private long _read;

    public override bool CanRead => true;
    public override bool CanSeek => false;
    public override bool CanWrite => false;
    public override long Length => throw new NotSupportedException();
    public override long Position { get => _read; set => throw new NotSupportedException(); }
    public override void Flush() { }
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();
    public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();

    public override int Read(byte[] buffer, int offset, int count) => Count(inner.Read(buffer, offset, count));

    public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken ct = default) => Count(await inner.ReadAsync(buffer, ct));

    public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken ct) => ReadAsync(buffer.AsMemory(offset, count), ct).AsTask();

    private int Count(int n)
    {
        _read += n;
        if (_read > limit)
        {
            onLimit();
            throw new RequestBodyTooLargeException(limit);
        }
        return n;
    }
}
