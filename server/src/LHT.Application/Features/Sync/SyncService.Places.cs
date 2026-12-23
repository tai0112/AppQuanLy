using System.Text.Json;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Sync;

/// <summary>
/// Map V2b — đồng bộ nơi quen ("favoritePlaces") + mẫu ghi nhanh (nhúng trong <see cref="FavoritePlace.TemplatesJson"/>).
/// Hợp đồng (xem docs/map/HANDOVER.md §10):
/// - Chủ sở hữu: Id đã thuộc người khác → "forbidden" (kiểm ở UpsertAsync). Kéo về chỉ bản ghi của chính mình.
/// - Phiên bản: thiết bị gửi "revision" = phiên bản máy chủ nó biết. Ghi được nhận → máy chủ đặt Revision = bản lưu + 1.
///   Gửi nhỏ hơn bản lưu (máy khác đã sửa / xoá trước) → "conflict" (app bỏ bản máy, kéo lại bản máy chủ). Thiếu trường = 0.
///   Ngoại lệ: gửi lại đúng nội dung đang lưu (retry sau khi mất phản hồi) → nhận, không đổi gì.
/// - Xoá mềm thắng: lệnh xoá luôn được nhận (bản cũ hơn chỉ đặt dấu xoá, giữ nội dung mới nhất); sửa bản cũ hơn lên nơi đã xoá → "conflict".
///   Xoá lại nơi đã xoá → nhận, không đổi gì. Khôi phục (bỏ dấu xoá) chỉ khi thiết bị đã thấy dấu xoá (revision đủ mới).
/// - Hợp lệ: tên 1–150 ký tự; toạ độ cả hai hoặc không, trong phạm vi, (0,0) → bỏ toạ độ; bán kính kẹp 20–300;
///   danh mục không thuộc mình → bỏ; bí danh ≤ 20 × 150 ký tự; mẫu ≤ 3, id duy nhất, số tiền &gt; 0, mã tiền 1–10 ký tự. Sai → "invalid".
/// </summary>
public partial class SyncService
{
    public const int MaxPlaceTemplates = 3;
    public const int MaxPlaceAliases = 20;
    public const int MaxPlaceNameChars = 150;

    private async Task<string?> PreparePlaceAsync(Guid me, FavoritePlace p, FavoritePlace? existing, JsonElement data, CancellationToken ct)
    {
        // Phiên bản sau của app có thể chưa gửi đủ trường → giữ giá trị đã lưu cho trường vắng mặt.
        PreserveAbsent(p, existing, data, nameof(FavoritePlace.Lat), nameof(FavoritePlace.Lng), nameof(FavoritePlace.RadiusM), nameof(FavoritePlace.Icon),
            nameof(FavoritePlace.Color), nameof(FavoritePlace.CategoryId), nameof(FavoritePlace.Sensitive), nameof(FavoritePlace.Starred),
            nameof(FavoritePlace.AliasesJson), nameof(FavoritePlace.TemplatesJson));
        var sent = data.TryGetProperty("revision", out var r) && r.ValueKind == JsonValueKind.Number && r.TryGetInt32(out var v) ? v : 0;
        var stored = existing?.Revision ?? 0;
        var deleting = p.DeletedAt is not null;

        if (existing is not null)
        {
            if (existing.DeletedAt is not null)
            {
                if (deleting) return NoopReason; // xoá lại / gửi lại lệnh xoá
                if (sent < stored) return "conflict"; // sửa bản cũ lên nơi máy khác đã xoá → không hồi sinh
            }
            else if (deleting)
            {
                if (sent < stored) CopyPlaceContent(existing, p); // xoá thắng, nhưng giữ nội dung mới nhất trong bia mộ
            }
            else if (sent < stored)
            {
                if (await NormalizePlaceAsync(me, p, existing, ct) is null && SamePlaceContent(existing, p)) return NoopReason;
                return "conflict";
            }
        }

        if (deleting)
        {
            p.Name = string.IsNullOrWhiteSpace(p.Name) ? existing?.Name ?? "" : p.Name.Trim();
            if (p.Name.Length > MaxPlaceNameChars) p.Name = p.Name[..MaxPlaceNameChars];
            p.AliasesJson ??= "[]";
            p.TemplatesJson ??= "[]";
            p.Icon = string.IsNullOrWhiteSpace(p.Icon) || p.Icon.Length > 50 ? "place" : p.Icon;
        }
        else if (await NormalizePlaceAsync(me, p, existing, ct) is { } err) return err;

        p.Revision = stored + 1;
        return null;
    }

