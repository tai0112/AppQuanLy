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

- Tối đa 1.000 ký tự và 20 khoản mỗi nháp, tính cho mọi cách thêm dòng (mục 10). Vượt thì báo và khoá nút Lưu, không cắt bớt.
- Câu gõ chưa hiểu số viết bằng chữ ("năm mươi nghìn"). Chỉ đoạn nói (1B, mục 8) hiểu cách đọc số.
- Vay, trả, cho mượn không tự ghi vào Công nợ: dòng đó yêu cầu xác nhận loại và có nút mở Công nợ.
- Mỗi tài khoản một bản nháp, không đồng bộ giữa các máy. Nháp của khách không chuyển sang tài khoản sau khi đăng nhập.
- Lưu nháp từ nơi quen rồi quay về Tổng quan: số khoản nhắc trên thẻ có thể chưa cập nhật cho tới khi mở thẻ hoặc mở lại app.
- Nút Nhập nhanh trên widget: có từ mục 11.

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

## 8. Đợt 1B: nhập bằng giọng nói, 24/12/2026

Nhánh `feature/quick-entry-1b`, tách từ `main` 39b17c7. Chưa push, chưa merge, chưa deploy. Chỉ sửa app Flutter: không đổi máy chủ, cấu trúc giao dịch, số phiên bản, chữ ký hay cấu hình phát hành.

**Chưa thử nhận diện giọng nói thật trên máy nào.** Máy làm việc không có thiết bị, giả lập hay macOS. Mọi kết quả ở 8.8 dùng dịch vụ nhận diện giả.

### 8.1 Bật, tắt

Cài đặt → Giao dịch, lưu riêng theo tài khoản (khách tách riêng):

| Mục | Mặc định | Tác dụng |
|---|---|---|
| Nhập bằng giọng nói | Bật | Tắt thì ẩn mọi nút micro; đang nghe thì hủy |
| Nút micro trong Nhập nhanh | Bật | Nút micro ngay dưới ô gõ; nhãn đọc màn hình "Nói để nhập" / "Nói thêm" |
| Nút micro ở Tổng quan | **Tắt** | Micro trên thẻ Nhập nhanh, bấm là mở màn duyệt và nghe một lượt |

Ba mục này không hiện khi Nhập nhanh đang tắt, tài khoản không có quyền giao dịch, hoặc app chạy trên web / máy tính. Các lựa chọn nằm trên máy và bị xoá khi đăng xuất, nên đăng nhập lại thì về mặc định.

### 8.2 Luồng dùng

1. Bấm micro. Lần đầu có bảng giải thích, bấm "Tiếp tục" rồi hệ điều hành mới xin quyền.
2. Nói, ví dụ: "Sáng ăn phở ba mươi lăm nghìn, trưa ăn cơm năm mươi nghìn, chiều đổ xăng một trăm nghìn". Chữ tạm hiện ngay trên màn nhưng chưa vào nháp.
3. Bấm **Dừng** để lấy kết quả, hoặc **Hủy** để bỏ. Dừng không lưu gì.
4. Duyệt ba dòng (tổng 185.000 ₫): sửa, bỏ chọn, "Nói thêm", hoặc "Bỏ đoạn vừa nói".
5. Bấm **Lưu**. Đây là bước duy nhất ghi sổ, dùng chung đường lưu của 1A.

- "Nói thêm" là một đoạn riêng: không thay câu gõ, giữ dòng đã sửa và ID cũ. Khoản giống hệt khoản đã có trong nháp thì có cảnh báo.
- Chỉ nghe được một phần, hoặc nháp đổi trong lúc nghe: app hỏi trước khi dùng đoạn đó. Chưa trả lời thì chưa lưu được.
- Số mơ hồ ("ba lăm", "trả 50 được thối 15") bị chặn ở dòng đó tới khi người dùng xác nhận.
- App không tự nghe khi mở màn hay quay lại app. Chuyển nền, khoá màn hình hoặc mở trang khác thì hủy lượt nói.

### 8.3 Riêng tư

- LinTin không tạo tệp âm thanh và không gửi âm thanh hay chữ tới máy chủ LinTin. Chữ được phân tích trên máy.
- Việc chuyển lời thành chữ do dịch vụ của hệ điều hành làm (Google hoặc hãng máy trên Android, Apple trên iOS) và **có thể qua mạng**. App không hứa dùng được khi mất mạng.
- LinTin không ghi log hay báo lỗi có nội dung nói. Bản gốc của plugin trên iOS ghi kết quả nhận diện vào log hệ thống; app dùng bản sao đã bỏ nội dung đó (VO-04, mục 9).

### 8.4 Plugin và quyền

- `speech_to_text` **7.5.0**, từ bản sao có vá ở `app/third_party/speech_to_text` (mục 9). Kéo theo `speech_to_text_platform_interface` 2.5.0 (cũng dùng trong test) và `speech_to_text_windows` 1.0.1.
- **Android:** `RECORD_AUDIO` (trước đây đã có trong manifest gộp do thư viện máy ảnh, nay khai báo rõ) và truy vấn `android.speech.RecognitionService`. Không có quyền Bluetooth.
- **iOS:** viết lại `NSMicrophoneUsageDescription`, thêm `NSSpeechRecognitionUsageDescription`.
- `legal.json` mục 1, 3, 5 đã nói về micro và dịch vụ nhận diện. Trang `privacy.html` dùng chung tệp này.

