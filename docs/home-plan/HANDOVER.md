# Tổng quan tài chính thông minh: bàn giao V1–V2

Làm trên nền `153a83a`, chưa push. Chỉ sửa app Flutter: không đổi máy chủ hay CSDL, không thêm gói, không thêm quyền thiết bị, không gọi AI. V3–V6 chưa làm.

## 1. Mở ở đâu

| Phần | Đường dẫn |
|---|---|
| Bật cả bộ | Cài đặt → Giao diện → Trang chủ → Mẫu bố cục → "Tài chính thông minh" → Lưu cấu hình |
| Từng khối | Cài đặt → Giao diện → Trang chủ → Thành phần trang chủ: "Cảnh báo thiếu tiền", "Hôm nay còn có thể chi", "Khoản sắp tới" |
| Từng dòng trên thẻ số dư | Nút tuỳ chỉnh trên thẻ, hoặc Cài đặt → Giao diện → Trang chủ → "Tuỳ chỉnh thẻ số dư": số dư dự kiến, chênh lệch, ngày thấp nhất, biểu đồ |
| Mốc, ví, mức giữ lại, ngày lương | Cài đặt → Giao diện → Trang chủ → "Mốc, ví và mức giữ lại", hoặc nút ở góc phải ba màn chi tiết |
| Màn chi tiết | `/plan/forecast` (chạm dự báo hoặc cảnh báo), `/plan/spend` (chạm mức chi), `/plan/upcoming` (chạm "Sắp tới") |

**Mọi phần mới tắt sẵn, kể cả với người chưa từng tuỳ chỉnh**, để cập nhật app không tự đổi trang chủ. **Tắt tính năng:** gạt công tắc tương ứng; giao dịch, lịch và cấu hình còn nguyên.

## 2. Công thức

**Dự báo** = số dư các ví + thu có lịch − chi có lịch − nợ phải trả còn lại đến hạn − góp hũ − chi linh hoạt ước tính.

- Tính từ hôm nay đến hết ngày đích. Mỗi điểm là số dư cuối đúng ngày ghi trên nhãn.
- Chi linh hoạt là trung vị chi mỗi ngày, tối đa 90 ngày gần nhất, tính từ ngày **mọi ví đã chọn** đều có giao dịch. Hôm nay chỉ trừ `max(0, mức thường ngày − đã chi)`. Dưới 30 ngày lịch sử, có ví chưa có giao dịch nào, hoặc lịch sử thiếu tỷ giá thì chỉ tính khoản có lịch; từ 60 ngày có thêm dải thấp và cao (mục 10).
- Mức muốn giữ lại không trừ khỏi dự báo.

**Mức chi hôm nay**: F = B − P − R; L = làm tròn xuống (F + X) / D; còn chi = `max(0, min(F, L − X))`.

- B số dư, P khoản phải trả và góp hũ đến cuối kỳ, R mức giữ lại, X chi linh hoạt đã ghi hôm nay, D số ngày còn lại gồm hôm nay.
- F âm thì gợi ý 0 và hiện số thiếu. Thu nhập chưa nhận không được chia.
- Định mức tổng theo ngày, tuần hoặc tháng làm trần nếu thấp hơn, sau khi chừa khoản chi có lịch. Bỏ qua khi có khoản chi trong kỳ ngoài các ví đã chọn. Định mức năm, danh mục và tài khoản không dùng làm trần.

**Cảnh báo** chỉ hiện một dòng, theo thứ tự: thiếu tỷ giá, âm tiền, dưới mức giữ lại, ví trả tiền bị thiếu.

## 3. Tác động lên Thống kê và Mô phỏng

Hai màn này dùng chung `ForecastEngine` nên số có thể khác bản trước:

1. Ngày trên biểu đồ và cảnh báo âm lùi một ngày, đúng ngày phát sinh. Trước đây khoản ngày 27 hiện ở nhãn 28.
2. Chi đã ghi hôm nay không bị trừ thêm cả một ngày chi thường lệ.
3. Nợ phải trả quá hạn và kỳ chi định kỳ chưa ghi được tính một lần vào hôm nay. Trước đây bị bỏ qua. Khoản thu định kỳ quá hạn chỉ được nhắc, không cộng (mục 10).
4. Hũ có kế hoạch góp tháng: tính thêm phần tháng này chưa góp, và không vượt số còn thiếu của mục tiêu.
5. Ví và giả định theo "Mốc, ví và mức giữ lại". Mô phỏng mở từ Tổng quan nhận cùng mốc.
6. Khi ẩn tiền, biểu đồ dự báo không vẽ nữa.