    private static void CopyPlaceContent(FavoritePlace from, FavoritePlace to)
    {
        to.Name = from.Name;
        to.Lat = from.Lat;
        to.Lng = from.Lng;
        to.RadiusM = from.RadiusM;
        to.Icon = from.Icon;
        to.Color = from.Color;
        to.CategoryId = from.CategoryId;
        to.Sensitive = from.Sensitive;
        to.Starred = from.Starred;
        to.AliasesJson = from.AliasesJson;
        to.TemplatesJson = from.TemplatesJson;
    }

    private static bool SamePlaceContent(FavoritePlace a, FavoritePlace b)
        => a.Name == b.Name && a.Lat == b.Lat && a.Lng == b.Lng && a.RadiusM == b.RadiusM && a.Icon == b.Icon && a.Color == b.Color
           && a.CategoryId == b.CategoryId && a.Sensitive == b.Sensitive && a.Starred == b.Starred && a.AliasesJson == b.AliasesJson
           && a.TemplatesJson == b.TemplatesJson && (a.DeletedAt is null) == (b.DeletedAt is null);

    /// <summary>Kiểm tra + chuẩn hoá một nơi quen còn hiệu lực. Trả về lý do từ chối hoặc null.</summary>
    private async Task<string?> NormalizePlaceAsync(Guid me, FavoritePlace p, FavoritePlace? existing, CancellationToken ct)
    {
        p.Name = p.Name?.Trim() ?? "";
        if (p.Name.Length is 0 or > MaxPlaceNameChars) return "invalid";

        if (p.Lat is null != p.Lng is null) return "invalid";
        if (p.Lat is { } lat && p.Lng is { } lng)
        {
            if (!double.IsFinite(lat) || !double.IsFinite(lng) || lat is < -90 or > 90 || lng is < -180 or > 180) return "invalid";
            if (lat == 0 && lng == 0) (p.Lat, p.Lng) = (null, null); // (0,0) = giá trị mặc định lỗi, không phải toạ độ thật
        }

        p.RadiusM = Math.Clamp(p.RadiusM, 20, 300);
        p.Icon = string.IsNullOrWhiteSpace(p.Icon) ? "place" : p.Icon.Trim();
        if (p.Icon.Length > 50) return "invalid";
        if (p.Color is < 0 or > 0xFFFFFFFFL) return "invalid";

        // Danh mục mặc định chỉ là gợi ý: không thuộc chủ sở hữu (hoặc chưa có) → bỏ, không từ chối cả nơi quen.
        if (p.CategoryId is { } cid && cid != existing?.CategoryId)
        {
            var own = db.Set<Category>().Local.Any(c => c.Id == cid && c.UserId == me)
                      || await db.Set<Category>().IgnoreQueryFilters().AnyAsync(c => c.Id == cid && c.UserId == me, ct);
            if (!own) p.CategoryId = null;
        }

        p.AliasesJson = string.IsNullOrWhiteSpace(p.AliasesJson) ? "[]" : p.AliasesJson;
        p.TemplatesJson = string.IsNullOrWhiteSpace(p.TemplatesJson) ? "[]" : p.TemplatesJson;
        return ValidAliases(p.AliasesJson) && ValidTemplates(p.TemplatesJson) ? null : "invalid";
    }

    internal static bool ValidAliases(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Array || doc.RootElement.GetArrayLength() > MaxPlaceAliases) return false;
            foreach (var a in doc.RootElement.EnumerateArray())
                if (a.ValueKind != JsonValueKind.String || a.GetString()!.Length > MaxPlaceNameChars) return false;
            return true;
        }
        catch (JsonException) { return false; }
    }

    internal static bool ValidTemplates(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Array || root.GetArrayLength() > MaxPlaceTemplates) return false;
            var ids = new HashSet<string>();
            foreach (var t in root.EnumerateArray())
            {
                if (t.ValueKind != JsonValueKind.Object) return false;
                if (!t.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String || id.GetString() is not { Length: > 0 and <= 64 } sid || !ids.Add(sid)) return false;
                if (!t.TryGetProperty("amount", out var am) || am.ValueKind != JsonValueKind.Number || !am.TryGetDecimal(out var amount) || amount <= 0 || amount > MaxMoney) return false;
                if (!t.TryGetProperty("currencyCode", out var cur) || cur.ValueKind != JsonValueKind.String || cur.GetString() is not { Length: > 0 and <= 10 }) return false;
                if (t.TryGetProperty("categoryId", out var c) && c.ValueKind != JsonValueKind.Null && (c.ValueKind != JsonValueKind.String || !Guid.TryParse(c.GetString(), out _))) return false;
                if (t.TryGetProperty("label", out var l) && l.ValueKind != JsonValueKind.Null && (l.ValueKind != JsonValueKind.String || l.GetString()!.Length > 50)) return false;
            }
            return true;
        }
        catch (JsonException) { return false; }
    }
}