### 8.5 Tệp

- **Mới:** `app/lib/data/quick_entry/{spoken_amount,voice_input,speech_engine_device}.dart`, `app/lib/features/quick_entry_voice.dart`, `app/test/quick_entry_voice_test.dart`, `quick_entry_voice_{parser,ui}_test.dart`, `app/test/support/fake_speech.dart`.
- **Sửa:** `quick_parser`, `entry_draft`, `quick_entry_repo`, `quick_entry_controller` trong `data/quick_entry/`; `features/quick_entry.dart`; `features/settings.dart` (một import) và `settings_groups.dart` (thêm ba mục; trang nhóm dựng đủ mục khi cần cuộn tới một mục từ ô tìm kiếm); `app.dart` (một dòng); `AndroidManifest.xml`, `Info.plist`, `legal.json`, `pubspec.yaml`, `pubspec.lock`.
- Không đụng `home.dart`, `home_settings.dart`, `registry.dart`, `providers.dart`, `balance_card.dart`.

### 8.6 Giới hạn

- Cần dịch vụ nhận diện có tiếng Việt. App không tự chuyển sang tiếng Anh; thiếu thì báo và vẫn gõ được.
- Mỗi lượt tối đa 60 giây, ngừng nói khoảng 5 giây thì tự kết thúc. Android có thể ngắt sớm hơn và phát tiếng bíp.
- **Android 10 trở xuống (Galaxy A11):** theo mã plugin, bấm Dừng sẽ đóng bộ nhận diện ngay, nên nhiều khả năng chỉ còn chữ tạm và phải bấm "Dùng đoạn này".
- **Android đang để tiếng Việt:** plugin không gửi mã ngôn ngữ khi trùng với ngôn ngữ máy. Nếu giọng nói của Google được đặt sang tiếng khác, chữ có thể ra sai tiếng.
- **iOS:** nếu app bị tắt giữa hai hộp thoại xin quyền, lần sau app có thể báo chưa có quyền micro. Bật lại trong Cài đặt của máy.

### 8.7 Quay lại

- **Về gõ chữ:** tắt "Nhập bằng giọng nói". Ô gõ hoạt động như 1A.
- **Rollback:** revert các commit của nhánh. Giao dịch đã lưu không bị ảnh hưởng; bản cũ đọc được nháp mới và bỏ qua các trường thêm (`segment`, `keptWith`).

### 8.8 Kết quả kiểm tra (Flutter 3.50.1, Linux)

| Lệnh | Kết quả |
|---|---|
| `flutter analyze` | 83 mục, bằng bản gốc 39b17c7 |
| `flutter test test/quick_entry_*_test.dart` | 255 đạt, 0 hỏng |
| `flutter test` cả bộ (chia 2 phần) | 2.168 đạt, 6 bỏ qua, 2 hỏng |
| `flutter test test/debt_photos_test.dart` chạy riêng | 10 đạt, 0 hỏng |
| `git diff --check` | Đạt |
| `flutter build apk --debug` | Đạt. Manifest gộp có `RECORD_AUDIO` và truy vấn RecognitionService, không có quyền Bluetooth. Đã xoá APK. |

Hai ca hỏng trong lượt chạy cả bộ đều là "ví dụ 10 triệu" của `debt_photos_test`, đã biết là chập chờn khi máy tải nặng.

Giao diện giọng nói đã thử bằng test ở 320 dp, chữ ×2, sáng và tối.

### 8.9 Chủ dự án cần làm trước khi phát hành

- [ ] Chạy bảng 8.10 trên máy thật. Build iOS cũng chưa thử.
- [ ] **App Store, App Privacy:** quyết định có khai "Audio Data" không. LinTin không nhận âm thanh, nhưng Apple xử lý để nhận diện. Nếu khai thì sửa cả `PrivacyInfo.xcprivacy`, tệp này hiện chưa đổi.
- [ ] **Google Play, Data safety:** xem lại mục âm thanh và lý do dùng `RECORD_AUDIO`.
- [ ] **Chính sách quyền riêng tư:** đọc lại nội dung mới trong `legal.json`, đổi ngày `updated`, rồi đưa trang web lên cùng lúc với app.
- [ ] Ghi chú cho người duyệt: micro chỉ bật khi bấm nút nói trong Nhập nhanh.
- [ ] Xem log bản Debug và Release trên iPhone thật để xác nhận không còn lời nói (mục 9.4).

### 8.10 Thử trên máy thật

