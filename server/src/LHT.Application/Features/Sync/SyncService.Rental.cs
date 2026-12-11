using LHT.Domain.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;
using System.Text.Json;

namespace LHT.Application.Features.Sync;

/// <summary>
/// Kiểm tra dữ liệu Nhà cho thuê khi đồng bộ: tham chiếu phải thuộc chính người dùng, giá trị hợp lệ,
/// tổng phiếu = tổng dòng (không tin số tổng từ app), phân bổ không vượt số tiền giao dịch, phiên bản chốt không bị ghi đè mù.
/// </summary>
public partial class SyncService
{
    private const decimal MaxReading = 999_999_999_999_999.999m;
    private const decimal RentalMaxMoney = 999_999_999_999_999m;

    /// <summary>Bản ghi [id] kiểu T thuộc [me] (kể cả đang chờ lưu trong cùng lô, kể cả đã xoá mềm).</summary>
    private async Task<T?> MineAsync<T>(Guid me, Guid id, CancellationToken ct) where T : OwnedEntity
        => db.Set<T>().Local.FirstOrDefault(x => x.Id == id && x.UserId == me)
           ?? await db.Set<T>().IgnoreQueryFilters().FirstOrDefaultAsync(x => x.Id == id && x.UserId == me, ct);

    private static bool Scale(decimal v, int digits) => v == Math.Round(v, digits);

    /// <summary>Kỳ đã bị xoá mềm (trong DB hoặc đang chờ lưu cùng lô).</summary>
    private async Task<bool> RentalPeriodDeletedAsync(Guid me, Guid periodId, CancellationToken ct)
        => (await MineAsync<RentalPeriod>(me, periodId, ct))?.DeletedAt is not null;

    /// <summary>
    /// Xoá kỳ (tombstone): server kiểm tra lại mọi phụ thuộc trong cùng lô lưu (không tin điều kiện UI).
    /// Cho phép khi kỳ đang mở, phiên bản mới hơn bản server, không có phiếu đã phát hành / đã huỷ, không có phân bổ tiền,
    /// không có hoá đơn chia nhiều kỳ, kỳ trước không chuyển chênh lệch sang. Phiếu nháp + hoá đơn chưa trả bị xoá mềm theo
    /// (cùng SaveChanges → nguyên tử). Chỉ số công tơ KHÔNG bị xoá (dùng chung với kỳ trước / sau).
    /// </summary>
    private async Task<string?> ValidateRentalPeriodDeleteAsync(Guid me, RentalPeriod per, RentalPeriod? ep, CancellationToken ct)
    {
        if (ep is null) return null; // chưa từng lên server
        if (ep.DeletedAt is not null) return null; // thử lại sau khi đã xoá → idempotent
        if (ep.Status != 1) return "rental_locked"; // đã quyết toán / đã huỷ: không xoá
        if (per.Revision <= ep.Revision) return "revision_conflict"; // thiết bị khác đã chốt / mở lại / sửa sau khi máy này xem
        var id = ep.Id;
        var statements = await db.Set<RentalStatement>().Where(s => s.PeriodId == id && s.UserId == me).ToListAsync(ct);
        if (statements.Any(s => s.Status != 1)) return "rental_locked";
        if (await db.Set<RentalAllocation>().AnyAsync(a => a.PeriodId == id && a.UserId == me, ct)) return "rental_locked";
        var bills = await db.Set<RentalBill>().Where(b => b.PeriodId == id && b.UserId == me).ToListAsync(ct);
        if (bills.Any(b => b.SplitGroupId != null)) return "rental_locked";
        var prev = ep.Period.AddMonths(-1);
        if (await db.Set<RentalPeriod>().AnyAsync(p => p.PropertyId == ep.PropertyId && p.UserId == me && p.Period == prev && p.Status == 2
                && (p.Resolution == 3 || p.Resolution == 5), ct)) return "rental_locked";
        var now = clock.GetUtcNow();
        foreach (var s in statements) s.DeletedAt = now;
        foreach (var b in bills) b.DeletedAt = now;
        return null;
    }

