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
| `flutter test` cả bộ | 1.874 đạt, 3 bỏ qua, 1 hỏng (`widget_layout` golden); ca này đã sửa sau đó và cả tệp đạt 7/7 |
| `flutter analyze` | Không có lỗi; 83 mục như bản gốc |
| `git diff --check`, format tệp đã đổi | Đạt. Không format `home.dart`, `registry.dart`, `settings.dart` vì bản gốc chưa format |

10 ca hỏng có từ trước ở f4e3892 (`lunar_prefs_reactive` ×2, `ui_4_screens` ×3, `midnight_route_audit` MR00, `notify_navigation`, `weather` WW06, `v5_chat_messages` M01, `savings_goals_ui`) đều do test cũ hoặc sai, đã sửa trong test, không đổi mã app. `widget_layout` golden từng phụ thuộc ca chạy trước nạp ảnh nền hộ; nay tự nạp.

Giao diện đã thử bằng test ở 320 dp, chữ ×1, ×1,6 và ×2, sáng và tối, bàn phím mở và đóng.

**Chưa làm:**

- Chạy trên máy Android và iPhone thật: máy làm việc không có thiết bị, adb hay macOS.
- Đo mục tiêu nhanh hơn form cũ 30%: cần thiết bị và người dùng thật. **Chưa thể nói là đạt.**
- Đồng bộ với máy chủ thật: mới thử với máy chủ giả trong test.

## 7. Bản V6: QE-01 (P1) và QE-02 (P2), 24/12/2026

Nhánh `fix/qe-v6`, tách từ `main` 153a83a (mốc rà soát). Chưa push, chưa merge, chưa deploy. Không đổi máy chủ, CSDL hay hợp đồng API; không thêm gói, quyền hay log có nội dung tài chính.

### 7.1 Nguyên nhân (đã kiểm chứng trên mã và trên Hive CE 2.24.0)

- **Hive:** `Box.put` đổi bộ nhớ của box ngay, ghi tệp sau. Lỗi ghi chỉ hiện ở Future của `put`, box tự trả về giá trị cũ. `LocalStore` bỏ qua Future đó, nên `_cache`, `exists()` và `getAny()` vẫn thấy bản ghi. `flush()` xếp hàng sau lần ghi lỗi nhưng vẫn thành công, nên không chứng minh được gì. Box đã đóng cũng báo lỗi qua Future chứ không ném lỗi đồng bộ.
- **QE-01:** `_settle` nuốt lỗi và quá hạn. Vòng lưu vẫn gán `saved`, sau lần quá hạn đầu thì thôi chờ các dòng sau, ghi biên nhận và xoá nháp mà không chờ gì. Nháp có ID cũng không được chờ ghi xong trước dòng đầu. Cờ chờ đồng bộ (`dirty`) không được kiểm tra: nếu bản ghi xuống đĩa mà cờ thì không, khoản đó không bao giờ được gửi lên.
- **QE-02:** `txnSyncState` không xét `deletedAt`. Khoản xoá offline hiện "Chờ đồng bộ", khoản xoá rồi kéo về hiện "Đã đồng bộ". Nếu máy chủ từ chối lệnh xoá của một khoản chưa từng lên máy chủ (`forbidden` / `conflict`), kho bỏ bản ghi, mất dấu xoá, và `recoverMissing` đề nghị tạo lại khoản người dùng đã xoá.

Bốn test tái hiện được viết và chạy trên mã gốc trước khi sửa: flush lỗi vẫn báo đã lưu và xoá nháp; ghi chậm 2,3 giây vẫn báo đã lưu; khoản đã xoá hiện "Chờ đồng bộ"; khoản đã xoá bị đưa lại vào nháp. Cả bốn đều hỏng như dự đoán.

### 7.2 Cách sửa