| Ca thử | Galaxy A11 | iPhone |
|---|---|---|
| Có mạng: câu mẫu ra 3 khoản, tổng 185.000 ₫ | Chưa chạy | Chưa chạy |
| Chế độ máy bay: báo lỗi hoặc vẫn nhận được, gõ vẫn dùng được | Chưa chạy | Chưa chạy |
| Từ chối quyền, rồi cấp lại trong Cài đặt | Chưa chạy | Chưa chạy |
| Hủy giữa chừng: nháp không đổi | Chưa chạy | Chưa chạy |
| Nói thêm sau khi sửa một dòng | Chưa chạy | Chưa chạy |
| Chuyển nền lúc đang nghe: hủy, không tự nghe lại | Chưa chạy | Chưa chạy |
| Chạm đúp Lưu: không nhân đôi | Chưa chạy | Chưa chạy |
| Phòng ồn | Chưa chạy | Chưa chạy |
| Có cuộc gọi đến lúc đang nghe | Chưa chạy | Chưa chạy |
| Khoá màn hình lúc đang nghe | Chưa chạy | Chưa chạy |
| Giọng nói Google đặt sang tiếng khác tiếng Việt | Chưa chạy | Không áp dụng |
| Bấm Dừng ngay sau khi nói: có bản cuối hay chỉ "Dùng đoạn này" | Chưa chạy | Chưa chạy |

## 9. Sửa sau rà soát 986fdde: VO-01 đến VO-04, 24/12/2026

Bốn lỗi của phần giọng nói đã sửa trong app. **Chưa thử trên điện thoại nào.** Hai lỗi của Tổng quan (TQ-01, TQ-02) nằm ở `docs/home-plan/HANDOVER.md` mục 9. Không đổi máy chủ, số phiên bản hay cấu hình cửa hàng.

| Mã | Nguyên nhân | Cách sửa |
|---|---|---|
| VO-01 · P1 | Mở lượt nói mới xóa luôn đoạn đang chờ quyết định | Còn đoạn chờ thì không mở lượt mới, từ bất kỳ nút hay màn nào. Nút micro khóa, "Thử lại" ẩn |
| VO-02 · P2 | "Giữ cả hai" là một cờ trên dòng, còn hiệu lực cả khi dòng đã sửa | Xác nhận gắn với đúng cặp dòng và đúng dữ liệu lúc bấm |
| VO-03 · P2 | Sự kiện của plugin không kèm mã phiên; lượt mới chỉ chờ theo thời gian cố định | Lượt mới chờ tín hiệu kết thúc của lượt cũ; sự kiện tới trước khi lượt mới mở micro bị chặn |
| VO-04 · P2 | Plugin trên iOS ghi kết quả nhận diện vào log hệ thống, dạng công khai | Dùng bản sao plugin đã bỏ nội dung khỏi dòng log |

### 9.1 Thay đổi người dùng thấy

- Còn đoạn chờ thì phải chọn "Dùng đoạn này" / "Nối thêm" hoặc "Bỏ qua" rồi mới nói tiếp. Không nối được thì app nêu lý do và có thêm nút **Thử nối lại**, ví dụ sau khi bỏ bớt dòng ở nháp đã đủ 20 khoản.
- Ba khoản giống nhau trở lên: cảnh báo nêu số khoản, nút đổi thành **Giữ tất cả**.
- Hai chuyển khoản tới hai ví khác nhau không còn bị báo giống nhau.
- Nháp lưu từ bản cũ không ghi đã giữ cặp nào, nên khoản còn giống nhau sẽ được hỏi lại một lần.

### 9.2 VO-03: phần đã bảo đảm và phần chưa

> **Đã thay bằng mục 10.** Phần "chưa bảo đảm được" bên dưới là tình trạng của `cce86a8`, giữ lại để đối chiếu.

Test chạy plugin thật trên một phần máy giả, phát sự kiện theo thứ tự đọc được trong mã Swift và Kotlin 7.5.0.

- **Đã bảo đảm trong test:** sự kiện trễ của lượt A tới trước khi micro của B mở thì B không nhận. Báo "đã hủy" trễ của A không tắt micro của B. Bản cuối trễ của A không vào B nếu B chưa nghe được chữ nào. Lỗi thật của B vẫn hiện đúng lý do.
- **Chưa bảo đảm được:** A im quá 2 giây rồi mới gửi "ngừng nghe" hoặc lỗi trong lúc B đang nghe. Plugin không cho biết sự kiện thuộc lượt nào, nên B có thể kết thúc sớm hoặc hiện lỗi của A. Tương tự, nếu B đã nghe được vài chữ thì bản cuối trễ của A vẫn có thể vào nháp của B. Không có gì được ghi sổ khi chưa bấm Lưu.
- Trên iOS, bấm nói lại ngay sau khi hủy có thể chờ tới khoảng 2 giây nếu máy không báo đã đóng lượt cũ.
- Muốn bảo đảm hoàn toàn thì phải so tác vụ nhận diện ngay trong mã Swift và Kotlin của plugin, và cần máy Mac để dựng và thử.

### 9.3 Bản sao plugin

> Bản vá nay rộng hơn hai chỗ dưới đây, xem mục 10.2. Bản vá Android ở điểm 2 đã được thay.

`app/third_party/speech_to_text` là bản 7.5.0 trên pub.dev cộng hai chỗ vá; nguồn, mã sha256, bản vá và cách bỏ nằm trong `LINTIN_PATCH.txt`. App trỏ tới bản sao qua `dependency_overrides` nên CI dựng ra cùng mã, không phụ thuộc bộ nhớ đệm của máy.

