# Đi chợ theo ngân sách (V3)

Người dùng nhập ngân sách và khu vực. App gợi ý giỏ hàng mua được ở từng cửa hàng, và mỗi giá đều kèm nguồn cùng thời điểm thu thập để tự kiểm tra lại.
Phạm vi: dùng cá nhân và bạn bè. Không có liên kết tiếp thị, không thu phí, không phụ thuộc AI khi chạy.

## V3.3–V3.5 — Giao diện mới, hình minh họa và ảnh sản phẩm thật

### Giao diện (V3.3)

- **Trang Đi chợ:** thẻ *Tiền đi chợ* có số tiền lớn, nút nhanh 100k/150k/200k/300k và dòng *Có thể chi X · Để dành Y*. Dự phòng làm tròn lên: `ceil(ngân sách × % / 100)`. Thẻ *Món cần mua* mở bảng *Sửa nhu cầu* (người, bữa, khu vực, mẫu bữa, món, dự phòng, đồ có sẵn).
- **Đổi ngân sách hoặc bất kỳ đầu vào nào** sẽ xoá kết quả cũ ngay, nên không thể lưu kế hoạch từ giỏ đã cũ. Máy chủ cũng từ chối khi ngân sách không khớp.
- **Kết quả theo cửa hàng** gập/mở được:
  - Giỏ **đủ món** hiện *tổng · còn/vượt*.
  - Giỏ **thiếu món** chỉ hiện *Tổng đã biết* và *Còn tạm tính … chưa phải tiền dư thật*, không bao giờ gắn *Rẻ nhất*.
  - Nhãn *Rẻ nhất* chỉ xuất hiện khi có từ 2 giỏ đủ món trở lên.
- **Đổi sản phẩm:** bảng có chênh lệch giá (+9.000 đ / −… / Bằng giá). Chọn xong thì khoá đúng listing và tính lại. Có thêm *Khoá lựa chọn này* và *Không mua sản phẩm này*.
- **Kế hoạch:**
  - Chạm cả hàng để đánh dấu đã mua.
  - Bấm vào giá để mở hộp *Giá thật đã trả*. Thao tác này không tự đánh dấu; chỉ khi bấm *Lưu* thì giá được ghi và món được đánh dấu.
  - Có cảnh báo khi đã chi cộng phần còn lại vượt ngân sách.
  - Chỉ tạo **một** giao dịch chi.
- **Hình minh họa** (`app/lib/features/grocery_art.dart`):
  - Vẽ bằng `CustomPainter`, 0 byte tài nguyên, bản quyền thuộc dự án, chạy ngoại tuyến.
  - Chọn hình theo mã sản phẩm; không có thì theo nhóm; cuối cùng là giỏ hàng.
  - `GroceryThumb` có kích thước cố định, nên ảnh tải chậm hoặc lỗi không làm hàng nhảy.
  - Semantics ghi rõ *Hình minh họa …* hoặc *Ảnh sản phẩm …*.

### Ảnh sản phẩm thật (V3.4) — mặc định TẮT

**Quyền** (tách riêng với hiện giá):

| Thao tác | Quyền |
|---|---|
| Xem danh sách, xem trước | `QUAN_TRI.DI_CHO` |
| Bật/tắt **Tải ảnh**, *Tải ảnh ngay* | `QUAN_TRI.DI_CHO_VAN_HANH` |
| Bật/tắt **Hiện ảnh**, duyệt, ẩn, tải lại, tải lên, thu hồi | `QUAN_TRI.DI_CHO_CONG_BO` |

**Bật ảnh cho một nguồn:**

1. **Duyệt miền CDN ảnh.** Thêm chính sách miền, ví dụ `cdn.example.vn`, như với miền trang. Worker chỉ tải ảnh qua cổng miền đã duyệt, với cùng giãn cách, robots, chặn IP nội bộ và chuyển hướng chỉ trong miền cho phép.
2. **Đặt trường ảnh (tuỳ chọn).** Vào *Trang nguồn → Quản lý ảnh → Trường ảnh*. Lưu sẽ tạo **phiên bản cấu hình nháp**, cần chạy thử rồi kích hoạt như mọi thay đổi khác.
   - Quy tắc cấp trang chỉ áp dụng khi trang ra **đúng một** mặt hàng:
     - `jsonld` (trường `image` của Product);
     - `meta:og:image`;
     - `css:img.main@src`;
     - `json:props.pageProps.product.image` (trong `__NEXT_DATA__`).
   - Ở trang danh mục, ảnh đọc theo từng mục: trường `image` trong *Ánh xạ trường* hoặc JSON-LD của mục.
   - Ảnh luôn gắn **đúng nguồn + SKU + biến thể**. Hai sản phẩm cùng tên nhưng khác SKU không dùng chung ảnh.
3. **Bật Tải ảnh.** Từ lượt giá kế tiếp, URL ảnh được ghi vào mặt hàng.
   - Sau mỗi lượt giá đạt hoặc đạt một phần, API xếp một lượt `images` riêng. Lượt này tải tối đa 40 ảnh, chạy **sau** bước giá, và lỗi ảnh không làm hỏng lượt giá.
   - API chỉ xếp lượt; worker mới là bên tải.
   - Không có tải hàng loạt tự động khi vừa bật. Muốn tải ngay thì bấm *Tải ảnh ngay*.
4. **Duyệt ảnh.** Ảnh mới ở trạng thái *Chờ duyệt*. Xem trước (base64, chưa có URL công khai), rồi chọn *Duyệt*, *Ẩn*, *Tải lại*, *Thay bằng ảnh tải lên* hoặc *Duyệt tất cả*.
   - Ảnh tải lên được duyệt luôn, và worker không ghi đè.
   - Ảnh đã ẩn hoặc thu hồi cũng không bị worker ghi đè.
   - Khi URL nguồn đổi, ảnh lên phiên bản mới và quay về *Chờ duyệt*.
   - Lọc *Chưa có ảnh* liệt kê cả mặt hàng chưa có URL, để tải ảnh lên thủ công.
5. **Bật Hiện ảnh.** Chỉ bật được khi nguồn đã được duyệt hiển thị. Người dùng chỉ thấy ảnh khi: ảnh đã duyệt, nguồn bật *Hiện ảnh* và nguồn đang hiển thị giá.

