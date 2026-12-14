using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Grocery;

public sealed class PlanItemInput
{
    public string ProductKey { get; set; } = "";
    public string? Name { get; set; }
    public Guid? OfferId { get; set; }
    public int Packs { get; set; }
    public string? PackLabel { get; set; }
    public long? EstimatedVnd { get; set; }
    public bool IsEstimate { get; set; }
}

public sealed class CreatePlanRequest
{
    public string? Name { get; set; }
    public long BudgetVnd { get; set; }
    public int ReservePercent { get; set; }
    public Guid? StoreId { get; set; }
    public JsonElement? Input { get; set; }
    public JsonElement? Result { get; set; }
    public List<PlanItemInput> Items { get; set; } = [];
}

public sealed class PlanItemPatch
{
    public Guid Id { get; set; }
    public bool? IsBought { get; set; }
    public long? ActualVnd { get; set; }
    public bool ClearActual { get; set; }
}

public sealed class PatchPlanRequest
{
    public int Revision { get; set; }
    public string? Name { get; set; }
    public string? Status { get; set; }
    public Guid? TransactionId { get; set; }
    public List<PlanItemPatch>? Items { get; set; }
}

public sealed record PlanItemDto(Guid Id, string ProductKey, string Name, Guid? ListingId, Guid? OfferId, int Packs, string? PackLabel, long? UnitPriceVnd,
    long? EstimatedVnd, long? ActualVnd, bool IsBought, bool IsEstimate, int SortOrder, string? ImageUrl = null);

public sealed record PlanDto(Guid Id, string Name, long BudgetVnd, int ReservePercent, Guid? StoreId, string? StoreName, string Status, Guid? TransactionId, int Revision,
    DateTimeOffset PriceSnapshotAt, DateTimeOffset CreatedAt, long PlannedVnd, long SpentVnd, long BoughtPlannedVnd, bool OverBudget, IReadOnlyList<PlanItemDto> Items,
    JsonElement? Input, JsonElement? Result);

/// <summary>
/// Kế hoạch đi chợ theo chủ sở hữu (người khác không đọc / sửa được — trả 404). Snapshot giá lấy từ SQL lúc lưu (không tin giá client gửi),
/// sửa đồng thời được chặn bằng số phiên bản (409), giao dịch chi chỉ gắn MỘT lần (chống tạo chi hai lần).
/// </summary>
public sealed class ShoppingPlanService(IAppDbContext db, TimeProvider clock)
{
    public const int MaxItems = 40;

    public async Task<PlanDto> CreateAsync(Guid userId, CreatePlanRequest req, CancellationToken ct)
    {
        if (req.BudgetVnd is < 1_000 or > 100_000_000) throw new AppException(ErrorCodes.Validation, "Ngân sách không hợp lệ");
        if (req.ReservePercent is < 0 or > 50) throw new AppException(ErrorCodes.Validation, "Dự phòng không hợp lệ");
        if (req.Items.Count is 0 or > MaxItems) throw new AppException(ErrorCodes.Validation, $"Kế hoạch cần 1–{MaxItems} món");
        if (req.Input is { } inp && inp.GetRawText().Length > 20_000 || req.Result is { } res && res.GetRawText().Length > 100_000)
            throw new AppException(ErrorCodes.Validation, "Dữ liệu kế hoạch quá lớn");

        var offerIds = req.Items.Where(i => i.OfferId != null).Select(i => i.OfferId!.Value).Distinct().ToList();
        var offers = await db.Set<GroceryOffer>().AsNoTracking().Where(o => offerIds.Contains(o.Id)).ToDictionaryAsync(o => o.Id, ct);
        var listingIds = offers.Values.Select(o => o.ListingId).Distinct().ToList();
        var listings = await db.Set<GroceryListing>().AsNoTracking().Where(l => listingIds.Contains(l.Id)).ToDictionaryAsync(l => l.Id, ct);
        if (req.StoreId is { } sid && !await db.Set<GroceryStore>().AnyAsync(s => s.Id == sid, ct)) throw new AppException(ErrorCodes.Validation, "Cửa hàng không tồn tại");

        var now = clock.GetUtcNow();
        var plan = new ShoppingPlan
        {
            Id = Guid.CreateVersion7(), UserId = userId, Name = Clean(req.Name, 120) ?? $"Đi chợ {now.ToOffset(GroceryConst.VietnamOffset):dd/MM}",
            BudgetVnd = req.BudgetVnd, ReservePercent = req.ReservePercent, StoreId = req.StoreId, InputJson = req.Input?.GetRawText(),
            ResultJson = req.Result?.GetRawText(), PriceSnapshotAt = offers.Count == 0 ? now : offers.Values.Min(o => o.ConfirmedAt), Status = "planned", Revision = 1,
        };
        db.Set<ShoppingPlan>().Add(plan);
        var order = 0;
        foreach (var i in req.Items)
        {
            if (i.Packs is < 0 or > 200) throw new AppException(ErrorCodes.Validation, "Số gói không hợp lệ");
            GroceryOffer? o = null;
            if (i.OfferId is { } oid && !offers.TryGetValue(oid, out o)) throw new AppException(ErrorCodes.Validation, "Giá đã chọn không còn tồn tại, hãy gợi ý lại");
            var l = o is null ? null : listings.GetValueOrDefault(o.ListingId);
            long? est = o is null || i.IsEstimate ? Clamp(i.EstimatedVnd) : (long)i.Packs * o.PriceVnd;
            db.Set<ShoppingItem>().Add(new ShoppingItem
            {
                Id = Guid.CreateVersion7(), UserId = userId, PlanId = plan.Id, ProductKey = Clean(i.ProductKey, 40) ?? "other",
                Name = Clean(l?.Name ?? i.Name, 300) ?? "Món", ListingId = l?.Id, OfferId = o?.Id, Packs = i.Packs, PackLabel = Clean(i.PackLabel, 120),
                UnitPriceVnd = o?.PriceVnd, EstimatedVnd = est, IsEstimate = i.IsEstimate || o is null, SortOrder = order++,
            });
        }
        await db.SaveChangesAsync(ct);
        return await GetAsync(userId, plan.Id, ct);
    }