1. **iOS:** dòng log kết quả không còn mang nội dung. Bản 7.6.0-beta.4 và nhánh chính của tác giả vẫn ghi nội dung, nên nâng phiên bản chưa giải quyết được.
2. **Android:** đã dừng nghe thì không hẹn giờ báo "ngừng nghe" nữa. Ở bản gốc, hẹn giờ của lượt cũ có thể đánh dấu lượt mới là đã dừng trong khi máy vẫn nghe.

Phần Kotlin đã biên dịch được (`:speech_to_text:compileReleaseKotlin`). **Phần Swift chưa biên dịch**, vì máy làm việc không có macOS.

### 9.4 Kết quả kiểm tra (Flutter 3.50.1, Linux)

"Trước" là mã 986fdde chạy cùng ngày trên bản sao riêng.

| Lệnh | Trước | Sau |
|---|---|---|
| `flutter analyze` | 83 mục, 0 lỗi | 83 mục, 0 lỗi |
| `quick_entry_voice_test` | 56 đạt | 82 đạt |
| `quick_entry_voice_ui_test` | 17 đạt | 21 đạt |
| `quick_entry_save_test` | 45 đạt | 45 đạt |
| `flutter build web --release` | Không chạy | Đạt |
| `flutter test` cả bộ, chia ba phần | 2.242 đạt, 6 bỏ qua, 0 hỏng | 2.308 đạt, 6 bỏ qua, 0 hỏng |

Các ca mới chạy trên mã cũ:

| Mã | Mã cũ | Sau khi sửa |
|---|---|---|
| VO-01 | 5 ca trạng thái và 4 ca giao diện hỏng | 14 ca trạng thái, 4 ca giao diện đạt |
| VO-02 | 8 trên 11 ca hỏng | 12 ca đạt |
| VO-03 (`speech_engine_sessions_test`) | 14 trên 21 ca hỏng | 21 ca đạt |
| VO-04 (`speech_plugin_patch_test`) | 3 trên 4 ca hỏng với plugin gốc | 4 ca đạt |

Một ca cũ phải sửa: "quá 20 khoản hoặc quá dài" từng mở lượt nói thứ hai khi còn đoạn chờ, nay phải bỏ đoạn đó trước, đúng theo VO-01.

VO-04 mới kiểm trên mã nguồn. Chưa xem được log của bản Debug hay Release nào.

### 9.5 Thử trên máy thật

| Ca thử | Galaxy A11 | iPhone |
|---|---|---|
| Nói dở rồi mất mạng, bấm micro nhiều lần: đoạn cũ còn, micro không mở lại | Chưa chạy | Chưa chạy |
| Hủy rồi nói lại ngay, 10 lần: lượt sau không nhận chữ hay lỗi của lượt trước | Chưa chạy | Chưa chạy |
| Dừng rồi "Nói thêm" ngay, im khoảng 5 giây rồi mới nói: vẫn đang nghe | Chưa chạy | Chưa chạy |
| Hủy lúc đang nghe: dấu hiệu micro của hệ điều hành tắt | Chưa chạy | Chưa chạy |
| Khóa màn hình, cuộc gọi đến lúc đang nghe | Chưa chạy | Chưa chạy |
| Nói ở tài khoản A, đăng xuất ngay, vào B và nói: B không thấy câu của A | Chưa chạy | Chưa chạy |
| Dựng được bản iOS với plugin đã vá | Không áp dụng | Chưa chạy |
| Console trên Mac, bật Include Debug Messages, lọc `com.csdcorp.speechToText`: nói "thử LINTIN bảy bảy" với bản Debug và Release, không thấy câu đó | Không áp dụng | Chưa chạy |

### 9.6 Tắt hoặc quay lại

- **Tắt nhanh:** Cài đặt → Giao dịch → tắt "Nhập bằng giọng nói". Gõ chữ và nháp không bị ảnh hưởng.
- **Bỏ riêng bản vá plugin:** làm theo cuối tệp `LINTIN_PATCH.txt`. Khi đó log iOS lại có lời nói.
- **Quay lại cả đợt:** revert thay đổi này. Bản cũ vẫn đọc được nháp mới.

**Tệp sửa:** `voice_input`, `speech_engine_device`, `quick_entry_controller`, `entry_draft` trong `app/lib/data/quick_entry/`; `features/quick_entry.dart`, `features/quick_entry_voice.dart`; `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`. **Tệp mới:** `app/third_party/speech_to_text/`, `test/speech_engine_sessions_test.dart`, `test/speech_plugin_patch_test.dart`.

## 10. Sửa trước TestFlight: QE-03, VO-03, VO-04, VO-05, 24/12/2026

Làm trên nền `cce86a8`. **Chưa thử trên điện thoại, chưa dựng bằng Xcode.** Không đổi máy chủ, số phiên bản, quyền hay cấu hình cửa hàng. Phần Tổng quan (TQ-03 đến TQ-06) nằm ở `docs/home-plan/HANDOVER.md` mục 10.

