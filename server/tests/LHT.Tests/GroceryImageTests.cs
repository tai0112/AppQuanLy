using System.Buffers.Binary;
using System.Text;
using LHT.Application.Common;
using LHT.Application.Features.Grocery;
using LHT.Domain.Entities;
using LHT.Infrastructure.Grocery;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SkiaSharp;
using Xunit;
using static LHT.Application.Features.Grocery.GroceryConst;
using S = LHT.Application.Features.Grocery.GroceryImages.Status;

namespace LHT.Tests;

/// <summary>Bộ tải ảnh giả: URL → byte (hoặc lỗi). Đếm lượt gọi.</summary>
internal sealed class ImageFetcher(Func<Uri, ImageFetchResult?> route) : IGroceryFetcher
{
    public readonly List<string> Calls = [];
    public Task<FetchResult> FetchAsync(Uri url, string? etag, string? lastModified, CancellationToken ct) => Task.FromResult(FetchResult.Error(FetchStatus.NotFound, Err.NotFound, 404));

    public Task<ImageFetchResult> FetchImageAsync(Uri url, int maxBytes, CancellationToken ct)
    {
        Calls.Add(url.ToString());
        return Task.FromResult(route(url) ?? ImageFetchResult.Error(FetchStatus.NotFound, Err.NotFound));
    }
}

