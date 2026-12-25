# Hướng dẫn: nói để nhập và đặt nút ra ngoài màn hình iPhone

Dành cho người dùng LinTin. Bản này cần được cài qua TestFlight trước; các bước trên iPhone viết theo thiết kế của iOS và **chưa được thử trên máy thật**, nên tên mục có thể khác đôi chút.

## 1. Bật nút micro trong LinTin

Vào **Cài đặt → Giao dịch → Tùy chỉnh Nhập nhanh và giọng nói**. Bật những gì bạn cần rồi bấm **Lưu**. Chưa bấm Lưu thì chưa có gì đổi.

| Muốn | Bật |
|---|---|
| Chạm nút + để gõ nhanh, giữ nút + để nói | Ưu tiên nhập nhanh |
| Micro trên thẻ Nhập nhanh ở Tổng quan | Micro ở Tổng quan |
| Micro cạnh nút thêm trong danh sách và lịch | Micro ở Giao dịch |
| Micro cạnh ô số tiền khi tạo giao dịch | Micro trong form giao dịch |
| Giữ nút micro để nói, thả để dừng | Giữ nút micro để nói |

Sau khi cập nhật, LinTin không tự bật các nút này. Mỗi tài khoản có cài đặt riêng, chế độ khách cũng vậy.

**Giữ để nói:** giữ nút tới khi thấy "Đang nghe", nói, rồi thả tay. Kéo sang trái để hủy. Lần đầu tiên phải chạm để nói, vì iPhone cần hỏi quyền micro.

## 2. Xem lại trước khi lưu

- Bấm **×** để bỏ một khoản, hoặc vuốt khoản đó sang trái. Bỏ nhầm thì bấm **Hoàn tác**. Lời báo ẩn sau 5 giây, nhưng mũi tên hoàn tác ở thanh trên vẫn còn.
- Chạm **số tiền** để sửa ngay. Chạm ví, danh mục hoặc ngày để đổi.
- **Bỏ lượt** bỏ mọi khoản của một lần nói. Khoản bạn đã sửa được giữ lại; bấm lần nữa thì LinTin hỏi trước khi bỏ.
- Chưa bấm **Lưu** thì chưa có khoản nào vào sổ.

## 3. Nói trong form giao dịch

- Nói một khoản, ví dụ "ăn phở ba mươi lăm nghìn": LinTin điền các ô còn trống. Chỉ nói "ba mươi lăm nghìn" thì chỉ điền số tiền.
- Ô bạn đã nhập giá trị khác: LinTin hiện giá trị cũ và mới để bạn chọn. Mặc định giữ giá trị cũ.
- Nói nhiều khoản: chọn một khoản cho form, **hoặc** chuyển tất cả sang nháp Nhập nhanh. Form đang nhập vẫn còn khi bạn quay lại.

## 4. Thêm widget ra màn hình chính

**Bước 1, tạo mẫu trong LinTin:** Cài đặt → Giao diện → Widget → **Thêm cấu hình** → **Nhập nhanh** → Lưu.

- Cỡ nhỏ: cả thẻ là nút Nói để nhập.
- Cỡ vừa: Nói để nhập, Gõ nhanh, Chụp đơn, Thêm chi.
- Cỡ lớn: hàng nút ở trên, nội dung tổng hợp ở dưới.

Muốn đổi nút, thứ tự, nhãn hay biểu tượng thì mở cấu hình đó và sửa mục **Thao tác nhanh**.

**Bước 2, đặt widget:** giữ một chỗ trống trên màn hình chính → nút thêm tiện ích → tìm **LinTin** → chọn cỡ → Thêm tiện ích.

## 5. Sửa widget ngay ngoài màn hình chính (iOS 17 trở lên)

Giữ widget → **Sửa tiện ích**:

- **Cấu hình:** chọn mẫu đã tạo trong LinTin.
- **Thao tác chính:** chọn Nói để nhập, Gõ nhanh, Thêm chi… Cách này dùng được cả khi bạn chưa tạo mẫu nào. Chọn **Theo cấu hình** để quay về mẫu.

"Thao tác chính" chỉ đổi đúng widget bạn đang sửa. Ở cỡ nhỏ, cả widget là thao tác đó. Ở cỡ vừa và lớn, widget có thêm một nút ghi rõ thao tác, các nút khác giữ nguyên.

iOS 15.5 và 16 không có mục này. Widget dùng cấu hình đang đặt **Mặc định** trong LinTin.

## 6. Màn hình khóa (iOS 16 trở lên)

1. Trong LinTin: Cài đặt → Giao diện → Widget → mở cấu hình → mục **Màn hình khóa (iPhone)** → chọn Nói để nhập hoặc Gõ nhanh → Lưu.
2. Trên iPhone: giữ màn hình khóa → Tùy chỉnh → Màn hình khóa → chạm vùng widget → **LinTin** → chọn kiểu tròn, chữ nhật hoặc một dòng.

Widget ở đây chỉ có biểu tượng và nhãn, không có số tiền hay nội dung nháp. Trên iOS 17 trở lên, chạm vào widget khi đang tùy chỉnh để chọn Thao tác chính riêng.

## 7. Bấm widget thì điều gì xảy ra

- **Nói để nhập** mở thẳng bảng nói với nút micro lớn. **Chạm thêm một lần vào nút đó mới bắt đầu nghe.** LinTin không tự bật micro, vì ứng dụng khác cũng có thể gọi cùng đường dẫn mà widget dùng.
- **Gõ nhanh** mở ô gõ kèm bàn phím.
- Nháp đang có được giữ nguyên, khoản mới nối thêm vào.

## 8. Thử hai widget khác nhau

1. Đặt hai widget LinTin cỡ nhỏ.
2. Widget A: Sửa tiện ích → Thao tác chính → **Nói để nhập**.
3. Widget B: Sửa tiện ích → Thao tác chính → **Gõ nhanh**.
4. Bấm A phải ra nút micro lớn. Bấm B phải ra bàn phím.
5. Đổi A về **Theo cấu hình**. B phải giữ nguyên Gõ nhanh.

## 9. Quay lại như cũ

- **Một widget:** Sửa tiện ích → Thao tác chính → Theo cấu hình, rồi chọn lại cấu hình cũ. LinTin không sửa các cấu hình bạn đã có.
- **Một cấu hình:** mở cấu hình → Khôi phục mặc định → Lưu.
- **Nút + và micro trong app:** màn cài đặt ở mục 1 → **Mặc định** → Lưu.
- **Tắt hẳn giọng nói:** tắt **Nhập bằng giọng nói**. Mọi nút nói ngừng hoạt động, kể cả widget chưa kịp làm mới: bấm vào sẽ ra ô gõ kèm lời báo.

Widget có thể đổi chậm vài phút sau khi lưu, do iPhone quyết định lúc làm mới.
