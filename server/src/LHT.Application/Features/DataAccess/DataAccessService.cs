using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Permissions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.DataAccess;

public sealed record DataOwnerDto(Guid Id, string Username, string DisplayName, string EmailMasked, Guid? AvatarFileId, bool IsLocked,
    DateTimeOffset CreatedAt, DateTimeOffset? LastSeenAt);

public sealed record OpenDataAccessRequest(string Reason, string? Mode, string? Module);

/// <summary>
/// Phiên truy cập. Mode "edit" = phiên ghi (mở khi có quyền xem + ít nhất một quyền ghi + cờ bật). CanCreate / CanEdit / CanDelete là quyền
/// ghi riêng từng thao tác tại thời điểm mở (API kiểm tra lại mỗi lần). CanViewImages = có quyền xem ảnh giao dịch.
/// </summary>
public sealed record DataAccessDto(Guid AccessId, Guid OwnerId, Guid ActorId, string ActorName, string Module, string Mode, string Reason,
    DateTimeOffset ExpiresAt, bool CanEdit, bool WriteFeatureEnabled, bool CanCreate = false, bool CanDelete = false, bool CanViewImages = false);

public sealed record DataAuditDto(Guid Id, DateTimeOffset CreatedAt, Guid ActorUserId, string? ActorName, Guid OwnerUserId, string? OwnerName,
    Guid? AccessId, string Action, string? TargetType, Guid? TargetId, string? Reason, string Result, string? BeforeJson, string? AfterJson, string? RequestId);

/// <summary>Nhật ký chủ dữ liệu xem được: ai (quản trị viên) đã xem / sửa gì, lúc nào, lý do. Không có trước / sau.</summary>
public sealed record MyDataAuditDto(Guid Id, DateTimeOffset CreatedAt, string ActorName, string Action, Guid? TargetId, string? Reason, string Result);

/// <summary>Quyền dữ liệu hiện có của người gọi (để web ẩn / hiện thao tác; API vẫn kiểm tra lại mỗi lần).</summary>
/// CanEdit / CanCreate / CanDelete đã tính cờ WebData:AdminWriteEnabled; HasWritePermission = có ít nhất một quyền ghi (kể cả khi cờ đang tắt).
public sealed record DataCapabilitiesDto(bool CanView, bool CanEdit, bool CanViewAudits, bool WriteFeatureEnabled, int AccessMinutes,
    bool CanCreate = false, bool CanDelete = false, bool CanViewImages = false, bool HasWritePermission = false);

/// <summary>
/// Quản trị viên truy cập dữ liệu của từng người dùng:
/// - Không giả danh, không cấp token người khác: actor lấy từ JWT, owner từ route; phiên truy cập ràng buộc (actor, owner, module, lý do, hạn).
/// - Mỗi yêu cầu kiểm tra lại: phiên còn hạn / chưa thu hồi / đúng actor + owner + module, quyền còn hiệu lực, chủ dữ liệu còn tồn tại.
/// - Ghi nhật ký cả lượt xem và lượt bị từ chối.
/// </summary>
public sealed class DataAccessService(IAppDbContext db, IPermissionService perms, TimeProvider clock, IOptionsMonitor<WebDataOptions> options)
{
    public const string FinanceModule = "finance";

    private WebDataOptions Opts => options.CurrentValue;

    public async Task<DataCapabilitiesDto> CapabilitiesAsync(Guid actor, CancellationToken ct)
    {
        var codes = await perms.GetCodesAsync(actor, ct);
        var view = codes.Contains(Perm.QuanTriDuLieuGiaoDichXem);
        var on = view && Opts.AdminWriteEnabled;
        return new DataCapabilitiesDto(view, on && codes.Contains(Perm.QuanTriDuLieuGiaoDichSua), codes.Contains(Perm.QuanTriDuLieuNhatKy),
            Opts.AdminWriteEnabled, Opts.EffectiveAccessMinutes,
            CanCreate: on && codes.Contains(Perm.QuanTriDuLieuGiaoDichTao),
            CanDelete: on && codes.Contains(Perm.QuanTriDuLieuGiaoDichXoa),
            CanViewImages: view && codes.Contains(Perm.QuanTriDuLieuGiaoDichAnh),
            HasWritePermission: view && Perm.DataWriteCodes.Any(codes.Contains));
    }

    private static string MaskEmail(string email)
    {
        var at = email.IndexOf('@');
        if (at <= 0) return "***";
        var name = email[..at];
        return (name.Length <= 2 ? name[..1] : name[..2]) + "***" + email[at..];
    }

    private static DataOwnerDto ToOwner(User u) => new(u.Id, u.Username, u.DisplayName, MaskEmail(u.Email), u.AvatarFileId, u.IsLocked, u.CreatedAt, u.LastSeenAt);

