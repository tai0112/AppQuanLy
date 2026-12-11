using System.Security.Cryptography;
using LHT.Application.Common;
using LHT.Application.Features.AppUpdates;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>Kho bản phát APK: tạo → tải lên (kiểm tra size/hash/zip) → công bố nguyên tử; lỗi giữ nguyên latest cũ.</summary>
public sealed class AndroidReleaseTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "lht-releases-" + Guid.NewGuid().ToString("N"));
    private AndroidReleaseService Svc(long max = 1024 * 1024) =>
        new(new AppUpdateOptions { Root = _root, MaxApkBytes = max }, NullLogger<AndroidReleaseService>.Instance);

    public void Dispose()
    {
        if (Directory.Exists(_root)) Directory.Delete(_root, recursive: true);
    }

    private static byte[] FakeApk(int size, byte seed = 1)
    {
        var b = new byte[size];
        new Random(seed).NextBytes(b);
        b[0] = (byte)'P'; b[1] = (byte)'K'; b[2] = 3; b[3] = 4;
        return b;
    }

    private static string Sha(byte[] b) => Convert.ToHexStringLower(SHA256.HashData(b));

    private static async Task<AndroidRelease> Ship(AndroidReleaseService s, long vc, byte[] apk, string name = "1.0.8")
    {
        await s.CreateAsync(new(vc, name, apk.Length, Sha(apk), "Sửa lỗi"));
        await s.UploadAsync(vc, new MemoryStream(apk));
        return await s.PublishAsync(vc);
    }

    [Fact]
    public async Task Chua_co_ban_phat_tra_null()
    {
        Assert.Null(await Svc().GetLatestAsync());
        Assert.Empty(await Svc().ListAsync());
    }

    [Fact]
    public async Task Tao_tai_len_cong_bo_thanh_latest()
    {
        var s = Svc();
        var apk = FakeApk(5000);
        await s.CreateAsync(new(2014, "1.0.8", apk.Length, Sha(apk).ToUpperInvariant(), " Sửa lỗi "));
        Assert.Null(await s.GetLatestAsync()); // chưa công bố
        await s.UploadAsync(2014, new MemoryStream(apk));
        Assert.Null(await s.GetLatestAsync()); // tải xong vẫn chưa công bố
        Assert.NotNull(await s.ResolveFileAsync(2014, "LinTin-1.0.8-2014.apk")); // nhưng thử tải được

        await s.PublishAsync(2014);
        var latest = await s.GetLatestAsync();
        Assert.NotNull(latest);
        var dto = s.ToDto(latest!);
        Assert.Equal(2014, dto.VersionCode);
        Assert.Equal("/downloads/android/2014/LinTin-1.0.8-2014.apk", dto.DownloadUrl);
        Assert.Equal(Sha(apk), dto.Sha256);
        Assert.Equal("Sửa lỗi", dto.ReleaseNotes);
        Assert.Equal(apk.Length, dto.SizeBytes);
    }

    [Fact]
    public async Task Sai_hash_hoac_size_hoac_khong_phai_zip_bi_tu_choi_va_khong_de_lai_file()
    {
        var s = Svc();
        var apk = FakeApk(3000);
        await s.CreateAsync(new(20, "1.1", apk.Length, Sha(FakeApk(3000, 9)), null));
        await Assert.ThrowsAsync<AppException>(() => s.UploadAsync(20, new MemoryStream(apk)));

        await s.CreateAsync(new(21, "1.1", apk.Length - 1, Sha(apk), null));
        await Assert.ThrowsAsync<AppException>(() => s.UploadAsync(21, new MemoryStream(apk))); // lớn hơn khai báo

        var notZip = (byte[])apk.Clone();
        notZip[0] = (byte)'X';
        await s.CreateAsync(new(22, "1.1", notZip.Length, Sha(notZip), null));
        await Assert.ThrowsAsync<AppException>(() => s.UploadAsync(22, new MemoryStream(notZip)));

        await Assert.ThrowsAsync<AppException>(() => s.PublishAsync(20)); // chưa có APK
        foreach (var vc in new[] { 20, 21, 22 })
            Assert.Equal(["release.json"], Directory.GetFiles(Path.Combine(_root, "android", vc.ToString())).Select(Path.GetFileName));
        Assert.Null(await s.GetLatestAsync());
    }

    [Fact]
    public async Task Loi_luot_moi_giu_nguyen_latest_cu_va_khong_cong_bo_ban_cu_hon()
    {
        var s = Svc();
        var a = FakeApk(4000, 1);
        await Ship(s, 2014, a);

        // versionCode thấp hơn / bằng → từ chối ngay khi tạo
        var ex = await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(2013, "1.0.7", a.Length, Sha(a), null)));
        Assert.Equal(409, ex.StatusCode);

        // Lượt mới tải lỗi → latest vẫn là 2014
        var b = FakeApk(4000, 2);
        await s.CreateAsync(new(2015, "1.0.9", b.Length, Sha(b), null));
        await Assert.ThrowsAsync<AppException>(() => s.UploadAsync(2015, new MemoryStream(FakeApk(4000, 3))));
        Assert.Equal(2014, (await s.GetLatestAsync())!.VersionCode);

        // Tải đúng rồi công bố → 2015; công bố lại 2014 bị chặn
        await s.UploadAsync(2015, new MemoryStream(b));
        await s.PublishAsync(2015);
        Assert.Equal(2015, (await s.GetLatestAsync())!.VersionCode);
        await Assert.ThrowsAsync<AppException>(() => s.PublishAsync(2014));
        var list = await s.ListAsync();
        Assert.Equal([2015L, 2014L], list.Select(x => x.Release.VersionCode));
        Assert.True(list[0].IsLatest);
    }

    [Fact]
    public async Task Moi_versionCode_bat_bien_nhung_chay_lai_cung_noi_dung_la_hop_le()
    {
        var s = Svc();
        var a = FakeApk(2000);
        await s.CreateAsync(new(30, "2.0", a.Length, Sha(a), null));
        await s.UploadAsync(30, new MemoryStream(a));
        // chạy lại script: cùng hash → trả bản cũ, không lỗi
        var again = await s.CreateAsync(new(30, "2.0", a.Length, Sha(a), null));
        Assert.True(again.Uploaded);
        // APK khác cùng versionCode → xung đột
        var other = FakeApk(2000, 7);
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(30, "2.0", other.Length, Sha(other), null)));
    }

    [Fact]
    public async Task File_tren_dia_bi_hong_thi_latest_tro_ve_null_va_khong_cong_bo()
    {
        var s = Svc();
        var a = FakeApk(2000);
        await Ship(s, 40, a);
        var path = Path.Combine(_root, "android", "40", "LinTin-1.0.8-40.apk");
        await File.WriteAllBytesAsync(path, FakeApk(100));
        Assert.Null(await s.GetLatestAsync()); // không trỏ app tới file thiếu/sai

        var b = FakeApk(2000, 5);
        await s.CreateAsync(new(41, "1.0.9", b.Length, Sha(b), null));
        await s.UploadAsync(41, new MemoryStream(b));
        File.WriteAllBytes(Path.Combine(_root, "android", "41", "LinTin-1.0.9-41.apk"), FakeApk(2000, 6));
        await Assert.ThrowsAsync<AppException>(() => s.PublishAsync(41)); // băm lại trước khi công bố
    }

    [Fact]
    public async Task Kiem_tra_dau_vao_va_ten_file()
    {
        var s = Svc(max: 1000);
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(1, "../x", 10, new string('a', 64), null)));
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(1, "1.0", 10, "abc", null)));
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(1, "1.0", 5000, new string('a', 64), null)));
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(0, "1.0", 10, new string('a', 64), null)));
        Assert.Null(await s.ResolveFileAsync(1, "../../appsettings.json"));
    }

    [Fact]
    public async Task Cong_bo_dong_thoi_chi_mot_ban_thang()
    {
        var s = Svc();
        var a = FakeApk(1500, 1);
        var b = FakeApk(1500, 2);
        foreach (var (vc, apk) in new[] { (50L, a), (51L, b) })
        {
            await s.CreateAsync(new(vc, "3.0", apk.Length, Sha(apk), null));
            await s.UploadAsync(vc, new MemoryStream(apk));
        }
        var results = await Task.WhenAll(
            Task.Run(async () => { try { await s.PublishAsync(51); return true; } catch (AppException) { return false; } }),
            Task.Run(async () => { try { await s.PublishAsync(50); return true; } catch (AppException) { return false; } }));
        Assert.Equal(51, (await s.GetLatestAsync())!.VersionCode);
        Assert.Contains(true, results);
        Assert.Empty(Directory.GetFiles(Path.Combine(_root, "android"), "*.tmp", SearchOption.AllDirectories));
    }

    [Fact]
    public async Task Ban_phat_theo_ABI_chi_cong_bo_khi_du_tep_va_manifest_co_artifact()
    {
        var s = Svc();
        var uni = FakeApk(6000, 1);
        var arm64 = FakeApk(3500, 2);
        var arm32 = FakeApk(3400, 3);
        await s.CreateAsync(new(2016, "1.0.10", uni.Length, Sha(uni), null,
            [new("arm64-v8a", arm64.Length, Sha(arm64)), new("armeabi-v7a", arm32.Length, Sha(arm32))]));
        await s.UploadAsync(2016, new MemoryStream(uni));
        await s.UploadAsync(2016, new MemoryStream(arm64), abi: "arm64-v8a");
        await Assert.ThrowsAsync<AppException>(() => s.PublishAsync(2016)); // thiếu armeabi-v7a
        Assert.Null(await s.GetLatestAsync());

        // Sai hash cho ABI → từ chối, không đánh dấu đã tải
        await Assert.ThrowsAsync<AppException>(() => s.UploadAsync(2016, new MemoryStream(FakeApk(3400, 9)), abi: "armeabi-v7a"));
        await Assert.ThrowsAsync<AppException>(() => s.UploadAsync(2016, new MemoryStream(arm32), abi: "x86")); // ABI không khai báo
        await s.UploadAsync(2016, new MemoryStream(arm32), abi: "armeabi-v7a");
        Assert.NotNull(await s.ResolveFileAsync(2016, "LinTin-1.0.10-2016-arm64-v8a.apk"));

        // Chạy lại script (trước khi công bố) với đúng các tệp → hợp lệ; khác một tệp ABI → phải tăng versionCode
        var again = await s.CreateAsync(new(2016, "1.0.10", uni.Length, Sha(uni), null,
            [new("armeabi-v7a", arm32.Length, Sha(arm32)), new("arm64-v8a", arm64.Length, Sha(arm64))]));
        Assert.True(again.Uploaded);
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(2016, "1.0.10", uni.Length, Sha(uni), null,
            [new("armeabi-v7a", arm32.Length, Sha(arm32)), new("arm64-v8a", arm64.Length, Sha(FakeApk(3500, 7)))])));

        await s.PublishAsync(2016);
        var dto = s.ToDto((await s.GetLatestAsync())!);
        Assert.Equal("/downloads/android/2016/LinTin-1.0.10-2016.apk", dto.DownloadUrl);
        Assert.Equal(2, dto.Artifacts.Count);
        var a64 = dto.Artifacts.Single(a => a.Abi == "arm64-v8a");
        Assert.Equal("/downloads/android/2016/LinTin-1.0.10-2016-arm64-v8a.apk", a64.DownloadUrl);
        Assert.Equal(Sha(arm64), a64.Sha256);
        Assert.Equal(arm64.Length, a64.SizeBytes);

    }

    [Fact]
    public async Task Khai_bao_ABI_sai_hoac_trung_bi_tu_choi()
    {
        var s = Svc();
        var uni = FakeApk(2000);
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(30, "1.2", uni.Length, Sha(uni), null, [new("mips", 10, Sha(uni))])));
        await Assert.ThrowsAsync<AppException>(() =>
            s.CreateAsync(new(30, "1.2", uni.Length, Sha(uni), null, [new("arm64-v8a", 10, Sha(uni)), new("arm64-v8a", 10, Sha(uni))])));
        await Assert.ThrowsAsync<AppException>(() => s.CreateAsync(new(30, "1.2", uni.Length, Sha(uni), null, [new("arm64-v8a", 10, "abc")])));
    }

    [Fact]
    public async Task Tep_ABI_mat_tren_dia_thi_manifest_bo_rieng_ABI_do()
    {
        var s = Svc();
        var uni = FakeApk(2500, 4);
        var arm64 = FakeApk(1500, 5);
        await s.CreateAsync(new(40, "1.3", uni.Length, Sha(uni), null, [new("arm64-v8a", arm64.Length, Sha(arm64))]));
        await s.UploadAsync(40, new MemoryStream(uni));
        await s.UploadAsync(40, new MemoryStream(arm64), abi: "arm64-v8a");
        await s.PublishAsync(40);
        File.Delete(Path.Combine(_root, "android", "40", "LinTin-1.3-40-arm64-v8a.apk"));
        var latest = await s.GetLatestAsync();
        Assert.NotNull(latest); // universal vẫn phát
        Assert.Empty(s.ToDto(latest!).Artifacts);
    }

    [Fact]
    public async Task Ban_cu_khong_co_artifact_van_doc_duoc()
    {
        var s = Svc();
        var apk = FakeApk(2200, 6);
        await Ship(s, 2015, apk, "1.0.9");
        var dto = s.ToDto((await s.GetLatestAsync())!);
        Assert.Empty(dto.Artifacts);
        Assert.Equal(Sha(apk), dto.Sha256);
    }
}
