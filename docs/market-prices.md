# Thị trường: tỷ giá, giá vàng, giá xăng dầu

Giá công khai được dùng chung cho mọi người dùng. Toàn bộ cấu hình nằm ở **máy chủ**, mục `MarketPrices` trong appsettings (hoặc biến môi trường `MarketPrices__...`). App chỉ đọc dữ liệu:
- Không có danh sách theo dõi cá nhân.
- Không có màn hình cấu hình Thị trường.
- App không gọi trực tiếp tới nguồn giá.
- Dữ liệu Thị trường không đi qua đồng bộ.

## Luồng

```
MarketPriceWorker (mỗi IntervalMinutes)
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
| SJC / DOJI / PNJ (vàng) | **Chưa tích hợp** | Chưa tìm được nguồn công khai có điều khoản cho phép. Nhóm Vàng tắt, app hiện "chưa khả dụng" kèm link trang chính thức. |
| Petrolimex / Bộ Công Thương (xăng dầu) | **Chưa tích hợp** | Tương tự nhóm Vàng. |

Thêm một nguồn mới gồm ba bước:
1. Viết một lớp `IMarketQuoteProvider`.
2. Đăng ký lớp đó trong `Program.cs` và thêm mã nguồn vào danh sách `["vcb","erapi",...]` truyền cho `MarketConfig`.
3. Bật nguồn trong appsettings.

Chỉ làm khi đã có điều khoản cho phép dùng nguồn đó.

## Cấu hình (ví dụ đang chạy)

```json
"MarketPrices": {
  "Enabled": true, "IntervalMinutes": 60, "RetentionDays": 365,
  "Fx": { "Enabled": true, "BaseCode": "VND", "Codes": ["USD","EUR","JPY", "..."], "PreferredSide": "sell", "Sources": ["vcb","erapi"], "StaleAfterMinutes": 240 },
  "Gold": { "Enabled": false, "Sources": [], "OfficialUrl": "https://sjc.com.vn/gia-vang-online" },
  "Fuel": { "Enabled": false, "Sources": [], "Regions": ["1","2"], "OfficialUrl": "https://www.petrolimex.com.vn" },
  "Home": { "FxEnabled": true, "FxLimit": 4, "Order": ["fx","gold","fuel"] }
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
- **An toàn khi gọi nguồn:**
  - Chỉ gọi 2 URL HTTPS cố định, không theo chuyển hướng.
  - Giới hạn phản hồi 2 MB; XML cấm DTD.
  - Log chỉ ghi mã lỗi ngắn, không ghi nội dung nguồn trả về.
- **Xoá tài khoản:** không ảnh hưởng, vì bảng Thị trường không có cột người dùng.

## Test

| File | Nội dung |
|---|---|
| `server/tests/LHT.Tests/MarketPricesTests.cs` | Phần thuần: cấu hình (BE03, FX02), bộ đọc VCB/ER (FX05–07, FX11, FX12, S05, S17), đơn vị vàng (G02–G04), giãn cách khi lỗi. Phần tích hợp SQL Server: S02–S04, S06–S08, S10, S12, S13, FX01, FX02, FX04, FX09, FX15, FX18, BE05, lịch sử. |
| `app/test/market_test.dart` | FX03 (tìm yen/yên), định dạng, U01, U02, U05–U08, U11, U12, U14, U15, BE02, BE06, BE07, S10. |

## Chưa làm / giới hạn

- Vàng, xăng dầu: chưa có nguồn được duyệt (blocker). Các ca G01, G05–G14, F01–F11 chưa nghiệm thu.
- Chưa làm: định giá tài sản vàng trong Tài sản ròng, máy tính chi phí nhiên liệu, cảnh báo ngưỡng giá (thuộc P1). Đã có máy tính quy đổi ngoại tệ.
- Chưa có ETag. App so sánh `version` và đệm 60 giây trên máy chủ.
- Chưa đo hiệu năng trên thiết bị thật.
