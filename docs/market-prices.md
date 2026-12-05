# Thị trường: tỷ giá, giá vàng, giá xăng dầu

Giá công khai được dùng chung cho mọi người dùng. Toàn bộ cấu hình nằm ở **máy chủ**, mục `MarketPrices` trong appsettings (hoặc biến môi trường `MarketPrices__...`). App chỉ đọc dữ liệu:
- Không có danh sách theo dõi cá nhân.
- Không có màn hình cấu hình Thị trường.
- App không gọi trực tiếp tới nguồn giá.
- Dữ liệu Thị trường không đi qua đồng bộ.

## Luồng

```
MarketPriceWorker (xét mỗi phút; nguồn nào đã qua IntervalMinutes = 30 phút kể từ lần lấy gần nhất thì lấy lại)
  → MarketRefreshService: mỗi nguồn chạy riêng (khoá giữa các luồng, giãn cách khi lỗi, tôn trọng Retry-After)
      → IMarketQuoteProvider: VcbMarketProvider / ErApiMarketProvider → FxFeedClient (đệm chung với job tỷ giá hạch toán)
  → bảng ThiTruongMaGia / ThiTruongLichSuGia / ThiTruongNguon   (chỉ thêm dòng khi giá đổi)
App: GET /api/v1/market/config | latest | history/{id}?side=&days= | status   (chỉ đọc, cần đăng nhập)
  → MarketRepository: dùng bản lưu trên máy trước (meta 'market.cache'), rồi làm mới ở nền (tối thiểu 5 phút một lần)
  → /market (3 tab), /market/:id (biểu đồ bậc thang, quy đổi thử), khối trang chủ nằm sau khối "Tỷ giá"
```

## Nguồn dữ liệu (kiểm tra ngày 05/12/2026)

| Nguồn | Trạng thái | Ghi chú |
|---|---|---|
| Vietcombank XML `portal.vietcombank.com.vn/.../pXML.aspx` | Đang dùng (code đã có từ trước) | XML ghi "For reference only. Only one request every 5 minutes"; máy chủ gọi tối đa 1 lần mỗi 10 phút. Có 3 loại giá: mua tiền mặt, mua chuyển khoản, bán; ô "-" nghĩa là không niêm yết. Thẻ `DateTime` là giờ tạo trang (đổi theo mỗi lần gọi) nên chỉ lưu giờ máy chủ quan sát (`observed`). **Chưa có văn bản cho phép tái sử dụng.** |
| ExchangeRate-API `open.er-api.com/v6/latest/USD` | Đang dùng, ghi là **tỷ giá tham chiếu** | Bắt buộc ghi công: "Rates By Exchange Rate API". Cập nhật mỗi ngày (giờ công bố lấy từ `time_last_update_unix`). Đổi gốc VND sang gốc USD vì gốc VND chỉ có khoảng 2 chữ số có nghĩa (AUD lệch khoảng 2,4%). |
| SJC `sjc.com.vn/GoldPrice/Services/PriceService.ashx` (vàng) | **Tự động** (từ 05/12/2026) | JSON mà chính trang bảng giá SJC dùng. robots.txt ghi `Allow: /GoldPrice/` và `Content-Signal: use=reference`. Giá VND/lượng theo chi nhánh; `latestDate` là giờ SJC công bố (giờ VN). Cloudflare của SJC chỉ chặn request không có header `Accept`; máy chủ gửi header chuẩn, **không giải thử thách**. Nếu bị thử thách thì báo lỗi `BLOCKED` / `HTTP_403` và giữ giá cũ. **Máy chủ Windows thật bị chặn (403)**, nên mặc định tắt: sản phẩm SJC vẫn để trong `Products`, muốn bật thì thêm `sjc` vào `Gold.Sources`. |
| Bảo Tín Minh Châu `btmc.vn` (vàng) | **Tự động, mặc định** (từ 05/12/2026) | Bảng `bd_price_home` trên trang chủ là HTML máy chủ trả sẵn (IIS, không có Cloudflare); robots.txt cho phép "/". "ĐVT 1 = 1.000 VNĐ", giá theo **chỉ**; giờ công bố lấy từ "Cập nhật lúc …". Có cả **vàng miếng SJC**, nên dùng được khi máy chủ bị Cloudflare của SJC chặn. Tên thô = "tên + hàm lượng" (vd `VÀNG MIẾNG SJC 999.9`). |
| DOJI / PNJ (vàng) | Quản trị viên nhập (tắt mặc định) | Chỉ có API riêng cần khoá cấp cho đối tác. Không dùng khoá của người khác. |
| Saigon Petro `saigonpetro.com.vn` (xăng dầu) | **Tự động** (từ 05/12/2026) | Dải "Giá bán lẻ xăng, dầu" trên trang chủ là HTML máy chủ trả sẵn; robots.txt không cấm. Có 4 mặt hàng, giá vùng 1, không có giờ công bố (lưu giờ máy chủ ghi nhận). Trang đổi giao diện thì báo `SCHEMA` và giữ giá cũ. |
| Petrolimex / PVOIL (xăng dầu) | Quản trị viên nhập (tắt mặc định) | Petrolimex đăng bảng giá dạng ảnh, popup giá dùng API nội bộ có mã hoá phiên. PVOIL chặn truy cập tự động bằng Cloudflare. |

