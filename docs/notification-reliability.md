# Độ tin cậy nhắc ngày quan trọng (NT01–NT17)

## Nguyên nhân gốc đã tìm thấy

1. **Android không bao giờ hiện thông báo hẹn giờ.** `AndroidManifest.xml` thiếu hai receiver của flutter_local_notifications
   (`ScheduledNotificationReceiver`, `ScheduledNotificationBootReceiver`) và quyền `RECEIVE_BOOT_COMPLETED`. Tới giờ
   AlarmManager gửi intent tới một receiver không khai báo nên không có thông báo nào. Sau khi khởi động lại máy, lịch
   chờ cũng bị mất. Đã bổ sung theo README của plugin 23.0.3.
2. **iOS:** `AppDelegate` chưa gán `UNUserNotificationCenter.delegate`, nên thông báo không hiện khi app đang mở và có thể
   không mở đúng màn khi bấm. Đã bổ sung.
3. **Nhãn "trước 30 phút" sai ở chi tiết sự kiện.** Dòng `remindBefore` ở card dưới hiện vô điều kiện. Giờ ngày quan
   trọng chỉ hiện nhắc ở một khu duy nhất, dùng resolver chung.
4. **Lập lịch cũ:** mỗi lần lưu bất kỳ (cả giao dịch) đều `cancelAll` rồi lập lại; ngày quan trọng bị giới hạn trong cửa
   sổ 45 ngày (sinh nhật 05/12 tạo ngày 06/12 sẽ không bao giờ được hẹn); biến đếm tăng cả khi plugin bỏ qua; lỗi bị nuốt.
5. **Form sửa ngày quan trọng bản cũ** (cấu hình nhắc riêng là null) tự ghi mặc định 7/1/0, còn JSON hỏng thì bị ghi đè.
   Giờ form chỉ ghi khi người dùng thật sự sửa phần nhắc.

## Kiến trúc

| Thành phần | File | Việc |
|---|---|---|
| Resolver `EffectiveEventReminder` | `app/lib/data/reminder_engine.dart` | Một nguồn nhắc hiệu lực: `multi` / `off` / `legacy` / `none` / `invalid` |
| `inspectReminderSpec` | như trên | Phân biệt null, hợp lệ, hỏng và phiên bản chưa hỗ trợ; mốc trùng thì gộp, mốc ngoài 0–365 thì bỏ, giờ sai coi là hỏng |
| `ImportantPlanner` / `EventPlanner` | như trên | Luôn lập lần diễn ra kế tiếp có mốc ở tương lai, dù xa hơn 45 ngày; duyệt hữu hạn |
| `ReminderAllocator` | như trên | Một bộ phân bổ cho mọi nhóm nhắc; mỗi nhóm có quota tối thiểu; ngày quan trọng ưu tiên mốc gần nhất của từng sự kiện; thứ tự xác định |
| `ReminderIds` | như trên | Id ổn định theo key ngữ nghĩa (FNV, không dùng `String.hashCode`), lưu trong registry; trùng hash thì dò tiếp; dải 1 000 000–1 899 999; id thông báo thử 2 100 000 |
| `ReminderReconciler.diff` | như trên | So lịch mong muốn với lịch chờ thực tế của hệ điều hành rồi chỉ lập hoặc hủy phần khác; không `cancelAll`; lịch ngoài nhóm quản lý được giữ nguyên |
| `ReminderCoordinator` | `app/lib/data/reminder_coordinator.dart` | Chạy single-flight theo hàng đợi gộp; snapshot owner; chỉ theo dõi bảng liên quan; chạy lại khi app trở lại foreground; thử lại hữu hạn; tự lấp slot; web timer; thông báo thử; dữ liệu chẩn đoán |
| `NotifierPort` / `LocalNotifier` | `app/lib/data/notifications.dart` | Trả kết quả có kiểu (`ScheduleResult`), đọc `pendingIds`, `permission` (Android/iOS), `cancel(id)`, `scheduleTest` |
| Chẩn đoán | `app/lib/features/notify_diagnostics.dart` | Cài đặt › Thông báo › Kiểm tra thông báo |
| Chi tiết | `ImportantReminderStatus` (`features/important_dates.dart`) | Mỗi mốc kèm ngày giờ và trạng thái trên máy này |

### Chính sách thời gian

Ngày dân sự lấy từ `ImportantDates`: là ngày đã ghi, không trôi theo múi giờ; âm lịch quy đổi theo giờ Việt Nam (UTC+7).
Giờ nhắc là giờ đồng hồ của máy tại ngày đó. `DateTime(y, m, d − n, hh, mm)` được đổi sang instant đúng một lần, khi gọi
plugin. Không trừ 24 giờ, nên qua DST vẫn đúng ngày.