    /// <summary>Tên bảng nhà cho thuê trong /sync/push: lô có các bảng này chạy trong transaction + khoá "rental:{user}".</summary>
    internal static readonly HashSet<string> RentalEntityNames =
    [
        "rentalProperties", "rentalFloors", "rentalTenants", "rentalMeters", "rentalReadings", "rentalOccupancies",
        "rentalFeeTemplates", "rentalPeriods", "rentalStatements", "rentalBills", "rentalAllocations",
    ];

    /// <summary>Nhà đã bị xoá mềm (trong DB hoặc đang chờ lưu cùng lô).</summary>
    private async Task<bool> RentalPropertyDeletedAsync(Guid me, Guid propertyId, CancellationToken ct)
        => (await MineAsync<RentalProperty>(me, propertyId, ct))?.DeletedAt is not null;

    /// <summary>
    /// Xoá nhà (tombstone) — chỉ cho nhà nhập nhầm / chưa sử dụng. Kiểm tra lại trên server, trong transaction có khoá
    /// "rental:{user}" (mọi lần đẩy dữ liệu nhà của người này chạy tuần tự → thiết bị khác không chen ghi chỉ số / phạm vi thuê
    /// giữa lúc kiểm tra và lúc lưu):
    ///  - Có lịch sử (chỉ số công tơ, phạm vi thuê, kỳ đã quyết toán / đã huỷ, phiếu đã phát hành / huỷ, phân bổ tiền) → "rental_in_use": lưu trữ nhà.
    ///  - Còn kỳ đang mở (chưa có lịch sử) → "rental_period_open": người dùng xử lý / xoá kỳ trước.
    ///  - Còn lại: xoá mềm nhà + tầng + công tơ + mẫu phí của nhà trong CÙNG SaveChanges (nguyên tử). Người thuê (dùng chung giữa
    ///    các nhà) và giao dịch thu chi giữ nguyên. Thử lại sau khi đã xoá → chấp nhận, không xoá lặp.
    /// </summary>
    private async Task<string?> ValidateRentalPropertyDeleteAsync(Guid me, RentalProperty? ep, CancellationToken ct)
    {
        if (ep is null) return null; // chưa từng lên server: chỉ lưu tombstone
        if (ep.DeletedAt is not null) return null; // gửi lại → idempotent
        var id = ep.Id;
        var meterIds = await db.Set<RentalMeter>().IgnoreQueryFilters().Where(m => m.PropertyId == id && m.UserId == me).Select(m => m.Id).ToListAsync(ct);
        if (meterIds.Count > 0 && await db.Set<RentalReading>().AnyAsync(r => r.UserId == me && meterIds.Contains(r.MeterId), ct)) return "rental_in_use";
        if (await db.Set<RentalOccupancy>().AnyAsync(o => o.UserId == me && o.PropertyId == id, ct)) return "rental_in_use";
        var periods = await db.Set<RentalPeriod>().Where(p => p.UserId == me && p.PropertyId == id).Select(p => new { p.Id, p.Status }).ToListAsync(ct);
        if (periods.Any(p => p.Status != 1)) return "rental_in_use";
        var pids = periods.Select(p => p.Id).ToList();
        if (pids.Count > 0)
        {
            if (await db.Set<RentalStatement>().AnyAsync(s => s.UserId == me && pids.Contains(s.PeriodId) && s.Status != 1, ct)) return "rental_in_use";
            if (await db.Set<RentalAllocation>().AnyAsync(a => a.UserId == me && pids.Contains(a.PeriodId), ct)) return "rental_in_use";
            return "rental_period_open";
        }
        var now = clock.GetUtcNow();
        foreach (var f in await db.Set<RentalFloor>().Where(x => x.UserId == me && x.PropertyId == id).ToListAsync(ct)) f.DeletedAt = now;
        foreach (var m in await db.Set<RentalMeter>().Where(x => x.UserId == me && x.PropertyId == id).ToListAsync(ct)) m.DeletedAt = now;
        foreach (var f in await db.Set<RentalFeeTemplate>().Where(x => x.UserId == me && x.PropertyId == id).ToListAsync(ct)) f.DeletedAt = now;
        return null;
    }