| Mã | Nguyên nhân | Cách sửa |
|---|---|---|
| QE-03 | Chỉ câu gõ và câu nói kiểm tra giới hạn 20 dòng; thêm tay, tách, hoàn tác, khôi phục thì không | Một hàm kiểm tra dùng chung, chạy trước khi sửa bất cứ gì |
| VO-03 | Sự kiện của plugin không cho biết thuộc lượt nói nào; app đoán theo thời gian | Mỗi lượt có mã phiên gắn ngay ở phần Kotlin và Swift. Sự kiện khác mã bị bỏ trước khi tới app |
| VO-05 | App bỏ bản cuối đầu tiên của lượt mới nếu lượt trước còn nợ kết quả | Bỏ hẳn cách đoán này, vì đã biết sự kiện thuộc lượt nào |
| VO-04 | Đã vá ở mục 9 | Giữ bản vá, rà lại log của Dart, Kotlin, Swift và chỗ bắt lỗi chung |

### 10.1 QE-03: người dùng thấy gì khác

- Nháp đủ 20 dòng thì thêm, tách, hoàn tác đều báo hết chỗ và không đổi số tiền nào. Nút "Hoàn tác" vẫn còn, bỏ bớt một dòng rồi bấm lại được.
- Câu gõ làm nháp quá 20 dòng: câu được giữ, app báo còn bao nhiêu chỗ và chưa cho lưu. Rút ngắn câu hoặc bỏ bớt dòng là câu tự vào nháp.
- "Đưa khoản đó lại vào nháp" chỉ đưa số khoản vừa chỗ. Phần còn lại vẫn được giữ, kể cả khi máy ghi đĩa lỗi hoặc đã lưu một lượt khác.
- Nháp cũ có hơn 20 dòng vẫn mở, sửa, bớt và lưu được.

### 10.2 Giọng nói: cách tách lượt

1. Mỗi lần nghe, Dart sinh một mã và gửi kèm lệnh mở, dừng, hủy.
2. **Android:** mỗi lượt có listener, bộ nhận diện và hẹn giờ riêng. **iOS:** mỗi lượt có delegate, micro và phần chữ riêng; các lệnh chạy lần lượt trên một hàng đợi.
3. Mọi sự kiện gửi lên kèm mã của lượt đã sinh ra nó. `session_method_channel.dart` bỏ sự kiện không đúng mã trước khi nó chạm vào trạng thái của plugin.
4. **Hủy** vô hiệu mã ngay. **Dừng** giữ mã để còn nhận bản cuối của chính lượt đó.

Khoảng nghỉ 300 ms giữa hai lượt, và tối đa 2 giây chờ lệnh hủy trả lời, chỉ để máy nhả micro.

Bản vá, nguồn gốc và cách kiểm tra nằm trong `app/third_party/speech_to_text/LINTIN_PATCH.txt`. Áp `lintin.patch` lên gói 7.5.0 gốc cho ra đúng thư mục này.

### 10.3 Log

- Không dòng log nào trong Dart, Kotlin, Swift của phần giọng nói mang chữ nhận diện được. App không dùng dịch vụ báo cáo sự cố.
- Chỗ bắt lỗi chung ở `main.dart` trước đây ghi nguyên nội dung lỗi, có thể kèm dữ liệu đang xử lý. Bản phát hành nay chỉ ghi loại lỗi.
- Đây là kết quả đọc mã và chạy test. Log thật của bản Debug và Release trên iPhone: **chờ xác minh**.

### 10.4 Kết quả kiểm tra (Flutter 3.50.1, Linux)

"Mã cũ" là `cce86a8` chạy cùng ngày trên bản sao riêng.

| Kiểm tra | Mã cũ | Sau khi sửa |
|---|---|---|
| `flutter analyze` | 83 mục, 0 lỗi | 82 mục, 0 lỗi |
| `quick_entry_limit_test` (mới, QE-03) | 10 trên 12 ca hỏng | 12 đạt |
| Ca giao diện QE-03 trong `quick_entry_ui_test` | Hỏng | Đạt |
| `speech_engine_sessions_test` (viết lại, 30 ca) | 20 hỏng | 30 đạt |
| `quick_entry_voice_stack_test` (mới: từ kênh native tới nháp, 12 ca) | 4 hỏng | 12 đạt |
| Kotlin thật trên JVM, Android 29 và 34 (`ListenSessionTest`, 16 ca) | 12 hỏng | 16 đạt |
| Swift thật với bản giả của Speech / AVFoundation (33 phép kiểm) | 13 hỏng | 33 đạt |
| `quick_entry_voice_test`, `voice_ui`, `save` | Không chạy riêng | 148 đạt |
| `speech_plugin_patch_test` | Không chạy riêng | 5 đạt |
| `flutter test` cả bộ, chia ba phần | 2.308 đạt, 6 bỏ qua, 0 hỏng | 2.372 đạt, 6 bỏ qua, 0 hỏng |
| `flutter build apk --debug` | Không chạy | Đạt, đã xoá APK. Thư viện test không lọt vào APK |