    public async Task<List<PlanDto>> ListAsync(Guid userId, CancellationToken ct)
    {
        var ids = await db.Set<ShoppingPlan>().AsNoTracking().Where(p => p.UserId == userId).OrderByDescending(p => p.CreatedAt).Take(50).Select(p => p.Id).ToListAsync(ct);
        var list = new List<PlanDto>();
        foreach (var id in ids) list.Add(await GetAsync(userId, id, ct, withJson: false));
        return list;
    }

    public async Task<PlanDto> GetAsync(Guid userId, Guid id, CancellationToken ct, bool withJson = true)
    {
        var p = await db.Set<ShoppingPlan>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.UserId == userId, ct) ?? throw AppException.NotFound("Không tìm thấy kế hoạch");
        var items = await db.Set<ShoppingItem>().AsNoTracking().Where(x => x.PlanId == id && x.UserId == userId).OrderBy(x => x.SortOrder).ToListAsync(ct);
        var store = p.StoreId is { } sid ? await db.Set<GroceryStore>().AsNoTracking().Where(s => s.Id == sid).Select(s => s.Name).FirstOrDefaultAsync(ct) : null;
        var planned = items.Sum(i => i.EstimatedVnd ?? 0);
        var spent = items.Where(i => i.IsBought).Sum(i => i.ActualVnd ?? i.EstimatedVnd ?? 0);
        var boughtPlanned = items.Where(i => i.IsBought).Sum(i => i.EstimatedVnd ?? 0);
        var remainingPlanned = items.Where(i => !i.IsBought).Sum(i => i.EstimatedVnd ?? 0);
        var limit = p.BudgetVnd;
        var images = await GroceryImageService.UrlsAsync(db, [.. items.Where(i => i.ListingId != null).Select(i => i.ListingId!.Value)], ct);
        return new PlanDto(p.Id, p.Name, p.BudgetVnd, p.ReservePercent, p.StoreId, store, p.Status, p.TransactionId, p.Revision, p.PriceSnapshotAt, p.CreatedAt,
            planned, spent, boughtPlanned, spent + remainingPlanned > limit,
            items.Select(i => new PlanItemDto(i.Id, i.ProductKey, i.Name, i.ListingId, i.OfferId, i.Packs, i.PackLabel, i.UnitPriceVnd, i.EstimatedVnd, i.ActualVnd, i.IsBought, i.IsEstimate, i.SortOrder,
                i.ListingId is { } lid ? images.GetValueOrDefault(lid) : null)).ToList(),
            withJson ? Parse(p.InputJson) : null, withJson ? Parse(p.ResultJson) : null);
    }

    public async Task<PlanDto> PatchAsync(Guid userId, Guid id, PatchPlanRequest req, CancellationToken ct)
    {
        var p = await db.Set<ShoppingPlan>().FirstOrDefaultAsync(x => x.Id == id && x.UserId == userId, ct) ?? throw AppException.NotFound("Không tìm thấy kế hoạch");
        // NV03: yêu cầu CHỈ gắn giao dịch chi (không đổi tên / trạng thái / món).
        var linkOnly = req.TransactionId is not null && req.Name is null && req.Status is null && (req.Items is null || req.Items.Count == 0);
        if (linkOnly && p.TransactionId == req.TransactionId)
            return await GetAsync(userId, id, ct); // gửi lại đúng giao dịch đã gắn (mất phản hồi / máy khác đã gắn) → trả kết quả cũ, không tăng phiên bản
        if (linkOnly && p.TransactionId is { } linked && linked != req.TransactionId)
            throw new AppException(ErrorCodes.Conflict, "Kế hoạch này đã gắn với một giao dịch chi khác", 409, await GetAsync(userId, id, ct));
        // Gắn giao dịch khi kế hoạch CHƯA gắn: không phụ thuộc phiên bản (đánh dấu món ở máy khác không làm hỏng việc gắn);
        // ghi đồng thời vẫn được chặn bằng khoá phiên bản khi lưu.
        if (p.Revision != req.Revision && !linkOnly)
            throw new AppException(ErrorCodes.Conflict, "Kế hoạch vừa được sửa ở nơi khác — đã tải lại bản mới", 409, await GetAsync(userId, id, ct));
        if (req.TransactionId is { } tx)
        {
            if (p.TransactionId is { } existing && existing != tx)
                throw new AppException(ErrorCodes.Conflict, "Kế hoạch này đã tạo giao dịch chi", 409, await GetAsync(userId, id, ct));
            p.TransactionId = tx;
            p.Status = "done";
        }
        if (req.Name is not null) p.Name = Clean(req.Name, 120) ?? p.Name;
        if (req.Status is not null)
        {
            if (req.Status is not ("planned" or "shopping" or "done")) throw new AppException(ErrorCodes.Validation, "Trạng thái không hợp lệ");
            p.Status = req.Status;
        }
        if (req.Items is { Count: > 0 })
        {
            var ids = req.Items.Select(i => i.Id).ToList();
            var items = await db.Set<ShoppingItem>().Where(i => i.PlanId == id && i.UserId == userId && ids.Contains(i.Id)).ToDictionaryAsync(i => i.Id, ct);
            foreach (var patch in req.Items)
            {
                if (!items.TryGetValue(patch.Id, out var it)) throw AppException.NotFound("Không tìm thấy món trong kế hoạch");
                if (patch.IsBought is { } b) it.IsBought = b;
                if (patch.ClearActual) it.ActualVnd = null;
                else if (patch.ActualVnd is { } a)
                {
                    if (a is < 0 or > 100_000_000) throw new AppException(ErrorCodes.Validation, "Giá thật không hợp lệ");
                    it.ActualVnd = a;
                }
            }
            if (p.Status == "planned" && items.Values.Any(i => i.IsBought)) p.Status = "shopping";
        }
        p.Revision++;
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            db.ChangeTracker.Clear();
            throw new AppException(ErrorCodes.Conflict, "Kế hoạch vừa được sửa ở nơi khác — đã tải lại bản mới", 409, await GetAsync(userId, id, ct));
        }
        return await GetAsync(userId, id, ct);
    }

    public async Task DeleteAsync(Guid userId, Guid id, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var n = await db.Set<ShoppingPlan>().Where(x => x.Id == id && x.UserId == userId)
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.DeletedAt, now).SetProperty(x => x.UpdatedAt, now), ct);
        if (n == 0) throw AppException.NotFound("Không tìm thấy kế hoạch");
        await db.Set<ShoppingItem>().Where(x => x.PlanId == id && x.UserId == userId)
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.DeletedAt, now).SetProperty(x => x.UpdatedAt, now), ct);
    }

    private static long? Clamp(long? v) => v is { } x ? Math.Clamp(x, 0, 100_000_000) : null;
    private static string? Clean(string? s, int max) => string.IsNullOrWhiteSpace(s) ? null : s.Trim().Length > max ? s.Trim()[..max] : s.Trim();
    private static JsonElement? Parse(string? json) => string.IsNullOrEmpty(json) ? null : JsonDocument.Parse(json).RootElement.Clone();
}