    internal async Task<string?> ValidateRentalAsync(Guid me, BaseEntity incoming, BaseEntity? existing, CancellationToken ct)
    {
        // Xoá mềm: chỉ cần đúng chủ sở hữu (đã kiểm ở trên), trừ các bản ghi có ràng buộc tiền / lịch sử.
        if (incoming.DeletedAt is not null)
        {
            switch (incoming)
            {
                case RentalPeriod dp:
                    return await ValidateRentalPeriodDeleteAsync(me, dp, existing as RentalPeriod, ct);
                case RentalProperty:
                    return await ValidateRentalPropertyDeleteAsync(me, existing as RentalProperty, ct);
                case RentalStatement when existing is RentalStatement es && es.DeletedAt is null && es.Status != 1:
                    return "rental_locked"; // phiếu đã phát hành / đã huỷ là lịch sử: huỷ, không xoá
                case RentalBill when existing is RentalBill eb && eb.DeletedAt is null
                        && await db.Set<RentalAllocation>().AnyAsync(a => a.TargetId == eb.Id && a.UserId == me, ct):
                    return "rental_locked"; // hoá đơn đã trả: gỡ liên kết trước
                case RentalFeeTemplate when existing is RentalFeeTemplate ef && ef.DeletedAt is null:
                {
                    // Khoản phí đã vào phiếu phát hành / huỷ (lịch sử) hoặc còn gắn hoá đơn: ngừng áp dụng, không xoá
                    var idText = ef.Id.ToString();
                    if (await db.Set<RentalStatement>().AnyAsync(s => s.UserId == me && s.DeletedAt == null && s.Status != 1
                            && s.LinesJson != null && s.LinesJson.Contains(idText), ct)
                        || await db.Set<RentalBill>().AnyAsync(b => b.UserId == me && b.DeletedAt == null && b.FeeTemplateId == ef.Id, ct))
                        return "rental_locked";
                    break;
                }
            }
            return null;
        }
        // Không hồi sinh bản ghi đã xoá từ thiết bị cũ (kỳ tạo lại phải có phiên bản mới hơn bản đã xoá).
        if (existing is not null && existing.DeletedAt is not null)
        {
            switch (incoming)
            {
                case RentalPeriod rp when rp.Revision <= ((RentalPeriod)existing).Revision:
                case RentalStatement or RentalBill or RentalAllocation or RentalProperty:
                    return "rental_deleted";
            }
        }
        switch (incoming)
        {
            case RentalProperty p:
                if (string.IsNullOrWhiteSpace(p.Name) || p.Name.Length > 150) return "rental_invalid";
                if (p.ReadingDay is < 1 or > 31 || p.DueDay is < 1 or > 31) return "rental_invalid";
                return null;

            case RentalFloor f:
                if (string.IsNullOrWhiteSpace(f.Name)) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, f.PropertyId, ct) is null) return "rental_ref";
                return await RentalPropertyDeletedAsync(me, f.PropertyId, ct) ? "rental_deleted" : null;