    /// <summary>Tìm chủ dữ liệu (tối thiểu trường, tối đa 50). Không tải dữ liệu tài chính.</summary>
    public async Task<List<DataOwnerDto>> SearchOwnersAsync(string? q, CancellationToken ct)
    {
        var query = db.Set<User>().AsNoTracking();
        if (!string.IsNullOrWhiteSpace(q))
        {
            var s = q.Trim();
            if (s.Length > 100) throw AppException.Validation(new { q = "Tối đa 100 ký tự" });
            query = Guid.TryParse(s, out var gid)
                ? query.Where(u => u.Id == gid)
                : query.Where(u => u.Username.Contains(s) || u.Email.Contains(s) || u.DisplayName.Contains(s));
        }
        var list = await query.OrderBy(u => u.DisplayName).ThenBy(u => u.Id).Take(50).ToListAsync(ct);
        return list.Select(ToOwner).ToList();
    }

    public async Task<DataOwnerDto> GetOwnerAsync(Guid ownerId, CancellationToken ct)
    {
        var u = await db.Set<User>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == ownerId, ct)
                ?? throw AppException.NotFound("Người dùng không tồn tại hoặc đã bị xoá");
        return ToOwner(u);
    }

    private async Task AuditAsync(Guid actor, Guid owner, Guid? accessId, string action, string result, string? reason, string? targetType, Guid? targetId,
        string? requestId, CancellationToken ct)
    {
        db.Set<DataAccessAudit>().Add(new DataAccessAudit
        {
            Id = Guid.CreateVersion7(), ActorUserId = actor, OwnerUserId = owner, AccessId = accessId, Action = action, Result = result,
            Reason = reason is { Length: > 500 } ? reason[..500] : reason, TargetType = targetType, TargetId = targetId,
            RequestId = requestId is { Length: > 100 } ? requestId[..100] : requestId,
        });
        await db.SaveChangesAsync(ct);
    }

    /// <summary>Mở phiên truy cập: cần quyền xem; chế độ ghi ("edit") cần thêm ít nhất một quyền ghi (sửa / thêm / xoá) + cờ AdminWriteEnabled.</summary>
    public async Task<DataAccessDto> OpenAsync(Guid actor, Guid owner, OpenDataAccessRequest req, string? ip, string? requestId, CancellationToken ct)
    {
        var module = string.IsNullOrWhiteSpace(req.Module) ? FinanceModule : req.Module.Trim().ToLowerInvariant();
        var mode = string.IsNullOrWhiteSpace(req.Mode) ? "view" : req.Mode.Trim().ToLowerInvariant();
        var reason = req.Reason?.Trim() ?? "";
        var errors = new Dictionary<string, string>();
        if (reason.Length < 5) errors["reason"] = "Nhập mục đích truy cập (tối thiểu 5 ký tự)";
        if (reason.Length > 500) errors["reason"] = "Tối đa 500 ký tự";
        if (module != FinanceModule) errors["module"] = "Phân hệ chưa hỗ trợ";
        if (mode is not ("view" or "edit")) errors["mode"] = "Chế độ không hợp lệ";
        if (errors.Count > 0) throw AppException.Validation(errors);

        var codes = await perms.GetCodesAsync(actor, ct);
        if (!codes.Contains(Perm.QuanTriDuLieuGiaoDichXem))
        {
            await AuditAsync(actor, owner, null, "open_access", "denied", reason, "finance", null, requestId, ct);
            throw AppException.Forbidden("Bạn chưa được cấp quyền xem dữ liệu người dùng");
        }
        if (mode == "edit")
        {
            if (!Opts.AdminWriteEnabled)
            {
                await AuditAsync(actor, owner, null, "open_access", "disabled", reason, "finance", null, requestId, ct);
                throw new AppException("FEATURE_DISABLED", "Chức năng sửa dữ liệu người dùng đang tắt trên máy chủ", 403);
            }
            if (!Perm.DataWriteCodes.Any(codes.Contains))
            {
                await AuditAsync(actor, owner, null, "open_access", "denied", reason, "finance", null, requestId, ct);
                throw AppException.Forbidden("Bạn chưa được cấp quyền ghi dữ liệu người dùng (thêm / sửa / xoá)");
            }
        }
        await GetOwnerAsync(owner, ct);
        var actorName = await db.Set<User>().AsNoTracking().Where(u => u.Id == actor).Select(u => u.DisplayName).FirstOrDefaultAsync(ct) ?? "";

        var session = new DataAccessSession
        {
            Id = Guid.CreateVersion7(), ActorUserId = actor, OwnerUserId = owner, Module = module, Mode = mode, Reason = reason,
            ExpiresAt = clock.GetUtcNow().AddMinutes(Opts.EffectiveAccessMinutes), IpAddress = ip is { Length: > 64 } ? ip[..64] : ip,
        };
        db.Set<DataAccessSession>().Add(session);
        await AuditAsync(actor, owner, session.Id, "open_access", "ok", reason, "finance", null, requestId, ct);
        var edit = mode == "edit";
        return new DataAccessDto(session.Id, owner, actor, actorName, module, mode, reason, session.ExpiresAt,
            edit && codes.Contains(Perm.QuanTriDuLieuGiaoDichSua), Opts.AdminWriteEnabled,
            CanCreate: edit && codes.Contains(Perm.QuanTriDuLieuGiaoDichTao),
            CanDelete: edit && codes.Contains(Perm.QuanTriDuLieuGiaoDichXoa),
            CanViewImages: codes.Contains(Perm.QuanTriDuLieuGiaoDichAnh));
    }

    public async Task CloseAsync(Guid actor, Guid owner, Guid accessId, string? requestId, CancellationToken ct)
    {
        var s = await db.Set<DataAccessSession>().FirstOrDefaultAsync(x => x.Id == accessId && x.ActorUserId == actor && x.OwnerUserId == owner, ct);
        if (s is null || s.RevokedAt is not null) return;
        s.RevokedAt = clock.GetUtcNow();
        await AuditAsync(actor, owner, accessId, "close_access", "ok", null, "finance", null, requestId, ct);
    }

    /// <summary>Tương thích: write = true nghĩa là cần quyền sửa.</summary>
    public Task<DataAccessSession> RequireAsync(Guid actor, Guid owner, Guid? accessId, bool write, string action, Guid? targetId, string? requestId, CancellationToken ct)
        => RequireAsync(actor, owner, accessId, write ? Perm.QuanTriDuLieuGiaoDichSua : null, action, targetId, requestId, ct);

    /// <summary>
    /// Kiểm tra một yêu cầu dữ liệu. Sai / hết hạn / thu hồi / mất quyền → ghi nhật ký "denied" rồi 403 ACCESS_REQUIRED hoặc FORBIDDEN.
    /// <paramref name="needPerm"/>: quyền ghi cần cho thao tác (sửa / thêm / xoá; cần phiên chế độ ghi + cờ bật) hoặc quyền đọc bổ sung (xem ảnh).
    /// Thành công (đọc) → ghi nhật ký xem. Ghi do service ghi tự ghi nhật ký trong cùng transaction.
    /// </summary>
    public async Task<DataAccessSession> RequireAsync(Guid actor, Guid owner, Guid? accessId, string? needPerm, string action, Guid? targetId, string? requestId, CancellationToken ct)
    {
        var write = needPerm is not null && Perm.DataWriteCodes.Contains(needPerm);
        var now = clock.GetUtcNow();
        DataAccessSession? s = accessId is { } aid
            ? await db.Set<DataAccessSession>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == aid, ct)
            : null;
        string? fail = null;
        if (s is null || s.ActorUserId != actor || s.OwnerUserId != owner || s.Module != FinanceModule) fail = "Chưa mở phiên truy cập dữ liệu cho người dùng này";
        else if (s.RevokedAt is not null) fail = "Phiên truy cập đã đóng";
        else if (s.ExpiresAt <= now) fail = "Phiên truy cập đã hết hạn";
        if (fail is not null)
        {
            await AuditAsync(actor, owner, s?.ActorUserId == actor ? s.Id : null, action, "denied", null, "transaction", targetId, requestId, ct);
            throw new AppException("ACCESS_REQUIRED", fail, 403);
        }

        var codes = await perms.GetCodesAsync(actor, ct);
        var ok = codes.Contains(Perm.QuanTriDuLieuGiaoDichXem) && (needPerm is null || codes.Contains(needPerm)) && (!write || s!.Mode == "edit");
        if (!ok)
        {
            await AuditAsync(actor, owner, s!.Id, action, "denied", null, "transaction", targetId, requestId, ct);
            throw AppException.Forbidden(!codes.Contains(Perm.QuanTriDuLieuGiaoDichXem) ? "Bạn không còn quyền xem dữ liệu người dùng"
                : needPerm == Perm.QuanTriDuLieuGiaoDichAnh ? "Bạn chưa được cấp quyền xem ảnh giao dịch của người dùng"
                : needPerm == Perm.QuanTriDuLieuGiaoDichTao ? "Bạn không có quyền thêm giao dịch cho người dùng (hoặc phiên chỉ xem)"
                : needPerm == Perm.QuanTriDuLieuGiaoDichXoa ? "Bạn không có quyền xoá giao dịch của người dùng (hoặc phiên chỉ xem)"
                : needPerm == Perm.QuanTriDuLieuNganSachXem ? "Bạn chưa được cấp quyền xem ngân sách của người dùng"
                : needPerm == Perm.QuanTriDuLieuHuXem ? "Bạn chưa được cấp quyền xem hũ tiết kiệm của người dùng"
                : "Bạn không có quyền sửa dữ liệu người dùng (hoặc phiên chỉ xem)");
        }
        if (write && !Opts.AdminWriteEnabled)
        {
            await AuditAsync(actor, owner, s!.Id, action, "disabled", null, "transaction", targetId, requestId, ct);
            throw new AppException("FEATURE_DISABLED", "Chức năng sửa dữ liệu người dùng đang tắt trên máy chủ", 403);
        }
        if (!await db.Set<User>().AnyAsync(u => u.Id == owner, ct))
        {
            await AuditAsync(actor, owner, s!.Id, action, "not_found", null, "transaction", targetId, requestId, ct);
            throw AppException.NotFound("Người dùng không tồn tại hoặc đã bị xoá");
        }
        if (!write) await AuditAsync(actor, owner, s!.Id, action, "ok", null, targetId is null ? "finance" : "transaction", targetId, requestId, ct);
        return s!;
    }

    /// <summary>Ghi nhật ký kết quả không thành công của lượt xem / ghi đã qua kiểm tra (vd không tìm thấy, xung đột).</summary>
    public Task RecordAsync(Guid actor, Guid owner, Guid accessId, string action, string result, string? reason, Guid? targetId, string? requestId, CancellationToken ct)
        => AuditAsync(actor, owner, accessId, action, result, reason, "transaction", targetId, requestId, ct);

    public async Task<PagedResult<DataAuditDto>> AuditsAsync(Guid? owner, Guid? actor, int page, int pageSize, CancellationToken ct)
    {
        page = Math.Max(1, page);
        pageSize = Math.Clamp(pageSize, 1, 100);
        var offset = Paging.Offset(page, pageSize);
        var q = db.Set<DataAccessAudit>().AsNoTracking();
        if (owner is { } o) q = q.Where(a => a.OwnerUserId == o);
        if (actor is { } ac) q = q.Where(a => a.ActorUserId == ac);
        var total = await q.CountAsync(ct);
        var rows = await q.OrderByDescending(a => a.CreatedAt).ThenByDescending(a => a.Id).Skip(offset).Take(pageSize).ToListAsync(ct);
        var names = await NamesAsync(rows.Select(r => r.ActorUserId).Concat(rows.Select(r => r.OwnerUserId)), ct);
        var items = rows.Select(a => new DataAuditDto(a.Id, a.CreatedAt, a.ActorUserId, names.GetValueOrDefault(a.ActorUserId), a.OwnerUserId,
            names.GetValueOrDefault(a.OwnerUserId), a.AccessId, a.Action, a.TargetType, a.TargetId, a.Reason, a.Result, a.BeforeJson, a.AfterJson, a.RequestId)).ToList();
        return new PagedResult<DataAuditDto>(items, page, pageSize, total);
    }

    /// <summary>Chủ dữ liệu xem ai đã truy cập dữ liệu của mình (chỉ lượt thành công của người khác).</summary>
    public async Task<PagedResult<MyDataAuditDto>> MineAsync(Guid me, int page, int pageSize, CancellationToken ct)
    {
        page = Math.Max(1, page);
        pageSize = Math.Clamp(pageSize, 1, 100);
        var offset = Paging.Offset(page, pageSize);
        var q = db.Set<DataAccessAudit>().AsNoTracking().Where(a => a.OwnerUserId == me && a.Result == "ok");
        var total = await q.CountAsync(ct);
        var rows = await q.OrderByDescending(a => a.CreatedAt).ThenByDescending(a => a.Id).Skip(offset).Take(pageSize).ToListAsync(ct);
        var names = await NamesAsync(rows.Select(r => r.ActorUserId), ct);
        return new PagedResult<MyDataAuditDto>(rows.Select(a => new MyDataAuditDto(a.Id, a.CreatedAt, names.GetValueOrDefault(a.ActorUserId) ?? "Quản trị viên",
            a.Action, a.TargetId, a.Reason, a.Result)).ToList(), page, pageSize, total);
    }

    private async Task<Dictionary<Guid, string>> NamesAsync(IEnumerable<Guid> ids, CancellationToken ct)
    {
        var list = ids.Distinct().ToList();
        return await db.Set<User>().IgnoreQueryFilters().AsNoTracking().Where(u => list.Contains(u.Id))
            .ToDictionaryAsync(u => u.Id, u => $"{u.DisplayName} (@{u.Username})", ct);
    }
}
