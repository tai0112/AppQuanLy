# Nhận diện hoá đơn / biên lai (Smart Receipt Recognition 2.0)

Đọc chữ bằng Google ML Kit **trên máy**. Phần hiểu chứng từ là Dart thuần. Không gửi ảnh hay chữ đi đâu, không thêm quyền, không đổi cơ sở dữ liệu hay API.

## Luồng

```
Camera (chế độ hoá đơn: ảnh gốc, không cắt) / Thư viện / Quét ảnh
  → OcrService.scanImagePath   (ML Kit, dùng lại bộ nhận dạng, chạy lần lượt, tự đóng sau 45 giây rảnh)
  → layoutText(OcrLineBox…)    (ghép dòng theo hàng: nhãn trái + giá trị phải)   lib/data/ocr_layout.dart
  → ReceiptReader.read         (tách thẻ → chấm điểm → ngày → chiều tiền)          lib/data/receipt_reader.dart
  → OcrResult                  (0..n giao dịch, cảnh báo)                          lib/data/ocr.dart
  → TransactionEditPage._scanPhotos / _applyReceipt → người dùng bấm Lưu
```

## Quy tắc chính

- **Số tiền**
  - Đoạn có nhãn số dư, tài khoản, mã GD, tham chiếu, điện thoại, OTP không bao giờ thành số tiền. Ngoại lệ: số có dấu `+`/`-` gắn trực tiếp, vd SMS `SD TK … +2,000,000VND`.
  - Dòng chứa nhiều nhãn được cắt thành từng đoạn. Ví dụ `Số tiền GD: -90,000 Số dư: …` thành hai đoạn.
  - Không có ứng viên điểm dương thì để trống.
  - Hai số điểm ngang nhau mà không có nhãn mạnh thì để trống, kèm cảnh báo `ambiguousAmount`.
  - Số tiền bằng chữ lệch với số thì kèm cảnh báo `wordsMismatch` và không tự điền.
  - Dưới 1.000 chỉ nhận khi có đơn vị và nhãn rõ. Trên 500 triệu chỉ nhận khi có phân tách hàng nghìn kèm đơn vị hoặc nhãn.
  - Ngoại tệ (USD, EUR, …) giữ phần thập phân. Trường hợp mơ hồ như `1.234 USD` thì không đoán.
- **Nhiều giao dịch trong một ảnh**
  - Tách thẻ theo tiêu đề thẻ lặp lại ("xin thông báo"), rồi theo "Thời gian giao dịch" hoặc "Số tiền GD" lặp lại.
  - Với danh sách lịch sử, mỗi dòng số tiền có dấu là một giao dịch.
  - Mỗi trường chỉ đọc trong phần của nó. Thẻ thiếu số tiền được đếm vào `incomplete`.
  - Có từ 2 giao dịch đầy đủ trở lên thì form hiện bảng cho người dùng chọn một. Không cộng dồn, không tạo hàng loạt.
- **Ngày giờ**
  - Thứ tự ưu tiên: nhãn giao dịch > nhãn ngày khác > ngày không nhãn > tiêu đề nhóm ("Hôm nay").
  - Bỏ qua hạn thanh toán, ngày in, kỳ hoá đơn, ngày nằm trong mã tham chiếu, ngày không hợp lệ (31/02), ngày tương lai (quá 2 ngày tới).
  - Không lấy giờ ở dòng đầu ảnh (thanh trạng thái).
  - `hasTime` phân biệt 00:00 thật với chứng từ chỉ có ngày.
- **Chiều tiền** (`inflow` / `outflow` / `unknown`)
  - Thứ tự xét: dấu của đúng số tiền đã chọn > nhãn ghi nợ/ghi có trong cùng đoạn > từ khoá ngoài phần nội dung chuyển khoản. Hoá đơn mua hàng tính là tiền ra.
  - Dấu và nhãn mâu thuẫn thì `unknown`, kèm cảnh báo `directionConflict`.
  - Nạp/rút ví và yêu cầu thanh toán thì `unknown`.