Thêm một nguồn mới gồm ba bước:
1. Viết một lớp `IMarketQuoteProvider`.
2. Đăng ký lớp đó trong `Program.cs` và thêm mã nguồn vào danh sách `["vcb","erapi",...]` truyền cho `MarketConfig`.
3. Bật nguồn trong appsettings.

Chỉ làm khi đã có điều khoản cho phép dùng nguồn đó.

## Vàng và xăng dầu tự động: ghép theo danh mục

- Nguồn tự động (`ManualMarketSources.All` có `Auto: true`: `sjc`, `saigonpetro`) dùng **chung danh mục** `Gold.Products` / `Fuel.Products` với nguồn nhập tay.
- Mỗi sản phẩm thêm hai trường:
  - `Match`: tên sản phẩm đúng như trên bảng nguồn, vd `"Vàng SJC 1L, 10L, 1KG"`. So sánh không phân biệt hoa thường, dấu hay khoảng trắng; rỗng thì dùng `Name`.
  - `RegionNames`: mã vùng → tên chi nhánh trên nguồn, vd `{ "HCM": "Hồ Chí Minh", "HN": "Miền Bắc" }`. Nguồn không chia vùng (Saigon Petro) thì giá gán cho vùng duy nhất khai báo.
- Dòng nguồn không khớp sản phẩm nào bị bỏ, không tự sinh mã lạ. Không khớp được dòng nào thì báo lỗi `NO_MATCH`; khi nguồn đổi tên sản phẩm, sửa `Match` trong cấu hình rồi khởi động lại, không cần sửa code.
- Sản phẩm của nguồn chưa có trong `Sources` không còn là lỗi cấu hình: chỉ cảnh báo trong log và tạm ẩn.
- Mã chuỗi giữ nguyên (`gold:sjc:SJC_1L:HCM`), nên giá SJC đã nhập tay trước đây nối tiếp vào lịch sử tự động.
- Nút "Lấy giá ngay" giờ áp dụng cho cả tab Vàng và Xăng dầu.
- Muốn dùng lại nguồn nhập tay (vd Petrolimex vùng 1 + 2): thêm `petrolimex` vào `Fuel.Sources` và khai báo sản phẩm của nó. Màn quản trị "Nhập giá vàng, xăng dầu" chỉ hiện nguồn nhập tay.

## Vàng và xăng dầu: quản trị viên nhập giá (nguồn không tự động)