- `pubspec.yaml` và `pubspec.lock` không đổi.
- `git diff --check` báo một dòng: `lintin.patch` dòng 231. Đó là khoảng trắng của mã gốc nằm trong phần bị xoá, không sửa được nếu bản vá phải khớp bản gốc.
- Ca ghi "GIỚI HẠN" trước đây vẫn giữ kịch bản, nay kỳ vọng lượt mới nghe tiếp bình thường.
- Hai ca của lớp bọc trong `quick_entry_voice_test` đổi kỳ vọng. Một ca từng đòi hủy hai lần, nay một lần đúng lượt là đủ. Ca kia từng đòi lượt sau phải chờ, nay phát câu cũ cả trước và trong lúc lượt sau nghe.

**Sáu ca bắt buộc của kế hoạch** đều đạt trong test: A không có bản cuối và B chỉ có bản cuối; bản cuối của A tới muộn; lỗi của A sau 300 ms, 2 giây, 5 giây; hủy A lúc đang mở micro; bản cuối tới hai lần hoặc bấm Dừng liên tiếp; đổi tài khoản, khóa máy, chuyển nền.

### 10.5 Chưa kiểm chứng

- **Swift chưa qua Xcode.** Tệp thật đã biên dịch và chạy trên Linux với bản giả của thư viện Apple; kiểu dữ liệu của SDK thật có thể khác. `ios-validate` là lần dựng thật đầu tiên.
- **Chưa có micro thật nào.** Bản giả không cho biết Google hay Apple thực sự gửi sự kiện theo thứ tự nào.
- **Android 10 trở xuống:** bấm Dừng vẫn đóng bộ nhận diện sau 50 ms như bản gốc, nên có thể chỉ còn chữ tạm và phải bấm "Dùng đoạn này".

### 10.6 Trên Codemagic (chủ dự án thực hiện)

1. Commit và push, rồi chạy **ios-validate** đúng SHA đó. Workflow này tạo IPA, không tải lên.
2. Trong log, kiểm tra `speech_to_text` lấy từ `third_party`, bước ký và bước kiểm tra widget đều qua.
3. Trước **ios-release**, kiểm tra `IOS_BUILD_NUMBER`. Không đặt thì workflow lấy số sau dấu + trong `pubspec.yaml`, hiện là 31 (bản 1.1.5). Số này phải cao hơn số đã tải lên App Store Connect. Workflow này **gửi thẳng lên TestFlight**.

### 10.7 Thử trên máy thật

| Ca thử | Galaxy A11 | iPhone |
|---|---|---|
| Cấp quyền, từ chối, thu hồi rồi cấp lại | Chưa chạy | Chưa chạy |
| Câu mẫu ra ba dòng, tổng 185.000 ₫; chưa bấm Lưu thì số dư không đổi | Chưa chạy | Chưa chạy |
| Hủy rồi nói lại ngay, 10 lần: không lẫn câu, micro tắt khi hủy | Chưa chạy | Chưa chạy |
| Dừng rồi "Nói thêm", 10 lần | Chưa chạy | Chưa chạy |
| Câu rất ngắn "ăn sáng 35 nghìn" ngay sau một lượt im lặng: đúng một dòng | Chưa chạy | Chưa chạy |
| Mất mạng, cuộc gọi đến, khóa máy, đổi tài khoản lúc đang nghe | Chưa chạy | Chưa chạy |
| Nháp đủ 20 dòng: thêm, tách, hoàn tác, nói thêm | Chưa chạy | Chưa chạy |
| Log bản Debug và Release: nói câu giả "thử LINTIN bảy bảy". Dòng "Encoded JSON result" có, câu đó không có (Release có thể không hiện dòng mốc vì là mức debug) | Chưa chạy | Chưa chạy |

### 10.8 Tắt hoặc quay lại

- **Tắt nhanh trên từng máy:** Cài đặt → Giao dịch → tắt "Nhập bằng giọng nói". Gõ chữ và nháp không bị ảnh hưởng.
- **Bản thử không có micro:** nếu lẫn câu hoặc micro không tắt trên máy thật, đừng mở giọng nói cho nhóm thử rộng. Đổi mặc định của công tắc trên sang tắt trong `quick_entry_repo.dart` rồi dựng lại.
- **Revert từng phần:** QE-03 và giọng nói nằm ở các tệp khác nhau. Khi revert phần giọng nói phải trả cả `third_party/speech_to_text`, `speech_engine_device.dart` và các test đi kèm. Bản `cce86a8` vẫn có bản vá log.
- Bản cũ đọc được nháp mới, bỏ qua trường `textWaiting`.

**Tệp sửa:** `app/lib/data/quick_entry/{quick_entry_controller,entry_draft,speech_engine_device}.dart`, `app/lib/features/quick_entry.dart`, `app/lib/main.dart`, `app/third_party/speech_to_text/` (Kotlin, Swift, `speech_to_text.dart`, `build.gradle`, bản vá). **Tệp mới:** `third_party/speech_to_text/lib/session_method_channel.dart`, `ListenSessionTest.kt`, `app/tool/speech_native_check/`, `app/test/quick_entry_limit_test.dart`, `quick_entry_voice_stack_test.dart`, `support/fake_speech_native.dart`.

## 11. Quick Entry 2.0 và widget, 25/12/2026