## 4. Quyết định cần biết

- **Chênh lệch** ở V1 là dự kiến cuối kỳ so với số dư hôm nay. So với lần dự báo trước thuộc V3.
- **Chọn 30 hoặc 90 ngày**: mức chi hôm nay vẫn chia đến cuối kỳ, vì khoảng dài đi qua kỳ lương sau.
- **Chọn ví trả cho khoản nợ** chỉ lưu vào kế hoạch. Gắn ví thẳng vào khoản nợ sẽ làm đổi số dư.
- **Lưu trữ**: khoá `homePlan` trong `menuLayoutJson`, cạnh bố cục trang chủ. Cấu hình này, gồm mức giữ lại, đồng bộ theo tài khoản như các cài đặt khác; khách tách riêng.
- **Quyền**: cần quyền xem tài khoản và giao dịch. Thiếu quyền công nợ hoặc hũ thì khoản đó hiện tên chung, nhưng vẫn nằm trong tổng.

## 5. Giới hạn

- Trả hoá đơn bằng giao dịch thường, không qua "Chạy ngay" ở màn Định kỳ, thì app không biết kỳ đó đã trả và vẫn tính là còn nợ.
- App không có liên kết hoàn tiền, nên khoản hoàn không giảm "đã chi hôm nay".
- Giao dịch ghi ngày tương lai đã nằm trong số dư hiện tại theo quy tắc cũ của app.
- Lịch sử trên biểu đồ suy ngược từ bút toán theo tỷ giá hiện tại; đổi số dư ban đầu của ví sẽ làm đổi cả đoạn này.
- Kiểm tra từng ví không trừ chi linh hoạt, và chỉ xét khoản đã biết ví.

## 6. Thử trên Android và iOS

1. Cập nhật đè lên bản cũ: trang chủ phải y như trước.
2. Áp dụng mẫu "Tài chính thông minh", đặt mức giữ lại, ghi một khoản chi nhanh; mức chi phải giảm đúng số đó.
3. Vào màn Định kỳ chọn "Chạy ngay" một khoản chi; khoản đó rời "Sắp tới", mức chi không đổi.
4. Bật ẩn tiền và VoiceOver hoặc TalkBack: không nghe thấy số tiền nào.
5. Để app nền qua 0 giờ rồi mở lại: số ngày còn lại và "đã chi hôm nay" phải đổi.
6. Bật chế độ máy bay, đóng và mở lại app; đăng xuất rồi vào tài khoản khác.

## 7. Tệp

**Mới:** `app/lib/data/home_plan.dart`, `app/lib/features/home_plan.dart`, `app/test/home_plan_test.dart`, `app/test/home_plan_ui_test.dart`.

**Sửa (`app/lib`):** `app.dart`, `providers.dart`, `data/balance_overview.dart`, `data/logic.dart`, `data/report/report_planning.dart`, `features/balance_card.dart`, `features/home.dart`, `features/home_settings.dart`, `features/registry.dart`, `features/report/report_blocks.dart`, `features/report/report_pages.dart`.

**Test sửa vì có ba khối và ba màn mới:** `home_layout`, `debt_management`, `weather`, `home_personalization` (HP05: khung cao hơn), `midnight_route_audit`.

## 8. Kết quả kiểm tra (24/12/2026, Flutter 3.50.1, máy Linux)

| Việc | Kết quả |
|---|---|
| Công thức và dữ liệu (`home_plan_test`) | 42/42 đạt, gồm năm ca nghiệm thu 4C |
| Giao diện, bật tắt, đổi tài khoản, quyền, ẩn tiền (`home_plan_ui_test`) | 18/18 đạt |
| Cả bộ 159 tệp, chạy theo từng phần | 2.076 đạt, 6 bỏ qua. 6 ca ảnh (`debt_photos`, `file_store`) hỏng khi bốn phần cùng chạy, chạy lại đạt |
| `flutter analyze` | Không có lỗi; 83 mục như bản gốc |
| `flutter build web --release` | Đạt |
| 10.000 giao dịch giả, môi trường test | Dự báo, mức chi và cảnh báo khoảng 30 ms; biểu đồ khoảng 4 ms |

Hai tệp test ảnh lúc đó chờ cố định 50–200 ms nên hỏng khi ổ đĩa bận; sau đó đã sửa để chờ ảnh ghi xong thật.

