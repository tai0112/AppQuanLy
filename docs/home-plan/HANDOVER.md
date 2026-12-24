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
- Chi linh hoạt là trung vị chi mỗi ngày, tối đa 90 ngày gần nhất. Hôm nay chỉ trừ `max(0, mức thường ngày − đã chi)`. Dưới 30 ngày lịch sử thì chỉ tính khoản có lịch; từ 60 ngày có thêm dải thấp và cao.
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
3. Nợ phải trả quá hạn và kỳ định kỳ chưa ghi được tính một lần vào hôm nay. Trước đây bị bỏ qua.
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

Hai tệp test ảnh chờ cố định khoảng 200 ms cho ảnh ghi xong xuống đĩa, nên hỏng khi thư mục tạm nằm trên ổ đĩa đang bận. Đã thử đối chứng; không liên quan đến phần này.

**Chưa chạy:** Android và iPhone thật, VoiceOver, TalkBack, chế độ máy bay và thời gian mở trang trên máy thật. Test máy chủ không chạy vì không đổi máy chủ.
