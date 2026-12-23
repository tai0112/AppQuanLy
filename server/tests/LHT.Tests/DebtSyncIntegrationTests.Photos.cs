using System.Collections.Concurrent;
using LHT.Application.Abstractions;
using LHT.Application.Features;
using LHT.Application.Features.Files;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Kho file trong bộ nhớ: đọc được nội dung (kiểm chữ ký ảnh) và ghi nhận file đã xoá vật lý.</summary>
internal sealed class DebtPhotoFileStorage : IFileStorage
{
    public readonly ConcurrentDictionary<string, byte[]> Files = new();
    public readonly ConcurrentBag<string> Deleted = [];

    public Task<string> SaveAsync(Guid userId, Guid fileId, string extension, Stream content, CancellationToken ct = default)
    {
        using var ms = new MemoryStream();
        content.CopyTo(ms);
        var path = $"{userId:N}/{fileId:N}{extension}";
        Files[path] = ms.ToArray();
        return Task.FromResult(path);
    }

    public Task<Stream?> OpenReadAsync(string path, CancellationToken ct = default)
        => Task.FromResult<Stream?>(Files.TryGetValue(path, out var b) ? new MemoryStream(b) : null);

    public Task DeleteAsync(string path, CancellationToken ct = default)
    {
        Files.TryRemove(path, out _);
        Deleted.Add(path);
        return Task.CompletedTask;
    }
}

