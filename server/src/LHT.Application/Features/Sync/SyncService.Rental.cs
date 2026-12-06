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

    internal async Task<string?> ValidateRentalAsync(Guid me, BaseEntity incoming, BaseEntity? existing, CancellationToken ct)
    {
        // Xoá mềm: chỉ cần đúng chủ sở hữu (đã kiểm ở trên). Không chặn dọn dữ liệu.
        if (incoming.DeletedAt is not null) return null;
        switch (incoming)
        {
            case RentalProperty p:
                if (string.IsNullOrWhiteSpace(p.Name) || p.Name.Length > 150) return "rental_invalid";
                if (p.ReadingDay is < 1 or > 31 || p.DueDay is < 1 or > 31) return "rental_invalid";
                return null;

            case RentalFloor f:
                if (string.IsNullOrWhiteSpace(f.Name)) return "rental_invalid";
                return await MineAsync<RentalProperty>(me, f.PropertyId, ct) is null ? "rental_ref" : null;

            case RentalMeter m:
                if (m.MeterType is < 1 or > 2 || m.Precision > 3 || string.IsNullOrWhiteSpace(m.Name)) return "rental_invalid";
                if (m.RolloverLimit is { } lim && (lim <= 0 || lim > MaxReading || !Scale(lim, 3))) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, m.PropertyId, ct) is null) return "rental_ref";
                if (m.FloorId is { } fid && (await MineAsync<RentalFloor>(me, fid, ct))?.PropertyId != m.PropertyId) return "rental_ref";
                if (m.ParentMeterId is { } pid && (pid == m.Id || (await MineAsync<RentalMeter>(me, pid, ct))?.PropertyId != m.PropertyId)) return "rental_ref";
                return null;

            case RentalReading r:
                if (r.ReadingKind is < 1 or > 5 || r.Value < 0 || r.Value > MaxReading || !Scale(r.Value, 3)) return "rental_invalid";
                return await MineAsync<RentalMeter>(me, r.MeterId, ct) is null ? "rental_ref" : null;

            case RentalTenant t:
                return string.IsNullOrWhiteSpace(t.Name) ? "rental_invalid" : null;

            case RentalOccupancy o:
                if (o.Headcount < 0 || (o.EffectiveTo is { } to && to < o.EffectiveFrom)) return "rental_invalid";
                if (await MineAsync<RentalTenant>(me, o.TenantId, ct) is null || await MineAsync<RentalProperty>(me, o.PropertyId, ct) is null) return "rental_ref";
                return (await MineAsync<RentalFloor>(me, o.FloorId, ct))?.PropertyId != o.PropertyId ? "rental_ref" : null;

            case RentalFeeTemplate fee:
                if (fee.Method is < 1 or > 5 || fee.Allocation is < 1 or > 7 || fee.CycleMonths is < 1 or > 24) return "rental_invalid";
                if (fee.Amount < 0 || fee.Amount > RentalMaxMoney || (fee.Method == 5 && fee.Amount > 1000)) return "rental_invalid";
                if (fee.StartPeriod.Day != 1 || (fee.EndPeriod is { } end && end < fee.StartPeriod)) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, fee.PropertyId, ct) is null) return "rental_ref";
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
                if (per.Period.Day != 1 || per.EndDate < per.StartDate || per.Status is < 1 or > 2 || per.Revision < 0) return "rental_invalid";
                if (await MineAsync<RentalProperty>(me, per.PropertyId, ct) is null) return "rental_ref";
                if (existing is RentalPeriod ep)
                {
                    if (ep.PropertyId != per.PropertyId || ep.Period != per.Period) return "rental_invalid";
                    // Hai thiết bị cùng chốt / mở lại từ cùng phiên bản → phát hiện, không ghi đè mù.
                    if (per.Revision < ep.Revision) return "revision_conflict";
                    if (per.Revision == ep.Revision && (per.Status != ep.Status || (ep.Status == 2 && ep.SettlementJson != per.SettlementJson))) return "revision_conflict";
                }
                return null;

            case RentalStatement st:
                if (st.Status is < 1 or > 3 || st.Revision < 0) return "rental_invalid";
                if (await MineAsync<RentalPeriod>(me, st.PeriodId, ct) is null || await MineAsync<RentalTenant>(me, st.TenantId, ct) is null) return "rental_ref";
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
                return await MineAsync<RentalPeriod>(me, bill.PeriodId, ct) is null ? "rental_ref" : null;

            case RentalAllocation al:
                if (al.Amount <= 0 || al.Amount > RentalMaxMoney || al.TargetType is < 1 or > 2) return "rental_invalid";
                if (await MineAsync<RentalPeriod>(me, al.PeriodId, ct) is null) return "rental_ref";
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
