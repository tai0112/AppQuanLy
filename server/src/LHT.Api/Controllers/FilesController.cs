using System.Text;
using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Files;
using LHT.Application.Features.Files.Uploads;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.WebUtilities;
using Microsoft.Extensions.Options;
using Microsoft.Net.Http.Headers;

namespace LHT.Api.Controllers;

public class FilesController(FileService files, ImageUploadService uploads, IOptionsMonitor<UploadOptions> uploadOptions) : BaseApiController
{
    /// <summary>
    /// Upload một ảnh (multipart/form-data: trường "id" = Id do app sinh, trường tệp "file"). Hợp đồng cũ giữ nguyên.
    /// Đọc multipart THEO LUỒNG (không để MVC đệm form): chính sách "files.upload" đã giới hạn tần suất / đồng thời / 6 MiB toàn request;
    /// tệp được chép vào vùng tạm với trần 5 MiB đọc thực. Id gửi trước tệp và đã có → trả kết quả cũ ngay, không đọc tệp.
    /// </summary>
    [HttpPost]
    [RequestPolicy(RequestPolicies.FilesUpload)]
    [DisableFormValueModelBinding]
    public async Task<ActionResult<ApiResponse<FileDto>>> Upload(CancellationToken ct)
    {
        var o = uploadOptions.CurrentValue;
        if (!MediaTypeHeaderValue.TryParse(Request.ContentType, out var mt) || !mt.MediaType.Equals("multipart/form-data", StringComparison.OrdinalIgnoreCase))
            throw new LimitException(ErrorCodes.UnsupportedMediaType, "Yêu cầu tải ảnh phải là multipart/form-data", 415, "request");
        var boundary = HeaderUtilities.RemoveQuotes(mt.Boundary).Value;
        if (string.IsNullOrEmpty(boundary) || boundary.Length > 70)
            throw new LimitException(ErrorCodes.UnsupportedMediaType, "Yêu cầu tải ảnh không hợp lệ", 415, "request");

        var me = CurrentUserId;
        var reader = new MultipartReader(boundary, Request.Body) { HeadersLengthLimit = 16 * 1024, HeadersCountLimit = 16 };
        Guid? id = null;
        TempUpload? staged = null;
        string? declared = null, fileName = null;
        int fileParts = 0, fields = 0;
        try
        {
            try
            {
                MultipartSection? section;
                while ((section = await reader.ReadNextSectionAsync(ct)) is not null)
                {
                    ContentDispositionHeaderValue.TryParse(section.ContentDisposition, out var cd);
                    var isFile = cd is not null && (cd.FileName.HasValue || cd.FileNameStar.HasValue);
                    if (isFile)
                    {
                        if (++fileParts > o.MaxFilesPerRequest)
                            throw new LimitException(ErrorCodes.TooManyFiles, $"Mỗi lần chỉ tải {o.MaxFilesPerRequest} ảnh", 422, "file", o.MaxFilesPerRequest, "files");
                        if (id is { } known && await uploads.FindExistingAsync(me, known, ct) is { } old) return OkResponse(old);
                        declared = uploads.Precheck(section.ContentType, null);
                        fileName = cd!.FileNameStar.HasValue ? cd.FileNameStar.Value : cd.FileName.Value;
                        staged = await uploads.StageAsync(section.Body, ct);
                        continue;
                    }
                    if (++fields > o.MaxFormFields)
                        throw new LimitException(ErrorCodes.Validation, "Yêu cầu tải ảnh có quá nhiều trường", 422, "request", o.MaxFormFields, "fields", retryable: false);
                    var value = await ReadFieldAsync(section.Body, o.MaxFormFieldLength, ct);
                    if (string.Equals(HeaderUtilities.RemoveQuotes(cd?.Name ?? default).Value, "id", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(value))
                        id = Guid.TryParse(value.Trim(), out var g) ? g : throw AppException.Validation(new { id = "Mã ảnh không hợp lệ" });
                }
            }
            catch (InvalidDataException)
            {
                // Multipart sai cấu trúc / vượt trần header của phần
                throw new LimitException(ErrorCodes.Validation, "Dữ liệu tải ảnh không hợp lệ", 422, "request", retryable: false);
            }
            if (staged is null) throw AppException.Validation(new { file = "Thiếu tệp ảnh" });
            return OkResponse(await uploads.CommitAsync(me, id, staged, fileName, declared!, ct));
        }
        finally
        {
            staged?.Dispose();
        }
    }

    private static async Task<string> ReadFieldAsync(Stream body, int maxChars, CancellationToken ct)
    {
        var max = maxChars * 4; // UTF-8 tối đa 4 byte / ký tự
        var buf = new byte[max + 1];
        var total = 0;
        int n;
        while ((n = await body.ReadAsync(buf.AsMemory(total, buf.Length - total), ct)) > 0)
        {
            total += n;
            if (total > max) throw new LimitException(ErrorCodes.Validation, "Trường dữ liệu quá dài", 422, "request", maxChars, "chars", retryable: false);
        }
        var s = Encoding.UTF8.GetString(buf, 0, total);
        if (s.Length > maxChars) throw new LimitException(ErrorCodes.Validation, "Trường dữ liệu quá dài", 422, "request", maxChars, "chars", retryable: false);
        return s;
    }

    /// <summary>
    /// Tải ảnh về máy qua kênh đã xác thực: kiểm tra quyền xem (tin nhắn / bài viết / lịch trình / chặn) tại server.
    /// Tên file trung tính (không chứa nội dung chat / vị trí), không cho trình duyệt / proxy lưu đệm.
    /// </summary>
    [HttpGet("{id:guid}/download")]
    public async Task<IActionResult> Download(Guid id, CancellationToken ct)
    {
        var (_, bytes, mime) = await files.OpenForDownloadAsync(CurrentUserId, id, ct);
        Response.Headers.CacheControl = "private, no-store";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        var ext = mime switch { "image/png" => ".png", "image/gif" => ".gif", "image/webp" => ".webp", "image/heic" => ".heic", _ => ".jpg" };
        return File(bytes, mime, $"LinTin_{DateTime.UtcNow:yyyyMMdd_HHmmss}{ext}");
    }
}