**Xử lý ảnh** (`SkiaImageProcessor`, SkiaSharp 2.88.8, giấy phép MIT):
- Chỉ nhận `image/*`, không nhận SVG, tối đa 3 MB.
- Định dạng nhận theo byte đầu tệp.
- Từ chối trước khi giải mã nếu cạnh lớn hơn 6000 px hoặc ảnh lớn hơn 25 MP.
- Thu về WebP vừa khung 192 px, chất lượng 80→40 cho đến khi ≤ 40 KB; trên 64 KB thì từ chối.
- Lỗi được ghi mã `IMAGE_*` và thử lại theo backoff 6 giờ × 2ⁿ, tối đa 7 ngày.

**Lưu trữ — khác với kế hoạch ban đầu:**
- Tệp ảnh nằm trong SQL, bảng `DiChoAnhTep`, khử trùng theo SHA-256. Tham chiếu, phiên bản và trạng thái duyệt nằm trong `DiChoAnh`.
- Lý do: API (IIS) và worker (`NT SERVICE\LinTinGrocery`) chạy dưới hai tài khoản khác nhau, nên một thư mục dùng chung sẽ cần cấp quyền NTFS riêng. Ảnh ~15–40 KB × vài nghìn mặt hàng chỉ vài chục MB.
- Tệp không còn ai tham chiếu được dọn khi thu hồi.

**Phục vụ ảnh:**
- Đường dẫn: `GET /api/v1/grocery/images/{id}/{version}.webp`, không cần đăng nhập.
- Header: `Cache-Control: public, max-age=604800, immutable`, kèm ETag, `nosniff` và CSP.
- Khi ảnh bị ẩn, thay, thu hồi hoặc nguồn tắt hiện ảnh, API trả 404 **ngay** và gợi ý/kế hoạch không còn trả `imageUrl`. App không còn tham chiếu URL cũ nên tự về hình minh họa.
- URL có phiên bản, nên ảnh thay mới không bao giờ trùng bộ đệm cũ.

**API:** trường `imageUrl` (tuỳ chọn, đường dẫn tương đối) có trong `picks[]`/`alternatives[]` của gợi ý và `items[]` của kế hoạch. App cũ bỏ qua trường này.

**Flutter:**
- Ghép `imageUrl` với gốc API.
- `Image.network` chỉ tải khi ô hiển thị, giải mã đúng cỡ (`cacheWidth = cỡ × dpr`) và dùng bộ đệm ảnh có giới hạn sẵn của Flutter.
- Trong lúc chờ hoặc khi lỗi thì hiện hình minh họa.

**Thu hồi** (*Quản lý ảnh → Thu hồi*, cần ghi lý do):
- tắt *Tải ảnh* và *Hiện ảnh*;
- đặt mọi ảnh của nguồn sang `revoked`;
- huỷ lượt `images` đang chờ;
- xoá tệp không còn dùng;
- ghi nhật ký `image.revoke`.

### Thứ tự cập nhật V3.4

1. Sao lưu DB.
2. **API (BuildBE)** trước. Khi khởi động, API áp migration `20261214050019_DiChoAnh`. Migration này chỉ thêm: 3 cột (`BatTaiAnh`, `BatHienAnh` của nguồn; `DuongDanAnhNguon` của mặt hàng) và 2 bảng (`DiChoAnh`, `DiChoAnhTep`). Ảnh vẫn tắt nên không có gì thay đổi với người dùng.
3. **Worker:** chạy `bash scripts/publish-grocery-win.sh` rồi cài bằng `BuildGroceryWorker.bat`. Gói win-x64 tự chứa đã kèm `libSkiaSharp.dll`. Worker mới cần DB đã có migration, nên phải cài **sau** API.
4. **Web/app (BuildFE):** cập nhật giao diện quản trị ảnh. Bản app cũ vẫn chạy và chỉ hiện hình minh họa.
5. Chỉ bật *Tải ảnh* cho từng nguồn **sau khi** cả ba bước trên xong.

### Quay về hình minh họa (rollback)

- **Tức thì, theo nguồn:** tắt *Hiện ảnh*. URL trả 404, gợi ý và kế hoạch bỏ `imageUrl`, app về hình minh họa. Ảnh đã duyệt vẫn được giữ để bật lại.
- **Xoá hẳn:** dùng *Thu hồi*, như mô tả ở trên.
- **Code:** cài lại API, worker và web cũ. Migration chỉ thêm nên code cũ vẫn chạy với DB mới.
- **Gỡ migration** (chỉ khi thật cần, làm trên bản sao trước): `dotnet ef database update DiChoCaiDat --project src/LHT.Infrastructure --startup-project src/LHT.Api`. Lệnh này xoá 2 bảng ảnh và 3 cột.

### Kiểm thử V3.3–V3.5 (14/12/2026)

- **.NET:** 344/344 test đạt. `GroceryImageTests` IM01–IM06 kiểm tra:
  - bộ xử lý: WebP ≤ 40 KB, từ chối SVG / ảnh quá lớn / dữ liệu không phải ảnh;
  - quy tắc URL và trường ảnh;
  - ảnh theo đúng mặt hàng: cùng tên khác SKU, quy tắc trang không áp cho trang nhiều mục;
  - vòng đời đầy đủ: cổng miền, chờ duyệt, duyệt, lượt một phần, ẩn không bị ghi đè, đổi URL lên v2, thu hồi;
  - tắt tải ảnh thì không ghi URL và không xếp lượt; ảnh tải lên được duyệt luôn; lọc *Chưa có ảnh*;
  - `imageUrl` trong gợi ý và kế hoạch chỉ có khi đã duyệt và đang hiện.
- **Flutter:** `grocery_test` (GR01 gồm 320/390/430 dp × chữ 100%/200% × sáng/tối/Midnight), `grocery_v35_test` (S1–S8, gồm ma trận kế hoạch 3 bề rộng × 2 cỡ chữ × 3 giao diện), `grocery_admin_v3_test` và `midnight_route_audit_test` đều đạt. Các kịch bản:
  - 150k→200k với dự phòng 10% cho giới hạn 135k→180k, và không lưu được giỏ cũ;
  - ở giới hạn 135k: giỏ đủ 118k còn 17k; giỏ thiếu 96k chỉ tạm tính; giỏ đủ 148k vượt 13k;
  - đổi sản phẩm với chênh lệch +9.000 đ, khoá và bỏ khoá;
  - cùng tên khác SKU;
  - nguồn tắt ảnh và ảnh lỗi đều hiện hình minh họa;
  - nhập giá thật không tự đánh dấu;
  - quản trị: xem trước rồi duyệt.
  - 409 và "một giao dịch duy nhất" nằm trong GR05/GR06.