- **Danh mục ở máy chủ:** `Gold.Products` / `Fuel.Products` khai báo từng sản phẩm, đúng thứ tự hiển thị. Mỗi sản phẩm gồm:
  - `Source`: thương hiệu, một trong `ManualMarketSources`;
  - `Code`: mã ổn định;
  - `Name`;
  - `Regions`: khu vực hoặc vùng theo bảng nguồn;
  - `Unit`: `luong`/`chi`/`g` hoặc `lit`/`kg`;
  - `Sides`: vàng `buy`/`sell`, xăng dầu `retail`;
  - `Active`.

  Cùng tên nhưng khác thương hiệu hoặc khác vùng là các chuỗi giá riêng, không ghép lịch sử. Đổi đơn vị niêm yết thì phải dùng mã mới; máy chủ từ chối ghép chuỗi khác đơn vị.
- **Nhập giá:** app → Cài đặt → Quản trị → "Nhập giá vàng, xăng dầu" (`/admin/market`). Cần quyền `QUAN_TRI.GIA_THI_TRUONG`; chức năng này được seed và ADMIN có sẵn.
  - API: `GET /api/v1/market/admin/entry?kind=gold|fuel` và `POST /api/v1/market/admin/quotes`.
  - Chỉ nhận sản phẩm, vùng và loại giá có trong danh mục; giá phải > 0.
  - Có giờ nguồn công bố. Xăng dầu có thêm giờ áp dụng: nếu ở tương lai thì giá vào mục "sắp áp dụng" và giá hiện hành giữ nguyên tới giờ đó.
  - Giá lệch quá `MaxDeviationPct` so với lần trước sẽ không được lưu cho tới khi quản trị viên xác nhận lại (chống gõ nhầm số).
  - Màn này không sửa cấu hình. Người dùng thường nhận 403.
- **Hiển thị:**
  - Vàng hiện theo `Gold.DisplayUnit`. Máy chủ quy đổi từ đơn vị niêm yết (1 lượng = 10 chỉ = 37,5 g) và lưu nguyên giá gốc.
  - Mazut tính theo kg, không quy đổi sang lít.
  - Freshness theo `StaleAfterMinutes` của từng nhóm, tính từ lần nhập gần nhất.
- **Máy tính chi phí xăng** (chi tiết sản phẩm tính theo lít): số lít × giá, hoặc km × lít/100 km × giá. Chỉ tính thử.
- **Định giá vàng trong Tài sản ròng:** bật bằng `Gold.ValuationEnabled` (máy chủ trả capability `goldValuation`).
  - Hiện ở trang chi tiết tài sản nhóm "Vàng, trang sức": người dùng chọn sản phẩm, nhập khối lượng, xem giá trị theo giá **mua vào** rồi xác nhận.
  - Mỗi lần xác nhận chỉ thêm một bản định giá mới (có ghi chú nguồn và thời điểm). Không tạo giao dịch, không tự cập nhật về sau, mốc lịch sử cũ giữ nguyên.
  - Thiếu giá mua vào hoặc khác loại tiền thì không cho lưu, không bao giờ ghi 0.

## Cấu hình (ví dụ đang chạy)

```json
"MarketPrices": {
  "Enabled": true, "IntervalMinutes": 30, "ManualCooldownMinutes": 5, "RetentionDays": 365,
  "Fx": { "Enabled": true, "BaseCode": "VND", "Codes": ["USD","EUR","JPY", "..."], "PreferredSide": "sell", "Sources": ["vcb","erapi"], "StaleAfterMinutes": 240 },
  "Gold": { "Enabled": true, "Sources": ["sjc","doji","pnj"], "DisplayUnit": "luong", "StaleAfterMinutes": 1440, "MaxDeviationPct": 10, "ValuationEnabled": true,
            "Products": [ { "Source": "sjc", "Code": "SJC_1L", "Name": "Vàng miếng SJC 1L, 10L, 1KG", "Regions": ["HCM","HN"], "Unit": "luong" }, "..." ] },
  "Fuel": { "Enabled": true, "Sources": ["petrolimex"], "StaleAfterMinutes": 10080, "MaxDeviationPct": 15,
            "Products": [ { "Source": "petrolimex", "Code": "RON95_III", "Name": "Xăng RON 95-III", "Regions": ["1","2"], "Unit": "lit" }, "..." ] },
  "Home": { "FxEnabled": true, "GoldEnabled": true, "FuelEnabled": true, "FxLimit": 4, "GoldLimit": 2, "FuelLimit": 3, "Order": ["fx","gold","fuel"] }
}
```

