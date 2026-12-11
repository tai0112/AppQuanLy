# Đồng bộ & độ ổn định — khoá SQL, cursor pull, hàng đợi offline, push outbox

Kế hoạch: `LinTin_KeHoach_CaiThien_DongBo_Va_DoOnDinh.md` (mốc `bfbb1c1`). RabbitMQ: hoãn.

## 1. Khoá ứng dụng SQL (`sp_getapplock`)

- `AppDbContext.AcquireAppLockAsync` đọc mã trả về: ≥ 0 là có khoá; −1 (hết giờ chờ), −2 (bị huỷ), −3 (bị chọn làm nạn nhân deadlock)
  → `AppLockException` (HTTP 503, mã `BUSY`, header `Retry-After`: 1 giây với −3, 3 giây với các mã khác).
  −999 (lỗi tham số hoặc phiên) → lỗi 500. Gọi khi chưa mở transaction → `InvalidOperationException`.
- Trước đây mã trả về bị bỏ qua: thao tác chờ quá 10 giây **vẫn ghi** mà không giữ khoá. Đã chứng minh lỗi bằng cách chạy test với code cũ.
- Hàm được dùng khi: rút/nạp hũ (`hu:{jarId}`) và trả nợ (`congno:{debtId}`).
- Test: `AppLockTests` (6 ca) — hết giờ chờ khoá thì không ghi, sau đó thử lại thì thành công; hai lần trả nợ đồng thời; hai lần rút hũ đồng thời.

## 2. Cursor pull theo thứ tự commit

- Mỗi bảng được đồng bộ có thêm cột `PhienBanDongBo` kiểu `rowversion`: SQL Server tự tăng cột này ở **mọi** lệnh ghi, kể cả worker và SQL chạy trực tiếp.
- Cận trên của mỗi lượt pull là `MIN_ACTIVE_ROWVERSION()`, nên bản ghi của transaction chưa commit không bị vượt qua.
  Cursor trả về là `rv1:{cận trên − 1}`.
- Migration `SyncRowVersionCursor` thêm cột và index vào 41 bảng. Trên bảng lớn, migration có thể chạy lâu.
- Ca đặc biệt:
  - Xoá mềm cũng làm tăng rowversion.
  - Lịch trình mới được chia sẻ: kéo cả cây dữ liệu của lịch trình đó.
  - Cursor không hợp lệ thì bị bỏ qua.
  - Cursor lớn hơn CSDL (ví dụ sau khi khôi phục backup) → `reset: true` kèm ảnh chụp đầy đủ.
- App cũ chỉ gửi `since`: máy chủ lùi mốc 30 giây. Bản ghi trùng thì vô hại, vì app bỏ qua bản ghi giống hệt và bản ghi đang sửa dở.
- App mới gửi cả `cursor` và `since` (máy chủ cũ bỏ qua cursor). Thứ tự lưu: flush bản ghi xuống đĩa → lưu cursor → flush meta.
  Nếu app bị tắt giữa chừng, lượt sau kéo lại phần đó, không mất dữ liệu.
- Pull vẫn có thể phải chờ dòng chưa commit (READ COMMITTED), giống trước đây. Chưa bật READ_COMMITTED_SNAPSHOT.
- Test:
  - .NET `SyncCursorTests` (11 ca): commit muộn 800 ms vẫn được kéo, và test chứng minh mốc giờ đơn thuần làm mất bản ghi đó.
  - Flutter `sync_outbox_cursor_test`: cursor còn sau khi mở lại app; lỗi giữa lượt thì cursor không tiến.

## 3. Hàng đợi offline (bài viết, tin nhắn)

- Lỗi tạm thời — mất mạng/timeout, huỷ, 408, 425, 429, 5xx — **giữ** mục đó và mọi mục sau nó, để không đảo thứ tự tin.
- Thử lại sau 2 s, 4 s, 8 s… tối đa 5 phút, lệch ngẫu nhiên ±20%. Nếu máy chủ gửi `Retry-After` thì dùng giá trị đó.
- Lịch thử lại lưu trong meta `outboxRetry`, nên vẫn còn sau khi khởi động lại app.
- Lượt tự động tôn trọng lịch chờ. Bấm "Đồng bộ" hoặc gửi tin mới thì thử ngay.
- Lỗi nghiệp vụ (4xx khác): giữ hành vi cũ — tin nhắn chuyển sang "Gửi lại / Huỷ", bài viết còn bản nháp.
- Gửi lại luôn dùng **ID gốc**. Máy chủ idempotent theo ID, nên trường hợp máy chủ đã ghi nhưng phản hồi bị mất không tạo bản trùng.
- Mỗi mục ghi tài khoản đã soạn. Sau khi đổi tài khoản, mục của tài khoản cũ bị bỏ, không gửi dưới phiên mới.
- Test: `sync_outbox_cursor_test` (17 ca).

## 4. Realtime & hiệu năng pull

- Lỗi: app không đăng ký `PostUpdated`, `PostReactions`, `RelationshipChanged` trên NotificationHub, nên listener trong
  `social.dart`, `reactions_ui.dart`, `relationship_action.dart` và `couple.dart` không bao giờ chạy. Đã sửa.
