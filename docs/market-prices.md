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
| SJC / DOJI / PNJ / Bảo Tín Minh Châu (vàng) | **Quản trị viên nhập** | Không lấy tự động: SJC chặn truy cập tự động bằng Cloudflare; DOJI, PNJ, BTMC nạp giá qua API nội bộ không công bố. Theo plan không vượt chặn, không dùng API ẩn. App ghi rõ "quản trị viên nhập theo bảng công bố của …". |
| Petrolimex / PVOIL (xăng dầu) | **Quản trị viên nhập** | Petrolimex đăng bảng giá dạng ảnh, còn popup giá dùng API nội bộ có mã hoá phiên. Văn bản điều hành của Bộ Công Thương là ảnh scan. Lý do và cách làm như nhóm Vàng. |

Thêm một nguồn mới gồm ba bước:
1. Viết một lớp `IMarketQuoteProvider`.
2. Đăng ký lớp đó trong `Program.cs` và thêm mã nguồn vào danh sách `["vcb","erapi",...]` truyền cho `MarketConfig`.
3. Bật nguồn trong appsettings.

Chỉ làm khi đã có điều khoản cho phép dùng nguồn đó.

## Vàng và xăng dầu: quản trị viên nhập giá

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
  - Nguồn nhập tay (vàng, xăng) không có gì để lấy nên nút bỏ qua.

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
  - Chỉ gọi 2 URL HTTPS cố định, không theo chuyển hướng.
  - Giới hạn phản hồi 2 MB; XML cấm DTD.
  - Log chỉ ghi mã lỗi ngắn, không ghi nội dung nguồn trả về.
- **Xoá tài khoản:** không ảnh hưởng, vì bảng Thị trường không có cột người dùng.

## Test

| File | Nội dung |
|---|---|
| `server/tests/LHT.Tests/MarketPricesTests.cs` | Phần thuần: cấu hình (BE03, FX02), bộ đọc VCB/ER (FX05–07, FX11, FX12, S05, S17), đơn vị vàng (G02–G04), giãn cách khi lỗi. Phần tích hợp SQL Server: S02–S04, S06–S08, S10, S12, S13, FX01, FX02, FX04, FX09, FX15, FX18, BE05, lịch sử. |
| `server/tests/LHT.Tests/MarketGoodsTests.cs` | Danh mục vàng/xăng (BE03), G01, G03, G05–G08, G10, F01, F02, F04–F08, F11, BE08, giá lệch cần xác nhận, dòng sai bị từ chối, capability định giá. |
| `app/test/market_test.dart` | FX03 (tìm yen/yên), định dạng, U01, U02, U05–U08, U11, U12, U14, U15, BE02, BE06, BE07, S10; vàng/xăng: G02, G12, F05, F09, F10, tab Vàng/Xăng, chi tiết xăng (máy tính), chênh lệch mua – bán. |

## Chưa làm / giới hạn

- Vàng, xăng dầu chưa lấy tự động được (xem bảng nguồn); giá cần quản trị viên nhập. Khi có nguồn được phép tích hợp: viết một lớp `IMarketQuoteProvider` cho nguồn đó (không có `IsManual`) và thêm vào `Sources`.
- Chưa có giá vàng thế giới XAU/USD (G09), vì chưa có feed hợp lệ.
- Cảnh báo ngưỡng giá (P1) chưa làm. Cần hạ tầng đẩy thông báo và cấu hình theo người dùng, nhưng plan cấm cấu hình Thị trường cá nhân khi chưa được chấp thuận.
- Chưa có ETag. App so sánh `version` và đệm 60 giây trên máy chủ.
- Chưa đo hiệu năng trên thiết bị thật.
