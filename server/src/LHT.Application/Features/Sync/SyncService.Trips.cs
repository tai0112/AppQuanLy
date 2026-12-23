using System.Text.Json;
using LHT.Domain.Entities;

namespace LHT.Application.Features.Sync;

/// <summary>
/// Map V4 — đồng bộ chuyến đi ("trips"). Cùng hợp đồng với nơi quen (xem SyncService.Places.cs, docs/map/HANDOVER.md §10, §12):
/// - Chủ sở hữu: Id đã thuộc người khác → "forbidden" (kiểm ở UpsertAsync). Kéo về chỉ bản ghi của chính mình.
/// - Phiên bản: thiết bị gửi "revision" = phiên bản máy chủ nó biết; nhận → Revision = bản lưu + 1; gửi nhỏ hơn bản lưu → "conflict".
///   Gửi lại đúng nội dung đang lưu (retry sau khi mất phản hồi) → nhận, không đổi gì. Thiếu trường = 0.
/// - Xoá mềm thắng: lệnh xoá luôn được nhận (bản cũ hơn chỉ đặt dấu xoá, giữ nội dung mới nhất); sửa bản cũ lên chuyến đã xoá → "conflict".
///   Xoá chuyến đi KHÔNG đụng tới giao dịch (chỉ liên kết ID trong JSON, không có khoá ngoại).
/// - Hợp lệ: tên 1–150; 2000 ≤ ngày ≤ 2100, bắt đầu ≤ kết thúc, tối đa 366 ngày; ngân sách ≥ 0 (0 → không đặt); mã tiền 1–10;
///   danh sách ID là mảng GUID không trùng, mỗi danh sách ≤ 2000; nơi đã ghé ≤ 200 (id 1–64 duy nhất, tên 1–150, toạ độ cả hai
///   hoặc không, trong phạm vi, khác (0,0), ngày yyyy-MM-dd tuỳ chọn); vùng gợi ý là object JSON ≤ 16 KiB. Sai → "invalid".
///   Máy chủ KHÔNG kiểm tra ID giao dịch thuộc ai: app chỉ hiển thị giao dịch của chính mình có trên máy, ID lạ bị bỏ qua.
/// </summary>
public partial class SyncService
{
    public const int MaxTripIds = 2000;
    public const int MaxTripVisits = 200;
    public const int MaxTripDays = 366;
    public const int MaxTripRegionChars = 16 * 1024;

    private static string? PrepareTrip(Trip t, Trip? existing, JsonElement data)
    {
        PreserveAbsent(t, existing, data, nameof(Trip.StartDate), nameof(Trip.EndDate), nameof(Trip.Budget), nameof(Trip.DailyBudget),
            nameof(Trip.CurrencyCode), nameof(Trip.TxIdsJson), nameof(Trip.ExcludedIdsJson), nameof(Trip.RemoteIdsJson), nameof(Trip.VisitsJson),
            nameof(Trip.RegionJson));
        var sent = data.TryGetProperty("revision", out var r) && r.ValueKind == JsonValueKind.Number && r.TryGetInt32(out var v) ? v : 0;
        var stored = existing?.Revision ?? 0;
        var deleting = t.DeletedAt is not null;

        if (existing is not null)
        {
            if (existing.DeletedAt is not null)
            {
                if (deleting) return NoopReason; // xoá lại / gửi lại lệnh xoá
                if (sent < stored) return "conflict"; // sửa bản cũ lên chuyến máy khác đã xoá → không hồi sinh
            }
            else if (deleting)
            {
                if (sent < stored) CopyTripContent(existing, t); // xoá thắng, giữ nội dung mới nhất trong bia mộ
            }
            else if (sent < stored)
            {
                if (NormalizeTrip(t) is null && SameTripContent(existing, t)) return NoopReason;
                return "conflict";
            }
        }

        if (deleting)
        {
            t.Name = string.IsNullOrWhiteSpace(t.Name) ? existing?.Name ?? "" : t.Name.Trim();
            if (t.Name.Length > MaxPlaceNameChars) t.Name = t.Name[..MaxPlaceNameChars];
            t.CurrencyCode = string.IsNullOrWhiteSpace(t.CurrencyCode) || t.CurrencyCode.Length > 10 ? existing?.CurrencyCode ?? "VND" : t.CurrencyCode.Trim();
            t.TxIdsJson = string.IsNullOrWhiteSpace(t.TxIdsJson) ? "[]" : t.TxIdsJson;
            t.ExcludedIdsJson = string.IsNullOrWhiteSpace(t.ExcludedIdsJson) ? "[]" : t.ExcludedIdsJson;
            t.RemoteIdsJson = string.IsNullOrWhiteSpace(t.RemoteIdsJson) ? "[]" : t.RemoteIdsJson;
            t.VisitsJson = string.IsNullOrWhiteSpace(t.VisitsJson) ? "[]" : t.VisitsJson;
            if (t.StartDate == default) t.StartDate = existing?.StartDate ?? new DateOnly(2000, 1, 1);
            if (t.EndDate == default) t.EndDate = existing?.EndDate ?? t.StartDate;
        }
        else if (NormalizeTrip(t) is { } err) return err;

        t.Revision = stored + 1;
        return null;
    }