            case RentalMeter m:
                if (m.MeterType is < 1 or > 2 || m.Precision > 3 || string.IsNullOrWhiteSpace(m.Name)) return "rental_invalid";
                if (m.RolloverLimit is { } lim && (lim <= 0 || lim > MaxReading || !Scale(lim, 3))) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, m.PropertyId, ct) is null) return "rental_ref";
                if (await RentalPropertyDeletedAsync(me, m.PropertyId, ct)) return "rental_deleted";
                if (m.FloorId is { } fid && (await MineAsync<RentalFloor>(me, fid, ct))?.PropertyId != m.PropertyId) return "rental_ref";
                if (m.ParentMeterId is { } pid && (pid == m.Id || (await MineAsync<RentalMeter>(me, pid, ct))?.PropertyId != m.PropertyId)) return "rental_ref";
                return null;

            case RentalReading r:
                if (r.ReadingKind is < 1 or > 5 || r.Value < 0 || r.Value > MaxReading || !Scale(r.Value, 3)) return "rental_invalid";
                var rm = await MineAsync<RentalMeter>(me, r.MeterId, ct);
                if (rm is null) return "rental_ref";
                return await RentalPropertyDeletedAsync(me, rm.PropertyId, ct) ? "rental_deleted" : null;

            case RentalTenant t:
                return string.IsNullOrWhiteSpace(t.Name) ? "rental_invalid" : null;

            case RentalOccupancy o:
                if (o.Headcount < 0 || (o.EffectiveTo is { } to && to < o.EffectiveFrom)) return "rental_invalid";
                if (await MineAsync<RentalTenant>(me, o.TenantId, ct) is null || await MineAsync<RentalProperty>(me, o.PropertyId, ct) is null) return "rental_ref";
                if (await RentalPropertyDeletedAsync(me, o.PropertyId, ct)) return "rental_deleted";
                return (await MineAsync<RentalFloor>(me, o.FloorId, ct))?.PropertyId != o.PropertyId ? "rental_ref" : null;

            case RentalFeeTemplate fee:
                if (fee.Method is < 1 or > 5 || fee.Allocation is < 1 or > 7 || fee.CycleMonths is < 1 or > 24) return "rental_invalid";
                if (fee.Amount < 0 || fee.Amount > RentalMaxMoney || (fee.Method == 5 && fee.Amount > 1000)) return "rental_invalid";
                if (fee.StartPeriod.Day != 1 || (fee.EndPeriod is { } end && end < fee.StartPeriod)) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, fee.PropertyId, ct) is null) return "rental_ref";
                if (await RentalPropertyDeletedAsync(me, fee.PropertyId, ct)) return "rental_deleted";
                if (fee.Method == 5)
                {
                    // Phần trăm: cơ sở chỉ gồm khoản KHÔNG phải phần trăm → không thể có vòng phụ thuộc.
                    List<Guid> bases;
                    try { bases = JsonSerializer.Deserialize<List<Guid>>(fee.PercentBaseJson ?? "[]") ?? []; }
                    catch (JsonException) { return "rental_invalid"; }
                    foreach (var b in bases)
                    {
                        if (b == fee.Id) return "rental_cycle";
                        var bt = await MineAsync<RentalFeeTemplate>(me, b, ct);
                        if (bt is null || bt.PropertyId != fee.PropertyId) return "rental_ref";
                        if (bt.Method == 5) return "rental_cycle";
                    }
                }
                return null;

            case RentalPeriod per:
                // Trạng thái: 1 = mở, 2 = đã quyết toán, 3 = đã huỷ (phiếu phát hành đã huỷ, giữ lịch sử)
                if (per.Period.Day != 1 || per.EndDate < per.StartDate || per.Status is < 1 or > 3 || per.Revision < 0) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, per.PropertyId, ct) is null) return "rental_ref";
                if (await RentalPropertyDeletedAsync(me, per.PropertyId, ct)) return "rental_deleted";
                if (existing is RentalPeriod ep)
                {
                    if (ep.PropertyId != per.PropertyId || ep.Period != per.Period) return "rental_invalid";
                    // Hai thiết bị cùng chốt / mở lại từ cùng phiên bản → phát hiện, không ghi đè mù.
                    if (per.Revision < ep.Revision) return "revision_conflict";
                    if (per.Revision == ep.Revision && (per.Status != ep.Status || (ep.Status == 2 && ep.SettlementJson != per.SettlementJson))) return "revision_conflict";
                    // Huỷ kỳ: chỉ khi chưa nhận / chi tiền thật (đã có tiền → đối soát, không huỷ cả kỳ).
                    if (per.Status == 3 && ep.Status != 3 && await db.Set<RentalAllocation>().AnyAsync(a => a.PeriodId == ep.Id && a.UserId == me, ct))
                        return "rental_locked";
                }
                return null;

            case RentalStatement st:
                if (st.Status is < 1 or > 3 || st.Revision < 0) return "rental_invalid";
                if (await MineAsync<RentalPeriod>(me, st.PeriodId, ct) is null || await MineAsync<RentalTenant>(me, st.TenantId, ct) is null) return "rental_ref";
                if (await RentalPeriodDeletedAsync(me, st.PeriodId, ct)) return "rental_deleted";
                // Tổng phiếu do server cộng lại từ các dòng
                if (st.LinesJson is not null)
                {
                    decimal sum = 0;
                    try
                    {
                        using var doc = JsonDocument.Parse(st.LinesJson);
                        foreach (var line in doc.RootElement.EnumerateArray())
                            sum += line.TryGetProperty("amount", out var a) && a.ValueKind == JsonValueKind.Number ? a.GetDecimal() : 0;
                    }
                    catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException) { return "rental_invalid"; }
                    if (sum != st.Total) return "rental_total";
                }
                if (Math.Abs(st.Total) > RentalMaxMoney) return "rental_invalid";
                if (existing is RentalStatement es)
                {
                    if (es.PeriodId != st.PeriodId || es.TenantId != st.TenantId) return "rental_invalid";
                    if (st.Revision < es.Revision) return "revision_conflict";
                    // Phiếu đã phát hành: đổi nội dung phải tăng phiên bản (không sửa âm thầm phiếu đã gửi).
                    if (st.Revision == es.Revision && es.Status == 2 && (st.LinesJson != es.LinesJson || st.Total != es.Total)) return "revision_conflict";
                }
                return null;

            case RentalBill bill:
                if (bill.DataStatus is < 1 or > 2 || bill.Amount < 0 || bill.Amount > RentalMaxMoney) return "rental_invalid";
                // 0 chỉ hợp lệ khi đã xác nhận "không phát sinh"
                if ((bill.DataStatus == 1 && bill.Amount <= 0) || (bill.DataStatus == 2 && bill.Amount != 0)) return "rental_invalid";
                if (await MineAsync<RentalPeriod>(me, bill.PeriodId, ct) is null) return "rental_ref";
                return await RentalPeriodDeletedAsync(me, bill.PeriodId, ct) ? "rental_deleted" : null;

            case RentalAllocation al:
                if (al.Amount <= 0 || al.Amount > RentalMaxMoney || al.TargetType is < 1 or > 2) return "rental_invalid";
                if (await MineAsync<RentalPeriod>(me, al.PeriodId, ct) is null) return "rental_ref";
                if (await RentalPeriodDeletedAsync(me, al.PeriodId, ct)) return "rental_deleted";
                var tx = await MineAsync<Transaction>(me, al.TransactionId, ct);
                if (tx is null || tx.DeletedAt is not null) return "rental_ref";
                if (al.TargetType == 1)
                {
                    var target = await MineAsync<RentalStatement>(me, al.TargetId, ct);
                    if (target is null || target.PeriodId != al.PeriodId) return "rental_ref";
                    if (tx.Type != TransactionType.Income) return "rental_invalid";
                }
                else
                {
                    var target = await MineAsync<RentalBill>(me, al.TargetId, ct);
                    if (target is null || target.PeriodId != al.PeriodId) return "rental_ref";
                    if (tx.Type != TransactionType.Expense) return "rental_invalid";
                }
                // Tổng phân bổ của một giao dịch không vượt số tiền giao dịch (gồm bản đang chờ lưu cùng lô)
                var others = await db.Set<RentalAllocation>().Where(x => x.TransactionId == al.TransactionId && x.Id != al.Id && x.UserId == me)
                    .Select(x => new { x.Id, x.Amount }).ToListAsync(ct);
                var pending = db.Set<RentalAllocation>().Local.Where(x => x.TransactionId == al.TransactionId && x.Id != al.Id && x.DeletedAt == null).ToList();
                var total = al.Amount + pending.Sum(x => x.Amount) + others.Where(o => pending.All(p => p.Id != o.Id)).Sum(o => o.Amount);
                return total > tx.Amount ? "allocation_exceeds" : null;
        }
        return null;
    }
}
