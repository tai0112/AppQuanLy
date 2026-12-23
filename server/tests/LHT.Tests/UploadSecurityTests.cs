using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// P0.2 — upload ảnh: kiểm tra nội dung thật, trần byte / kích thước / khung, hạn mức bền (SQL Server), giữ chỗ nguyên tử,
/// Id trùng, restart, đổi ngày Việt Nam, ảnh cũ &gt; 5 MiB, báo cáo tệp chưa dùng. Sau mỗi ca kiểm tra số dòng, byte đã tính, giữ chỗ, tệp tạm.
/// </summary>
public sealed class UploadSecurityTests : IAsyncLifetime
{
    private UploadTestKit _kit = new();

    public Task InitializeAsync() => _kit.InitAsync();
    public async Task DisposeAsync() => await _kit.DisposeAsync();

    private async Task<UploadTestKit> FreshKitAsync(Action<UploadOptions> configure)
    {
        await _kit.DisposeAsync();
        _kit = new UploadTestKit(configure);
        await _kit.InitAsync();
        return _kit;
    }

    private async Task<FileDtoOrError> UploadAsync(Guid user, byte[] bytes, string mime = "image/jpeg", Guid? id = null, CancellationToken ct = default)
    {
        await using var s = _kit.Create();
        try
        {
            var dto = await s.Uploads.UploadAsync(user, id ?? Guid.CreateVersion7(), new MemoryStream(bytes), "IMG_0001.jpg", mime, bytes.Length, ct);
            return new FileDtoOrError(dto.Id, dto.Size, dto.MimeType, null);
        }
        catch (AppException e)
        {
            return new FileDtoOrError(null, 0, null, e);
        }
    }

    private sealed record FileDtoOrError(Guid? Id, long Size, string? Mime, AppException? Error);

    private static void AssertNoLeak(UploadTestKit.State s, int files, long stored)
    {
        Assert.Equal(files, s.Files);
        Assert.Equal(stored, s.QuotaStored);
        Assert.Equal(0, s.QuotaReserved);
        Assert.Equal(0, s.ReservedCount);
        Assert.Equal(0, s.Reservations);
        Assert.Equal(0, s.TempFiles);
        Assert.Equal(files, s.DiskFiles);
    }

    [Fact]
    public async Task U01_ValidImages_AllFormats_StoredAsOriginal_WithRealMime()
    {
        var u = await _kit.UserAsync("a");
        var samples = new (byte[] Bytes, string Declared, string Real, int W, int H)[]
        {
            (UploadTestKit.Jpeg(64, 48), "image/jpeg", "image/jpeg", 64, 48),
            (UploadTestKit.Png(30, 20), "image/png", "image/png", 30, 20),
            (UploadTestKit.Webp(40, 40), "image/webp", "image/webp", 40, 40),
            (UploadTestKit.Fixture("gifImage.gif"), "image/gif", "image/gif", 12, 7),                 // GIF động 3 khung
            (UploadTestKit.Gif(5, 4, 4), "image/gif", "image/gif", 4, 4),
            (UploadTestKit.Fixture("grill_chicken.heic"), "image/heic", "image/heic", 0, 0),          // HEIC thật từ iPhone (lưới HEVC)
            (UploadTestKit.Fixture("heicImage.heic"), "image/jpeg", "image/heic", 0, 0),              // app cũ gán image/jpeg cho HEIC
            (UploadTestKit.Fixture("jpgImageWithRightOrientation.jpg"), "image/jpg", "image/jpeg", 0, 0),
            (UploadTestKit.Fixture("webpImage.webp"), "image/webp", "image/webp", 0, 0),
        };
        long total = 0;
        foreach (var (bytes, declared, real, w, h) in samples)
        {
            var r = await UploadAsync(u, bytes, declared);
            Assert.True(r.Error is null, $"{real}: {r.Error?.Code} {r.Error?.Message}");
            Assert.Equal(real, r.Mime);
            Assert.Equal(bytes.Length, r.Size);
            total += bytes.Length;
            await using var s = _kit.Create();
            var row = await s.Db.StoredFiles.AsNoTracking().SingleAsync(f => f.Id == r.Id);
            if (w > 0) Assert.Equal((w, h), (row.Width!.Value, row.Height!.Value));
            Assert.True(row.Width > 0 && row.Height > 0);
            // Lưu nguyên bản (không giải mã lại) → tải về đúng từng byte
            var dl = await s.Files.OpenForDownloadAsync(u, r.Id!.Value, default);
            Assert.Equal(bytes, dl.Bytes);
            Assert.Equal(real, dl.Mime);
        }
        var st = await _kit.StateAsync(u);
        AssertNoLeak(st, samples.Length, total);
        Assert.Equal(samples.Length, st.DayImages);
        Assert.Equal(total, st.DayBytes);
    }