    private static void CopyTripContent(Trip from, Trip to)
    {
        to.Name = from.Name;
        to.StartDate = from.StartDate;
        to.EndDate = from.EndDate;
        to.Budget = from.Budget;
        to.DailyBudget = from.DailyBudget;
        to.CurrencyCode = from.CurrencyCode;
        to.TxIdsJson = from.TxIdsJson;
        to.ExcludedIdsJson = from.ExcludedIdsJson;
        to.RemoteIdsJson = from.RemoteIdsJson;
        to.VisitsJson = from.VisitsJson;
        to.RegionJson = from.RegionJson;
    }

    private static bool SameTripContent(Trip a, Trip b)
        => a.Name == b.Name && a.StartDate == b.StartDate && a.EndDate == b.EndDate && a.Budget == b.Budget && a.DailyBudget == b.DailyBudget
           && a.CurrencyCode == b.CurrencyCode && a.TxIdsJson == b.TxIdsJson && a.ExcludedIdsJson == b.ExcludedIdsJson
           && a.RemoteIdsJson == b.RemoteIdsJson && a.VisitsJson == b.VisitsJson && a.RegionJson == b.RegionJson
           && (a.DeletedAt is null) == (b.DeletedAt is null);

    /// <summary>Kiểm tra + chuẩn hoá một chuyến đi còn hiệu lực. Trả về lý do từ chối hoặc null.</summary>
    private static string? NormalizeTrip(Trip t)
    {
        t.Name = t.Name?.Trim() ?? "";
        if (t.Name.Length is 0 or > MaxPlaceNameChars) return "invalid";
        if (t.StartDate.Year < 2000 || t.EndDate.Year > 2100 || t.EndDate < t.StartDate) return "invalid";
        if (t.EndDate.DayNumber - t.StartDate.DayNumber + 1 > MaxTripDays) return "invalid";
        if (t.Budget is { } b && BadMoney(b)) return "invalid";
        if (t.DailyBudget is { } d && BadMoney(d)) return "invalid";
        if (t.Budget == 0) t.Budget = null;
        if (t.DailyBudget == 0) t.DailyBudget = null;
        t.CurrencyCode = t.CurrencyCode?.Trim() ?? "";
        if (t.CurrencyCode.Length is 0 or > 10) return "invalid";

        t.TxIdsJson = string.IsNullOrWhiteSpace(t.TxIdsJson) ? "[]" : t.TxIdsJson;
        t.ExcludedIdsJson = string.IsNullOrWhiteSpace(t.ExcludedIdsJson) ? "[]" : t.ExcludedIdsJson;
        t.RemoteIdsJson = string.IsNullOrWhiteSpace(t.RemoteIdsJson) ? "[]" : t.RemoteIdsJson;
        t.VisitsJson = string.IsNullOrWhiteSpace(t.VisitsJson) ? "[]" : t.VisitsJson;
        if (string.IsNullOrWhiteSpace(t.RegionJson)) t.RegionJson = null;
        if (!ValidIdList(t.TxIdsJson) || !ValidIdList(t.ExcludedIdsJson) || !ValidIdList(t.RemoteIdsJson)) return "invalid";
        if (!ValidVisits(t.VisitsJson)) return "invalid";
        if (t.RegionJson is { } region && !ValidRegion(region)) return "invalid";
        return null;
    }

    internal static bool ValidIdList(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Array || root.GetArrayLength() > MaxTripIds) return false;
            var seen = new HashSet<Guid>();
            foreach (var e in root.EnumerateArray())
                if (e.ValueKind != JsonValueKind.String || !Guid.TryParse(e.GetString(), out var g) || !seen.Add(g)) return false;
            return true;
        }
        catch (JsonException) { return false; }
    }

    internal static bool ValidVisits(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Array || root.GetArrayLength() > MaxTripVisits) return false;
            var ids = new HashSet<string>();
            foreach (var v in root.EnumerateArray())
            {
                if (v.ValueKind != JsonValueKind.Object) return false;
                if (!v.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String || id.GetString() is not { Length: > 0 and <= 64 } sid || !ids.Add(sid)) return false;
                if (!v.TryGetProperty("name", out var n) || n.ValueKind != JsonValueKind.String || n.GetString()!.Trim() is not { Length: > 0 and <= MaxPlaceNameChars }) return false;
                double? Num(string key) => v.TryGetProperty(key, out var x) && x.ValueKind == JsonValueKind.Number ? x.GetDouble() : null;
                bool Bad(string key) => v.TryGetProperty(key, out var x) && x.ValueKind is not (JsonValueKind.Number or JsonValueKind.Null);
                if (Bad("lat") || Bad("lng")) return false;
                var (lat, lng) = (Num("lat"), Num("lng"));
                if (lat is null != lng is null) return false;
                if (lat is { } la && lng is { } lo && (!double.IsFinite(la) || !double.IsFinite(lo) || la is < -90 or > 90 || lo is < -180 or > 180 || (la == 0 && lo == 0)))
                    return false;
                if (v.TryGetProperty("day", out var day) && day.ValueKind != JsonValueKind.Null
                    && (day.ValueKind != JsonValueKind.String || !DateOnly.TryParseExact(day.GetString(), "yyyy-MM-dd", out _))) return false;
            }
            return true;
        }
        catch (JsonException) { return false; }
    }

    internal static bool ValidRegion(string json)
    {
        if (json.Length > MaxTripRegionChars) return false;
        try
        {
            using var doc = JsonDocument.Parse(json);
            return doc.RootElement.ValueKind == JsonValueKind.Object;
        }
        catch (JsonException) { return false; }
    }
}
