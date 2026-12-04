using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Đọc file log hệ thống (logs/app-*.log, logs/errors-*.log) ngay trong app — chỉ đọc, dùng chung quyền "Quản trị nhật ký".
/// Chỉ đọc phần cuối file (tối đa 4 MB) nên file to cũng không làm API nặng.
/// </summary>
[Route("api/v1/admin/system-logs")]
public partial class SystemLogsController : BaseApiController
{
    private const long MaxReadBytes = 4 * 1024 * 1024;
    private const int MaxEntries = 500;

    // Chỉ cho đọc đúng file log do ứng dụng tạo → không thể dùng tên file để đọc file khác trên máy chủ
    [GeneratedRegex(@"^(app|errors)-\d{8}(_\d{3})?\.log$")]
    private static partial Regex FileNameRegex();

    // Dòng mở đầu một bản ghi: [2026-12-04 13:42:48.465 +07:00 INF] Nguon.Log: Nội dung
    [GeneratedRegex(@"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} [+-]\d{2}:\d{2}) (VRB|DBG|INF|WRN|ERR|FTL)\] (.*)$")]
    private static partial Regex EntryRegex();

    public record SystemLogFileDto(string Name, string Kind, DateTime Date, long Size, DateTime ModifiedAt);
    public record SystemLogEntryDto(DateTimeOffset Time, string Level, string Source, string Message, string? Detail);
    public record SystemLogPageDto(string File, long Size, bool Truncated, int Total, List<SystemLogEntryDto> Items);

    [HttpGet("files"), HasPermission(Perm.QuanTriNhatKy)]
    public ActionResult<ApiResponse<List<SystemLogFileDto>>> Files()
    {
        var dir = FileLogging.Directory;
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return OkResponse(new List<SystemLogFileDto>());
        var list = new DirectoryInfo(dir).EnumerateFiles("*.log")
            .Where(f => FileNameRegex().IsMatch(f.Name))
            .Select(f =>
            {
                var kind = f.Name.StartsWith("errors-") ? "errors" : "app";
                var date = DateTime.ParseExact(f.Name.Substring(kind.Length + 1, 8), "yyyyMMdd", CultureInfo.InvariantCulture);
                return new SystemLogFileDto(f.Name, kind, date, f.Length, f.LastWriteTimeUtc);
            })
            .OrderByDescending(f => f.Date).ThenBy(f => f.Kind).ThenByDescending(f => f.Name)
            .ToList();
        return OkResponse(list);
    }

    /// <summary>Các bản ghi mới nhất trước. level: ERR (gồm cả FTL), WRN (cảnh báo trở lên)…; search: tìm trong nội dung, nguồn và chi tiết.</summary>
    [HttpGet("files/{name}"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<SystemLogPageDto>>> Read(string name, [FromQuery] string? level, [FromQuery] string? search, CancellationToken ct)
    {
        if (!FileNameRegex().IsMatch(name)) throw new AppException(ErrorCodes.NotFound, "Không tìm thấy file log", 404);
        var path = Path.Combine(FileLogging.Directory, name);
        if (!System.IO.File.Exists(path)) throw new AppException(ErrorCodes.NotFound, "Không tìm thấy file log", 404);

        // Mở chung với Serilog đang ghi (FileShare.ReadWrite), chỉ đọc phần cuối
        string text;
        long size;
        bool truncated;
        await using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        {
            size = fs.Length;
            truncated = size > MaxReadBytes;
            if (truncated) fs.Seek(size - MaxReadBytes, SeekOrigin.Begin);
            using var reader = new StreamReader(fs, Encoding.UTF8);
            text = await reader.ReadToEndAsync(ct);
        }

        var minLevel = Rank(level);
        var q = search?.Trim();
        var entries = new List<SystemLogEntryDto>();
        string? time = null, lvl = null, head = null;
        var detail = new StringBuilder();

        void Flush()
        {
            if (time is null) return;
            if (Rank(lvl) >= minLevel)
            {
                var colon = head!.IndexOf(": ", StringComparison.Ordinal);
                var source = colon > 0 && !head[..colon].Contains(' ') ? head[..colon] : "";
                var message = source.Length > 0 ? head[(colon + 2)..] : head;
                var d = detail.ToString().TrimEnd();
                var entry = new SystemLogEntryDto(DateTimeOffset.ParseExact(time, "yyyy-MM-dd HH:mm:ss.fff zzz", CultureInfo.InvariantCulture),
                    lvl!, source, message, d.Length == 0 ? null : d);
                if (string.IsNullOrEmpty(q)
                    || entry.Message.Contains(q, StringComparison.OrdinalIgnoreCase)
                    || entry.Source.Contains(q, StringComparison.OrdinalIgnoreCase)
                    || (entry.Detail?.Contains(q, StringComparison.OrdinalIgnoreCase) ?? false))
                    entries.Add(entry);
            }
            time = null;
            detail.Clear();
        }

        foreach (var raw in text.Split('\n'))
        {
            var line = raw.TrimEnd('\r');
            var m = EntryRegex().Match(line);
            if (m.Success)
            {
                Flush();
                time = m.Groups[1].Value;
                lvl = m.Groups[2].Value;
                head = m.Groups[3].Value;
            }
            else if (time is not null) detail.AppendLine(line); // dòng tiếp theo của bản ghi (chi tiết lỗi, stack trace)
            // dòng lửng ở đầu phần đọc (do cắt giữa chừng) thì bỏ qua
        }
        Flush();

        var total = entries.Count;
        entries.Reverse();
        if (entries.Count > MaxEntries) entries.RemoveRange(MaxEntries, entries.Count - MaxEntries);
        return OkResponse(new SystemLogPageDto(name, size, truncated, total, entries));
    }

    private static int Rank(string? level) => level?.ToUpperInvariant() switch
    {
        "VRB" => 0,
        "DBG" => 1,
        "INF" => 2,
        "WRN" => 3,
        "ERR" => 4,
        "FTL" => 5,
        _ => 0,
    };
}