- **Thứ tự và nguồn:**
  - `Codes` quyết định thứ tự hiển thị.
  - Mỗi mã lấy từ nguồn đầu tiên trong `Sources` có niêm yết mã đó.
  - Mã không nguồn nào có thì nằm trong `missing`. App hiện "Chưa có nguồn hợp lệ cho …", không giả tỷ giá 1:1.
- **Danh sách rỗng** nghĩa là không công bố mã nào, không hiểu thành "tất cả".
- **Cấu hình sai:** các lỗi sau sẽ bị ghi log và máy chủ giữ cấu hình hợp lệ gần nhất:
  - mã trùng, mã lạ, đồng đối chiếu nằm trong danh sách;
  - nguồn chưa có adapter;
  - giới hạn ngoài khung cho phép.

  Nếu sai ngay khi khởi động thì Thị trường bị tắt.
- **Đổi cấu hình:** khởi động lại máy chủ là app nhận phiên bản mới (`version` đổi), không cần phát hành app mới.
- **`BaseCode` khác VND:**
  - Tỷ giá chéo được tính bằng (VND/A) ÷ (VND/B), cùng nguồn, theo giá chuyển khoản hoặc tham chiếu.
  - App ghi rõ "Tham chiếu (tính chéo)".
  - Không tính chéo giá mua/bán.

## Lịch lấy giá và nút "Lấy giá ngay"

- **Lịch tự động:** job xét mỗi phút một lần. Nguồn tự động (Vietcombank, ExchangeRate-API) được lấy lại khi đã qua `IntervalMinutes` (mặc định 30 phút) tính từ **lần lấy gần nhất**.
- **Nút "Lấy giá ngay":**
  - Nằm trên trang Thị trường và chỉ hiện ở tab có nguồn tự động.
  - Nút gọi `POST /api/v1/market/refresh`. Máy chủ lấy nguồn ngay, sau đó app tải lại dữ liệu và báo kết quả: số giá thay đổi, nguồn nào đang lỗi, hoặc "bấm lại được lúc HH:mm".
  - Mỗi nguồn phải cách lần lấy trước tối thiểu `ManualCooldownMinutes` (mặc định 5 phút). Lý do: Vietcombank yêu cầu ≥ 5 phút giữa hai lần gọi, nên giới hạn này chặn bấm dồn làm nguồn chặn máy chủ. Bộ đệm Vietcombank vì thế cũng là 5 phút.
  - Lượt bấm tay cũng tính là "lần lấy gần nhất", nên lịch 30 phút được tính lại từ lúc bấm.
  - ExchangeRate-API chỉ cập nhật mỗi ngày nên vẫn dùng bộ đệm 6 giờ.
  - Nguồn nhập tay (DOJI, PNJ, BTMC, Petrolimex, PVOIL nếu bật) không có gì để lấy nên nút bỏ qua.

## Quy tắc dữ liệu

- **Lịch sử chỉ thêm:**
  - Giá không đổi thì không thêm dòng (không tạo điểm giả).
  - Giá đổi thì thêm dòng mới.
  - Biểu đồ vẽ dạng bậc thang, kèm một điểm "đầu kỳ" ngay trước khoảng đang xem.
- **Nguồn lỗi hoặc trả lô rỗng:**
  - Giữ dữ liệu cũ; `LastSuccessAt` không bị đổi.
  - App hiện "Dữ liệu cũ" sau `StaleAfterMinutes`.
  - Nguồn này lỗi không chặn nguồn khác.