**Chưa chạy:** Android và iPhone thật, VoiceOver, TalkBack, chế độ máy bay và thời gian mở trang trên máy thật. Test máy chủ không chạy vì không đổi máy chủ.

## 9. Sửa sau rà soát 986fdde: TQ-01 và TQ-02, 24/12/2026

Chưa thử trên điện thoại. Các lỗi giọng nói cùng đợt nằm ở `docs/quick-entry/HANDOVER.md` mục 9.

| Mã | Nguyên nhân | Cách sửa |
|---|---|---|
| TQ-01 · P1 | Cảnh báo ví ghép **ngày thiếu đầu tiên** với **mức thiếu lớn nhất** của cả kỳ | Lưu riêng hai cặp ngày và số tiền: lần đầu và lần thiếu nhiều nhất. Mỗi nơi hiển thị lấy trọn một cặp |
| TQ-02 · P2 | Danh sách "Sắp tới" theo số ngày đã chọn, còn cảnh báo thiếu tỷ giá luôn quét 31 ngày | Cả hai lấy từ một lần tính, cùng khung ngày, cùng ví |

**Người dùng thấy gì khác**

- Thẻ cảnh báo: "Ngày 25/12, BIDV có thể thiếu 100.000 ₫". Bỏ đoạn đuôi "để trả khoản đã gắn" cho gọn.
- Màn Mức chi, phần Theo từng ví: thêm dòng "Thiếu nhiều nhất 800.000 ₫ ngày 28/12" khi về sau còn thiếu nhiều hơn.
- Nhiều ví cùng thiếu: khối Sắp tới nhắc ví thiếu sớm nhất, giống thẻ cảnh báo. Trước đây lấy ví đứng đầu danh sách.
- Có khoản bị bỏ ra vì thiếu tỷ giá thì không còn ghi "Không có khoản nào", mà ghi "Khoản dùng USD trong 14 ngày tới chưa hiện vì thiếu tỷ giá." Khối Sắp tới ở Tổng quan trước đây không báo điều này.

Khung N ngày tính từ hôm nay tới trước đầu ngày thứ N. Ngày 24/12, khung 7 ngày là 24–30/12. Khoản quá hạn vẫn tính vào hôm nay. Thứ tự ưu tiên cảnh báo, công tắc từng khối và chế độ ẩn tiền giữ nguyên.

**Kết quả kiểm tra (Flutter 3.50.1, Linux).** "Trước" là mã 986fdde chạy cùng ngày trên bản sao riêng.

| Lệnh | Trước | Sau |
|---|---|---|
| `home_plan_test` | 42 đạt | 50 đạt |
| `home_plan_ui_test` | 18 đạt | 21 đạt |
| `flutter test` cả bộ, chia ba phần | 2.242 đạt, 6 bỏ qua, 0 hỏng | 2.308 đạt, 6 bỏ qua, 0 hỏng |

Trên mã cũ, dữ liệu BIDV của kế hoạch cho ra 800.000 ₫ ngày 25/12 thay vì 100.000 ₫, và khung "Hôm nay" vẫn báo thiếu tỷ giá USD của khoản ngày 31/12.

**Thử trên điện thoại:** tạo dữ liệu BIDV như trên và so ba nơi: thẻ cảnh báo, Sắp tới, Mức chi. Đổi Hôm nay / 7 / 14 / 30 ngày với một khoản USD chưa có tỷ giá, rồi thêm tỷ giá. Làm lại khi bật ẩn tiền. **Chưa chạy trên Galaxy A11 hay iPhone.**

**Tắt hoặc quay lại:** tắt "Cảnh báo thiếu tiền" hoặc "Khoản sắp tới" trong cấu hình trang chủ; hoặc revert thay đổi này. Dữ liệu lưu không đổi. **Tệp sửa:** `app/lib/data/home_plan.dart`, `app/lib/features/home_plan.dart` và hai tệp test cùng tên.

## 10. Sửa trước TestFlight: TQ-03 đến TQ-06, 24/12/2026

Làm trên nền `cce86a8`. **Chưa thử trên điện thoại.** Không đổi máy chủ, dữ liệu đã lưu hay số phiên bản. Phần Nhập nhanh và giọng nói cùng đợt nằm ở `docs/quick-entry/HANDOVER.md` mục 10.