- **Chưa làm:** chưa bật ảnh với website thật nào, nên cần duyệt miền CDN trước. Chưa đo dung lượng ảnh thật trên dữ liệu WinMart.

## V3 — Quản trị nguồn dữ liệu qua giao diện

Một website mới dùng kỹ thuật đã hỗ trợ (HTML tĩnh đọc bằng CSS, JSON-LD Product/Offer, JSON công khai nhúng trong HTML; tìm sản phẩm bằng URL cố định, sitemap XML hoặc trang danh mục có phân trang) được thêm **hoàn toàn trong app**. Không cần sửa code, sửa `appsettings`, viết JSON hay khởi động lại. Luồng chung không có nhánh `if/switch` theo tên siêu thị. WinMart và FujiMart chỉ là cấu hình mẫu.

### Thêm website mới (chỉ qua giao diện)

Vào **Cài đặt → Quản trị → Nguồn giá Đi chợ → Thêm nguồn** (route `/admin/grocery/new`), rồi làm 6 bước:

1. **Miền.** Nhập mã và tên nguồn, rồi chọn một miền đã duyệt. Nếu miền chưa có, chọn *Gửi duyệt*; người có quyền duyệt miền bấm *Duyệt* và ghi căn cứ (robots, điều khoản, mục đích cá nhân). Có thể giới hạn tiền tố đường dẫn, khoảng giãn cách và số yêu cầu mỗi ngày. Có thể chọn một *mẫu cấu hình* (sitemap + JSON-LD, danh mục + JSON-LD, danh mục CSS, Next.js, chỉ danh mục).
2. **Khảo sát.** Dán 1–3 URL mẫu, rồi chọn *Lưu nháp & khảo sát*. Worker tải trang, sau đó đề xuất vùng lặp, các trường đọc được (kèm giá trị mẫu và giá trị đã chuẩn hoá), JSON-LD, JSON nhúng, nhóm liên kết và phân trang. App chỉ hiển thị chữ đã làm sạch: không render HTML của website và không chạy script. Chọn *Dùng* trên gợi ý phù hợp.
3. **Tìm sản phẩm.** Chọn một trong ba cách: URL cố định, sitemap, hoặc danh mục (liên kết sản phẩm + phân trang "trang sau" hoặc `?page=` có giới hạn). Tại đây khai báo phạm vi / chi nhánh. Chọn *Xem thử tìm liên kết* để đọc tối đa 5 trang. Bước này không ghi mục tiêu; kết quả liệt kê link tìm thấy, link trùng và link bị loại kèm lý do.
4. **Ánh xạ trường.** Chọn giá trị mẫu cho từng trường: SKU, tên, giá, giá niêm yết, quy cách, đơn vị, tồn kho, link, thương hiệu, mã vạch, hạn khuyến mãi, điều kiện. *Chế độ nâng cao* cho sửa selector CSS hoặc đường dẫn JSON. Công tắc *Chỉ lấy danh mục* dành cho website không có giá.
5. **Chạy thử.** Chọn *Lưu phiên bản & chạy thử*. Worker lấy tối đa 10 mặt hàng rải từ nhiều trang. Báo cáo có giá trị gốc và giá trị chuẩn hoá, URL, SKU, quy cách, phạm vi, trạng thái, lý do loại, cùng khác biệt so với bản đang chạy. Chạy thử chỉ ghi báo cáo tạm.
6. **Lịch & kích hoạt.** Đặt giờ cập nhật giá, số lượt mỗi ngày, giờ tìm URL mới, số trang mỗi lượt, khoảng giãn cách, ngân sách và hạn tuổi giá. Màn hình ước tính thời gian làm mới toàn bộ và cảnh báo nếu không kịp trước khi giá hết hạn. Ở chế độ có giá, phải tick *Đã đối chiếu giá mẫu* rồi mới *Kích hoạt*. Sau đó bật *Thu thập theo lịch*. Bật hiển thị cho người dùng nằm riêng ở trang nguồn.

Mỗi lần lưu tạo một **phiên bản nháp mới** và không đụng bản đang chạy. Sửa quy tắc hoặc lịch thì phải chạy thử lại; nếu hash cấu hình khác bản đã chạy thử thì không kích hoạt được. Khi hai người cùng sửa từ một phiên bản, người lưu sau nhận lỗi 409.

### Thêm chi nhánh

Ở trang nguồn, chọn **Sửa cấu hình** để mở lại quy trình. Tại bước 3 → *Thêm chi nhánh*, khai báo mã, tên, tham số chi nhánh (ví dụ `store=123`) và đánh dấu *đã xác minh* nếu đã tự đối chiếu. Cùng một SKU ở hai chi nhánh được lưu thành hai giá riêng. Phạm vi chưa xác minh chỉ cho giá web tham khảo; hệ thống không bao giờ gán giá web mặc định cho một chi nhánh.

### Vận hành tại trang nguồn

Trang nguồn có các thao tác sau:
- *Chạy ngay*: cập nhật giá theo lô; nếu nguồn chưa có mục tiêu thì tìm liên kết trước.
- *Tìm liên kết mới ngay*.
- *Tạm dừng* hoặc *Bỏ tạm dừng*. Tạm dừng huỷ các lượt đang chờ.
- *Huỷ lượt*. Lượt đang chạy dừng trước yêu cầu mạng kế tiếp.
- *Danh sách URL mục tiêu*: phân trang, lọc theo đang theo dõi / trùng mã / lỗi.
- *Quay lại bản này* trên một phiên bản cũ từng chạy tốt.
- *Nhân bản*. Bản sao là nháp, tắt thu thập và hiển thị, không chép lịch sử hay quyền công bố.
- *Nhật ký quản trị*: ai, lúc nào, phiên bản nào, lý do.

Cảnh báo hiển thị rõ khi worker không chạy, worker thiếu bộ đọc, miền chưa duyệt hoặc đã thu hồi, nguồn bị tạm dừng, hoặc lịch không kịp làm mới giá.

Tab **Miền** cho phép gửi duyệt, duyệt và thu hồi miền. Thu hồi bắt buộc ghi lý do, huỷ lượt đang chờ và dừng lượt đang chạy của mọi nguồn dùng miền đó. Khởi động lại máy chủ **không** duyệt lại miền đã thu hồi. Danh sách cấm cấp máy chủ `Grocery:BlockedHosts` luôn được ưu tiên.

### Quyền (API kiểm tra từng thao tác)