- **Cảnh báo:** `failed`, `pending`, `unpaid` chặn tự điền số tiền. `refund`, `walletMove` chặn tự đổi loại giao dịch.

## Áp vào form

- **Không tự cộng nhiều ảnh**
  - Các ảnh cùng số tiền (vd hoá đơn + biên lai của một khoản) thì dùng số đó.
  - Các ảnh khác số tiền thì không tự điền; hiện chip "Gộp N ảnh = …" để người dùng tự chạm.
  - Gỡ ảnh không làm đổi số tiền.
- **Người dùng thắng**
  - Số tiền, ngày, loại đã sửa (kể cả trong lúc đang đọc) thì không bị ghi đè.
  - Kết quả về muộn (sau khi Dừng, Lưu, hoặc đã quét lượt mới) bị bỏ qua.
- **Thu / Chi**
  - Tự đổi theo cả hai chiều chi ↔ thu khi đủ cả 4 điều kiện: giao dịch mới; loại vẫn là mặc định (mở từ nút "+" chung, chưa bấm nút loại); danh mục không do người dùng chọn; không có cảnh báo hoàn tiền hay nạp/rút ví.
  - Không đủ điều kiện thì hiện "Ảnh cho thấy tiền vào/ra" kèm nút "Đổi sang Thu/Chi".
  - Mở từ nút "Khoản thu" / "Khoản chi" ở lịch (`preset['typeChosen']`) được tính là người dùng đã chọn loại.
- **Sửa giao dịch cũ:** chỉ hiện gợi ý; không tự đổi số tiền, ngày, loại, ghi chú hay danh mục.
- **Chống trùng**
  - Ảnh trùng nội dung (chữ ký: độ dài + băm mẫu byte) thì không quét lại và không đính kèm lần hai.
  - Cảnh báo "Có thể trùng" (không chặn lưu) khi một giao dịch đã có chứa cùng mã tham chiếu, hoặc trùng cả loại, số tiền và ngày.

## Test

| File | Nội dung |
|---|---|
| `test/receipt_smart_test.dart` | 76 ca theo mã nghiệm thu (B/D/M/PASTE) — văn bản tổng hợp, đã che danh tính |
| `test/receipt_form_test.dart` | 16 ca luồng form với OCR giả (`OcrService.debugScan`, `debugPickPhotos`) |
| `test/ocr_layout_test.dart` | ghép theo bố cục bằng khung bao giả, định dạng tệp |
| `test/ocr_test.dart`, `test/receipt_reader_test.dart` | 21 ca cũ (không hồi quy) |
| `test/receipt_bench_test.dart` | chấm trên bộ dữ liệu ngoài, chỉ chạy khi đặt `LHT_RECEIPT_BENCH`; đặt thêm `LHT_RECEIPT_BENCH_MIN=<%>` để chặn hồi quy |

**Tái hiện một ảnh lỗi:** chép văn bản OCR (đã xoá số tài khoản, tên, số dư thật) thành một ca trong `receipt_smart_test.dart`, rồi gọi `ReceiptReader.read(text, now: …)`. Nếu nghi lỗi ở thứ tự dòng thì dựng `OcrLineBox` và gọi `OcrNumberParser.parseLayout`.

## Chưa nghiệm thu / giới hạn

- Chưa chạy ML Kit thật trên điện thoại vì máy dev không có thiết bị hay trình giả lập. Các test dùng văn bản và khung bao giả lập, không chứng minh ML Kit đọc đúng.
- Chưa có số đo độ chính xác hay thời gian (p50/p95) trên ảnh thật. Bộ dữ liệu benchmark không có trên máy.
- Chưa hỗ trợ dán ảnh từ bộ nhớ tạm, vì app chưa có lối vào này. Ảnh chụp màn hình chọn từ thư viện đi chung một đường đọc.
- Chưa làm: ghép số cuối tài khoản với tài khoản trong app, chống trùng lưu trên server, học danh mục theo cửa hàng, tách hai hoá đơn giấy nằm cạnh nhau trong một ảnh.