    [Fact]
    public async Task U02_FileBytes_ExactLimit_Accepted_OneOver_413()
    {
        var u = await _kit.UserAsync("b");
        var max = (int)_kit.Options.MaxImageBytes;
        var exact = UploadTestKit.Pad(UploadTestKit.Jpeg(), max); // dữ liệu sau EOI bị bộ giải mã bỏ qua
        var ok = await UploadAsync(u, exact);
        Assert.Null(ok.Error);
        Assert.Equal(max, ok.Size);

        var over = UploadTestKit.Pad(UploadTestKit.Jpeg(), max + 1);
        var r = await UploadAsync(u, over);
        Assert.Equal((ErrorCodes.FileTooLarge, 413), (r.Error!.Code, r.Error.StatusCode));
        // Không tin Content-Length: khai sai (nhỏ hơn) vẫn bị chặn theo byte thực đọc
        await using (var s = _kit.Create())
        {
            var e = await Assert.ThrowsAsync<LimitException>(() => s.Uploads.UploadAsync(u, Guid.CreateVersion7(), new MemoryStream(over), "x.jpg", "image/jpeg", null, default));
            Assert.Equal(413, e.StatusCode);
            Assert.Equal(max, e.Limit);
        }
        AssertNoLeak(await _kit.StateAsync(u), 1, max);
    }

    [Fact]
    public async Task U03_Corrupt_WrongType_TooComplex_Rejected_NoLeak()
    {
        await FreshKitAsync(o => { o.Image.MaxWidth = 1000; o.Image.MaxHeight = 1000; o.Image.MaxPixels = 1_000_000; o.Image.MaxFrames = 10; o.Image.MaxTotalFramePixels = 1_000_000; });
        var u = await _kit.UserAsync("c");
        var jpeg = UploadTestKit.Encode(200, 200, SkiaSharp.SKEncodedImageFormat.Jpeg, 90, noise: true);
        var cases = new (string Name, byte[] Bytes, string Mime, string Code, int Status)[]
        {
            ("jpeg cụt", jpeg[..(jpeg.Length / 2)], "image/jpeg", ErrorCodes.FileInvalid, 422),
            ("chữ ký jpeg + rác", [0xFF, 0xD8, 0xFF, 0xE0, .. new byte[400]], "image/jpeg", ErrorCodes.FileInvalid, 422),
            ("html khai jpeg", "<html><script>alert(1)</script></html>"u8.ToArray(), "image/jpeg", ErrorCodes.UnsupportedMediaType, 415),
            ("svg", "<svg xmlns='http://www.w3.org/2000/svg'/>"u8.ToArray(), "image/svg+xml", ErrorCodes.UnsupportedMediaType, 415),
            ("text/plain", UploadTestKit.Jpeg(), "text/plain", ErrorCodes.UnsupportedMediaType, 415),
            ("bmp", [(byte)'B', (byte)'M', .. new byte[100]], "image/jpeg", ErrorCodes.UnsupportedMediaType, 415),
            ("cạnh quá lớn", UploadTestKit.Png(1001, 2), "image/png", ErrorCodes.ImageTooComplex, 422),
            ("quá nhiều khung", UploadTestKit.Gif(11), "image/gif", ErrorCodes.ImageTooComplex, 422),
            ("tổng điểm ảnh qua khung", UploadTestKit.Gif(5, 500, 500), "image/gif", ErrorCodes.ImageTooComplex, 422),
            ("heic cụt", UploadTestKit.Fixture("grill_chicken.heic")[..20_000], "image/heic", ErrorCodes.FileInvalid, 422),
            ("rỗng", [], "image/jpeg", ErrorCodes.FileInvalid, 422),
        };
        foreach (var c in cases)
        {
            var r = await UploadAsync(u, c.Bytes, c.Mime);
            Assert.True(r.Error is not null, c.Name);
            Assert.Equal((c.Name, c.Code, c.Status), (c.Name, r.Error!.Code, r.Error.StatusCode));
            var st = await _kit.StateAsync(u);
            AssertNoLeak(st, 0, 0);
            Assert.Equal((0, 0L), (st.DayImages, st.DayBytes)); // upload thất bại hoàn cả bộ đếm ngày
        }
        // Lỗi không lộ đường dẫn lưu trữ / vùng tạm
        var any = await UploadAsync(u, jpeg[..100]);
        Assert.DoesNotContain(_kit.Dir, any.Error!.Message + System.Text.Json.JsonSerializer.Serialize(any.Error.Details));
    }