| Mã | Cho phép |
|---|---|
| `QUAN_TRI.DI_CHO` | Xem và cấu hình: tạo nháp, khảo sát, xem thử, chạy thử, nhân bản, gửi duyệt miền |
| `QUAN_TRI.DI_CHO_DUYET_MIEN` | Duyệt / thu hồi miền |
| `QUAN_TRI.DI_CHO_VAN_HANH` | Chạy ngay, tạm dừng, huỷ lượt, bật / tắt thu thập và lịch |
| `QUAN_TRI.DI_CHO_CONG_BO` | Kích hoạt / quay lại phiên bản, bật hiển thị, trạng thái pháp lý, duyệt giá, nhập CSV |

Vai trò ADMIN tự có đủ 4 quyền (PermissionSeeder thêm chức năng mới khi khởi động). Một quản trị cá nhân có thể giữ cả 4.

### Cấu hình schema 2 (mẫu, do giao diện sinh ra, không cần gõ tay)

```json
{
  "schema": 2,
  "host": "cho-vi-du.vn",
  "mode": "catalog-and-prices",
  "stores": [
    { "code": "q1", "name": "Chi nhánh Q1", "region": "HCM", "channel": "online", "query": { "branch": "q1" }, "branchVerified": true }
  ],
  "discovery": {
    "type": "category", "seeds": ["/danh-muc/thit"], "productLink": null,
    "includePathPrefixes": [], "dropParams": [],
    "pagination": { "type": "page-param", "param": "page", "start": 2, "max": 20 },
    "maxIndexPagesPerRun": 30, "maxTargets": 20000
  },
  "extract": {
    "from": "list", "type": "css", "item": ".card",
    "fields": { "sku": "@data-sku", "name": ".title", "price": ".now", "listPrice": ".old", "link": "a.go@href" }
  },
  "normalize": { "currency": "VND", "locale": "vi-VN", "missingPrice": "catalog-only", "skuFallback": "none" },
  "limits": { "minDelaySeconds": 5, "maxDetailPagesPerRun": 200, "maxRequestsPerDay": 600, "maxItemsPerPage": 60 },
  "schedule": { "timeZone": "Asia/Ho_Chi_Minh", "discoverAt": "02:00", "refreshAt": "05:30", "refreshRunsPerDay": 1, "discoverEveryDays": 1 },
  "quality": { "maxPriceAgeHours": 36, "onMissingRequiredField": "quarantine", "minValidRatio": 0.5 }
}
```

Schema 1 (`paths`, `css`, adapter `winmart-next` / `css` / `jsonld`) vẫn đọc và chạy như cũ, hash cấu hình cũ không đổi. Hai loại không được trộn: schema 1 có trường của schema 2 thì bị báo lỗi.

### Pipeline và an toàn

Các bước chạy theo thứ tự: tìm URL → tải → đọc → chuẩn hoá → kiểm chất lượng → ghi SQL.

**Mục tiêu.** URL tìm được lưu ở bảng `DiChoMucTieu`, tách khỏi ConfigJson. Khoá là nguồn + phạm vi + phiên bản + hash URL đã chuẩn hoá: chỉ chấp nhận https, cùng miền, bỏ `utm_*` / `fbclid` / `gclid`, sắp xếp tham số, nhưng giữ tham số biến thể và chi nhánh. Không có trần 500 URL như schema 1 (trần mặc định 20.000, tối đa 200.000).

**Lô cập nhật.**
- Mỗi lượt lấy các mục đến hạn, sắp theo `DenHanLuc`, rồi đóng băng danh sách đó vào `DiChoMucLuot`.
- Lượt dùng lease, heartbeat và checkpoint. Kết quả trang và checkpoint ghi trong cùng một transaction.
- Worker chết giữa chừng thì lượt chạy tiếp từ checkpoint, không làm lại từ đầu.
- Ví dụ: 1.200 URL với 200 URL mỗi lượt được phủ hết sau 6 lượt.

**Kiểm tra trước mỗi yêu cầu mạng** (cổng `GroceryHostGate`, áp dụng cả cho khảo sát, xem thử, chạy thử và thử lại):
- lượt chưa bị huỷ;
- nguồn còn bật, đúng phiên bản và không tạm dừng;
- miền đang được duyệt, không nằm trong danh sách cấm, đường dẫn nằm trong phạm vi;
- miền còn ngân sách ngày. Ngân sách và khoảng giãn cách được giữ chỗ nguyên tử trong SQL, dùng chung cho mọi worker.

Trước khi ghi, hệ thống kiểm tra lại nguồn, phiên bản và miền.

**Tải trang.** `SafeGroceryFetcher` chỉ tải https và chỉ tới địa chỉ công cộng. Nó kiểm DNS và đích kết nối thật, chặn loopback, mạng nội bộ, link-local và metadata, và chặn chuyển hướng sang miền khác. Bộ tải tôn trọng robots.txt, timeout, giới hạn dung lượng và `Retry-After`. Gặp 429, 403 hoặc CAPTCHA thì dừng. Sitemap cấm DTD và chỉ đọc sâu tối đa 8 tầng.

**Giá.**
- Các giá sau không bao giờ thành giá mua: rỗng, 0, "Liên hệ", chỉ có giá gạch ngang, giá bán cao hơn giá niêm yết, giá có điều kiện. Mặt hàng như vậy vẫn được lưu vào danh mục.
- Tải lỗi không làm mới thời điểm xác nhận của giá cũ; mục tiêu bị lùi hạn chứ không bị xoá. Hệ thống không xoá hàng loạt khi gặp lỗi mạng.
- Giỏ hàng chỉ dùng giá đang hiển thị, chưa quá `maxPriceAgeHours`, có quy cách, đúng phạm vi và còn hàng.

**Chưa hỗ trợ.** Trình duyệt cô lập và OCR (V3.2) chưa được làm, vì chưa có nguồn mẫu phù hợp. Năng lực worker báo `browser=false` và `ocr=false`. Trang chỉ có khung JavaScript nhận mã `JS_REQUIRED` cùng thông báo rõ.

### API mới / đổi (`/api/v1/admin/grocery`)

| Phương thức | Đường dẫn | Ghi chú |
|---|---|---|
| GET | `host-policies` · `templates` · `audit?sourceId=` · `capabilities` | |
| POST | `host-policies` (gửi duyệt) · `host-policies/{id}/approve` · `host-policies/{id}/revoke` | |
| POST | `sources/{id}/inspect` `{urls}` | |
| POST | `sources/{id}/versions/{v}/discover-preview` `{scope}` | |
| POST | `sources/{id}/versions/{v}/preview` `{scope, sample, requestKey}` | |
| POST | `sources/{id}/versions/{v}/activate` `{confirmPrices, reason}` | |
| POST | `sources/{id}/rollback` `{toVersion, reason}` | |
| POST | `sources/{id}/runs` `{kind: refresh\|discover, requestKey}` | |
| GET | `sources/{id}/targets?scope=&status=&page=&pageSize=` | |
| POST | `jobs/{id}/cancel` `{reason}` | |
| PATCH | `sources/{id}` | Nhận thêm `baseVersion` (409 khi xung đột), `pause`, `resume`, `reason` |