| Mã | Nguyên nhân | Cách sửa |
|---|---|---|
| TQ-03 | Khoản định kỳ quá hạn bị coi là "cần xác nhận", nên biến mất khi tắt công tắc đó | Quá hạn và chưa xác nhận là hai trạng thái riêng. Khoản chi quá hạn luôn tính một lần vào hôm nay. Khoản thu quá hạn chưa nhận không được cộng |
| TQ-04 | Tuổi lịch sử lấy theo giao dịch cũ nhất của cả sổ, nên ví mới bị bù nhiều ngày chi 0 | Dùng khoảng ngày mà mọi ví đã chọn đều có dữ liệu, tối đa 90 ngày |
| TQ-05 | Khoản chi không quy đổi được bị bỏ qua, ngày đó thành ngày chi 0 | Còn khoản thiếu tỷ giá trong lịch sử thì không ước tính chi thường ngày. Số dư và khoản có lịch vẫn tính |
| TQ-06 | Ghi nhận mã tiền thiếu tỷ giá trước khi lọc khoản | Lọc trước, quy đổi sau. Khoản bị loại không gây cảnh báo |

### 10.1 Người dùng thấy gì khác

- Khoản quá hạn ghi "chưa ghi". Khoản thu quá hạn ghi "chưa nhận, không tính vào dự báo".
- Thiếu tỷ giá trong lịch sử: hiện "Chưa ước tính chi thường ngày do thiếu tỷ giá USD (1 khoản, 1 ngày)" và nút **Bổ sung tỷ giá**. Thêm tỷ giá là tính lại ngay.
- **Chọn một ví chưa từng có giao dịch** thì phần chi thường ngày tắt cho cả nhóm ví và nêu tên ví đó. Bỏ ví đó khỏi "Mốc, ví và mức giữ lại" là có ước tính trở lại.
- Chi tiết theo ví: ví có khoản thiếu tỷ giá thì nói rõ chưa biết đủ hay thiếu.
- Thống kê và Mô phỏng dùng cùng bộ tính nên thay đổi theo.

### 10.2 Kết quả kiểm tra (Flutter 3.50.1, Linux)

"Trước" là mã `cce86a8` chạy cùng ngày trên bản sao riêng.

| Kiểm tra | Mã cũ | Sau khi sửa |
|---|---|---|
| `home_plan_forecast_test` (mới, 27 ca) | 19 hỏng | 27 đạt |
| Hai ca giao diện mới trong `home_plan_ui_test` | 2 hỏng | 2 đạt |
| `home_plan_test` và `home_plan_ui_test` | Không chạy riêng | 73 đạt |
| `flutter test` cả bộ, chia ba phần | 2.308 đạt, 6 bỏ qua, 0 hỏng | 2.372 đạt, 6 bỏ qua, 0 hỏng |

Ví dụ của kế hoạch: ví 5.000.000 ₫, tiền nhà quá hạn 3.000.000 ₫. Dự báo là 2.000.000 ₫ dù bật hay tắt "cần xác nhận"; trả xong số dư còn 2.000.000 ₫ và không bị trừ lần nữa. TQ-01 và TQ-02 vẫn đạt trong bộ test.

### 10.3 Thử trên điện thoại

| Ca thử | Galaxy A11 | iPhone |
|---|---|---|
| BIDV thiếu 100.000 ₫ ngày 25/12 và 800.000 ₫ ngày 28/12, đúng ở ba nơi | Chưa chạy | Chưa chạy |
| Tiền nhà quá hạn: bật, tắt "cần xác nhận" ra cùng một số; "Chạy ngay" xong không bị trừ lại | Chưa chạy | Chưa chạy |
| Khoản thu quá hạn: có nhắc, không cộng | Chưa chạy | Chưa chạy |
| Chi USD chưa có tỷ giá: có lời nhắc, bấm nút, thêm tỷ giá, ước tính hiện lại | Chưa chạy | Chưa chạy |
| Ví cũ và ví mới 5 ngày: chọn riêng, chọn cả hai | Chưa chạy | Chưa chạy |
| Bật ẩn tiền: các màn trên không lộ số | Chưa chạy | Chưa chạy |

### 10.4 Quay lại

Tắt khối tương ứng trong cấu hình trang chủ, hoặc revert riêng các tệp dưới đây. Không có dữ liệu nào phải chuyển đổi.

**Tệp sửa:** `app/lib/data/report/report_planning.dart`, `data/home_plan.dart`, `data/logic.dart` (ngày có giao dịch đầu tiên của từng ví), `features/home_plan.dart`, `features/report/report_blocks.dart`, `features/report/report_pages.dart`, `app/test/home_plan_ui_test.dart`. **Tệp mới:** `app/test/home_plan_forecast_test.dart`.
