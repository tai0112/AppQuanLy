using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Grocery;

/// <param name="FromDatabase">false = chưa lưu trên app, đang dùng giá trị mặc định trong appsettings.</param>
public sealed record GrocerySettingsDto(double StaleHours, double MaxChangePercent, bool FromDatabase);

public sealed class GrocerySettingsRequest
{
    public double StaleHours { get; set; }
    public double MaxChangePercent { get; set; }
}

/// <summary>Cài đặt chung Đi chợ lưu trong SQL (một dòng) — ưu tiên hơn appsettings. API và worker đọc lại mỗi yêu cầu / mỗi lượt → đổi trên app có hiệu lực ngay.</summary>
public sealed class GrocerySettingsService(IAppDbContext db, IOptionsMonitor<GroceryOptions> options, TimeProvider clock)
{
    public const double MinStaleHours = 1, MaxStaleHours = 720, MinChangePercent = 5, MaxChangePercentLimit = 500;

    public async Task<GrocerySettingsDto> GetAsync(CancellationToken ct)
    {
        var row = await db.Set<GrocerySettings>().AsNoTracking().OrderBy(x => x.CreatedAt).FirstOrDefaultAsync(ct);
        var o = options.CurrentValue;
        return row is null ? new(o.StaleHours, o.MaxChangePercent, false) : new(row.StaleHours, row.MaxChangePercent, true);
    }

    public async Task<GrocerySettingsDto> UpdateAsync(Guid userId, GrocerySettingsRequest req, CancellationToken ct)
    {
        var errors = new Dictionary<string, string>();
        if (!(req.StaleHours >= MinStaleHours && req.StaleHours <= MaxStaleHours)) errors["staleHours"] = $"Từ {MinStaleHours:0} đến {MaxStaleHours:0} giờ";
        if (!(req.MaxChangePercent >= MinChangePercent && req.MaxChangePercent <= MaxChangePercentLimit))
            errors["maxChangePercent"] = $"Từ {MinChangePercent:0} đến {MaxChangePercentLimit:0}%";
        if (errors.Count > 0) throw AppException.Validation(errors, "Cài đặt không hợp lệ");

        var row = await db.Set<GrocerySettings>().OrderBy(x => x.CreatedAt).FirstOrDefaultAsync(ct);
        var before = row is null ? null : new { row.StaleHours, row.MaxChangePercent };
        if (row is null)
        {
            row = new GrocerySettings { Id = Guid.CreateVersion7() };
            db.Set<GrocerySettings>().Add(row);
        }
        row.StaleHours = req.StaleHours;
        row.MaxChangePercent = req.MaxChangePercent;
        GroceryAudit.Add(db, clock.GetUtcNow(), userId, "settings.update", detail: new { before, after = new { req.StaleHours, req.MaxChangePercent } });
        await db.SaveChangesAsync(ct);
        return new(row.StaleHours, row.MaxChangePercent, true);
    }

    /// <summary>Giá trị hiệu lực của một trường: dòng SQL nếu có, không thì <paramref name="fallback"/> (appsettings).</summary>
    public static async Task<double> StaleHoursAsync(IAppDbContext db, double fallback, CancellationToken ct)
        => await db.Set<GrocerySettings>().AsNoTracking().OrderBy(x => x.CreatedAt).Select(x => (double?)x.StaleHours).FirstOrDefaultAsync(ct) ?? fallback;

    public static async Task<double> MaxChangePercentAsync(IAppDbContext db, double fallback, CancellationToken ct)
        => await db.Set<GrocerySettings>().AsNoTracking().OrderBy(x => x.CreatedAt).Select(x => (double?)x.MaxChangePercent).FirstOrDefaultAsync(ct) ?? fallback;
}