Mọi thao tác mạng chỉ xếp job và trả 202 kèm `jobId`; worker mới là bên tải trang. Body cũ (rỗng) vẫn được nhận.

### Migration `20261213164032_DiChoQuanTriNguonV3` (chỉ thêm)

Bảng mới: `DiChoChinhSachMien`, `DiChoMucTieu`, `DiChoMucLuot`, `DiChoNhatKyQuanTri`. Cột mới:
- `DiChoNguon.HanGiaGio`
- `DiChoLuot.InputJson`, `DiChoLuot.YeuCauHuyLuc`
- `DiChoWorker.KhaNangJson`

Migration không xoá hay sửa dữ liệu. `Grocery:ApprovedHosts` được chuyển một lần sang `DiChoChinhSachMien` khi API khởi động. Việc này idempotent: miền đã có dòng, kể cả đã thu hồi, thì bỏ qua. Trên Linux dev, migration áp bằng `bash scripts/grocery.sh setup-dev-db`, chỉ vào `LinTin_Grocery_Dev`.

### Thứ tự nâng cấp

1. Sao lưu DB.
2. **Worker:** chạy `bash scripts/publish-grocery-win.sh` để tạo `artifacts/grocery/LinTinGrocery-win-x64-<commit>.zip`, rồi cài bằng `BuildGroceryWorker.bat` trên máy chủ. Có thể cài worker trước API: worker cũ không biết schema 2 nên lượt schema 2 báo `SCHEMA_UNSUPPORTED` rõ ràng, còn nguồn khác vẫn chạy.
3. **API (BuildBE):** khi khởi động, API áp migration, thêm 3 quyền mới và chuyển ApprovedHosts sang SQL.
4. **Flutter (BuildFE / web):** cập nhật giao diện 6 bước.

Từ V3, worker chạy với SQL chỉ tải miền mà cổng SQL đã mở. `Grocery:ApprovedHosts` chỉ còn dùng cho lần chuyển đầu tiên và cho `probe` độc lập không SQL.

### Rollback

- **Cấu hình:** tại trang nguồn, chọn *Quay lại cấu hình trước* hoặc *Quay lại bản này*. Khôi phục vẫn kiểm tra miền: miền đã thu hồi thì không khôi phục được.
- **Ứng dụng:** cài lại gói worker cũ (`BuildGroceryWorker.bat` tự rollback khi cài lỗi), sau đó API và web cũ. Migration V3 chỉ thêm bảng và cột nên code cũ vẫn chạy với DB mới; các bảng mới bị bỏ qua.
- **Gỡ migration** (chỉ khi thật cần, trên bản sao trước): `dotnet ef database update DiChoTheoNganSach --project src/LHT.Infrastructure --startup-project src/LHT.Api`. Lệnh này xoá 4 bảng mới và dữ liệu mục tiêu / nhật ký trong đó.

### Kết quả kiểm thử V3 (14/12/2026)

**Fixture** (tất định, miền `*.lintin.test` giả lập trong bộ nhớ, **không phải dữ liệu thật**). `GroceryV3Tests` gồm 14 test tích hợp và đơn vị, `GroceryV3PermissionTests` gồm 1 test. Các test đều đạt và bao gồm:
- ba website khác cấu trúc (danh mục CSS + `?page=` với 2 chi nhánh; danh mục → chi nhánh CSS với link "trang sau" và vòng lặp; sitemap + JSON-LD) thêm chỉ qua dịch vụ quản trị;
- trang kiểu FujiMart có SKU nhưng giá rỗng;
- 1.200 URL chạy 6 lượt, có ngắt và tiếp tục;
- thu hồi miền giữa lượt, huỷ lượt, 429;
- selector sai, worker thiếu bộ đọc;
- chạy lại không trùng lịch sử, lỗi tải không gia hạn giá;
- quyền tách;
- seed idempotent, schema 1;
- chuyển hướng ra ngoài miền;
- XXE và sitemap quá sâu.

Toàn bộ backend: 336/336 test đạt. Flutter: `grocery_admin_v3_test` 2/2 (390dp chữ 1.0 sáng và 320dp chữ 2.0 tối) và `grocery_test` 18/18.

**Dev DB `LinTin_Grocery_Dev`:** đã áp migration V3. `sync-dev --fixture` qua cổng SQL đạt (304, lịch sử +0). `probe --fixture` WinMart (schema 1, không SQL) đạt 3/3.

**Live:** **chưa chạy** nguồn schema 2 nào với website thật. Số URL tìm được không được tính là giá đã xác minh.

## V2.2 — Mở rộng danh sách WinMart

Bản mặc định vẫn dùng 20 URL thử nghiệm. Danh sách đi kèm bổ sung 274 đường dẫn ứng viên từ các trang sản phẩm được lập chỉ mục công khai. Chỉ trang chi tiết đọc thành công mới cung cấp dữ liệu giá. Không bảo đảm còn hàng hoặc bao phủ toàn bộ WinMart. Giá thuộc phạm vi web mặc định, chưa xác minh theo chi nhánh.

### Chạy từ thư mục gốc trên Linux với .NET 10

```bash
bash scripts/grocery.sh discover
catalog=artifacts/grocery/discovery/winmart.json
# Kiểm tra riêng 20 sản phẩm mới đầu tiên, không đụng SQL
bash scripts/grocery.sh probe --source winmart --catalog "$catalog" --offset 20 --limit 20
# Hoặc kiểm tra toàn bộ danh sách, không ghi SQL
bash scripts/grocery.sh probe --source winmart --catalog "$catalog" --limit 500
```

Xem `artifacts/grocery/reports/<lượt>/summary.json`, đặc biệt là `uniqueSkus`, `completeNamePricePack`, `inStock` và `errorsByCode`. Với 294 URL và giãn cách tối thiểu 5 giây, một lượt đầy đủ mất ít nhất khoảng 24 phút. Khi bị chặn hoặc giới hạn, dừng và xem báo cáo. `ROBOTS_UNAVAILABLE` là chưa đọc được quy tắc, `ROBOTS_DISALLOW` là đường dẫn bị cấm. Không tắt kiểm tra robots.