- `LocalStore`: theo dõi Future ghi thật của `put` / `restoreLocal`, gồm bản ghi và cờ chờ đồng bộ (`writePending`, `writeFailed`, `written()`). Thêm `setMetaDurable` (put rồi flush), `persistRecords` flush thêm box `dirty`, và chỗ ghi `boxPut` để test mô phỏng đĩa chậm hoặc lỗi. Thêm móc `onDeletedDropped`, gọi trước khi kho bỏ một bản ghi còn dấu xoá mềm.
- `tx_write.writeTxnTracked`: ghi rồi trả kèm kết quả ghi thật. Nếu ghi lỗi, trả bản ghi trong bộ nhớ về như trước để số dư không tính khoản chưa lưu, trừ khi người dùng đã sửa tiếp hoặc đã đổi phiên.
- `QuickEntryController.save`:
  1. Chờ nháp có ID nằm hẳn trên đĩa. Nếu không được, báo "Chưa lưu được, thử lại", không ghi gì và giữ nguyên màn.
  2. Ghi từng dòng. Mỗi dòng có một trong ba kết quả: `saved` (chỉ khi put cả hai box và flush đều xong), `pending` (quá 2 giây, "Đang xác nhận lưu", tiếp tục theo dõi đúng Future đó) và `failed` ("Chưa lưu được, thử lại").
  3. Nếu đĩa từ chối ghi, dừng lô và giữ các dòng còn lại.
  4. Chờ biên nhận nằm trên đĩa rồi mới dọn nháp.
  5. Sau mỗi `await`, kiểm tra phiên trước khi đụng tới giao diện, nháp hay biên nhận.
- Dòng `pending` bị khoá: không sửa, không chọn, không ghi chồng, không phân tích lại câu đè lên. Mở lại màn hoặc mở lại app thì đối chiếu theo ID với kho đã nạp từ đĩa, dùng lại ID cũ. Lần ghi còn dở thì theo dõi tiếp.
- QE-02: thêm `TxnSyncState.deleted` ("Đã xóa"), xét trước nhánh chờ đồng bộ và revision. Biên nhận có thêm `deletedIds`, là dấu xoá chỉ gồm ID, của đúng tài khoản. Dấu này được ghi khi mở màn thấy `deletedAt`, hoặc qua móc khi kho bỏ bản ghi đã xoá. Xung đột vẫn ưu tiên đi luồng xung đột. Khoản bị thiếu thật và khoản bị máy chủ từ chối vẫn hiện "Không còn trong sổ" và đưa lại vào nháp được.

**Tệp:**

- `app/lib/data/local_store.dart`
- `app/lib/data/tx_write.dart`
- `app/lib/data/quick_entry/{entry_draft,quick_entry_repo,quick_entry_controller}.dart`
- `app/lib/features/quick_entry.dart`
- `app/lib/providers.dart` (nối móc)
- `app/test/quick_entry_save_test.dart` (thêm 15 ca QE-01 và 9 ca QE-02)
- `app/test/quick_entry_ui_test.dart`

### 7.3 Kết quả (Flutter 3.50.1, Linux)

| Lệnh | 153a83a | Sau sửa |
|---|---|---|
| `flutter analyze` | 83 mục, 0 lỗi | 83 mục, giống hệt danh sách cũ |
| `flutter test test/quick_entry_save_test.dart` | 21 đạt | 45 đạt |
| `flutter test` (quick entry, tx_save_close, sync) | — | 163 đạt |
| `flutter test` cả bộ | 2.003 đạt, 7 bỏ qua, 6 hỏng | 2.033 đạt, 6 bỏ qua, 1 hỏng |
| `git diff --check`, `dart format -l 160` | — | đạt |

Ca hỏng duy nhất sau sửa là `debt_photos` ("ví dụ 10 triệu"): tệp ảnh đổi tên trong lúc thư mục tạm bị xoá khi máy đang chạy song song. Chạy riêng 3 lần đều đạt; ca này không đụng mã đã sửa.

Bộ của 153a83a chạy trên bản xuất riêng thư mục `app/`, nên 6 ca hỏng có phần do môi trường:

- `p04_limits_queue` và `recurring_location_parity` ×3 cần các tệp ngoài `app/`.
- `schedule_perf` là ca đo tốc độ, bị ảnh hưởng khi máy đang tải nặng.
- `file_store` và `sync_outbox_cursor` là ca chập chờn.

Trong worktree, sau sửa, các ca này đều đạt.

**Về test giao diện:** sau ca `testWidgets` đầu tiên, khoá ghi của các box Hive treo ở vùng giờ giả đã kết thúc. Lỗi này có sẵn ở 153a83a: đo bằng flush trong `setUp` thì cả `meta`, `records` và `dirty` đều không xong sau 2 giây. Bản cũ "đạt" vì lưu bỏ qua khi quá hạn. Vì vậy `quick_entry_ui_test` dùng `_AckStore`: vẫn ghi Hive thật nhưng báo đã ghi ngay. Ngữ nghĩa xác nhận ghi được kiểm bằng Hive thật, ngoài giờ giả, trong `quick_entry_save_test`.