Plan đề xuất giữ giờ Việt Nam. Tôi chọn giờ máy vì người dùng ở nước ngoài thấy "09:00" là 9 giờ trên điện thoại của họ.
Âm lịch vẫn quy đổi theo lịch Việt Nam.

### Cấu hình chung (mọi người dùng)

Server có section `Reminders` trong `appsettings.json`. Server đọc nóng section này và giữ bản hợp lệ gần nhất. App lấy
cấu hình qua `GET /api/v1/reminders/config` (không cần đăng nhập) rồi lưu đệm trên máy (`meta reminder.config`). Cấu hình
không gắn với tài khoản và không có bản riêng cho từng người.

| Khoá | Mặc định | Khung |
|---|---|---|
| ImportantDefaultDays | [7, 1, 0] | ≤ 10 mốc, 0..365, phải nằm trong ImportantDayOptions |
| ImportantDefaultTime | 09:00 | HH:mm |
| ImportantDayOptions | [0, 1, 3, 7, 15, 30] | 1..20 mốc |
| ImportantMaxOccurrences | 3 | 1..10 |
| ImportantHorizonDays | 400 | 30..3650 |
| MaxPending | 60 | 10..60 (iOS giới hạn 64) |
| EventWindowDays / CustomWindowDays | 14 / 7 | 1..60 |
| TestDelaySeconds | 10 | 5..300 |
| RetryBackoffSeconds | [30, 120, 600] | ≤ 5 lần, 5..3600 |
| RefillHours | 6 | 1..24 |

## Ma trận nghiệm thu

Test: `app/test/notification_reliability_test.dart` (clock giả 06/12/2026, lịch chờ của OS được giả bằng FakePort),
`app/test/important_dates_test.dart` và `server/tests/LHT.Tests/ReminderConfigTests.cs`.

| ID | Trạng thái | Bằng chứng / ghi chú |
|---|---|---|
| N01–N06, N09–N12 | PASS (unit) | Nhóm "NT01–NT03 resolver hiệu lực" |
| N07 | PASS (code) | Lịch mới lấy `ReminderConfig.defaultSpec` |
| N08 | PASS (code) | Form chỉ ghi `reminderOffsetsJson` khi `rspecTouched` |
| N13, N15, N85 | PASS (widget) | Nhóm "UI chi tiết", 320dp, cỡ chữ ×2 |
| N14 | PASS (code) | Nhắc hoạt động con là nhóm "Hoạt động", nhãn riêng |
| N16–N29, N31–N32 | PASS (unit) | Nhóm "tính ngày & lịch dài hạn" |
| N30 | PASS theo chính sách | Giờ máy, đổi sang instant một lần; chưa thử máy ở nước ngoài |
| N33–N37 | PASS (unit / coordinator) | Allocator, lịch ngoài nhóm được tính và giữ |
| N38–N50, N54–N56, N59–N61, N82, N89, N90 | PASS (coordinator + FakePort) | N89: 1000 sự kiện, khoảng 3300 ứng viên, khoảng 190 ms trên máy dev (không phải số đo thiết bị) |
| N51–N53 | PASS (logic) | Owner đổi thì hủy registry cũ; sync pull làm bảng events đổi nên reconcile chạy lại |
| N57 | PASS (code) | Không đọc được quyền thì báo `unknown` |
| N58 | Giữ chính sách cũ | Trong giờ yên lặng vẫn lập lịch, dùng kênh im lặng |
| N62–N73 | **BLOCKED** | Cần thiết bị Android/iOS thật; môi trường này không có thiết bị hay emulator |
| N74–N75 | PASS (code) | Web: một timer, chỉ chạy khi tab mở; màn chẩn đoán ghi rõ không hứa khi tab đóng |
| N76–N81 | PASS (đã có) | `NotifyDispatcher` chống trùng và chờ ready; payload chỉ gồm id và ngày |
| N83–N84 | PASS (code) | Các nhóm nhắc khác được chuyển nguyên sang coordinator |
| N86–N88 | PASS (code) | Dùng token theme; báo cáo chẩn đoán không có tiêu đề hay nội dung |

## Giới hạn còn lại

- Chưa kiểm thử giao thông báo trên thiết bị thật (N62–N73). Cần chạy APK có receiver mới và ghi timestamp nhận.
- Android dùng `inexactAllowWhileIdle`, có thể trễ khi máy ở Doze. Chưa xin quyền exact alarm (cần duyệt riêng).
- Không cam kết nhắc khi app bị buộc dừng (force-stop) hoặc không được mở trong thời gian rất dài. Muốn bảo đảm dài hạn
  thì cần remote push, là phương án riêng cần duyệt.
- Plugin không trả giờ hẹn của lịch chờ. Giờ hiển thị lấy từ metadata đã gửi; còn trạng thái "đã lập lịch trên thiết bị"
  dựa trên việc id có trong danh sách chờ của hệ điều hành.