Nếu đã thiết lập CSDL dev theo hướng dẫn bên dưới và muốn lưu giá, dùng lệnh sau thay cho việc chạy lại toàn bộ probe. Lệnh tạo cấu hình dev theo tệp, chạy thử khi cần, kích hoạt bản đạt và bật thu thập trong CSDL dev. Lần sync-dev sau cần tiếp tục truyền cùng tệp để tránh quay về cấu hình 20 URL.

```bash
bash scripts/grocery.sh sync-dev --source winmart --catalog "$catalog" --limit 500
```

### Bổ sung đường dẫn

- Dùng `bash scripts/grocery.sh discover /sitemap.xml /trung-dau-hu--c33` để đọc chỉ mục và phân trang của danh mục đã chọn, tối đa 20 trang mỗi lượt. Xem danh mục tìm được trong `artifacts/grocery/discovery/categories.txt`. Sitemap có thể chỉ có danh mục, trang tĩnh có thể chưa chứa sản phẩm.
- Với danh mục tải bằng JavaScript, mở trang WinMart công khai, chờ sản phẩm xuất hiện, chạy nội dung `scripts/winmart-links.js` trong DevTools Snippets. Script chỉ xuất các liên kết hiện có trên trang ra TXT. Giữ các tệp muốn dùng và truyền cùng lúc, ví dụ `bash scripts/grocery.sh discover ~/Downloads/winmart-*.txt`. Có thể dùng HTML đã lưu hoặc XML, mỗi tệp tối đa 4 MB.
- Mỗi lần discover tạo lại danh sách theo thứ tự 20 URL ban đầu, đầu vào, rồi danh sách đi kèm. Loại trùng theo mã sau `--s`, giới hạn 500 URL. Tách đầu vào thành nhiều lượt nếu chạm trần. Khi tải trang chỉ mục thất bại, tệp JSON cũ được giữ nguyên.
- Trên Windows dùng cùng worker với `dotnet LHT.Grocery.Worker.dll --discover-winmart --report-dir discovery` và `dotnet LHT.Grocery.Worker.dll --once --dry-run --source winmart --catalog discovery/winmart.json --offset 20 --limit 20`.

### Quản trị

Trong màn sửa nguồn WinMart, chọn **Bổ sung danh sách sản phẩm WinMart** để ghép danh sách đi kèm vào cấu hình hiện có. Nếu dùng danh sách tự tạo, sửa mảng `paths` và `maxPages` theo tệp JSON, giữ thông tin cửa hàng đã cấu hình. Lưu nháp, chạy thử, xem kết quả rồi mới kích hoạt. Quyền thu thập và hiển thị vẫn do quản trị kiểm soát. Cập nhật API cùng worker trước khi dùng giao diện mới. GO!, Bách Hóa Xanh và Thành Long giữ nguyên trạng thái hiện tại.

## 1. Kiến trúc

| Thành phần | Vị trí | Vai trò |
|---|---|---|
| Domain | `server/src/LHT.Domain/Entities/Grocery/` | 12 bảng `DiCho*` (nguồn, phiên bản cấu hình, cửa hàng, sản phẩm nguồn, giá hiện tại, lịch sử giá, lượt thu thập, lỗi, tiến trình, kế hoạch, món cần mua, nguyên liệu) |
| Application | `server/src/LHT.Application/Features/Grocery/` | Validator cấu hình, hàng đợi SQL (lease/heartbeat/checkpoint/retry), runner, ghi giá, tối ưu giỏ, kế hoạch, quản trị, nhập CSV |
| Infrastructure | `server/src/LHT.Infrastructure/Grocery/` | Adapter `css` (bộ đọc CSS chung), `jsonld`, `winmart-next`; `SafeGroceryFetcher` (chỉ host đã duyệt, robots.txt, giới hạn tốc độ theo host, chặn IP nội bộ) |
| API | `Controllers/GroceryController.cs` | `api/v1/grocery/*` cho người dùng; `api/v1/admin/grocery/*` cần quyền `QUAN_TRI.DI_CHO` |
| Worker | `server/src/LHT.Grocery.Worker` | Tiến trình riêng, không tham chiếu `LHT.Api` và không chạy trong IIS. Trên Windows chạy dưới dạng service `LinTinGrocery` |
| Flutter | `app/lib/features/grocery*.dart`, `app/lib/data/grocery.dart` | Menu → Cuộc sống → Đi chợ; Cài đặt → Quản trị → Nguồn giá Đi chợ |

Nguyên tắc dữ liệu:
- Giá lưu bằng VND nguyên. Giá 0 hoặc thiếu giá bị từ chối, không bao giờ ghi.
- Thời gian lưu theo UTC. Lịch chạy mặc định 05:30 giờ Việt Nam.
- Giá hiện tại (`DiChoGiaHienTai`) tách khỏi lịch sử (`DiChoLichSuGia`). Lịch sử chỉ thêm dòng mới khi giá hoặc tình trạng thay đổi, nên chạy lại không tạo bản trùng.
- Giá biến động quá ngưỡng lệch (mặc định 50%, sửa trên app: Nguồn giá Đi chợ → nút "Cài đặt chung"; lưu bảng `DiChoCaiDat`, ưu tiên hơn `Grocery:MaxChangePercent`) chuyển sang trạng thái chờ duyệt, chưa hiển thị. Số giờ coi giá là cũ (`StaleHours`, mặc định 24) cũng sửa ở đó.
- Chi nhánh chỉ được ghi nhận khi trang web xác nhận (`branchVerified`). Hệ thống không tự suy đoán chi nhánh. Giá của trang chung được lưu là `web-default`.
- Mỗi giỏ chỉ lấy hàng của một cửa hàng. Giỏ thiếu món không bao giờ được xếp đầu. Gói hàng được chọn theo tổng tiền thấp nhất (10 trứng: chọn hộp 10 giá 39.000, không chọn 2 hộp 6).
- Worker không chạy migration. Migration chỉ thêm bảng mới, không sửa bảng cũ.

Định danh tách riêng:
- `sourceCode`: mã nguồn, ví dụ `winmart`;
- `storeCode`: mã chi nhánh, ví dụ `q1` hoặc `web-default`;
- `channel`: `online` hoặc `instore`;
- `adapterKey`: bộ đọc dùng để phân tích trang (`css`, `jsonld`, `winmart-next`).

Nhiều nguồn có thể dùng chung một adapter.

## 2. Lệnh trên Linux (dev)