### 7.4 Triển khai (chỉ mobile)

Không có migration hay thay đổi API. Phát hành theo luồng thường:

- Android: `scripts/publish-*`.
- iOS: Codemagic, rồi TestFlight.

Bản app cũ vẫn đọc được nháp mới: trạng thái `pending` không nhận ra thì coi là `draft`; trường `deleted` trong biên nhận bị bỏ qua.

### 7.5 Kiểm tra trên máy Android và iPhone

**Trước TestFlight hoặc bản Android nội bộ:**

- [ ] Lô "phở 10k, bún 20k, cơm 30k" lưu một lần: đóng màn, báo "Đã lưu 3 khoản", số dư giảm 60.000.
- [ ] Bấm Lưu liên tiếp hai lần: chỉ có 3 giao dịch.
- [ ] Lưu khi bật chế độ máy bay, rồi bật mạng và đồng bộ: máy chủ có đúng 3 ID.
- [ ] Đang lưu thì vuốt tắt app, mở lại: không mất dòng, không nhân đôi. Dòng dở lưu tiếp với ID cũ.
- [ ] Mở form đầy đủ từ một dòng, lưu ở đó: dòng được đánh dấu xong, không nhân đôi.
- [ ] Xoá một khoản vừa nhập khi offline: thẻ "Lượt gần nhất" hiện "Đã xóa", không có nút đưa lại. Sau khi đồng bộ vẫn "Đã xóa".
- [ ] Xoá trên web hoặc máy thứ hai rồi đồng bộ: hiện "Đã xóa".

**Trước phát hành rộng:**

- [ ] Máy gần đầy bộ nhớ hoặc thẻ nhớ chậm (Android cũ): thấy "Đang xác nhận lưu" rồi chuyển "Đã lưu", hoặc "Chưa lưu được, thử lại". Không có thông báo lưu thành công sai.
- [ ] Đăng xuất hoặc đổi tài khoản trong lúc đang xác nhận lưu: tài khoản mới không thấy nháp, giao dịch hay biên nhận cũ.
- [ ] iOS chuyển app xuống nền giữa lúc lưu rồi mở lại.
- [ ] Chữ ×2, 320 dp, giao diện tối: dòng "Đang xác nhận lưu" không tràn.
- [ ] Theo dõi log thiết bị một tuần: chỉ có tên kiểu lỗi (`Kho: ghi đĩa lỗi …`), không có số tiền hay ghi chú.

### 7.6 Quay lại bản cũ

Revert commit của nhánh này hoặc phát hành lại bản trước. Dữ liệu tương thích hai chiều: bản cũ đọc `pending` thành `draft`, đối chiếu theo ID và không ghi trùng; trường `deleted` bị bỏ qua. Không cần dọn dữ liệu.

### 7.7 Rủi ro còn lại

- Chưa chạy trên Android hoặc iPhone thật vì máy làm việc không có thiết bị hay macOS. Lỗi đĩa mới được mô phỏng ở lớp `boxPut` và flush, cùng cách Hive trả lỗi, chứ chưa có lỗi đĩa thật.
- Hai box `records` và `dirty` không ghi nguyên tử với nhau. Nếu app chết đúng giữa hai lần ghi, bản ghi có thể nằm trên đĩa mà không có cờ chờ đồng bộ. Lỗi này có từ trước và áp cho mọi màn, không riêng Nhập nhanh.
- Ngoài Nhập nhanh, `applyRemote` và các màn khác vẫn ghi mà không chờ kết quả Hive, giữ nguyên như cũ. Riêng đồng bộ vẫn tiến cursor sau flush, mà flush không chứng minh lần put trước đã thành công.
- Bản ghi chưa xác nhận vẫn có thể được đồng bộ đẩy lên trước khi biết kết quả ghi đĩa. Nhờ cùng ID nên máy chủ không tạo bản sao.
- Dấu xoá chỉ có cho lượt gần nhất, vì biên nhận cũ bị lượt mới thay.