/// <summary>
/// Đợt 2 — ảnh chứng từ riêng cho từng khoản nợ (OwnerType 7) và từng lần thu / trả (OwnerType 8).
/// Ví dụ 10 triệu ở đầu kế hoạch, quyền Công nợ khi chỉ gửi ảnh, file / cha không hợp lệ, hai thiết bị trả vượt, client cũ xoá nợ.
/// </summary>
public sealed partial class DebtSyncIntegrationTests
{
    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, (byte)'J', (byte)'F', (byte)'I', (byte)'F', 0, 1, 1, 0, 0, 1];
    private readonly DebtPhotoFileStorage _files = new();

    private SyncService Sync(AppDbContext db, bool congNo = true)
        => new(db, TimeProvider.System, new NoopRealtime(), _files, congNo ? new FakePerms(Perm.CongNo) : new FakePerms());

    private async Task<SyncPushResponse> PushAsync(Guid user, bool congNo, params (string Entity, object Data)[] changes)
    {
        await using var db = CreateDb();
        return await Sync(db, congNo).PushAsync(user, new SyncPushRequest([.. changes.Select(c => new SyncChange(c.Entity, ToJson(c.Data)))]), CancellationToken.None);
    }

    private Task<SyncPushResponse> PushAsync(Guid user, params (string Entity, object Data)[] changes) => PushAsync(user, true, changes);

    /// <summary>File đã upload (qua FileService thật) — [bytes] null = ảnh JPEG hợp lệ.</summary>
    private async Task<Guid> UploadAsync(Guid user, byte[]? bytes = null, string mime = "image/jpeg")
    {
        await using var db = CreateDb();
        var content = bytes ?? Jpeg;
        // Ghi thẳng như bản cũ (dữ liệu sẵn có, có thể hỏng) — test luồng đồng bộ, không test kiểm tra upload (xem UploadSecurityTests)
        return await LegacyFiles.SeedAsync(db, _files, user, content, mime);
    }

    private static object Debt(Guid id, int kind, Guid? acc, DateTimeOffset at, decimal amount = 10_000_000m, DateTimeOffset? deletedAt = null)
        => new { id, kind, person = "Bạn A", amount, currencyCode = "VND", accountId = acc, occurredAt = at, deletedAt };

    private static object Pay(Guid id, Guid debtId, decimal amount, Guid? acc, DateTimeOffset at, DateTimeOffset? deletedAt = null)
        => new { id, debtId, amount, accountId = acc, occurredAt = at, deletedAt };

    private static object Photo(Guid id, AttachmentOwnerType type, Guid ownerId, Guid fileId, int order = 0, DateTimeOffset? deletedAt = null)
        => new { id, ownerType = (int)type, ownerId, fileId, sortOrder = order, deletedAt };

    private async Task<List<Attachment>> LiveLinksAsync(AttachmentOwnerType type, Guid ownerId)
    {
        await using var db = CreateDb();
        return await db.Attachments.Where(a => a.OwnerType == type && a.OwnerId == ownerId).OrderBy(a => a.SortOrder).ToListAsync();
    }

    private async Task<decimal> PaidAsync(Guid debtId)
    {
        await using var db = CreateDb();
        return await db.DebtPayments.Where(p => p.DebtId == debtId).SumAsync(p => (decimal?)p.Amount) ?? 0;
    }

    /// <summary>
    /// Ví dụ đầu kế hoạch, cả cho vay / đi vay, có và không liên kết tài khoản: gốc 10 triệu có ảnh giấy vay; lần 3 triệu hai ảnh; lần 2 triệu một ảnh.
    /// Còn 5 triệu; gỡ ảnh không đổi tiền / không tạo giao dịch; xoá lần 2 triệu → còn 7 triệu, chỉ ảnh lần đó mất; xoá nợ → mọi ảnh mất.
    /// </summary>
    [Theory]
    [InlineData(1, true)]
    [InlineData(1, false)]
    [InlineData(2, true)]
    [InlineData(2, false)]
    public async Task DP01_TenMillionExample_PhotosStayWithTheirOwnRecord(int kind, bool linked)
    {
        Guid uid, acc;
        await using (var setup = CreateDb()) (uid, acc, _) = await SeedUserAsync(setup, $"dp01_{kind}_{linked}");
        Guid? accId = linked ? acc : null;
        var now = DateTimeOffset.UtcNow;
        var debt = Guid.CreateVersion7();
        var pay3 = Guid.CreateVersion7();
        var pay2 = Guid.CreateVersion7();
        var fLoan = await UploadAsync(uid);
        var fT1 = await UploadAsync(uid);
        var fT2 = await UploadAsync(uid);
        var fR = await UploadAsync(uid);
        var aLoan = Guid.CreateVersion7();
        var aT1 = Guid.CreateVersion7();
        var aT2 = Guid.CreateVersion7();
        var aR = Guid.CreateVersion7();

        // Tạo offline rồi đồng bộ một lượt: cha trước, ảnh sau (cùng lô).
        var res = await PushAsync(uid,
            ("attachments", Photo(aLoan, AttachmentOwnerType.Debt, debt, fLoan)),
            ("debtPayments", Pay(pay3, debt, 3_000_000m, accId, now)),
            ("attachments", Photo(aT1, AttachmentOwnerType.DebtPayment, pay3, fT1, 0)),
            ("attachments", Photo(aT2, AttachmentOwnerType.DebtPayment, pay3, fT2, 1)),
            ("debtPayments", Pay(pay2, debt, 2_000_000m, accId, now)),
            ("attachments", Photo(aR, AttachmentOwnerType.DebtPayment, pay2, fR)),
            ("debts", Debt(debt, kind, accId, now)));
        Assert.Empty(res.Rejected);
        Assert.Equal(7, res.Accepted.Count);
        Assert.Equal(5_000_000m, 10_000_000m - await PaidAsync(debt));
        Assert.Equal([fLoan], (await LiveLinksAsync(AttachmentOwnerType.Debt, debt)).Select(a => a.FileId));
        Assert.Equal([fT1, fT2], (await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay3)).Select(a => a.FileId));
        Assert.Equal([fR], (await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay2)).Select(a => a.FileId));

        // Máy thứ hai kéo về: mỗi ảnh đúng chủ, đúng một lần.
        await using (var db2 = CreateDb())
        {
            var pull = await Sync(db2).PullAsync(uid, null, CancellationToken.None);
            var atts = pull.Changes["attachments"].Select(e => (Type: e.GetProperty("ownerType").GetInt32(), Owner: e.GetProperty("ownerId").GetGuid(), File: e.GetProperty("fileId").GetGuid())).ToList();
            Assert.Equal(4, atts.Count);
            Assert.Equal(4, atts.Select(a => a.File).Distinct().Count());
            Assert.Contains((7, debt, fLoan), atts);
            Assert.Contains((8, pay2, fR), atts);
        }

        // Gỡ một ảnh chuyển khoản: chỉ xoá mềm liên kết, tiền / ngày / số giao dịch không đổi, file vật lý giữ lại (còn có thể chia sẻ) chỉ khi còn tham chiếu.
        int txBefore;
        await using (var db = CreateDb()) txBefore = await db.Transactions.IgnoreQueryFilters().CountAsync(t => t.UserId == uid);
        res = await PushAsync(uid, ("attachments", Photo(aT2, AttachmentOwnerType.DebtPayment, pay3, fT2, 1, now)));
        Assert.Single(res.Accepted);
        Assert.Equal([fT1], (await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay3)).Select(a => a.FileId));
        Assert.Equal(5_000_000m, 10_000_000m - await PaidAsync(debt));
        await using (var db = CreateDb())
        {
            Assert.Equal(txBefore, await db.Transactions.IgnoreQueryFilters().CountAsync(t => t.UserId == uid));
            Assert.Equal(now, (await db.DebtPayments.SingleAsync(p => p.Id == pay3)).OccurredAt, TimeSpan.FromMilliseconds(1));
            Assert.False(await db.StoredFiles.AnyAsync(f => f.Id == fT2)); // không còn ai dùng → dọn sau commit
        }

        // Xoá lần 2 triệu (payload kiểu app cũ, không nhắc tới ảnh) → còn 7 triệu, chỉ ảnh biên nhận của lần đó mất.
        res = await PushAsync(uid, ("debtPayments", Pay(pay2, debt, 2_000_000m, accId, now, now)));
        Assert.Single(res.Accepted);
        Assert.Equal(7_000_000m, 10_000_000m - await PaidAsync(debt));
        Assert.Empty(await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay2));
        Assert.Single(await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay3));
        Assert.Single(await LiveLinksAsync(AttachmentOwnerType.Debt, debt));

        // Xoá cả khoản nợ (app cũ) → ảnh gốc và ảnh mọi thanh toán con bị xoá mềm.
        res = await PushAsync(uid, ("debts", Debt(debt, kind, accId, now, deletedAt: now)));
        Assert.Single(res.Accepted);
        Assert.Empty(await LiveLinksAsync(AttachmentOwnerType.Debt, debt));
        Assert.Empty(await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay3));
        await using (var db = CreateDb())
            Assert.Equal(4, await db.Attachments.IgnoreQueryFilters().CountAsync(a => a.UserId == uid && a.DeletedAt != null));
    }

    /// <summary>Quyền Công nợ được kiểm cả khi lượt đẩy chỉ có ảnh, kể cả payload giả loại 1 để sửa / xoá liên kết loại 7 đã lưu; pull / tải file cũng kiểm.</summary>
    [Fact]
    public async Task DP02_PhotoOnlyRequests_RequireDebtPermission_EverywhereIncludingDownload()
    {
        Guid uid, acc;
        await using (var setup = CreateDb()) (uid, acc, _) = await SeedUserAsync(setup, "dp02");
        var now = DateTimeOffset.UtcNow;
        var debt = Guid.CreateVersion7();
        var link = Guid.CreateVersion7();
        var fid = await UploadAsync(uid);
        Assert.Empty((await PushAsync(uid, ("debts", Debt(debt, 1, acc, now)), ("attachments", Photo(link, AttachmentOwnerType.Debt, debt, fid)))).Rejected);

        // Mất quyền: thêm / sửa / xoá đều bị từ chối, kể cả khi payload khai loại 1.
        var extra = await UploadAsync(uid);
        var noPerm = await PushAsync(uid, false,
            ("attachments", Photo(Guid.CreateVersion7(), AttachmentOwnerType.Debt, debt, extra)),
            ("attachments", Photo(link, AttachmentOwnerType.Transaction, debt, fid)),
            ("attachments", Photo(link, AttachmentOwnerType.Debt, debt, fid, 0, now)));
        Assert.Empty(noPerm.Accepted);
        Assert.Equal(3, noPerm.Rejected.Count(r => r.Reason == "forbidden"));
        Assert.Single(await LiveLinksAsync(AttachmentOwnerType.Debt, debt));

        // Có quyền nhưng cố đổi loại / chủ / file của liên kết đã lưu → forbidden, liên kết giữ nguyên.
        var otherDebt = Guid.CreateVersion7();
        await PushAsync(uid, ("debts", Debt(otherDebt, 1, acc, now)));
        var hijack = await PushAsync(uid,
            ("attachments", Photo(link, AttachmentOwnerType.Transaction, debt, fid)));
        Assert.Equal("forbidden", Assert.Single(hijack.Rejected).Reason);
        hijack = await PushAsync(uid, ("attachments", Photo(link, AttachmentOwnerType.Debt, otherDebt, fid)));
        Assert.Equal("forbidden", Assert.Single(hijack.Rejected).Reason);
        hijack = await PushAsync(uid, ("attachments", Photo(link, AttachmentOwnerType.Debt, debt, extra)));
        Assert.Equal("forbidden", Assert.Single(hijack.Rejected).Reason);
        var kept = Assert.Single(await LiveLinksAsync(AttachmentOwnerType.Debt, debt));
        Assert.Equal(fid, kept.FileId);

        // Pull: không quyền → không có ảnh công nợ (ảnh giao dịch vẫn có).
        await using (var db = CreateDb())
        {
            var pull = await Sync(db, congNo: false).PullAsync(uid, null, CancellationToken.None);
            Assert.False(pull.Changes.TryGetValue("attachments", out var atts) && atts.Any(a => a.GetProperty("ownerType").GetInt32() is 7 or 8));
            var withPerm = await Sync(db).PullAsync(uid, null, CancellationToken.None);
            Assert.Contains(withPerm.Changes["attachments"], a => a.GetProperty("id").GetGuid() == link);
        }

        // Tải file / ảnh thu nhỏ (/files/{id} dùng cùng kiểm tra): chủ có quyền mới xem được; mất quyền, người khác, ẩn danh đều không.
        await using (var db = CreateDb())
        {
            var (other, _, _) = await SeedUserAsync(db, "dp02_other");
            var file = await db.StoredFiles.SingleAsync(f => f.Id == fid);
            Assert.True(await new FileService(db, _files, new FakePerms(Perm.CongNo)).CanAccessAsync(uid, file, CancellationToken.None));
            Assert.False(await new FileService(db, _files, new FakePerms()).CanAccessAsync(uid, file, CancellationToken.None));
            Assert.False(await new FileService(db, _files, new FakePerms(Perm.CongNo)).CanAccessAsync(other, file, CancellationToken.None));
            Assert.True(await new FileService(db, _files).IsDebtOnlyAsync(fid, CancellationToken.None)); // ẩn danh bị chặn ở PublicFilesController
            await Assert.ThrowsAsync<LHT.Application.Common.AppException>(() =>
                new FileService(db, _files, new FakePerms()).OpenForDownloadAsync(uid, fid, CancellationToken.None));
        }
    }

    /// <summary>Tài khoản khác, file của người khác, sai định dạng, quá lớn, mất file, cha đã xoá / chưa có: mỗi ca một mã lỗi rõ, không tạo liên kết.</summary>
    [Fact]
    public async Task DP03_InvalidFileOrParent_RejectedWithClearReason_NoLinkCreated()
    {
        Guid uid, acc, other;
        await using (var setup = CreateDb())
        {
            (uid, acc, _) = await SeedUserAsync(setup, "dp03");
            (other, _, _) = await SeedUserAsync(setup, "dp03_other");
        }
        var now = DateTimeOffset.UtcNow;
        var debt = Guid.CreateVersion7();
        var pay = Guid.CreateVersion7();
        var deadDebt = Guid.CreateVersion7();
        var deadPay = Guid.CreateVersion7();
        var otherDebt = Guid.CreateVersion7();
        Assert.Empty((await PushAsync(uid,
            ("debts", Debt(debt, 1, acc, now)), ("debtPayments", Pay(pay, debt, 1_000_000m, acc, now)),
            ("debts", Debt(deadDebt, 1, acc, now)), ("debtPayments", Pay(deadPay, debt, 1_000_000m, acc, now)))).Rejected);
        Assert.Empty((await PushAsync(uid, ("debts", Debt(deadDebt, 1, acc, now, deletedAt: now)), ("debtPayments", Pay(deadPay, debt, 1_000_000m, acc, now, now)))).Rejected);
        Assert.Empty((await PushAsync(other, ("debts", Debt(otherDebt, 1, null, now)))).Rejected);

        var good = await UploadAsync(uid);
        var othersFile = await UploadAsync(other);
        var html = await UploadAsync(uid, "<html><script>alert(1)</script></html>"u8.ToArray());
        var lost = await UploadAsync(uid);
        var big = await UploadAsync(uid);
        await using (var db = CreateDb())
        {
            var lostFile = await db.StoredFiles.SingleAsync(f => f.Id == lost);
            _files.Files.TryRemove(lostFile.Path, out _);
            (await db.StoredFiles.SingleAsync(f => f.Id == big)).Size = FileService.LegacyReadMaxBytes + 1; // ảnh quá lớn lọt qua (bản cũ / sửa tay)
            await db.SaveChangesAsync();
        }

        var cases = new (string Reason, AttachmentOwnerType Type, Guid Owner, Guid File)[]
        {
            ("forbidden", AttachmentOwnerType.Debt, debt, othersFile),
            ("file_invalid", AttachmentOwnerType.Debt, debt, html),
            ("file_invalid", AttachmentOwnerType.DebtPayment, pay, big),
            ("file_missing", AttachmentOwnerType.Debt, debt, lost),
            ("file_missing", AttachmentOwnerType.Debt, debt, Guid.NewGuid()),
            ("debt_deleted", AttachmentOwnerType.Debt, deadDebt, good),
            ("payment_deleted", AttachmentOwnerType.DebtPayment, deadPay, good),
            ("parent_missing", AttachmentOwnerType.DebtPayment, Guid.NewGuid(), good),
            ("forbidden", AttachmentOwnerType.Debt, otherDebt, good),
        };
        foreach (var c in cases)
        {
            var id = Guid.CreateVersion7();
            var res = await PushAsync(uid, ("attachments", Photo(id, c.Type, c.Owner, c.File)));
            Assert.Empty(res.Accepted);
            Assert.Equal(c.Reason, Assert.Single(res.Rejected).Reason);
            await using var db = CreateDb();
            Assert.False(await db.Attachments.IgnoreQueryFilters().AnyAsync(a => a.Id == id));
        }

        // File bị từ chối liên kết vẫn được giữ (ảnh còn chờ người dùng xử lý), file của người khác không bị dọn.
        await using (var db = CreateDb())
        {
            Assert.True(await db.StoredFiles.AnyAsync(f => f.Id == good));
            Assert.True(await db.StoredFiles.AnyAsync(f => f.Id == othersFile));
        }
        Assert.Empty(_files.Deleted);
    }

    /// <summary>Hai máy cùng trả 4 triệu trên khoản 5 triệu, mỗi lần kèm ảnh: lần bị từ chối không để liên kết mồ côi, ảnh không gắn nhầm sang lần được duyệt, file còn giữ.</summary>
    [Fact]
    public async Task DP04_TwoDevicesOverpay_RejectedPaymentLeavesNoOrphanOrMisattachedPhoto()
    {
        Guid uid, acc;
        await using (var setup = CreateDb()) (uid, acc, _) = await SeedUserAsync(setup, "dp04");
        var now = DateTimeOffset.UtcNow;
        var debt = Guid.CreateVersion7();
        Assert.Empty((await PushAsync(uid, ("debts", Debt(debt, 1, acc, now, 5_000_000m)))).Rejected);
        var (payA, payB) = (Guid.CreateVersion7(), Guid.CreateVersion7());
        var (fA, fB) = (await UploadAsync(uid), await UploadAsync(uid));
        var (lA, lB) = (Guid.CreateVersion7(), Guid.CreateVersion7());

        var results = await Task.WhenAll(
            PushAsync(uid, ("debtPayments", Pay(payA, debt, 4_000_000m, acc, now)), ("attachments", Photo(lA, AttachmentOwnerType.DebtPayment, payA, fA))),
            PushAsync(uid, ("debtPayments", Pay(payB, debt, 4_000_000m, acc, now)), ("attachments", Photo(lB, AttachmentOwnerType.DebtPayment, payB, fB))));

        var rejected = results.SelectMany(r => r.Rejected).ToList();
        Assert.Equal(2, results.Sum(r => r.Accepted.Count));
        Assert.Single(rejected, r => r.Reason == "overpayment");
        Assert.Single(rejected, r => r.Reason == "parent_missing");
        var (winner, winnerFile, loserLink, loserFile) = rejected.Any(r => r.Id == payA) ? (payB, fB, lA, fA) : (payA, fA, lB, fB);
        Assert.Equal([winnerFile], (await LiveLinksAsync(AttachmentOwnerType.DebtPayment, winner)).Select(a => a.FileId));
        await using var db = CreateDb();
        Assert.False(await db.Attachments.IgnoreQueryFilters().AnyAsync(a => a.Id == loserLink || a.FileId == loserFile));
        Assert.True(await db.StoredFiles.AnyAsync(f => f.Id == loserFile)); // ảnh còn đó để người dùng gắn lại / huỷ
        Assert.Equal(4_000_000m, await PaidAsync(debt));
    }

    /// <summary>Xoá nợ không đụng ảnh giao dịch trùng GUID (loại khác); file dùng chung không bị dọn; xoá liên kết chưa từng lên server là không-làm-gì.</summary>
    [Fact]
    public async Task DP05_SameGuidOtherOwnerType_SharedFile_And_DeleteBeforeUpload()
    {
        Guid uid, acc;
        await using (var setup = CreateDb()) (uid, acc, _) = await SeedUserAsync(setup, "dp05");
        var now = DateTimeOffset.UtcNow;
        var shared = Guid.CreateVersion7(); // vừa là Id giao dịch, vừa là Id khoản nợ
        var fTx = await UploadAsync(uid);
        var fDebt = await UploadAsync(uid);
        var fBoth = await UploadAsync(uid);
        var res = await PushAsync(uid,
            ("transactions", new { id = shared, type = 2, amount = 50_000m, currencyCode = "VND", accountId = acc, occurredAt = now }),
            ("attachments", Photo(Guid.CreateVersion7(), AttachmentOwnerType.Transaction, shared, fTx)),
            ("attachments", Photo(Guid.CreateVersion7(), AttachmentOwnerType.Transaction, shared, fBoth, 1)),
            ("debts", Debt(shared, 1, null, now)),
            ("attachments", Photo(Guid.CreateVersion7(), AttachmentOwnerType.Debt, shared, fDebt)),
            ("attachments", Photo(Guid.CreateVersion7(), AttachmentOwnerType.Debt, shared, fBoth, 1)));
        Assert.Empty(res.Rejected);

        res = await PushAsync(uid, ("debts", Debt(shared, 1, null, now, deletedAt: now)));
        Assert.Empty(res.Rejected);
        Assert.Empty(await LiveLinksAsync(AttachmentOwnerType.Debt, shared));
        Assert.Equal([fTx, fBoth], (await LiveLinksAsync(AttachmentOwnerType.Transaction, shared)).Select(a => a.FileId));
        await using (var db = CreateDb())
        {
            Assert.False(await db.StoredFiles.AnyAsync(f => f.Id == fDebt)); // chỉ ảnh nợ dùng → dọn
            Assert.True(await db.StoredFiles.AnyAsync(f => f.Id == fBoth)); // giao dịch còn dùng → giữ
            Assert.True(await db.StoredFiles.AnyAsync(f => f.Id == fTx));
        }

        // Gỡ ảnh trước khi kịp upload / đồng bộ liên kết: server chưa có gì → chấp nhận, không tạo dòng nào.
        var debt2 = Guid.CreateVersion7();
        var ghost = Guid.CreateVersion7();
        res = await PushAsync(uid, ("debts", Debt(debt2, 2, null, now)), ("attachments", Photo(ghost, AttachmentOwnerType.Debt, debt2, Guid.NewGuid(), 0, now)));
        Assert.Equal(2, res.Accepted.Count);
        await using (var db = CreateDb())
            Assert.False(await db.Attachments.IgnoreQueryFilters().AnyAsync(a => a.Id == ghost));
    }

    /// <summary>
    /// Nhánh lưu từng bản ghi (lô lỗi SaveChanges vì một ảnh giao dịch trỏ file không tồn tại): ảnh công nợ vẫn được kiểm và gắn đúng,
    /// xoá thanh toán vẫn kéo theo ảnh của nó.
    /// </summary>
    [Fact]
    public async Task DP06_PerRecordRetryPath_ValidatesAndCascadesDebtPhotos()
    {
        Guid uid, acc;
        await using (var setup = CreateDb()) (uid, acc, _) = await SeedUserAsync(setup, "dp06");
        var now = DateTimeOffset.UtcNow;
        var debt = Guid.CreateVersion7();
        var pay = Guid.CreateVersion7();
        var fPay = await UploadAsync(uid);
        Assert.Empty((await PushAsync(uid, ("debts", Debt(debt, 1, acc, now)), ("debtPayments", Pay(pay, debt, 1_000_000m, acc, now)),
            ("attachments", Photo(Guid.CreateVersion7(), AttachmentOwnerType.DebtPayment, pay, fPay)))).Rejected);

        var fDebt = await UploadAsync(uid);
        var debtLink = Guid.CreateVersion7();
        var badTxLink = Guid.CreateVersion7();
        var tx = Guid.CreateVersion7();
        var res = await PushAsync(uid,
            ("transactions", new { id = tx, type = 2, amount = 10_000m, currencyCode = "VND", accountId = acc, occurredAt = now }),
            ("debtPayments", Pay(pay, debt, 1_000_000m, acc, now, now)),
            ("attachments", Photo(debtLink, AttachmentOwnerType.Debt, debt, fDebt)),
            ("attachments", Photo(badTxLink, AttachmentOwnerType.Transaction, tx, Guid.NewGuid()))); // vi phạm FK → lượt 2
        Assert.Equal("invalid", Assert.Single(res.Rejected, r => r.Id == badTxLink).Reason);
        Assert.Contains(debtLink, res.Accepted);
        Assert.Contains(pay, res.Accepted);
        Assert.Empty(await LiveLinksAsync(AttachmentOwnerType.DebtPayment, pay));
        Assert.Equal([fDebt], (await LiveLinksAsync(AttachmentOwnerType.Debt, debt)).Select(a => a.FileId));
    }
}