```bash
bash scripts/grocery.sh offline --budget 150000          # chỉ dùng fixture, không mạng, không SQL; kết quả ghi rõ "GIẢ LẬP"
bash scripts/grocery.sh probe --source winmart --limit 20 # truy cập thật, dry-run, không SQL; báo cáo ở artifacts/grocery/reports/
bash scripts/grocery.sh setup-dev-db                     # tạo DB LinTin_Grocery_Dev và login lintin_grocery_dev (chỉ đọc/ghi dữ liệu)
bash scripts/grocery.sh sync-dev --source winmart --limit 20 [--store q3] [--fixture]
bash scripts/grocery.sh status
bash scripts/grocery.sh run-dev [--fixture]              # vòng lặp worker; Ctrl+C hoặc SIGTERM để dừng an toàn
dotnet run --project server/src/LHT.Grocery.Worker -- --once --dry-run --source winmart --limit 20
```

Mã thoát:

| Mã | Ý nghĩa |
|---|---|
| 0 | OK |
| 2 | Lỗi cấu hình |
| 3 | Bị chặn hoặc tạm hoãn (403/429/robots) |
| 4 | Không có bản ghi hợp lệ |
| 5 | Lỗi DB |

Các lệnh `*-dev` buộc dùng `--require-dev-db`: worker từ chối mọi DB không nằm trong `Grocery:Worker:AllowedDevDatabases`.
Chuỗi kết nối dev nằm ở `server/.grocery-dev.env` (chmod 600, đã nằm trong gitignore).

Kiểm thử:
- `.NET`: `cd server && set -a; source .env; set +a; dotnet test tests/LHT.Tests` (gồm `GroceryRulesTests` và `GroceryIntegrationTests` GI01–GI13 chạy trên SQL thật);
- Flutter: `cd app && ~/flutter/bin/flutter test test/grocery_test.dart`.

## 3. Thêm nguồn mới — cần những gì?

| Thay đổi | Làm ở đâu | Cần phát hành lại? |
|---|---|---|
| Thêm chi nhánh cho nguồn đã có | Quản trị → nguồn → Sửa cấu hình → thêm `stores[]` → Chạy thử → Kích hoạt | Không |
| Thêm website có HTML tĩnh đọc được bằng CSS selector, host **đã duyệt** | Quản trị → Tạo nguồn (adapter `css`) hoặc Nhân bản nguồn có sẵn | Không |
| Thêm website có host **chưa duyệt** | Quản trị → tab **Miền** → gửi duyệt → Duyệt (lưu SQL, có hiệu lực ngay) | Không |
| Website cần JavaScript, dùng API nội bộ hoặc có cấu trúc riêng | Viết adapter C# mới (`IGrocerySourceAdapter`) trong `LHT.Infrastructure/Grocery` và đăng ký trong `GroceryRegistration` | **Có**: worker, và API nếu cần chạy thử |
| Đổi giao diện Flutter | — | Có: web hoặc app |

Hệ thống không nạp DLL hoặc script do người dùng nhập. Cấu hình nguồn chỉ là dữ liệu JSON (`schema: 1`), được kiểm tra từng trường khi lưu.

### 3.1 Thêm chi nhánh
1. Mở nguồn → Sửa cấu hình, rồi thêm vào `stores`:
   `{ "code": "q7", "name": "Chi nhánh Quận 7", "region": "HCM", "channel": "online", "query": { "branch": "q7" }, "branchVerified": true }`.
   Chỉ đặt `branchVerified: true` khi trang web thật sự hiển thị giá theo chi nhánh đó.
2. Lưu để tạo phiên bản nháp mới. Phiên bản đang chạy giữ nguyên cho đến khi kích hoạt bản mới.
3. Chạy thử: thao tác này đi qua hàng đợi job, lấy tối đa 10 món và không ghi giá. Xem báo cáo.
4. Kích hoạt. Chỉ phiên bản đã chạy thử thành công mới kích hoạt được. Sửa bất kỳ quy tắc nào thì phải chạy thử lại.

### 3.2 Thêm website mới dùng bộ đọc CSS chung
1. Kiểm tra điều khoản và robots.txt của website. Tôn trọng `minDelaySeconds` (tối thiểu 5 giây).
2. Quản trị → Tạo nguồn: nhập mã (ví dụ `cho-c`), tên, adapter `css` và cấu hình giống mẫu bên dưới. Nguồn mới tạo ở trạng thái **nháp**, tắt thu thập và tắt hiển thị.
3. Chạy thử → Xem trước → Kích hoạt → bật **Thu thập**.
4. Sau khi kiểm tra dữ liệu, đặt trạng thái hiển thị là *đã duyệt* rồi bật **Hiển thị**. Hai công tắc này độc lập với nhau.

```json
{
  "schema": 1,
  "host": "example.vn",
  "paths": ["/danh-muc/rau-cu"],
  "stores": [{ "code": "web-default", "name": "Example", "region": "HCM", "channel": "online", "branchVerified": false }],
  "maxPages": 5, "minDelaySeconds": 5, "maxItemsPerPage": 50, "scheduleTime": "05:30",
  "css": {
    "item": "li.product-card", "sku": "@data-sku", "name": ".product-name",
    "price": ".price-now", "listPrice": ".price-old", "stock": ".stock",
    "inStockText": "còn hàng", "outOfStockText": "hết hàng", "link": "a@href"
  }
}
```

Cú pháp selector:
- `sel` lấy nội dung chữ;
- `sel@attr` lấy thuộc tính;
- `@attr` lấy thuộc tính của chính phần tử item.

Selector sai cú pháp bị từ chối với lỗi 422 trên đúng trường đó.

### 3.3 Adapter riêng (cần code)
1. Implement `IGrocerySourceAdapter` (`AdapterKey`, `ParserVersion`, `IsProductUrl`, `Parse`) theo mẫu `JsonLdAdapter` hoặc `CssSelectorAdapter`.
2. Thêm fixture HTML và test vào `tests/LHT.Tests`, sau đó publish lại worker.
3. Nguồn nào trỏ tới `adapterKey` chưa có chỉ lỗi `ADAPTER_MISSING` cho riêng nguồn đó; worker vẫn chạy bình thường.
4. Nguồn cũ thiếu cấu hình được đánh dấu "cần cấu hình" và không bao giờ mặc định dùng WinMart.

### 3.4 Quay lại phiên bản cũ (rollback)
Rollback kích hoạt lại một phiên bản đã từng chạy thử thành công. Hệ thống ghi lại người thực hiện và thời điểm, và không xoá giá cũ.
Trước mỗi lần ghi, worker kiểm tra lại hai điều: nguồn còn bật, và phiên bản cấu hình chưa đổi. Nếu một trong hai đã thay đổi, job dừng mà không ghi.

