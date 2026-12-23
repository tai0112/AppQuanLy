using LHT.Application.Common;
using Microsoft.EntityFrameworkCore;

namespace LHT.Api.Common;

/// <summary>Bắt mọi exception và trả về ApiResponse với mã lỗi thống nhất.</summary>
public class ExceptionMiddleware(RequestDelegate next, ILogger<ExceptionMiddleware> logger, IHostEnvironment env)
{
    /// <summary>Khoá trong HttpContext.Items chứa exception của lỗi 500 (người dùng chỉ thấy câu báo lỗi chung).</summary>
    public const string ErrorItemKey = "LHT.UnhandledException";

    /// <summary>Khoá đánh dấu kết quả huỷ yêu cầu (client_aborted / server_canceled) để ApiLoggingMiddleware phân loại đúng.</summary>
    public const string CancelOutcomeKey = "LHT.CancelOutcome";

    public async Task InvokeAsync(HttpContext context)
    {
        try
        {
            await next(context);
        }
        catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested)
        {
            context.Items[CancelOutcomeKey] = "client_aborted";
            logger.LogInformation("Yêu cầu bị huỷ bởi client: {Method} {Path}", context.Request.Method, context.Request.Path);
            if (!context.Response.HasStarted) context.Response.StatusCode = 499;
        }
        catch (OperationCanceledException ex)
        {
            context.Items[CancelOutcomeKey] = "server_canceled";
            context.Items[ErrorItemKey] = ex;
            logger.LogWarning(ex, "Yêu cầu bị huỷ phía máy chủ / quá hạn: {Method} {Path}", context.Request.Method, context.Request.Path);
            await Write(context, 504, ApiResponse<object>.Fail(ErrorCodes.Internal, "Yêu cầu quá hạn xử lý, vui lòng thử lại"));
        }
        catch (AppException ex)
        {
            if (ex is AppLockException busy)
            {
                logger.LogWarning("Không lấy được khoá {Resource} (mã {Result}): {Method} {Path}", busy.Resource, busy.LockResult, context.Request.Method, context.Request.Path);
                if (!context.Response.HasStarted) context.Response.Headers.RetryAfter = busy.RetryAfterSeconds.ToString(System.Globalization.CultureInfo.InvariantCulture);
            }
            if (ex is LimitException { RetryAfterSeconds: { } limitWait } && !context.Response.HasStarted)
                context.Response.Headers.RetryAfter = limitWait.ToString(System.Globalization.CultureInfo.InvariantCulture);
            if (ex is LHT.Application.Features.Weather.WeatherException { RetryAfterSeconds: { } wait } && !context.Response.HasStarted)
                context.Response.Headers.RetryAfter = wait.ToString(System.Globalization.CultureInfo.InvariantCulture);
            await Write(context, ex.StatusCode, ApiResponse<object>.Fail(ex.Code, ex.Message, ex.Details));
        }
        catch (DbUpdateConcurrencyException)
        {
            await Write(context, 409, ApiResponse<object>.Fail(ErrorCodes.Conflict, "Dữ liệu đã bị thay đổi ở nơi khác"));
        }
        catch (Exception ex)
        {
            // Để ApiLoggingMiddleware (bọc ngoài) lưu chi tiết lỗi vào nhật ký API trong CSDL
            context.Items[ErrorItemKey] = ex;
            logger.LogError(ex, "Lỗi không xử lý được: {Method} {Path}", context.Request.Method, context.Request.Path);
            var message = env.IsDevelopment() ? ex.Message : "Đã có lỗi xảy ra, vui lòng thử lại";
            await Write(context, 500, ApiResponse<object>.Fail(ErrorCodes.Internal, message));
        }
    }

    private static Task Write(HttpContext context, int status, ApiResponse<object> body)
    {
        if (context.Response.HasStarted) return Task.CompletedTask;
        if (body.Error?.Code is { } code) Ops.RejectionCounter.Mark(context, code);
        context.Response.StatusCode = status;
        return context.Response.WriteAsJsonAsync(body);
    }
}