- `realtime_contract_test` quét mã máy chủ: thiếu tên sự kiện nào thì test báo đỏ.
- Đo trên SQL Server cục bộ với 10.000 giao dịch cho mỗi người dùng, 2 người dùng (`LHT_PERF=1 dotnet test --filter SyncPullPerfTests`), 15 lần đo:

| Loại pull | p50 ms | p95 ms | Số câu SQL | Byte JSON | Bản ghi |
|---|---|---|---|---|---|
| Đầy đủ (10.000 giao dịch) | 225.5 | 558.5 | 42 | 6.671.186 | 10.041 |
| Tăng dần — cursor (20 thay đổi) | 25.4 | 44.5 | 43 | 13.648 | 20 |
| Tăng dần — `since` của app cũ (trước đây) | 29.5 | 45.2 | 43 | 13.648 | 20 |
| Rỗng — cursor | 28.1 | 92.5 | 43 | 98 | 0 |

- Kết luận:
  - **Chưa cần phân trang**: pull tăng dần và pull rỗng dưới 50 ms (p95 < 100 ms).
  - Pull đầy đủ chỉ chạy khi đăng nhập hoặc kéo lại toàn bộ.
  - Khoảng 43 câu SQL mỗi lượt (một câu cho mỗi bảng) là chi phí cố định, chấp nhận được với chu kỳ đồng bộ hiện tại.
  - Nếu cần giảm 6,7 MB của pull đầy đủ: Cloudflare đã nén cho client; có thể bật nén ở origin, đổi lại tốn CPU máy chủ.
  - Phân trang pull đầy đủ chỉ nên làm khi một tài khoản vượt khoảng 100.000 bản ghi.

## 5. Push tin nhắn qua SQL Outbox

- `ChatService.SendAsync` ghi tin nhắn và các dòng `HangDoiThongBaoDay` (mỗi người nhận một dòng, duy nhất theo tin + người nhận)
  **trong cùng một `SaveChanges`**. Transaction bị rollback thì không còn tin, cũng không còn dòng push.
- `ChatPushWorker` chạy nền, được đánh thức ngay khi có tin mới; nếu không thì tự quét mỗi 5 giây.
- Nhận việc: `UPDATE … WHERE còn chờ AND (chưa ai giữ OR hết hạn giữ)` gán mã lượt và hạn giữ 2 phút. SQL Server kiểm lại điều kiện
  sau khi khoá dòng, nên nhiều máy chủ chạy song song không nhận trùng việc.
- Quy tắc được xét **lúc gửi**: tin đã thu hồi hoặc xoá, người nhận đã rời phòng, tắt tiếng, chặn nhau, tắt thông báo chat → bỏ qua.
  "Ẩn nội dung trên màn khoá" → hiện nội dung chung chung. Tin cũ hơn 6 giờ → bỏ.
- Lỗi FCM/APNs:
  - `FcmPushSender.DeliverAsync` báo lại người nhận gặp lỗi tạm thời (mạng, Unavailable, Internal, QuotaExceeded) mà chưa thiết bị nào nhận được.
  - Chỉ những người đó được thử lại: 5 s, 10 s… tối đa 30 phút. Sau 8 lần thì bỏ cuộc.
  - Token hỏng bị xoá như trước.
- Dọn dẹp: các dòng đã xong quá 7 ngày bị xoá mỗi giờ.
- **Giới hạn trùng (giao ít nhất một lần):** worker có thể chết sau khi FCM đã nhận nhưng trước khi ghi "xong". Khi hạn giữ hết,
  lượt sau sẽ gửi lại. Hệ quả trên máy: Android gộp theo tag `chat_{hội thoại}`, iOS gộp theo thread. Người dùng có thể thấy thông báo
  hiện lại một lần, nhưng không mất thông báo.
- Test: `ChatPushOutboxTests` (9 ca):
  - cùng transaction và rollback;
  - gửi một lần;
  - chỉ thử lại người lỗi;
  - lỗi nhà cung cấp và bỏ cuộc sau 8 lần;
  - worker chết bị nhận lại, việc đang được giữ hợp lệ thì không bị đụng;
  - 4 worker đồng thời với 240 dòng: không dòng nào bị gửi hai lần;
  - quy tắc xét lúc gửi;
  - tin cũ và dọn dẹp.

## 6. Cập nhật APK

- `AppUpdater.download()` khoá **đồng bộ** trước `await` đầu tiên. Trước đây phase chỉ đổi sang "đang tải" sau 3 lệnh await,
  nên bấm nhanh hai lần sẽ mở hai lượt cùng ghi một tệp `.part`.
- Huỷ trong lúc đang chuẩn bị (chưa mở kết nối) giờ có tác dụng.
- Test: `app_update_download_lock_test` — bấm 3 lần liên tiếp, huỷ khi đang chuẩn bị, lỗi kênh thì thử lại được.

## Chưa làm được trong môi trường này

- Chưa kiểm trên máy thật hoặc trình giả lập:
  - cài đè từ manifest staging có artifact theo ABI;
  - tải thật, huỷ, mất mạng giữa lúc tải.
- FCM/APNs thật: cần credentials Firebase trên staging.
- Đo pull trên máy chủ production qua Cloudflare.
- Triển khai production cần chạy 2 migration (`SyncRowVersionCursor`, `HangDoiThongBaoDay`), và chỉ thực hiện khi có yêu cầu riêng.