### 3.5 Nhập CSV
Quản trị → Nhập CSV. Cột: `source, store, storeName, region, channel, sku, name, packQuantity, unit, priceVnd, observedAt, availability, product`.
Mẫu: `server/tests/LHT.Tests/Fixtures/Grocery/sample-prices.csv`.

## 4. Triển khai Windows Server (làm sau, do chủ máy chủ thực hiện)

Trên Linux:
```bash
bash scripts/publish-grocery-win.sh   # → artifacts/grocery/LinTinGrocery-win-x64-<commit>.zip + .sha256
```
Gói build ở chế độ self-contained win-x64 và không chứa `appsettings.Development.json`, file pdb hay log. `ConnectionStrings.Default` để trống.

Trên máy chủ:
1. Áp dụng migration `DiChoTheoNganSach` cho DB production bằng quy trình hiện có của API (BuildBE). Worker không tự chạy migration.
2. Tạo login SQL riêng, chỉ có quyền `db_datareader` và `db_datawriter`, không dùng `sa`. Nếu muốn, có thể dùng Windows auth cho `NT SERVICE\LinTinGrocery`.
3. Chạy `BuildGroceryWorker.bat install`, hoặc giải nén ZIP và chạy `Install-LinTinGrocery.ps1` với quyền Administrator. Thư mục mặc định là `D:\LinTinGrocery`.
4. Tạo `D:\LinTinGrocery\appsettings.Production.json`. Các bản cập nhật sau giữ nguyên file này. Nếu chưa có, `Install-`/`Update-LinTinGrocery.ps1` tự tạo từ `ConnectionStrings:Default` của API (`-ApiConfig`, mặc định `D:\BuildApiApp\appsettings.Production.json`) — tức dùng chung tài khoản SQL với API. Muốn tách login riêng: sửa `User Id`/`Password` trong file này rồi khởi động lại dịch vụ.
   ```json
   {
     "ConnectionStrings": { "Default": "Server=.\\SQLEXPRESS;Database=QuanLy;User Id=lintin_grocery;Password=<mật khẩu riêng>;TrustServerCertificate=True" },
     "Grocery": { "ApprovedHosts": ["winmart.vn"], "BlockedHosts": [] }
   }
   ```
   Từ V3: `ApprovedHosts` chỉ dùng để chuyển một lần sang chính sách miền SQL (API làm lúc khởi động) và cho `probe` độc lập. Duyệt / thu hồi miền làm trong app. `BlockedHosts` là danh sách cấm cấp máy chủ, luôn được ưu tiên.
5. Khởi động service, rồi theo dõi bằng `Status-LinTinGrocery.ps1` và log ở `D:\LinTinGrocery\logs\grocery-yyyyMMdd.log` (giữ 14 ngày).
6. Lần sau chỉ cần chạy `BuildGroceryWorker.bat`. Lệnh này cập nhật, kiểm tra SHA-256 và tự rollback nếu cài lỗi.
   Ngoài ra có `Stop-` và `Uninstall-LinTinGrocery.ps1`.

`BuildBE.bat`, `BuildFE.bat` và ứng dụng IIS không thay đổi.

## 5. Báo cáo thử nghiệm (13/12/2026)

### 5.1 Offline (fixture, GIẢ LẬP — không phải dữ liệu thật)
`grocery.sh offline --budget 150000` (exit 0):

| Cửa hàng | Tổng giỏ |
|---|---|
| Chợ mẫu A Q3 | 51.000đ |
| Chợ mẫu A Q1 | 52.000đ |
| Chợ mẫu B | 72.000đ |

Tất cả đều đủ món.

### 5.2 Live probe (dry-run, không ghi SQL, 11:14 UTC, giãn cách 5 giây)

| Nguồn | Kết quả | Ghi chú |
|---|---|---|
| WinMart | 20/20 trang OK, exit 0 | Phạm vi `web-default`, **chưa xác minh chi nhánh**. Ví dụ: trứng Dabaco 10 quả 38.700; O'LALA 10 quả 39.000; đậu hũ Tafu 300g 11.000; heo xay 156.900/kg; gạo ST25 5kg 189.000 |
| GO! | Trả về `PLACEHOLDER_DATA`, exit 4 | HTML chỉ có dữ liệu giữ chỗ; cần JavaScript |
| Bách Hoá Xanh | Trả về `NO_PRODUCT_DATA` (HTTP 200), exit 4 | HTML chỉ có khung trang; cần JavaScript |

### 5.3 Dev DB (`LinTin_Grocery_Dev`)
- `sync-dev` WinMart chạy 2 lần:
  - lần 1: chạy thử 10/10 → kích hoạt v1 → 20/20 món, ghi 20 dòng lịch sử;
  - lần 2: 20/20 món, lịch sử **+0**.
- Fixture chạy 2 lần:
  - lần 1: 0→7;
  - lần 2: trả về 304, +0;
  - thêm chi nhánh Q3: cùng 7 sản phẩm, có thêm 5 giá riêng theo chi nhánh.
- Migration trên **bản sao** dữ liệu dev `LHT_Money`:
  - số dòng các bảng cũ không đổi, có thêm 12 bảng `DiCho*`;
  - Down rồi Up chạy sạch;
  - bản sao đã xoá sau khi kiểm tra.
- Kiểm tra end-to-end qua API trên DB dev:
  - người dùng thường gọi API quản trị → 403;
  - tạo nguồn với host chưa duyệt hoặc selector sai → 422;
  - chạy thử (worker nhận job trong khoảng 1 giây) → báo cáo 7 OK, 1 PRICE_INVALID, 0 giá được ghi;
  - chạy ngay 2 lần → trả về cùng jobId;
  - gợi ý 150.000đ cho 2 người × 3 bữa → 132.000đ (dữ liệu fixture);
  - tạo đúng 1 giao dịch; lần thứ hai → 409.

### 5.4 Chưa xác minh
- Điều khoản sử dụng dữ liệu của WinMart và giá theo chi nhánh (hiện chỉ có giá web chung).
- GO! và Bách Hoá Xanh: chưa có dữ liệu thật vì cần JavaScript; dự án không dùng trình duyệt tự động hay API nội bộ.
- Các script PowerShell chưa chạy được trên Windows thật (Linux không có pwsh).
- **Chưa có số liệu ổn định qua nhiều ngày.** Mới chạy thử trong 1 ngày.