    [Fact]
    public async Task U04_MimeMismatch_StrictMode_415()
    {
        await FreshKitAsync(o => o.RejectMimeMismatch = true);
        var u = await _kit.UserAsync("m");
        var r = await UploadAsync(u, UploadTestKit.Png(), "image/jpeg");
        Assert.Equal((ErrorCodes.UnsupportedMediaType, 415), (r.Error!.Code, r.Error.StatusCode));
        AssertNoLeak(await _kit.StateAsync(u), 0, 0);
    }

    private sealed class SlowStream(byte[] data, CancellationTokenSource cts, int cancelAfter) : Stream
    {
        private int _pos;
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => data.Length;
        public override long Position { get => _pos; set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long o, SeekOrigin s) => throw new NotSupportedException();
        public override void SetLength(long v) => throw new NotSupportedException();
        public override void Write(byte[] b, int o, int c) => throw new NotSupportedException();

        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken ct = default)
        {
            if (_pos >= cancelAfter) cts.Cancel();
            ct.ThrowIfCancellationRequested();
            var n = Math.Min(Math.Min(buffer.Length, 1000), data.Length - _pos);
            data.AsSpan(_pos, n).CopyTo(buffer.Span);
            _pos += n;
            return ValueTask.FromResult(n);
        }
    }

    /// <summary>Bộ kiểm tra bọc: huỷ request ngay sau khi giải mã xong (giữa giữ chỗ và công bố).</summary>
    private sealed class CancelAfterInspect(IImageInspector inner, CancellationTokenSource cts) : IImageInspector
    {
        public ImageInspection Inspect(string path, ImageDecodeOptions limits)
        {
            var r = inner.Inspect(path, limits);
            cts.Cancel();
            return r;
        }
    }

    [Fact]
    public async Task U05_Cancelled_WhileReading_AndAfterReserve_NoLeak()
    {
        var u = await _kit.UserAsync("d");
        var img = UploadTestKit.Encode(120, 120, SkiaSharp.SKEncodedImageFormat.Png, noise: true);

        using (var cts = new CancellationTokenSource())
        await using (var s = _kit.Create())
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
                s.Uploads.UploadAsync(u, Guid.CreateVersion7(), new SlowStream(img, cts, 3000), "a.png", "image/png", null, cts.Token));
        AssertNoLeak(await _kit.StateAsync(u), 0, 0);

        using (var cts = new CancellationTokenSource())
        {
            _kit.Inspector = new CancelAfterInspect(new LHT.Infrastructure.Services.SkiaImageInspector(), cts);
            await using var s = _kit.Create();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
                s.Uploads.UploadAsync(u, Guid.CreateVersion7(), new MemoryStream(img), "a.png", "image/png", img.Length, cts.Token));
        }
        var st = await _kit.StateAsync(u);
        AssertNoLeak(st, 0, 0);
        Assert.Equal(0, st.DayImages);
    }

    [Fact]
    public async Task U06_TwoConcurrentUploads_QuotaFitsOne_ExactlyOneWritten()
    {
        var a = UploadTestKit.Encode(150, 150, SkiaSharp.SKEncodedImageFormat.Png, noise: true);
        var b = UploadTestKit.Encode(151, 150, SkiaSharp.SKEncodedImageFormat.Png, noise: true);
        await FreshKitAsync(o => o.StoredMaxBytes = Math.Max(a.Length, b.Length) + 10);
        var u = await _kit.UserAsync("e");
        for (var round = 0; round < 3; round++)
        {
            if (round > 0)
            {
                // Dọn để lặp lại cuộc đua
                await using var db = _kit.Db();
                await db.StoredFiles.IgnoreQueryFilters().Where(f => f.UserId == u).ExecuteDeleteAsync();
                await db.StorageQuotas.Where(q => q.UserId == u).ExecuteUpdateAsync(x => x.SetProperty(q => q.StoredBytes, 0L));
                foreach (var f in Directory.GetFiles(Path.Combine(_kit.StorageRoot, u.ToString("N")))) File.Delete(f);
            }
            var results = await Task.WhenAll(UploadAsync(u, a, "image/png"), UploadAsync(u, b, "image/png"));
            Assert.Single(results, r => r.Error is null);
            var failed = Assert.Single(results, r => r.Error is not null);
            Assert.Equal((ErrorCodes.StorageQuotaExceeded, 422), (failed.Error!.Code, failed.Error.StatusCode));
            var winner = results.Single(r => r.Error is null);
            AssertNoLeak(await _kit.StateAsync(u), 1, winner.Size);
        }
    }

    [Fact]
    public async Task U07_SameIdConcurrent_SingleWrite()
    {
        var u = await _kit.UserAsync("f");
        var id = Guid.CreateVersion7();
        var img = UploadTestKit.Encode(160, 160, SkiaSharp.SKEncodedImageFormat.Png, noise: true);
        var results = await Task.WhenAll(Enumerable.Range(0, 4).Select(_ => UploadAsync(u, img, "image/png", id)));
        Assert.Contains(results, r => r.Error is null && r.Id == id);
        Assert.All(results, r => Assert.True(r.Error is null ? r.Id == id : r.Error.Code == ErrorCodes.UploadInProgress && r.Error.StatusCode == 429));
        var st = await _kit.StateAsync(u);
        AssertNoLeak(st, 1, img.Length);
        Assert.Equal(1, st.DayImages);
        // Gửi lại sau đó → kết quả cũ
        Assert.Equal(id, (await UploadAsync(u, img, "image/png", id)).Id);
    }

    /// <summary>
    /// Tranh chấp thật của U07 (lặp 20 vòng, có request đến lệch nhịp để rơi đúng vào lúc request kia vừa quyết toán): không bao giờ
    /// chèn trùng dòng tệp (500), mọi request nhận kết quả cũ hoặc 429 UPLOAD_IN_PROGRESS, giữ chỗ được hoàn, tệp tạm bị dọn,
    /// tệp đã công bố không bị xoá / ghi đè.
    /// </summary>
    [Fact]
    public async Task U07b_SameIdConcurrent_Repeated20_NoDuplicate_NoLeak()
    {
        var u = await _kit.UserAsync("f2");
        var img = UploadTestKit.Encode(160, 160, SkiaSharp.SKEncodedImageFormat.Png, noise: true);
        long total = 0;
        for (var round = 1; round <= 20; round++)
        {
            var id = Guid.CreateVersion7();
            var results = await Task.WhenAll(Enumerable.Range(0, 6).Select(async i =>
            {
                if (i >= 3) await Task.Delay(i * 7 + round % 5);
                return await UploadAsync(u, img, "image/png", id);
            }));
            Assert.Contains(results, r => r.Error is null && r.Id == id);
            Assert.All(results, r => Assert.True(r.Error is null ? r.Id == id && r.Size == img.Length
                : r.Error.Code == ErrorCodes.UploadInProgress && r.Error.StatusCode == 429, $"vòng {round}: {r.Error?.Code}"));
            total += img.Length;
            var st = await _kit.StateAsync(u);
            AssertNoLeak(st, round, total);
            Assert.Equal(round, st.DayImages);
            await using var s = _kit.Create();
            Assert.Equal(img, (await s.Files.OpenForDownloadAsync(u, id, default)).Bytes);
        }
    }

    /// <summary>
    /// Tái hiện TẤT ĐỊNH khe hở của U07: request B đã qua bước "Id chưa có" rồi mới giữ chỗ, đúng lúc request A vừa quyết toán xong.
    /// Mã cũ: giữ chỗ thành công → B ghi đè tệp của A, chèn trùng dòng tệp (500) rồi xoá mất tệp đã công bố.
    /// </summary>
    [Fact]
    public async Task U07c_ReserveAfterPublish_IsRejected_SettleConflict_KeepsPublishedFile()
    {
        var u = await _kit.UserAsync("f3");
        var img = UploadTestKit.Png(40, 40);
        var id = Guid.CreateVersion7();
        Assert.Null((await UploadAsync(u, img, "image/png", id)).Error);
        await using (var s = _kit.Create())
            Assert.Equal(StorageQuotaService.ReserveResult.AlreadyPublished, await s.Quota.ReserveAsync(u, id, img.Length, default));
        var st = await _kit.StateAsync(u);
        AssertNoLeak(st, 1, img.Length);
        Assert.Equal(1, st.DayImages);

        // Lưới an toàn ở bước quyết toán: dòng tệp xuất hiện trong lúc đang giữ chỗ → không chèn trùng, giữ chỗ được hoàn, tệp đã công bố còn nguyên
        var id2 = Guid.CreateVersion7();
        StoredFile published;
        await using (var s = _kit.Create())
        {
            Assert.Equal(StorageQuotaService.ReserveResult.Reserved, await s.Quota.ReserveAsync(u, id2, img.Length, default));
            var path = await s.Storage.SaveAsync(u, id2, ".png", new MemoryStream(img));
            published = new StoredFile { Id = id2, UserId = u, Path = path, MimeType = "image/png", Size = img.Length, CreatedAt = _kit.Clock.GetUtcNow() };
            s.Db.StoredFiles.Add(published);
            await s.Db.SaveChangesAsync();
            s.Db.ChangeTracker.Clear();
            var dup = new StoredFile { Id = id2, UserId = u, Path = path, MimeType = "image/png", Size = img.Length, CreatedAt = _kit.Clock.GetUtcNow() };
            Assert.False(await s.Quota.SettleAsync(u, dup, default));
            Assert.True(await s.Quota.IsPathPublishedAsync(path, default));
            Assert.True(await s.Quota.ReleaseAsync(id2));
        }
        st = await _kit.StateAsync(u);
        Assert.Equal((2, 0L, 0, 0), (st.Files, st.QuotaReserved, st.ReservedCount, st.Reservations));
        Assert.Equal(2, st.DiskFiles);
    }

    [Fact]
    public async Task U08_SameIdResend_ReturnsOld_EvenWhenQuotaFull_AfterRestart_NeverReplacesContent()
    {
        var original = UploadTestKit.Jpeg(80, 60);
        await FreshKitAsync(o => { o.StoredMaxBytes = original.Length; o.DailyMaxImages = 1; });
        var u = await _kit.UserAsync("g");
        var other = await _kit.UserAsync("h");
        var id = Guid.CreateVersion7();
        var first = await UploadAsync(u, original, id: id);
        Assert.Null(first.Error);

        // "Restart": dịch vụ / DbContext mới; quota đã đầy cả lưu trữ lẫn ngày → gửi lại cùng Id vẫn nhận kết quả cũ
        var different = UploadTestKit.Png(10, 10);
        var again = await UploadAsync(u, different, "image/png", id);
        Assert.Null(again.Error);
        Assert.Equal((id, (long)original.Length, "image/jpeg"), (again.Id!.Value, again.Size, again.Mime));
        // Ảnh mới (Id khác) thì bị chặn
        Assert.Equal(ErrorCodes.StorageQuotaExceeded, (await UploadAsync(u, UploadTestKit.Jpeg(2, 2))).Error!.Code);
        // Người khác dùng lại Id → 403, không lộ / không đổi tệp
        Assert.Equal(403, (await UploadAsync(other, different, "image/png", id)).Error!.StatusCode);

        await using (var s = _kit.Create())
            Assert.Equal(original, (await s.Files.OpenForDownloadAsync(u, id, default)).Bytes);
        var st = await _kit.StateAsync(u);
        AssertNoLeak(st, 1, original.Length);
        Assert.Equal(1, st.DayImages);
        AssertNoLeak(await _kit.StateAsync(other), 0, 0);
    }

    [Fact]
    public async Task U09_VietnamDayRollover_DailyImages_And_DailyBytes()
    {
        var img = UploadTestKit.Jpeg(32, 32);
        await FreshKitAsync(o => { o.DailyMaxImages = 2; o.DailyMaxBytes = img.Length * 3L; });
        var u = await _kit.UserAsync("i");
        // 23:59:00 giờ VN ngày 23/12
        _kit.Clock.Now = new DateTimeOffset(2026, 12, 23, 23, 59, 0, TimeSpan.FromHours(7));
        Assert.Null((await UploadAsync(u, img)).Error);
        Assert.Null((await UploadAsync(u, img)).Error);
        var r = await UploadAsync(u, img);
        Assert.Equal((ErrorCodes.DailyQuotaExceeded, 429), (r.Error!.Code, r.Error.StatusCode));
        Assert.Equal(60, ((LimitException)r.Error).RetryAfterSeconds); // tới 00:00 giờ VN
        Assert.Equal(2, (await _kit.StateAsync(u)).DayImages);

        // 23:59:59 vẫn ngày cũ
        _kit.Clock.Now = new DateTimeOffset(2026, 12, 23, 23, 59, 59, TimeSpan.FromHours(7));
        Assert.Equal(1, ((LimitException)(await UploadAsync(u, img)).Error!).RetryAfterSeconds);
        // 00:00 giờ VN (= 17:00 UTC) → ngày mới
        _kit.Clock.Now = new DateTimeOffset(2026, 12, 24, 0, 0, 0, TimeSpan.FromHours(7));
        Assert.Null((await UploadAsync(u, img)).Error);
        var st = await _kit.StateAsync(u);
        Assert.Equal((1, (long)img.Length), (st.DayImages, st.DayBytes));
        AssertNoLeak(st, 3, img.Length * 3L);

        // Hạn mức byte ngày: còn 2 suất ảnh nhưng hết byte
        var big = UploadTestKit.Pad(img, img.Length * 2 + 1);
        var rb = await UploadAsync(u, big);
        Assert.Equal(ErrorCodes.DailyQuotaExceeded, rb.Error!.Code);
        Assert.Equal(img.Length * 3L, ((LimitException)rb.Error).Limit);
    }

    [Fact]
    public async Task U10_DeleteDoesNotRefundDaily_RefundStoredOnlyAfterBytesReclaimed_BackfillIdempotent_Reconcile()
    {
        var u = await _kit.UserAsync("j");
        var a = await UploadAsync(u, UploadTestKit.Jpeg(20, 20));
        var b = await UploadAsync(u, UploadTestKit.Png(20, 20), "image/png");
        var before = await _kit.StateAsync(u);
        Assert.Equal(2, before.DayImages);

        // Xoá ảnh qua luồng đồng bộ thật (CleanOrphanFiles): dòng tệp xoá mềm, byte trên đĩa bị xoá → hoàn dung lượng, KHÔNG hoàn bộ đếm ngày
        await using (var s = _kit.Create())
        {
            var sync = new LHT.Application.Features.Sync.SyncService(s.Db, _kit.Clock, new NoopRealtime(), s.Storage);
            var m = typeof(LHT.Application.Features.Sync.SyncService).GetMethod("CleanOrphanFilesAsync", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!;
            await (Task)m.Invoke(sync, [u, new[] { a.Id!.Value }, CancellationToken.None])!;
        }
        var after = await _kit.StateAsync(u);
        Assert.Equal((1, b.Size, 2, 1), (after.Files, after.QuotaStored, after.DayImages, after.DiskFiles));

        // Backfill chạy lại an toàn: gán lại từ bảng tệp, không cộng dồn
        await using (var s = _kit.Create())
        {
            await s.Maintenance.BackfillAsync(default);
            await s.Maintenance.BackfillAsync(default);
            Assert.Equal(b.Size, (await s.Quota.GetAsync(u, default))!.StoredBytes);
            Assert.Empty((await s.Maintenance.ReconcileAsync(100, default)).Mismatches);
            // Số dư lệch (sự cố) → đối soát báo, backfill sửa
            await s.Db.StorageQuotas.Where(q => q.UserId == u).ExecuteUpdateAsync(x => x.SetProperty(q => q.StoredBytes, 999L));
            var rep = await s.Maintenance.ReconcileAsync(100, default);
            var mm = Assert.Single(rep.Mismatches);
            Assert.Equal((999L, b.Size), (mm.QuotaStoredBytes, mm.FileTableBytes));
            await s.Maintenance.BackfillAsync(default);
            Assert.Empty((await s.Maintenance.ReconcileAsync(100, default)).Mismatches);
            // Tệp trên đĩa không có dòng → báo cáo (không xoá)
            var orphan = Path.Combine(_kit.StorageRoot, u.ToString("N"), "orphan.jpg");
            await File.WriteAllBytesAsync(orphan, [1, 2, 3]);
            var rep2 = await s.Maintenance.ReconcileAsync(100, default);
            Assert.Contains($"{u:N}/orphan.jpg", rep2.DiskFilesWithoutRow);
            Assert.True(File.Exists(orphan));
            File.Delete(orphan);
        }
        AssertNoLeak(await _kit.StateAsync(u), 1, b.Size);
    }

    [Fact]
    public async Task U11_StaleReservation_ReleasedByHousekeeping_AfterCrash()
    {
        var u = await _kit.UserAsync("k");
        await using (var s = _kit.Create())
            Assert.Equal(StorageQuotaService.ReserveResult.Reserved, await s.Quota.ReserveAsync(u, Guid.CreateVersion7(), 1234, default)); // "tiến trình chết" ngay sau giữ chỗ
        var crashed = await _kit.StateAsync(u);
        Assert.Equal((1234L, 1, 1, 1), (crashed.QuotaReserved, crashed.ReservedCount, crashed.Reservations, crashed.DayImages));

        await using (var s = _kit.Create())
            Assert.Equal(0, (await s.Maintenance.RunHousekeepingAsync(default)).ReleasedReservations); // chưa quá hạn
        _kit.Clock.Now = _kit.Clock.Now.AddMinutes(_kit.Options.ReservationStaleMinutes + 1);
        await using (var s = _kit.Create())
        {
            Assert.Equal(1, (await s.Maintenance.RunHousekeepingAsync(default)).ReleasedReservations);
            Assert.False(await s.Quota.ReleaseAsync(Guid.NewGuid())); // hoàn lặp / không tồn tại → không trừ gì
        }
        var st = await _kit.StateAsync(u);
        AssertNoLeak(st, 0, 0);
        Assert.Equal(0, st.DayImages);
    }

    [Fact]
    public async Task U12_OldImageOver5MiB_StillReadable_And_OverQuotaAccount_CanStillRead()
    {
        await FreshKitAsync(o => o.MaxImageBytes = 5 * UploadOptions.MiB);
        var u = await _kit.UserAsync("l");
        var legacy = UploadTestKit.Pad(UploadTestKit.Jpeg(100, 100), (int)(6 * UploadOptions.MiB)); // > trần ghi 5 MiB, < trần đọc 15 MiB
        Guid id;
        await using (var s = _kit.Create()) id = await LegacyFiles.SeedAsync(s.Db, s.Storage, u, legacy);
        await using (var s = _kit.Create())
        {
            // Tài khoản đã vượt trần (số dư lấy từ tệp cũ) vẫn đọc được
            await s.Db.StorageQuotas.ToListAsync();
            await s.Quota.RecalculateAsync(u, default);
            await s.Db.StorageQuotas.Where(q => q.UserId == u).ExecuteUpdateAsync(x => x.SetProperty(q => q.StoredBytes, _kit.Options.StoredMaxBytes + 1));
            Assert.Equal(legacy, (await s.Files.OpenForDownloadAsync(u, id, default)).Bytes);
            // Gửi lại đúng Id của ảnh cũ lớn → kết quả cũ (không đọc lại, không chặn 413)
            var again = await s.Uploads.UploadAsync(u, id, new MemoryStream(legacy), "a.jpg", "image/jpeg", legacy.Length, default);
            Assert.Equal(legacy.Length, again.Size);
        }
        var r = await UploadAsync(u, UploadTestKit.Jpeg(4, 4));
        Assert.Equal((ErrorCodes.StorageQuotaExceeded, 422), (r.Error!.Code, r.Error.StatusCode));
        var st = await _kit.StateAsync(u);
        Assert.Equal((1, 0L, 0), (st.Files, st.QuotaReserved, st.TempFiles));
    }

    [Fact]
    public async Task U13_TempSpaceUnknownOrLow_Pauses_Writes503_ReadsKeepWorking()
    {
        var u = await _kit.UserAsync("n");
        var ok = await UploadAsync(u, UploadTestKit.Jpeg());
        _kit.FreeSpace = null; // không đo được
        var r = await UploadAsync(u, UploadTestKit.Jpeg(9, 9));
        Assert.Equal((ErrorCodes.StorageUnavailable, 503), (r.Error!.Code, r.Error.StatusCode));
        Assert.NotNull(((LimitException)r.Error).RetryAfterSeconds);
        _kit.FreeSpace = 0; // gần đầy
        Assert.Equal(503, (await UploadAsync(u, UploadTestKit.Jpeg(9, 9))).Error!.StatusCode);
        await using (var s = _kit.Create()) Assert.NotEmpty((await s.Files.OpenForDownloadAsync(u, ok.Id!.Value, default)).Bytes);
        // Gửi lại Id đã có vẫn trả kết quả cũ khi đang tạm dừng ghi
        Assert.Null((await UploadAsync(u, UploadTestKit.Jpeg(), id: ok.Id)).Error);
        AssertNoLeak(await _kit.StateAsync(u), 1, ok.Size);
    }

    private sealed class BlockingInspector(IImageInspector inner, ManualResetEventSlim gate, TimeSpan? sleep = null) : IImageInspector
    {
        public int Calls;
        public ImageInspection Inspect(string path, ImageDecodeOptions limits)
        {
            Interlocked.Increment(ref Calls);
            if (sleep is { } d) Thread.Sleep(d);
            gate.Wait(TimeSpan.FromSeconds(30));
            return inner.Inspect(path, limits);
        }
    }

    [Fact]
    public async Task U14_ProcessDecodeBudget_Busy503_And_DecodeTimeout422_SlotReturnedWhenDecoderFinishes()
    {
        await FreshKitAsync(o => { o.Image.MaxConcurrentDecodes = 1; o.Image.DecodeQueueWaitSeconds = 0; o.Image.DecodeTimeoutSeconds = 1; });
        var u = await _kit.UserAsync("o");
        using var gate = new ManualResetEventSlim(false);
        _kit.Inspector = new BlockingInspector(new LHT.Infrastructure.Services.SkiaImageInspector(), gate);

        var first = UploadAsync(u, UploadTestKit.Jpeg(10, 10));
        while (_kit.Budget.InUse == 0) await Task.Delay(10);
        var second = await UploadAsync(u, UploadTestKit.Jpeg(11, 11));
        Assert.Equal((ErrorCodes.Busy, 503), (second.Error!.Code, second.Error.StatusCode));

        var timedOut = await first; // bộ giải mã chưa xong sau 1 giây → 422, giữ chỗ được hoàn
        Assert.Equal((ErrorCodes.ImageTooComplex, 422), (timedOut.Error!.Code, timedOut.Error.StatusCode));
        Assert.Equal(1, _kit.Budget.InUse); // suất vẫn bị chiếm tới khi bộ giải mã thật sự xong
        gate.Set();
        while (_kit.Budget.InUse != 0) await Task.Delay(10);
        AssertNoLeak(await _kit.StateAsync(u), 0, 0);

        _kit.Inspector = new LHT.Infrastructure.Services.SkiaImageInspector();
        Assert.Null((await UploadAsync(u, UploadTestKit.Jpeg(12, 12))).Error);
    }

    [Fact]
    public async Task U15_UnusedFilesReport_OnlyOldUnreferenced_MultiReferencedAndPendingKept_DryRun()
    {
        var u = await _kit.UserAsync("p");
        var old = _kit.Clock.Now.AddHours(-49);
        Guid Seed(AppDbContext db, DateTimeOffset at)
        {
            var id = Guid.CreateVersion7();
            db.StoredFiles.Add(new StoredFile { Id = id, UserId = u, Path = $"{u:N}/{id:N}.jpg", MimeType = "image/jpeg", Size = 10, CreatedAt = at });
            return id;
        }
        Guid multi, softRefOnly, unused, fresh, pending, avatar, chat, rental, jarCover;
        await using (var db = _kit.Db())
        {
            multi = Seed(db, old); softRefOnly = Seed(db, old); unused = Seed(db, old); fresh = Seed(db, _kit.Clock.Now.AddHours(-47));
            pending = Seed(db, old); avatar = Seed(db, old); chat = Seed(db, old); rental = Seed(db, old); jarCover = Seed(db, old);
            var post = new Post { Id = Guid.CreateVersion7(), AuthorId = u, Visibility = PostVisibility.Friends };
            db.Set<Post>().Add(post);
            db.Attachments.Add(new Attachment { Id = Guid.CreateVersion7(), UserId = u, OwnerType = AttachmentOwnerType.Post, OwnerId = post.Id, FileId = multi });
            db.Attachments.Add(new Attachment { Id = Guid.CreateVersion7(), UserId = u, OwnerType = AttachmentOwnerType.Transaction, OwnerId = Guid.NewGuid(), FileId = multi });
            db.Attachments.Add(new Attachment { Id = Guid.CreateVersion7(), UserId = u, OwnerType = AttachmentOwnerType.Debt, OwnerId = Guid.NewGuid(), FileId = softRefOnly, DeletedAt = old });
            db.UploadReservations.Add(new UploadReservation { Id = pending, UserId = u, ReservedSize = 1, DayKey = 1, ExpiresAt = _kit.Clock.Now.AddMinutes(5) });
            await db.SaveChangesAsync();
            await db.Users.Where(x => x.Id == u).ExecuteUpdateAsync(x => x.SetProperty(z => z.AvatarFileId, avatar));
            var conv = new Conversation { Id = Guid.CreateVersion7() };
            db.Set<Conversation>().Add(conv);
            db.Set<Message>().Add(new Message { Id = Guid.CreateVersion7(), ConversationId = conv.Id, SenderId = u, Type = MessageType.Image, Content = chat.ToString().ToUpperInvariant(), RecalledAt = old });
            var prop = new RentalProperty { Id = Guid.CreateVersion7(), UserId = u, Name = "Nhà" };
            db.Set<RentalProperty>().Add(prop);
            db.Set<SavingsJar>().Add(new SavingsJar { Id = Guid.CreateVersion7(), UserId = u, Name = "Hũ", CoverFileId = jarCover, CurrencyCode = "VND" });
            await db.SaveChangesAsync();
            db.Set<RentalBill>().Add(new RentalBill { Id = Guid.CreateVersion7(), UserId = u, FileId = rental });
            try { await db.SaveChangesAsync(); } catch (DbUpdateException) { db.ChangeTracker.Clear(); rental = Guid.Empty; }
        }
        await using var s = _kit.Create();
        var rep = await s.Maintenance.UnusedFilesReportAsync(100, default);
        Assert.True(rep.DryRun);
        var ids = rep.Items.Select(i => i.FileId).ToHashSet();
        Assert.Contains(unused, ids);
        foreach (var keep in new[] { multi, softRefOnly, fresh, pending, avatar, chat, jarCover }) Assert.DoesNotContain(keep, ids);
        if (rental != Guid.Empty) Assert.DoesNotContain(rental, ids);
        // Chỉ báo cáo: không xoá dòng nào
        Assert.Equal(9, await s.Db.StoredFiles.CountAsync(f => f.UserId == u));
    }
}
