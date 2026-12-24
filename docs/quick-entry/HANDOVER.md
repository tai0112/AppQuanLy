# Nhập nhanh bằng câu: bàn giao đợt 1A

Người dùng gõ một câu tiếng Việt, app tách thành nhiều giao dịch, người dùng duyệt rồi lưu một lần. Làm trên nhánh `feature/quick-entry-1a` (từ `main` f4e3892), chưa push, chưa merge. **Không đổi máy chủ hay CSDL, không thêm gói, không thêm quyền, không gọi dịch vụ AI.** Giọng nói (1B) và ảnh (đợt sau) chưa làm; lớp nháp đã có sẵn trường nguồn cho hai loại này.

## 1. Mở ở đâu

- **Tổng quan → thẻ "Nhập nhanh"**, ngay dưới "Thao tác nhanh". Người dùng cũ cũng thấy thẻ này. Còn khoản chưa lưu thì thẻ nhắc số khoản, không hiện số tiền.
- **Bản đồ → nơi quen → "Nhập nhiều khoản"**: gắn địa điểm đó cho cả lượt, bỏ được bằng dấu X.
- Route `/tx/quick`, nhận `extra: {'place': (name, lat, lng)}`. Form giao dịch cũ giữ nguyên.

**Tắt:** Cài đặt → Tài chính → "Nhập nhanh bằng câu" (theo máy), hoặc chỉ ẩn thẻ trong Tuỳ chỉnh Tổng quan. Khi tắt, giao dịch đã lưu và bản nháp vẫn còn.

## 2. Ví dụ

| Câu | Kết quả |
|---|---|
| Sáng nay ăn phở 45k, cà phê 30k, đổ xăng 100k bằng BIDV | 3 khoản chi, tổng 175.000đ. Hỏi BIDV áp cho cả 3 hay chỉ khoản xăng; chưa trả lời thì hai khoản đầu chưa lưu được. |
| Hôm qua nhận lương 12tr, mua sách 1,5 triệu | 1 thu, 1 chi, cùng ngày hôm qua |
| 2 ly cà phê 60k lúc 8h30 | 60.000đ, 08:30. "2" là số lượng |
| Chuyển 500k từ BIDV sang ví tiền mặt | 1 giao dịch chuyển khoản, tổng chi không tăng |
| Ăn trưa 50 | Hỏi lại số tiền, không tự đoán 50.000đ |

Toàn bộ ví dụ của kế hoạch nằm trong `app/test/quick_entry_parser_test.dart`.

## 3. Cách hoạt động

- **Phân tích trên máy** (`quick_parser.dart`, Dart thuần). Số tiền, ví hoặc loại không rõ thì để người dùng chọn, kèm lý do ngay trên dòng.
- **Sửa của người dùng thắng**: gõ thêm vào câu không ghi đè trường đã sửa tay.
- **Một đường ghi sổ**: form giao dịch và Nhập nhanh cùng dùng `data/tx_write.dart` để kiểm tra và dựng bản ghi.
- **Chống ghi trùng**: ID dòng chính là ID giao dịch và nằm trong nháp trước khi ghi. Chạm đúp, mở lại app hay thử lại đều dùng ID cũ; máy chủ cập nhật theo ID.
- **Lưu một phần**: báo "Đã lưu 2/3", giữ dòng còn lại; bấm Lưu lần nữa chỉ ghi dòng thiếu.
- **Không chờ mạng**: chỉ đợi đĩa, tối đa 2 giây mỗi lần ghi. Thẻ "Lượt gần nhất" phân biệt đã lưu trên máy, chờ đồng bộ và đã đồng bộ. Khoản bị máy chủ từ chối đưa lại vào nháp được, vẫn với ID cũ.
- **Nghi trùng chỉ cảnh báo**: cùng loại, số tiền, ví và cách nhau không quá 30 phút (giờ ước chừng thì xét cùng ngày). Có "Dùng khoản đã có" và "Vẫn lưu".
- **Vị trí**: không bao giờ tự gắn GPS, kể cả khi mở form đầy đủ từ một dòng.
- **Riêng tư**: nháp, quy tắc phân loại và giờ theo buổi lưu trên máy, tách theo tài khoản, xoá khi đăng xuất. Log chỉ có tên kiểu lỗi, không có câu gõ.
- **Nhớ phân loại**: chỉ khi người dùng bật "Nhớ cho lần sau". Quên từng mục hoặc tất cả ở menu ⋮ → "Cách phân loại đã nhớ". Giờ đề xuất cho sáng, trưa, chiều… sửa ở menu ⋮ → "Giờ đề xuất theo buổi".