- **Kỳ trước** là điểm trước đó trong cùng chuỗi (cùng nguồn, cùng mã, cùng loại giá). Không có kỳ trước thì hiện "—".
- **Tách khỏi tỷ giá hạch toán:**
  - Job hạch toán (`AutoExchangeRateService`) giữ nguyên cách làm cũ, nhưng bỏ qua giá có `AsOf` cũ hơn `ExchangeRates:MaxQuoteAgeHours` (mặc định 12 giờ). Nhờ vậy, nguồn lỗi qua đêm không làm giá cũ bị ghi thành tỷ giá hôm nay.
  - Giá thị trường không tạo hay sửa `Currency`/`ExchangeRate`.
- **Xoá lịch sử quá `RetentionDays`:** chạy mỗi ngày một lần; giá mới nhất của mỗi chuỗi luôn được giữ.
- **Transaction:** máy chủ bật `EnableRetryOnFailure`, nên việc ghi lô giá chạy trong `CreateExecutionStrategy()`; mỗi lần thử lại bỏ phần ghi dở của lần trước. Test Thị trường cũng bật chế độ này để giống máy chủ thật.
- **An toàn khi gọi nguồn:**
  - Chỉ gọi 5 URL HTTPS cố định (VCB, ER-API, SJC, BTMC, Saigon Petro), không theo chuyển hướng.
  - Giới hạn phản hồi 2 MB; XML cấm DTD.
  - Log chỉ ghi mã lỗi ngắn, không ghi nội dung nguồn trả về.
- **Xoá tài khoản:** không ảnh hưởng, vì bảng Thị trường không có cột người dùng.

## Test

| File | Nội dung |
|---|---|
| `server/tests/LHT.Tests/MarketPricesTests.cs` | Phần thuần: cấu hình (BE03, FX02), bộ đọc VCB/ER (FX05–07, FX11, FX12, S05, S17), đơn vị vàng (G02–G04), giãn cách khi lỗi. Phần tích hợp SQL Server: S02–S04, S06–S08, S10, S12, S13, FX01, FX02, FX04, FX09, FX15, FX18, BE05, lịch sử. |
| `server/tests/LHT.Tests/MarketGoodsTests.cs` | Danh mục vàng/xăng (BE03), G01, G03, G05–G08, G10, F01, F02, F04–F08, F11, BE08, giá lệch cần xác nhận, dòng sai bị từ chối, capability định giá. |
| `server/tests/LHT.Tests/GoodsFeedTests.cs` | Đọc bảng SJC / Saigon Petro, ghép danh mục (Match, RegionNames, vùng duy nhất), appsettings mặc định hợp lệ và ánh xạ được, trang thử thách → `BLOCKED`. |
| `app/test/market_test.dart` | FX03 (tìm yen/yên), định dạng, U01, U02, U05–U08, U11, U12, U14, U15, BE02, BE06, BE07, S10; vàng/xăng: G02, G12, F05, F09, F10, tab Vàng/Xăng, chi tiết xăng (máy tính), chênh lệch mua – bán. |

## Chưa làm / giới hạn

- Xăng dầu tự động chỉ có giá vùng 1 và 4 mặt hàng của Saigon Petro (không có RON 95-V, dầu hoả, mazut). Vàng tự động: BTMC (mặc định) và SJC (khi máy chủ không bị Cloudflare chặn); DOJI/PNJ cần xin khoá đối tác.
- Chưa có giá vàng thế giới XAU/USD (G09), vì chưa có feed hợp lệ.
- Cảnh báo ngưỡng giá (P1) chưa làm. Cần hạ tầng đẩy thông báo và cấu hình theo người dùng, nhưng plan cấm cấu hình Thị trường cá nhân khi chưa được chấp thuận.
- Chưa có ETag. App so sánh `version` và đệm 60 giây trên máy chủ.
- Chưa đo hiệu năng trên thiết bị thật.
