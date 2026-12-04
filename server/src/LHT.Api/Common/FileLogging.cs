using Serilog;
using Serilog.Events;

namespace LHT.Api.Common;

/// <summary>
/// Log hệ thống ra console + file (Serilog):
/// - <c>app-YYYYMMDD.log</c>: mọi log từ mức Information (theo Logging:LogLevel trong appsettings), mỗi ngày một file;
/// - <c>errors-YYYYMMDD.log</c>: chỉ lỗi (Error, Fatal) kèm đầy đủ chi tiết lỗi, để đọc nhanh khi có sự cố;
/// - tự xoá file cũ hơn Logs:RetainDays ngày (mặc định 30), file quá 50 MB thì sang file mới.
/// Thư mục: Logs:Directory (mặc định "logs" cạnh ứng dụng; đường dẫn tương đối tính từ thư mục chạy API).
/// Lỗi làm sập ứng dụng (kể cả lúc khởi động, chạy migration, thiếu cấu hình) cũng được ghi trước khi thoát.
/// </summary>
public static class FileLogging
{
    /// <summary>Thư mục đang ghi log (đường dẫn tuyệt đối) — màn "Log hệ thống" đọc từ đây.</summary>
    public static string Directory { get; private set; } = "";

    private const string Template = "[{Timestamp:yyyy-MM-dd HH:mm:ss.fff zzz} {Level:u3}] {SourceContext}: {Message:lj}{NewLine}{Exception}";

    public static void AddFileLogging(this WebApplicationBuilder builder)
    {
        var cfg = builder.Configuration;
        var dir = cfg["Logs:Directory"];
        dir = string.IsNullOrWhiteSpace(dir) ? "logs" : dir.Trim();
        if (!Path.IsPathRooted(dir)) dir = Path.Combine(builder.Environment.ContentRootPath, dir);
        System.IO.Directory.CreateDirectory(dir);
        Directory = dir;
        var days = cfg.GetValue("Logs:RetainDays", 30);

        var log = new LoggerConfiguration().Enrich.FromLogContext();

        // Dùng lại mức log trong "Logging:LogLevel" (Default + từng nhóm) để chỉ cấu hình một chỗ.
        foreach (var item in cfg.GetSection("Logging:LogLevel").GetChildren())
        {
            if (!TryLevel(item.Value, out var level)) continue;
            if (item.Key == "Default") log.MinimumLevel.Is(level);
            else log.MinimumLevel.Override(item.Key, level);
        }

        Log.Logger = log
            .WriteTo.Console(outputTemplate: Template)
            // Ghi theo lô (2 giây xả xuống đĩa một lần) → gần như không tốn thêm tài nguyên khi nhiều request.
            .WriteTo.File(Path.Combine(dir, "app-.log"), outputTemplate: Template, rollingInterval: RollingInterval.Day,
                retainedFileCountLimit: days, fileSizeLimitBytes: 50 * 1024 * 1024, rollOnFileSizeLimit: true,
                buffered: true, flushToDiskInterval: TimeSpan.FromSeconds(2))
            // File lỗi ghi ngay (không đệm) để không mất dòng lỗi cuối cùng khi ứng dụng sập.
            .WriteTo.File(Path.Combine(dir, "errors-.log"), restrictedToMinimumLevel: LogEventLevel.Error, outputTemplate: Template,
                rollingInterval: RollingInterval.Day, retainedFileCountLimit: days, fileSizeLimitBytes: 50 * 1024 * 1024, rollOnFileSizeLimit: true)
            .CreateLogger();

        builder.Services.AddSerilog(Log.Logger, dispose: true);

        // Lỗi không ai bắt (sập lúc khởi động, migration lỗi...) và task nền bị bỏ quên lỗi.
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            Log.Fatal(e.ExceptionObject as Exception, "Ứng dụng dừng vì lỗi không xử lý được");
            Log.CloseAndFlush();
        };
        TaskScheduler.UnobservedTaskException += (_, e) => Log.Error(e.Exception, "Lỗi trong tác vụ nền không được xử lý");

        Log.Information("Ghi log vào {Dir} (giữ {Days} ngày)", dir, days);
    }

    private static bool TryLevel(string? value, out LogEventLevel level)
    {
        level = LogEventLevel.Information;
        switch (value?.Trim().ToLowerInvariant())
        {
            case "trace": level = LogEventLevel.Verbose; return true;
            case "debug": level = LogEventLevel.Debug; return true;
            case "information": level = LogEventLevel.Information; return true;
            case "warning": level = LogEventLevel.Warning; return true;
            case "error": level = LogEventLevel.Error; return true;
            case "critical": level = LogEventLevel.Fatal; return true;
            case "none": level = LogEventLevel.Fatal; return true;
            default: return false;
        }
    }
}