Dựa trên `8edf0d3`. Không đổi máy chủ, CSDL, quyền, App Group, bundle ID, số phiên bản hay gói phụ thuộc. Hướng dẫn cho người dùng: [HUONG_DAN_NOI_VA_WIDGET.md](HUONG_DAN_NOI_VA_WIDGET.md). Phần kỹ thuật của widget: [WIDGET_IOS.md](../WIDGET_IOS.md) mục 6. Ảnh dựng từ test với dữ liệu giả: [anh-2.0](anh-2.0/).

### 11.1 Thay đổi

| Đợt | Người dùng có thêm |
|---|---|
| A · Widget | Hai thao tác "Nói để nhập" và "Gõ nhanh", mẫu "Nhập nhanh", thao tác cho màn hình khóa, "Thao tác chính" riêng từng widget trên iOS 17+ |
| B · Duyệt | Bảng trượt; × và vuốt trái để bỏ dòng; sửa số tiền tại chỗ; Bỏ lượt; hoàn tác nhiều bước |
| C · Lối vào | Micro ở nút +, Tổng quan, danh sách, lịch, form; giữ để nói; màn cài đặt có xem trước, Hủy, Mặc định |
| D · Hồi quy | Test mới cho cả ba đợt, xem 11.3 |

Sau nâng cấp, nút + vẫn mở form và các nút micro mới đều tắt. (Phần micro đã đổi ở Voice 3.0, xem mục 12.)

### 11.2 Quy tắc cần giữ khi sửa tiếp

- **Micro chỉ mở sau một thao tác trong app.** Đường từ widget dừng ở chế độ `voiceReady`.
- **Một nháp, một controller.** Mọi màn lấy controller từ `quickDraftHubProvider`. Tự tạo controller thứ hai thì hai màn ghi đè nháp của nhau.
- **Dòng đã bỏ không quay lại.** Đoạn chữ của dòng đó nằm trong `EntryDraft.dropped`, nên phân tích lại câu không dựng lại dòng. "Lấy lại" xóa dấu này.
- **Form và nháp loại trừ nhau.** Khi nói nhiều khoản trong form, một khoản vào form, hoặc cả câu vào nháp.
- **Giữ để nói dùng lớp phủ, không mở route.** Mở route trong lúc ngón tay còn giữ thì Flutter hủy cử chỉ, nên màn duyệt chỉ mở sau khi thả.
- Thêm thao tác widget phải sửa cả Dart, Swift và Kotlin; `widget_actions_test` so khớp Dart với Swift.

### 11.3 Kết quả kiểm tra (Flutter 3.50.1, Linux)

| Việc | Kết quả |
|---|---|
| `flutter test` cả bộ, ba phần song song | 2.450 đạt, 6 bỏ qua, 0 hỏng |
| Trong đó test mới | 76 ca: lõi 23, giao diện 39, cấu hình widget 6, mở từ widget qua router thật 7, trình chỉnh 1 |
| `flutter analyze` | Không có lỗi; 83 mục cảnh báo và gợi ý |
| Kotlin Android (`compileReleaseKotlin`, `processReleaseResources`) | Biên dịch được |
| Swift | Chỉ kiểm tra cú pháp bằng Swift 6.1.2 trên Linux |
| `flutter build web --release` | Dựng được |
| `git diff --check` | Sạch |

Ba tệp test cũ có sửa:

- `quick_entry_ui_test`: ca "bàn phím mở thì nút Lưu ẩn" đổi thành "vẫn bấm được, nằm trên bàn phím", vì yêu cầu 2.0 đổi hành vi này.
- `widget_v3_more_test`: thêm một `pump()` sau lệnh cuộn, vì trình chỉnh dài hơn. Điều kiện kiểm giữ nguyên.
- `midnight_route_audit_test`: thêm ca cho route `/settings/quick-entry`.

### 11.4 Chưa kiểm chứng

- **Widget iPhone chưa dựng thành công trên Xcode.** Lần dựng `ios-release` đầu tiên của 1.1.5+30 dừng ở `LHTWidget.swift`: "Function opaque return type … defines the opaque type in terms of itself". Không có vòng gọi thật: `homeContent` lồng `mainView` ba lần trong một `@ViewBuilder`, kiểu của `body` phình quá mức trình biên dịch chịu được. Đã sửa: `homeContent` trả về `AnyView` và chỉ gọi `mainView` một lần. Swift 6.4.4 trên Linux với bản giả của thư viện Apple: bản trước dừng với "Possible non-terminating type substitution detected", bản sửa biên dịch được (`-Onone` và `-O -wmo`). Phần AppIntents không nằm trong phép thử này. Vẫn cần Xcode xác nhận; test Dart không chứng minh widget chạy đúng.
- Chưa có micro thật, iPhone hay Galaxy A11: độ trễ khi giữ để nói, cử chỉ vuốt lên ở nút +, VoiceOver, TalkBack.
- Khi chỉ tắt một trong hai công tắc nói của widget, xem giới hạn ở WIDGET_IOS mục 6.

### 11.5 Tắt hoặc quay lại

- Người dùng: Cài đặt → Giao dịch → Tùy chỉnh Nhập nhanh và giọng nói → Mặc định → Lưu, hoặc tắt "Nhập bằng giọng nói".
- Bản cũ đọc được nháp mới và bỏ qua hai trường `dropped`, `day`. Widget cũ bỏ qua khóa `lockAction`. ID thao tác lạ bị bộ lọc cấu hình loại ra.