/// <summary>
/// Đi chợ V3.4 — ảnh sản phẩm: bộ xử lý (định dạng thật, chống bom giải nén, WebP 192 px), quy tắc URL / trường ảnh, chỉ gán ảnh cho đúng
/// mặt hàng (trang 1 mặt hàng; danh sách theo từng mục), tắt theo nguồn, lượt ảnh sau bước giá (lỗi ảnh không làm lỗi giá), duyệt / ẩn / thu hồi,
/// API trả imageUrl chỉ khi đã duyệt + nguồn bật hiện ảnh + hiện giá. Ảnh là fixture tạo trong bộ nhớ (miền *.lintin.test).
/// </summary>
public sealed class GroceryImageTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_GroceryImg_{Guid.NewGuid():N}";
    private readonly ManualClock _clock = new(new DateTimeOffset(2026, 12, 14, 3, 0, 0, TimeSpan.Zero));
    private readonly Guid _admin = Guid.CreateVersion7();
    private const string CdnHost = "cdn.cho-img.lintin.test";

    private sealed class Mon(GroceryOptions o) : IOptionsMonitor<GroceryOptions>
    {
        public GroceryOptions CurrentValue => o;
        public GroceryOptions Get(string? name) => o;
        public IDisposable? OnChange(Action<GroceryOptions, string?> listener) => null;
    }

    private readonly GroceryOptions _options = new() { ShowTestData = true, MaxChangePercent = 50 };

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName), sql => sql.EnableRetryOnFailure()).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
        await new GrocerySeeder(db).SeedAsync(default);
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    // ───────────── Ảnh fixture ─────────────

    private static byte[] Png(int w, int h, SKColor color)
    {
        using var bmp = new SKBitmap(w, h);
        using (var c = new SKCanvas(bmp))
        {
            c.Clear(SKColors.White);
            using var p = new SKPaint { Color = color, IsAntialias = true };
            c.DrawCircle(w / 2f, h / 2f, Math.Min(w, h) / 3f, p);
            // nhiễu nhẹ để ảnh không nén quá dễ (gần ảnh thật)
            var rnd = new Random(w * 31 + h);
            for (var i = 0; i < 400; i++) c.DrawPoint(rnd.Next(w), rnd.Next(h), new SKColor((byte)rnd.Next(256), (byte)rnd.Next(256), (byte)rnd.Next(256)));
        }
        using var img = SKImage.FromBitmap(bmp);
        return img.Encode(SKEncodedImageFormat.Png, 90).ToArray();
    }

    /// <summary>PNG chỉ có phần đầu khai 20.000 × 20.000 điểm ảnh (bom giải nén) — phải bị từ chối TRƯỚC khi giải mã.</summary>
    private static byte[] PngBomb()
    {
        var ms = new MemoryStream();
        ms.Write([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
        var ihdr = new byte[13];
        BinaryPrimitives.WriteUInt32BigEndian(ihdr, 20000);
        BinaryPrimitives.WriteUInt32BigEndian(ihdr.AsSpan(4), 20000);
        ihdr[8] = 8; ihdr[9] = 6;
        Chunk(ms, "IHDR", ihdr);
        Chunk(ms, "IDAT", [0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]);
        Chunk(ms, "IEND", []);
        return ms.ToArray();

        static void Chunk(Stream s, string type, byte[] data)
        {
            var len = new byte[4];
            BinaryPrimitives.WriteUInt32BigEndian(len, (uint)data.Length);
            s.Write(len);
            var td = Encoding.ASCII.GetBytes(type).Concat(data).ToArray();
            s.Write(td);
            var crc = new byte[4];
            BinaryPrimitives.WriteUInt32BigEndian(crc, Crc32(td));
            s.Write(crc);
        }

        static uint Crc32(byte[] b)
        {
            var c = 0xFFFFFFFFu;
            foreach (var x in b)
            {
                c ^= x;
                for (var k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            }
            return c ^ 0xFFFFFFFFu;
        }
    }

    // ───────────── Bộ xử lý + quy tắc ─────────────

    [Fact]
    public void IM01_Processor_WebP192_DungDinhDangThat_ChongBom()
    {
        var p = new SkiaImageProcessor();
        var (t, e) = p.Process(Png(1200, 900, SKColors.OrangeRed));
        Assert.Null(e);
        Assert.NotNull(t);
        Assert.Equal("webp", GroceryImages.Sniff(t!.Bytes));
        Assert.Equal(192, Math.Max(t.Width, t.Height));
        Assert.Equal(144, Math.Min(t.Width, t.Height)); // giữ tỉ lệ 4:3
        Assert.InRange(t.Bytes.Length, 200, GroceryImages.TargetMaxBytes);
        Assert.Equal(64, t.Hash.Length);
        // Ảnh nhỏ hơn khung: không phóng to
        var (small, _) = p.Process(Png(120, 80, SKColors.SeaGreen));
        Assert.Equal((120, 80), (small!.Width, small.Height));

        Assert.Equal(GroceryImages.Err.NotImage, p.Process(Encoding.UTF8.GetBytes("<svg xmlns='http://www.w3.org/2000/svg'><script>x</script></svg>")).Error);
        Assert.Equal(GroceryImages.Err.NotImage, p.Process(Encoding.UTF8.GetBytes("<!doctype html><html>không phải ảnh</html>")).Error);
        Assert.Equal(GroceryImages.Err.TooManyPixels, p.Process(PngBomb()).Error);
        var truncated = Png(400, 400, SKColors.Blue)[..40]; // đầu PNG thật, thân cụt
        Assert.NotNull(p.Process(truncated).Error);
    }

    [Fact]
    public void IM02_UrlAnh_VaQuyTacTruong()
    {
        var page = new Uri("https://cho.lintin.test/sp/trung-ga-10");
        Assert.Equal("https://cho.lintin.test/img/a.jpg", GroceryImages.NormalizeUrl("/img/a.jpg", page));
        Assert.Equal("https://cdn.lintin.test/x.webp", GroceryImages.NormalizeUrl("//cdn.lintin.test/x.webp", page));
        Assert.Equal("https://cdn.lintin.test/a.jpg", GroceryImages.NormalizeUrl("https://cdn.lintin.test/a.jpg 1x, https://cdn.lintin.test/b.jpg 2x", page));
        Assert.Null(GroceryImages.NormalizeUrl("http://cdn.lintin.test/a.jpg", page)); // chỉ https
        Assert.Null(GroceryImages.NormalizeUrl("data:image/png;base64,AAAA", page));
        Assert.Null(GroceryImages.NormalizeUrl("javascript:alert(1)", page));
        Assert.Null(GroceryImages.NormalizeUrl("https://user:pw@cdn.lintin.test/a.jpg", page));
        Assert.Null(GroceryImages.NormalizeUrl("https://cdn.lintin.test:8443/a.jpg", page));

        var css = new AngleSharpSelectorChecker();
        Assert.Null(GroceryImages.FieldError("jsonld", css));
        Assert.Null(GroceryImages.FieldError("meta:og:image", css));
        Assert.Null(GroceryImages.FieldError("css:.gallery img@src", css));
        Assert.Null(GroceryImages.FieldError("json:props.pageProps.product.images[0].url", css));
        Assert.NotNull(GroceryImages.FieldError("css:.gallery[[[", css));
        Assert.NotNull(GroceryImages.FieldError("json:a..b", css));
        Assert.NotNull(GroceryImages.FieldError("xpath://img", css));
        // Kiểm trong bộ kiểm cấu hình chung (mọi schema)
        var cfg = GroceryTemplates.Base("cho.lintin.test");
        cfg.Images = new ImagesDoc { Field = "xpath://img" };
        Assert.Contains("images.field", SourceConfigValidator.Validate(GroceryV3.GenericAdapter, cfg, ["cho.lintin.test"], css).Keys);
    }

    private static string Detail(string sku, string name, string img, int price = 39000) =>
        "<!doctype html><html><head><meta property=\"og:image\" content=\"" + img + "\"><script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Product\",\"name\":\""
        + name + "\",\"sku\":\"" + sku + "\",\"image\":[\"" + img + "\"],\"offers\":{\"@type\":\"Offer\",\"price\":\"" + price + "\",\"priceCurrency\":\"VND\",\"availability\":\"https://schema.org/InStock\"}}</script>"
        + "</head><body><h1>" + name + "</h1></body></html>";

    [Fact]
    public void IM03_DocAnh_ChiGanDungMatHang()
    {
        var page = new Uri("https://cho.lintin.test/sp/trung-10");
        var adapter = GroceryRegistration.Adapters.Single(a => a.AdapterKey == GroceryV3.GenericAdapter);
        var cfg = GroceryTemplates.Base("cho.lintin.test");
        cfg.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.Detail, Type = GroceryV3.ExtractType.JsonLd };
        // JSON-LD: image thuộc chính Product → gán cho mặt hàng đó
        var one = adapter.Parse(Detail("T10", "Trứng gà hộp 10 quả", "/img/t10.jpg"), page, cfg);
        Assert.Equal("https://cho.lintin.test/img/t10.jpg", Assert.Single(one.Listings).ImageUrl);

        // Trang danh sách nhiều mặt hàng: quy tắc CẤP TRANG (og:image) KHÔNG được gán cho mặt hàng nào; trường "image" theo từng mục thì được
        var list = "<!doctype html><html><head><meta property=\"og:image\" content=\"https://cdn.lintin.test/banner.jpg\"></head><body>"
            + "<div class=\"c\" data-sku=\"A1\"><h3>Trứng gà hộp 10 quả</h3><b>39.000đ</b><img src=\"/img/a1.jpg\"></div>"
            + "<div class=\"c\" data-sku=\"A2\"><h3>Trứng gà hộp 10 quả</h3><b>41.000đ</b></div></body></html>"; // cùng tên, khác SKU, A2 không có ảnh
        var lc = GroceryTemplates.Base("cho.lintin.test");
        lc.Images = new ImagesDoc { Field = "meta:og:image" };
        lc.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.List, Type = GroceryV3.ExtractType.Css, Item = ".c",
            Fields = new() { ["sku"] = "@data-sku", ["name"] = "h3", ["price"] = "b", ["image"] = "img@src" } };
        var many = adapter.Parse(list, new Uri("https://cho.lintin.test/danh-muc/trung"), lc);
        Assert.Equal(2, many.Listings.Count);
        Assert.Equal("https://cho.lintin.test/img/a1.jpg", many.Listings.Single(l => l.Sku == "A1").ImageUrl);
        Assert.Null(many.Listings.Single(l => l.Sku == "A2").ImageUrl); // không mượn ảnh của A1 dù trùng tên

        // Trang chi tiết đọc bằng CSS (không có ảnh theo mục) + quy tắc cấp trang → gán (đúng 1 mặt hàng)
        var dc = GroceryTemplates.Base("cho.lintin.test");
        dc.Images = new ImagesDoc { Field = "css:.gallery img@data-src" };
        dc.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.Detail, Type = GroceryV3.ExtractType.Css, Fields = new() { ["sku"] = "#pd@data-sku", ["name"] = "h1", ["price"] = ".pr" } };
        var html = "<!doctype html><html><body><section id=\"pd\" data-sku=\"S9\"><h1>Sữa tươi 1L</h1><span class=\"pr\">32.000đ</span>"
            + "<div class=\"gallery\"><img data-src=\"https://cdn.lintin.test/s9.png\"></div></section></body></html>";
        Assert.Equal("https://cdn.lintin.test/s9.png", Assert.Single(adapter.Parse(html, new Uri("https://cho.lintin.test/sp/s9"), dc).Listings).ImageUrl);
        // URL ảnh http (không an toàn) → bỏ, không làm lỗi trang
        var bad = adapter.Parse(Detail("T11", "Trứng gà hộp 6", "http://cdn.lintin.test/t11.jpg"), page, cfg);
        Assert.Null(Assert.Single(bad.Listings).ImageUrl);
        Assert.True(Assert.Single(bad.Listings).HasPrice);
    }

    // ───────────── Tích hợp SQL ─────────────

    private sealed record Svc(AppDbContext Db, GroceryJobQueue Queue, GroceryImageService Images, GroceryJobExecutor Exec, GroceryHostPolicyService Hosts) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make(IGroceryFetcher f)
    {
        var db = CreateDb();
        var mon = new Mon(_options);
        var queue = new GroceryJobQueue(db, _clock);
        var ingest = new GroceryIngestService(db, _clock) { MaxChangePercent = 50 };
        var runner = new GroceryRunner(f, GroceryRegistration.Adapters, _clock, (_, _) => Task.CompletedTask);
        var gate = new GroceryHostGate(db, mon, _clock, new GroceryHostAllowList(), (_, _) => Task.CompletedTask);
        var images = new GroceryImageService(db, new SkiaImageProcessor(), queue, _clock);
        var exec = new GroceryJobExecutor(db, queue, ingest, runner, _clock) { DelayOverride = _ => TimeSpan.Zero, HostGate = gate, Images = images, Fetcher = f };
        return new Svc(db, queue, images, exec, new GroceryHostPolicyService(db, mon, _clock));
    }

    private async Task ApproveHostAsync(Svc s, string host)
    {
        var p = await s.Hosts.RequestAsync(_admin, new HostPolicyRequest { Host = host, Reason = "miền ảnh" }, default);
        await s.Hosts.ApproveAsync(p.Id, _admin, new HostPolicyRequest { Host = host, Basis = "fixture", MaxRequestsPerDay = 1000 }, default);
    }

    /// <summary>Nguồn + cửa hàng + mặt hàng (đã ghép nguyên liệu) + giá — như sau một lượt giá.</summary>
    private async Task<(Guid Source, Dictionary<string, Guid> Listings)> SeedAsync(bool imagesCollect = true, params (string Sku, string Name, string Product, string? Img)[] rows)
    {
        await using var db = CreateDb();
        var now = _clock.GetUtcNow();
        var src = new GrocerySource
        {
            Id = Guid.CreateVersion7(), Key = "img" + Guid.NewGuid().ToString("N")[..6], Name = "Chợ ảnh", AdapterKey = GroceryV3.GenericAdapter, CollectEnabled = true,
            DisplayEnabled = true, DisplayStatus = "approved", CollectStatus = "allowed", ImagesCollect = imagesCollect,
        };
        db.Add(src);
        var store = new GroceryStore { Id = Guid.CreateVersion7(), SourceId = src.Id, Code = "q1", Name = "Chi nhánh Q1", Region = "HCM", BranchVerified = true };
        db.Add(store);
        var products = await db.Set<GroceryProduct>().ToDictionaryAsync(p => p.Key);
        var ids = new Dictionary<string, Guid>();
        foreach (var (sku, name, product, img) in rows)
        {
            var l = new GroceryListing
            {
                Id = Guid.CreateVersion7(), SourceId = src.Id, SourceSku = sku, Variant = "", Name = name, ProductId = products[product].Id, MatchStatus = "auto",
                PackQuantity = 10, PackUnit = products[product].BaseUnit, ImageSourceUrl = img,
            };
            db.Add(l);
            db.Add(new GroceryOffer
            {
                Id = Guid.CreateVersion7(), ListingId = l.Id, StoreId = store.Id, PriceVnd = 39000, Availability = Avail.InStock, ObservedAt = now, ConfirmedAt = now, Origin = "crawl",
            });
            ids[sku] = l.Id;
        }
        await db.SaveChangesAsync();
        return (src.Id, ids);
    }

    private static async Task<List<JobExecution>> DrainAsync(Svc s, Guid sourceId)
    {
        var done = new List<JobExecution>();
        while (await s.Queue.ClaimAsync("w1", sourceId, default) is { } job) done.Add(await s.Exec.ExecuteAsync(job, "w1", default));
        return done;
    }

    private static ImageFetchResult Ok(byte[] b) => new(FetchStatus.Ok, b, "image/png", null);

    [Fact]
    public async Task IM04_LuotAnh_ChoDuyet_RoiMoiHien_ThuHoiNgungPhucVu()
    {
        var red = Png(800, 800, SKColors.Red);
        var green = Png(640, 480, SKColors.Green);
        var f = new ImageFetcher(u => u.AbsolutePath switch
        {
            "/t10.png" => Ok(red),
            "/rau.png" => Ok(green),
            "/hong.png" => Ok(Encoding.UTF8.GetBytes("<html>404 trang lỗi trả 200</html>")),
            _ => null,
        });
        var (sid, ids) = await SeedAsync(true,
            ("T10", "Trứng gà hộp 10 quả", "egg", $"https://{CdnHost}/t10.png"),
            ("T10B", "Trứng gà hộp 10 quả", "egg", $"https://{CdnHost}/hong.png"), // cùng tên, khác SKU, ảnh hỏng
            ("RAU", "Cải ngọt bó 500g", "leafy", $"https://{CdnHost}/rau.png"),
            ("DAU", "Đậu hũ 300g", "tofu", null)); // không có URL ảnh → không tải, không mượn ảnh
        await using (var s = Make(f))
        {
            // Miền ảnh chưa duyệt → không gọi mạng, đánh dấu lỗi từng ảnh
            await s.Images.EnqueueAsync(sid, "manual", _admin, default);
            var r0 = Assert.Single(await DrainAsync(s, sid));
            Assert.Empty(f.Calls);
            Assert.Equal(JobStatus.Failed, r0.Status);
            Assert.Equal(GroceryV3.Err.HostPending, (await s.Db.Set<GroceryImage>().AsNoTracking().FirstAsync(i => i.ListingId == ids["T10"])).ErrorCode);

            await ApproveHostAsync(s, CdnHost);
            _clock.Now = _clock.Now.AddDays(8); // tới hạn thử lại
            await s.Images.EnqueueAsync(sid, "manual", _admin, default);
            var r1 = Assert.Single(await DrainAsync(s, sid));
            Assert.Equal(JobStatus.Partial, r1.Status); // 2 đạt + 1 ảnh hỏng: lượt vẫn chạy hết
            Assert.Equal(3, f.Calls.Count);
        }
        await using (var s = Make(f))
        {
            var imgs = await s.Db.Set<GroceryImage>().AsNoTracking().ToDictionaryAsync(i => i.ListingId);
            Assert.Equal(S.Pending, imgs[ids["T10"]].Status);
            Assert.Equal(S.Failed, imgs[ids["T10B"]].Status);
            Assert.Equal(GroceryImages.Err.NotImage, imgs[ids["T10B"]].ErrorCode);
            Assert.False(imgs.ContainsKey(ids["DAU"]));
            Assert.Equal(2, await s.Db.Set<GroceryImageBlob>().CountAsync());

            // Chưa duyệt → app không thấy; duyệt nhưng nguồn chưa bật hiện ảnh → vẫn không thấy
            Assert.Empty(await s.Images.UrlsAsync([.. ids.Values], default));
            await s.Images.ReviewAsync(imgs[ids["T10"]].Id, "approve", _admin, default);
            Assert.Empty(await s.Images.UrlsAsync([.. ids.Values], default));
            Assert.Null(await s.Images.GetPublicAsync(imgs[ids["T10"]].Id, 1, default));

            await s.Db.Set<GrocerySource>().Where(x => x.Id == sid).ExecuteUpdateAsync(u => u.SetProperty(x => x.ImagesDisplay, true));
            var urls = await s.Images.UrlsAsync([.. ids.Values], default);
            Assert.Equal([ids["T10"]], urls.Keys); // chỉ ảnh đã duyệt; T10B (cùng tên) không mượn ảnh T10
            Assert.Equal(GroceryImages.PublicPath(imgs[ids["T10"]].Id, 1), urls[ids["T10"]]);
            var pub = await s.Images.GetPublicAsync(imgs[ids["T10"]].Id, 1, default);
            Assert.Equal("webp", GroceryImages.Sniff(pub!.Value.Bytes));
            Assert.Null(await s.Images.GetPublicAsync(imgs[ids["T10"]].Id, 2, default)); // sai phiên bản

            // Tắt hiện GIÁ → cũng không hiện ảnh
            await s.Db.Set<GrocerySource>().Where(x => x.Id == sid).ExecuteUpdateAsync(u => u.SetProperty(x => x.DisplayEnabled, false));
            Assert.Empty(await s.Images.UrlsAsync([.. ids.Values], default));
            await s.Db.Set<GrocerySource>().Where(x => x.Id == sid).ExecuteUpdateAsync(u => u.SetProperty(x => x.DisplayEnabled, true));

            // Ẩn → ngừng phục vụ; lượt sau KHÔNG ghi đè ảnh đã ẩn
            await s.Images.ReviewAsync(imgs[ids["RAU"]].Id, "approve", _admin, default);
            await s.Images.ReviewAsync(imgs[ids["RAU"]].Id, "hide", _admin, default);
            Assert.False((await s.Images.UrlsAsync([ids["RAU"]], default)).ContainsKey(ids["RAU"]));

            // URL ảnh ở nguồn đổi (nội dung mới) → tải lại, phiên bản tăng, chờ duyệt lại (không tự hiện ảnh mới)
            await s.Db.Set<GroceryListing>().Where(l => l.Id == ids["T10"]).ExecuteUpdateAsync(u => u.SetProperty(l => l.ImageSourceUrl, $"https://{CdnHost}/rau.png"));
            f.Calls.Clear();
            await s.Images.EnqueueAsync(sid, "manual", _admin, default);
            await DrainAsync(s, sid);
            Assert.Equal([$"https://{CdnHost}/rau.png"], f.Calls); // chỉ T10 (URL đổi); ảnh lỗi chưa tới hạn thử lại, ảnh đã ẩn không tải lại
            var t10 = await s.Db.Set<GroceryImage>().AsNoTracking().FirstAsync(i => i.ListingId == ids["T10"]);
            Assert.Equal((S.Pending, 2), (t10.Status, t10.Version));
            Assert.Equal(S.Hidden, (await s.Db.Set<GroceryImage>().AsNoTracking().FirstAsync(i => i.ListingId == ids["RAU"])).Status);
            Assert.Empty(await s.Images.UrlsAsync([ids["T10"]], default));

            // Thu hồi: tắt tải + hiện ảnh, ngừng phục vụ ngay, xoá tệp, xoá URL ảnh đã đọc
            await s.Images.ReviewAsync(t10.Id, "approve", _admin, default);
            Assert.NotNull(await s.Images.GetPublicAsync(t10.Id, 2, default));
            Assert.Equal("queued", (await s.Images.EnqueueAsync(sid, "manual", _admin, default)).Status); // lượt chờ lúc thu hồi → bị huỷ
            Assert.True(await s.Images.RevokeSourceAsync(sid, _admin, "nguồn rút quyền dùng ảnh", default) >= 3);
            Assert.Null(await s.Images.GetPublicAsync(t10.Id, 2, default));
            Assert.Empty(await s.Images.UrlsAsync([.. ids.Values], default));
            Assert.Equal(0, await s.Db.Set<GroceryImageBlob>().CountAsync());
            Assert.False(await s.Db.Set<GroceryListing>().AnyAsync(l => l.SourceId == sid && l.ImageSourceUrl != null));
            var src = await s.Db.Set<GrocerySource>().AsNoTracking().FirstAsync(x => x.Id == sid);
            Assert.False(src.ImagesCollect || src.ImagesDisplay);
            await Assert.ThrowsAsync<AppException>(() => s.Images.EnqueueAsync(sid, "manual", _admin, default)); // đã tắt tải ảnh
            Assert.Contains(await s.Db.Set<GroceryAuditEvent>().Select(a => a.Action).ToListAsync(), a => a == "image.revoke");
            Assert.False(await s.Db.Set<GroceryJob>().AnyAsync(j => j.SourceId == sid && j.Kind == "images" && j.Status == "queued"));
        }
    }

    [Fact]
    public async Task IM05_TatTaiAnh_KhongLuuUrl_KhongXepLuot_VaTaiLenCuaQuanTri()
    {
        await using var s = Make(new ImageFetcher(_ => null));
        var (sid, ids) = await SeedAsync(false, ("M1", "Sữa tươi 1L", "milk", null));
        // Ingest: nguồn tắt tải ảnh → không ghi URL ảnh dù trang có
        var src = await s.Db.Set<GrocerySource>().AsNoTracking().FirstAsync(x => x.Id == sid);
        var store = await s.Db.Set<GroceryStore>().AsNoTracking().FirstAsync(x => x.SourceId == sid);
        var ingest = new GroceryIngestService(s.Db, _clock);
        var pack = GroceryText.ParsePack("Sữa tươi 1L", null);
        var parsed = new ParsedListing("M1", "", "Sữa tươi 1L", null, null, 32000, null, Avail.InStock, pack, null, null, "test", ImageUrl: $"https://{CdnHost}/m1.png");
        await ingest.ApplyListingAsync(src, store, parsed, "https://cho.lintin.test/sp/m1", _clock.GetUtcNow(), null, null, "r1", false, "crawl", _clock.GetUtcNow(), default);
        Assert.Null(await s.Db.Set<GroceryListing>().Where(l => l.Id == ids["M1"]).Select(l => l.ImageSourceUrl).FirstAsync());
        // Danh sách quản trị: mặc định chỉ mặt hàng có ảnh / URL; lọc "Chưa có ảnh" vẫn thấy M1 để tải ảnh lên
        Assert.Empty((await s.Images.ListAsync(sid, null, 50, default)).Items);
        var none = await s.Images.ListAsync(sid, "none", 50, default);
        Assert.Equal(ids["M1"], Assert.Single(none.Items).ListingId);
        Assert.Equal(1, none.Counts["none"]);
        Assert.False(await s.Images.EnqueueAfterPriceAsync(sid, default));
        await Assert.ThrowsAsync<AppException>(() => s.Images.EnqueueAsync(sid, "manual", _admin, default));

        // Bật tải ảnh → lượt giá kế tiếp ghi URL
        src.ImagesCollect = true;
        await ingest.ApplyListingAsync(src, store, parsed, "https://cho.lintin.test/sp/m1", _clock.GetUtcNow(), null, null, "r2", false, "crawl", _clock.GetUtcNow(), default);
        Assert.Equal($"https://{CdnHost}/m1.png", await s.Db.Set<GroceryListing>().Where(l => l.Id == ids["M1"]).Select(l => l.ImageSourceUrl).FirstAsync());

        // Quản trị tải ảnh của mình lên: qua cùng bộ xử lý, duyệt luôn; ảnh không hợp lệ bị từ chối
        await Assert.ThrowsAsync<AppException>(() => s.Images.UploadAsync(ids["M1"], Encoding.UTF8.GetBytes("không phải ảnh"), _admin, default));
        var up = await s.Images.UploadAsync(ids["M1"], Png(500, 500, SKColors.SkyBlue), _admin, default);
        Assert.Equal(("approved", "upload", 1), (up.Status, up.Origin!, up.Version));
        Assert.True(up.SizeBytes <= GroceryImages.TargetMaxBytes);
        // Ảnh tải lên không bao giờ bị worker ghi đè
        await s.Db.Set<GrocerySource>().Where(x => x.Id == sid).ExecuteUpdateAsync(u => u.SetProperty(x => x.ImagesCollect, true));
        Assert.False(await s.Images.EnqueueAfterPriceAsync(sid, default));
        var preview = await s.Images.PreviewAsync(up.ImageId!.Value, default);
        Assert.Equal("image/webp", preview.ContentType);
    }

    [Fact]
    public async Task IM06_GoiY_VaKeHoach_TraImageUrl_KhiDaDuyet()
    {
        var f = new ImageFetcher(u => Ok(Png(600, 600, SKColors.Goldenrod)));
        var (sid, ids) = await SeedAsync(true, ("T10", "Trứng gà hộp 10 quả", "egg", $"https://{CdnHost}/t10.png"));
        await using var s = Make(f);
        await ApproveHostAsync(s, CdnHost);
        await s.Images.EnqueueAsync(sid, "manual", _admin, default);
        await DrainAsync(s, sid);
        var query = new GroceryQueryService(s.Db, new Mon(_options), _clock);
        var req = new SuggestRequest { BudgetVnd = 150000, ReservePercent = 10, People = 1, Meals = 1, Items = [new SuggestItemInput { ProductKey = "egg", PerPersonMeal = 10 }] };
        PackPick Pick(SuggestResponse r) => r.Stores.Single(x => x.Basket.Store.SourceKey != null && x.Basket.Lines.Any(l => l.Picks.Count > 0)).Basket.Lines.Single().Picks.Single();

        // Ảnh chờ duyệt → không có imageUrl (app dùng hình minh họa)
        Assert.Null(Pick(await query.SuggestAsync(req, false, default)).ImageUrl);
        var img = await s.Db.Set<GroceryImage>().AsNoTracking().FirstAsync(i => i.ListingId == ids["T10"]);
        await s.Images.ReviewAsync(img.Id, "approve", _admin, default);
        Assert.Null(Pick(await query.SuggestAsync(req, false, default)).ImageUrl); // nguồn chưa bật hiện ảnh
        await s.Db.Set<GrocerySource>().Where(x => x.Id == sid).ExecuteUpdateAsync(u => u.SetProperty(x => x.ImagesDisplay, true));
        Assert.Equal(GroceryImages.PublicPath(img.Id, 1), Pick(await query.SuggestAsync(req, false, default)).ImageUrl);

        // Kế hoạch đã lưu: dòng gắn đúng mặt hàng có imageUrl
        var plans = new ShoppingPlanService(s.Db, _clock);
        var offer = await s.Db.Set<GroceryOffer>().AsNoTracking().FirstAsync(o => o.ListingId == ids["T10"]);
        var user = Guid.CreateVersion7();
        s.Db.Users.Add(new User { Id = user, Email = $"img{user:N}@test.local", Username = $"img{user:N}"[..20], PasswordHash = "x", DisplayName = "Ảnh" });
        await s.Db.SaveChangesAsync();
        var plan = await plans.CreateAsync(user, new CreatePlanRequest
        {
            Name = "Đi chợ", BudgetVnd = 150000, ReservePercent = 10,
            Items = [new PlanItemInput { ProductKey = "egg", Name = "Trứng gà hộp 10 quả", OfferId = offer.Id, Packs = 1, EstimatedVnd = 39000 }],
        }, default);
        Assert.Equal(GroceryImages.PublicPath(img.Id, 1), Assert.Single(plan.Items).ImageUrl);
    }
}