## 4. Giới hạn

- Tối đa 1.000 ký tự và 20 khoản mỗi lượt. Vượt thì báo và khoá nút Lưu, không cắt bớt.
- Chưa hiểu số viết bằng chữ ("năm mươi nghìn"); để sang 1B.
- Vay, trả, cho mượn không tự ghi vào Công nợ: dòng đó yêu cầu xác nhận loại và có nút mở Công nợ.
- Mỗi tài khoản một bản nháp, không đồng bộ giữa các máy. Nháp của khách không chuyển sang tài khoản sau khi đăng nhập.
- Lưu nháp từ nơi quen rồi quay về Tổng quan: số khoản nhắc trên thẻ có thể chưa cập nhật cho tới khi mở thẻ hoặc mở lại app.
- Widget màn hình chính chưa có nút Nhập nhanh: phải sửa cả Swift và Kotlin, máy làm việc không kiểm tra được iOS.

## 5. Tệp

**Mới:** `app/lib/data/quick_entry/` (`entry_draft`, `vn_text`, `quick_parser`, `quick_entry_repo`, `quick_entry_controller`), `app/lib/data/tx_write.dart`, `app/lib/features/quick_entry.dart`, `app/test/quick_entry_{parser,save,ui}_test.dart`.

**Sửa:** `transactions.dart` (dùng `tx_write.dart`; thêm preset `at`, `toAccountId`, `noAutoLocation`), `app.dart` (route), `registry.dart` và `home.dart` (khối `entry`), `settings.dart` và `settings_groups.dart` (công tắc), `map/favorite_places_ui.dart` (nút), `test/midnight_route_audit_test.dart` (thêm route).

## 6. Kết quả kiểm tra (24/12/2026, Flutter 3.50.1, máy Linux)

| Việc | Kết quả |
|---|---|
| Test Nhập nhanh (phân tích, lưu, giao diện) | 106/106 đạt |
| Test giao dịch, biên lai, bố cục Tổng quan, nơi quen | 93/93 đạt |
| `flutter test -j 1` cả bộ, chạy tuần tự | 1.863 đạt, 3 bỏ qua, 10 hỏng |
| `flutter analyze` | Không có lỗi; 83 mục như bản gốc |
| `git diff --check`, format tệp đã đổi | Đạt. Không format `home.dart`, `registry.dart`, `settings.dart` vì bản gốc chưa format |

**10 ca hỏng đều đã hỏng trên bản gốc f4e3892**: `lunar_prefs_reactive` ×2, `ui_4_screens` ×3, `midnight_route_audit` MR00 (thiếu ca cho `/chat/room` và `/settings/widgets`, hai route có từ trước), `notify_navigation` N01–N03, `weather` WW06, `v5_chat_messages` M01, `savings_goals_ui`.

Khi chia hai phần chạy song song có thêm 3 ca hỏng: `tx_edit` (5.000 giao dịch), `sync_fixes` B6, `widget_layout` golden. Cả ba đạt khi chạy tuần tự, nên đọc kết quả từ lượt tuần tự.

Giao diện đã thử bằng test ở 320 dp, chữ ×1, ×1,6 và ×2, sáng và tối, bàn phím mở và đóng.

**Chưa làm:**

- Chạy trên máy Android và iPhone thật: máy làm việc không có thiết bị, adb hay macOS.
- Đo mục tiêu nhanh hơn form cũ 30%: cần thiết bị và người dùng thật. **Chưa thể nói là đạt.**
- Đồng bộ với máy chủ thật: mới thử với máy chủ giả trong test.