## 12. LinTin Voice 3.0, 26/12/2026

### 12.1 Nguyên nhân đã kiểm trong mã

- **Không thấy micro:** `voiceHome`, `voiceTx`, `voiceForm` mặc định `false`. Ngoài ra bản cũ chỉ ghi giá trị khác mặc định, nên "chưa chọn" và "đã tắt" giống hệt nhau trong kho.
- **Chờ lâu sau khi nói xong:** app chỉ dựa vào `pauseFor` 5 giây của plugin. Mức âm thanh có sẵn trong bản vá `speech_to_text` nhưng chưa được dùng.

### 12.2 Tệp theo chức năng

| Chức năng | Tệp (`app/lib/`) |
|---|---|
| Mặc định micro, nâng cấp, gợi ý một lần | `data/quick_entry/quick_prefs.dart`, `quick_entry_repo.dart` |
| Tự dừng | `data/quick_entry/voice_endpoint.dart`, `voice_input.dart`, `speech_engine_device.dart` |
| Khoản tạm tính, xóa, hoàn tác, giữ ID | `data/quick_entry/spoken_turn.dart`, `features/quick_entry_preview.dart` |
| Lệnh sửa nháp | `data/quick_entry/voice_commands.dart` |
| Đưa vào nháp | `data/quick_entry/quick_entry_controller.dart`, `entry_draft.dart` |
| Form, Nhập nhanh, khung nghe, cài đặt | `features/quick_entry_form.dart`, `quick_entry.dart`, `quick_entry_voice.dart`, `quick_entry_open.dart`, `quick_entry_settings.dart`, `transactions.dart` |

### 12.3 Quy tắc cần giữ khi sửa tiếp

- **Cài đặt có `v: 2` thì mọi giá trị micro được ghi rõ.** JSON không có `v` là của bản cũ: thiếu khóa nghĩa là không biết, giữ ẩn và gợi ý một lần. Không có JSON là chưa chọn, micro hiện.
- **Tự dừng cần đủ ba điều:** đã có chữ, âm thanh yên đủ lâu sau tiếng nói, chữ thôi đổi 0,8 giây. Không có mức âm thanh đáng tin thì không tự cắt.
- **Mọi đường dừng đi qua `_halt`.** Mỗi lượt gọi `stop` của dịch vụ tối đa một lần. Vé phiên bị hủy trước khi xử lý bản cuối.
- **Bản tạm không ghi gì.** Nó chỉ nằm trong `SpokenTurn`, trong bộ nhớ. Nháp và form chỉ đổi khi có bản cuối.
- **Dòng đã xóa để lại dấu trong `SpokenTurn`.** Bản cuối không ghép chắc với dòng đã sửa thì dòng đã sửa được giữ, khoản mới thêm vào nhưng chưa chọn.
- **Lệnh chỉ chạy trên bản cuối và chỉ trên dòng chưa ghi sổ.**

### 12.4 Giới hạn

- Người dùng bản cũ từng bật rồi tắt micro và không đổi gì khác thì kho không còn dấu vết. Họ được coi như chưa chọn, nên micro hiện.
- Đăng xuất xóa kho cài đặt (hành vi có từ trước), nên lựa chọn micro về mặc định khi đăng nhập lại.
- Cách đổi mức âm thanh của iOS và Android về thang 0 đến 1, cùng các ngưỡng im lặng, mới được chọn theo tài liệu và thử bằng số giả. Phải chỉnh lại sau khi đo trên máy thật.
- Chưa thử micro thật, iPhone, Galaxy A11, VoiceOver, TalkBack. Mốc 1,5 giây là mục tiêu, chưa phải số đo.

### 12.5 Tắt hoặc quay lại

Trong màn Tùy chỉnh Nhập nhanh và giọng nói có công tắc riêng cho: tự dừng, xem trước, nói liên tục, sửa nháp bằng lời. Tắt không xóa dữ liệu. Bản app cũ đọc được cài đặt mới và bỏ qua các khóa lạ.

### 12.6 Kết quả kiểm tra (Flutter 3.50.1, Linux)

| Việc | Kết quả |
|---|---|
| `flutter test`, chia ba phần | Mỗi phần đều có một lượt chạy trọn đạt hết: 727 + 793 + 985 = 2.505 đạt, 6 bỏ qua |
| `flutter analyze` | Không có lỗi; 83 mục cảnh báo và gợi ý, bằng trước đợt này |
| `flutter build web --release` | Dựng được |
| `git diff --check` | Sạch |

Phần thứ nhất cần ba lượt mới đạt hết. Hai lượt đầu, chạy song song, mỗi lượt hỏng một ca khác nhau: "lô 3 khoản" trong `quick_entry_save_test` và RP-031 trong `recent_photo_test`. Chạy riêng thì cả hai đều đạt. Hai ca này dùng đĩa và giờ thật nên nhạy với tải máy; đợt này không sửa chúng.

Test mới: `voice3_core_test`, `voice3_timing_test` và nhóm "Voice 3.0" trong `quick_entry2_ui_test`. Tất cả dùng dịch vụ nhận diện giả.
