using System.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;
using LHT.Domain.Entities;
using Microsoft.Extensions.Options;

namespace LHT.Api.Common;

public class ApiLoggingMiddleware(RequestDelegate next, IApiLogQueue queue, IOptionsMonitor<ApiLogOptions> options, ILogger<ApiLoggingMiddleware> logger,
    Ops.RejectionCounter? rejections = null)
{
    /// <summary>Che giá trị của mọi khoá có chứa token / password / secret (accessToken, refreshToken, fcmToken, newPassword…).</summary>
    private static readonly Regex SensitiveRegex = new(
        @"(""(?:[A-Za-z0-9_]*(?:token|password|secret)[A-Za-z0-9_]*|matKhau)""\s*:\s*"")([^""]*)("")",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    public async Task InvokeAsync(HttpContext context)
    {
        var path = context.Request.Path.Value ?? "";

        // Chỉ ghi nhật ký các endpoint API (bỏ qua static files, health check)
        if (!path.StartsWith("/api", StringComparison.OrdinalIgnoreCase) || path.Equals("/health", StringComparison.OrdinalIgnoreCase))
        {
            await next(context);
            return;
        }

        // Mã tương quan (P1): nhận / sinh, trả ở header phản hồi, gắn vào mọi dòng log của request (scope) + cột MaTuongQuan
        var correlationId = Ops.Correlation.Ensure(context);
        using var scope = logger.BeginScope(new Dictionary<string, object> { ["CorrelationId"] = correlationId });

        // Đường dẫn nhạy cảm (đăng nhập, đồng bộ, tin nhắn…): không đọc / lưu nội dung, cũng không đệm phản hồi vào RAM.
        var noBody = options.CurrentValue.IsNoBody(path);
        var sw = Stopwatch.StartNew();
        var method = context.Request.Method;
        var queryString = context.Request.QueryString.HasValue ? context.Request.QueryString.Value : null;
        if (noBody && queryString is not null) queryString = RedactQuery(context.Request.Query);
        var ip = GetClientIp(context);
        var userAgent = context.Request.Headers.UserAgent.ToString();
        if (userAgent.Length > 500) userAgent = userAgent[..500];

        // Đọc Request Body nếu có (JSON)
        string? requestBody = null;
        // Chỉ đọc body có Content-Length nhỏ: không đệm toàn bộ request trước khi chính sách giới hạn byte (sau xác thực) kịp chặn.
        if (!noBody && HasJsonBody(context.Request) && context.Request.ContentLength is > 0 and <= ApiLogOptions.MaxLoggedRequestBytes)
        {
            try
            {
                context.Request.EnableBuffering();
                using var reader = new StreamReader(context.Request.Body, Encoding.UTF8, leaveOpen: true);
                var raw = await reader.ReadToEndAsync();
                context.Request.Body.Position = 0;

                if (!string.IsNullOrWhiteSpace(raw))
                {
                    requestBody = Sanitize(raw);
                    if (requestBody.Length > 10000) requestBody = requestBody[..10000] + "... [cắt ngắn]";
                }
            }
            catch (Exception ex)
            {
                logger.LogDebug(ex, "Không thể đọc request body cho {Path}", path);
            }
        }

        // Bắt Response Body (đặc biệt hữu ích khi có lỗi)
        var originalBodyStream = context.Response.Body;
        using var responseBodyStream = noBody ? null : new MemoryStream();
        if (responseBodyStream is not null) context.Response.Body = responseBodyStream;

        string? responseBody = null;
        string? errorMessage = null;

        try
        {
            await next(context);
        }
        catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested)
        {
            context.Items[ExceptionMiddleware.CancelOutcomeKey] = "client_aborted";
            if (!context.Response.HasStarted) context.Response.StatusCode = 499;
        }
        catch (Exception ex)
        {
            errorMessage = ex.ToString();
            throw;
        }
        finally
        {
            sw.Stop();
            var cancelOutcome = context.Items[ExceptionMiddleware.CancelOutcomeKey] as string;
            var isClientAborted = cancelOutcome == "client_aborted" || context.RequestAborted.IsCancellationRequested;
            var statusCode = isClientAborted ? 499 : context.Response.StatusCode;
            // Lỗi 500 đã được ExceptionMiddleware (bên trong) bắt và trả câu báo chung → lấy chi tiết lỗi nó để lại
            if (!isClientAborted && errorMessage is null && context.Items[ExceptionMiddleware.ErrorItemKey] is Exception handled)
                errorMessage = handled.ToString();

            try
            {
                if (!isClientAborted && responseBodyStream is not null)
                {
                    responseBodyStream.Seek(0, SeekOrigin.Begin);
                    var rawRes = await new StreamReader(responseBodyStream).ReadToEndAsync();
                    responseBodyStream.Seek(0, SeekOrigin.Begin);
                    await responseBodyStream.CopyToAsync(originalBodyStream);

                    if (!string.IsNullOrWhiteSpace(rawRes) && (context.Response.ContentType?.Contains("json") == true || statusCode >= 400))
                    {
                        responseBody = Sanitize(rawRes);
                        if (responseBody.Length > 4000) responseBody = responseBody[..4000] + "... [cắt ngắn]";
                    }
                }
            }
            catch (Exception ex)
            {
                logger.LogDebug(ex, "Không thể sao chép response body cho {Path}", path);
            }
            finally
            {
                context.Response.Body = originalBodyStream;
            }

            // Trích xuất thông tin người dùng sau khi Authentication Middleware đã chạy
            Guid? userId = null;
            string? username = null;
            if (context.User?.Identity?.IsAuthenticated == true)
            {
                var sub = context.User.FindFirst("sub")?.Value;
                if (Guid.TryParse(sub, out var g)) userId = g;
                username = context.User.FindFirst("name")?.Value ?? context.User.Identity.Name;
            }

            // Ghi console logger
            if (isClientAborted)
            {
                errorMessage = "client_aborted";
                logger.LogInformation("[API] {Method} {Path} -> 499 client_aborted ({DurationMs}ms) | User={User} IP={Ip}",
                    method, path, sw.ElapsedMilliseconds, username ?? "guest", ip);
            }
            else if (statusCode >= 500)
            {
                // Chi tiết lỗi đầy đủ đã được ExceptionMiddleware ghi; ở đây chỉ ghi dòng đầu để không lặp lại cả trang
                logger.LogError("[API] {Method} {Path} -> {StatusCode} ({DurationMs}ms) | User={User} IP={Ip} | Err={Error}",
                    method, path, statusCode, sw.ElapsedMilliseconds, username ?? "guest", ip, FirstLine(errorMessage) ?? responseBody);
            }
            else if (statusCode is 429 or 413)
            {
                // Từ chối lặp (spam / client lỗi): gộp tối đa 1 dòng / phút / nhóm + mã + đối tượng; bộ đếm vẫn đếm đủ
                var who = userId?.ToString("N") ?? ip ?? "-";
                LHT.Application.Common.LogThrottle.Shared.Warn(logger, $"api.rejected:{statusCode}:{Ops.RejectionCounter.AreaOf(context)}:{who}",
                    "[API] {Method} {Path} -> {StatusCode} {Code} ({DurationMs}ms) | User={User} IP={Ip}",
                    method, path, statusCode, Ops.RejectionCounter.CodeOf(context), sw.ElapsedMilliseconds, username ?? "guest", ip);
            }
            else if (statusCode >= 400)
            {
                logger.LogWarning("[API] {Method} {Path} -> {StatusCode} {Code} ({DurationMs}ms) | User={User} IP={Ip}",
                    method, path, statusCode, Ops.RejectionCounter.CodeOf(context), sw.ElapsedMilliseconds, username ?? "guest", ip);
            }
            else
            {
                logger.LogInformation("[API] {Method} {Path} -> {StatusCode} ({DurationMs}ms) | User={User} IP={Ip}",
                    method, path, statusCode, sw.ElapsedMilliseconds, username ?? "guest", ip);
            }

            if (!isClientAborted) rejections?.Count(context, statusCode, DateTimeOffset.UtcNow);

            // Đưa vào hàng đợi ghi database bất đồng bộ
            var log = new ApiLog
            {
                Id = Guid.CreateVersion7(),
                CreatedAt = DateTimeOffset.UtcNow,
                UpdatedAt = DateTimeOffset.UtcNow,
                UserId = userId,
                Username = username,
                Method = method,
                Path = path.Length > 300 ? path[..300] : path,
                QueryString = queryString != null && queryString.Length > 1000 ? queryString[..1000] : queryString,
                StatusCode = statusCode,
                DurationMs = sw.ElapsedMilliseconds,
                IpAddress = ip,
                UserAgent = userAgent,
                RequestBody = requestBody,
                ResponseBody = responseBody,
                ErrorMessage = errorMessage,
                CorrelationId = correlationId,
            };

            queue.Queue(log);
        }
    }

    /// <summary>Giữ tên tham số, che giá trị của tham số chứa nội dung người dùng gõ.</summary>
    public static string RedactQuery(IQueryCollection query)
    {
        var parts = query.Select(kv => ApiLogOptions.RedactedQueryKeys.Contains(kv.Key, StringComparer.OrdinalIgnoreCase)
            ? $"{Uri.EscapeDataString(kv.Key)}=***"
            : string.Join("&", kv.Value.Select(v => $"{Uri.EscapeDataString(kv.Key)}={Uri.EscapeDataString(v ?? "")}")));
        return "?" + string.Join("&", parts);
    }

    private static bool HasJsonBody(HttpRequest req)
    {
        if (req.ContentLength is 0) return false;
        var method = req.Method;
        if (method != "POST" && method != "PUT" && method != "PATCH" && method != "DELETE") return false;
        var ct = req.ContentType;
        return ct != null && ct.Contains("application/json", StringComparison.OrdinalIgnoreCase);
    }

    private static string Sanitize(string json)
    {
        return SensitiveRegex.Replace(json, "$1***$3");
    }

    private static string? GetClientIp(HttpContext ctx)
    {
        var h = ctx.Request.Headers;
        if (h.TryGetValue("CF-Connecting-IP", out var cfIp) && !string.IsNullOrWhiteSpace(cfIp))
            return cfIp.ToString().Trim();

        if (h.TryGetValue("X-Forwarded-For", out var xff) && !string.IsNullOrWhiteSpace(xff))
        {
            var first = xff.ToString().Split(',')[0].Trim();
            if (!string.IsNullOrWhiteSpace(first)) return first;
        }

        return ctx.Connection.RemoteIpAddress?.ToString();
    }

    private static string? FirstLine(string? s)
    {
        if (string.IsNullOrEmpty(s)) return null;
        var i = s.IndexOf('\n');
        return (i < 0 ? s : s[..i]).TrimEnd('\r');
    }
}
