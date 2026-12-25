# LinTin iOS WidgetKit & Firebase Push (TestFlight)

Tài liệu vận hành cho target WidgetKit `LHTWidget` (`vn.lht.lintin.LHTWidget`) và luồng Firebase Cloud Messaging (APNs Production) trên iOS + Windows IIS.

## 1. Cấu trúc Xcode & Entitlements

- **Runner** (`vn.lht.lintin`, Team `LW3CBN8949`):
  - `app/ios/Runner/Runner.entitlements`: `aps-environment` + `com.apple.security.application-groups` (`group.vn.lht.money`).
  - `app/ios/Runner/Info.plist`: giữ `UIBackgroundModes` (`remote-notification`).
- **LHTWidget** (`vn.lht.lintin.LHTWidget`, Team `LW3CBN8949`):
  - `app/ios/LHTWidget/LHTWidget.swift`: hỗ trợ iOS 15.5+ (dùng `WidgetBackgroundCompat` fallback cho iOS < 17), tên hiển thị `LinTin`, `kind = "LHTWidget"`.
  - `app/ios/LHTWidget/Info.plist`: `NSExtensionPointIdentifier = com.apple.widgetkit-extension`, dùng chung `$(FLUTTER_BUILD_NAME)` và `$(FLUTTER_BUILD_NUMBER)`.
  - `app/ios/LHTWidget/LHTWidget.entitlements`: chỉ `com.apple.security.application-groups` (`group.vn.lht.money`), **không** gắn `aps-environment` hay liên kết Firebase/Flutter engine.
  - `app/ios/Runner.xcodeproj/project.pbxproj`: đã khai báo target `LHTWidget` (`LHTWidget.appex`), dependency và `Embed App Extensions` vào `Runner`.

## 2. Đồng bộ dữ liệu Widget (`background.dart` ↔ `LHTWidget.swift`)

Flutter ghi vào `group.vn.lht.money` qua `HomeWidget.saveWidgetData`:
- `month_expense`, `month_income`, `month_label`, `month_end`: hết kỳ (`today >= month_end`) widget tự về `0`, không hiện số tháng cũ.
- `hide_money`: khi bật ẩn số dư ở Trang chủ, widget che thành `••••••` và xoá `daily_expense`.
- `love_start` (`yyyy-MM-dd`): widget tự tính số ngày theo ngày địa phương (`diff + 1`, khớp `Love.days`).
- `events` (`yyyy-MM-dd|HH:mm|Tiêu đề`, 7 ngày tới): widget tự lọc đúng ngày hôm nay, sắp xếp theo giờ và làm mới qua nửa đêm.
- Khi đăng xuất/xoá tài khoản (`session.dart`), `store.wipe()` + `seedDefaults()` xoá dữ liệu cũ và `_widgetEpoch` huỷ mọi lượt ghi chậm của tài khoản trước.

## 3. Firebase & Windows IIS

- **App iOS (`push_service.dart`)**:
  - Chờ `getAPNSToken()` có giá trị với retry hữu hạn (`_apnsBackoff`) trước khi gọi `getToken()`, đồng thời thử lại khi app `resumed` hoặc đăng nhập; không chặn UI khởi động và không áp dụng điều kiện APNs trên Android.
  - Chống trùng thông báo với SignalR qua `tryClaimMessageNotice` và tắt alert hệ thống ở foreground để chỉ hiện Top Banner trong app.
- **Firebase Console**:
  - Kiểm tra **Cloud Messaging → LinTin iOS → Production** đã tải lên APNs Auth Key (`.p8`), Key ID `LGN9ZF7V8X`, Team ID `LW3CBN8949`.
- **Windows IIS (`FcmPushSender.cs`, `ChatPushWorker.cs`)**:
  - `FcmPushSender` ưu tiên `FIREBASE_CREDENTIALS_JSON` trước `FIREBASE_CREDENTIALS_PATH`. Nếu chuyển sang dùng file JSON ngoài thư mục website (ví dụ `D:\Service\LinTin\Secrets\firebase-admin.json`):
    1. Đặt biến môi trường `FIREBASE_CREDENTIALS_PATH=D:\Service\LinTin\Secrets\firebase-admin.json` (và xoá biến `FIREBASE_CREDENTIALS_JSON` cũ nếu có).
    2. Cấp quyền đọc (Read) file JSON cho đúng **IIS App Pool Identity** (`IIS AppPool\<TenPool>`).
    3. **Recycle App Pool** sau khi đổi cấu hình để `FcmPushSender` nạp lại credential mới.
  - Không đưa file `.p8` hoặc `firebase-admin.json` vào repository, app hoặc log.

## 4. Quy trình build Codemagic (`ios-validate` → `ios-release`)

- `codemagic.yaml` dùng `provisioning_profiles: [lintin_app_store_push, lintin_widget_app_store]` và `certificates: [lintin_apple_distribution]` (không dùng profile cũ `lintin_app_store`).
- Trước khi chạy release, kiểm tra build number cao nhất trên App Store Connect / TestFlight (mốc hiện tại trong `app/pubspec.yaml` là `1.1.3+20`). Có thể truyền biến môi trường `IOS_BUILD_NUMBER` (ví dụ `21` hoặc cao hơn số hiện tại trên TestFlight) khi chạy workflow trên Codemagic để không ảnh hưởng mã Android.
- **Bước 1**: Chạy thủ công workflow **`ios-validate`** trên nhánh `main` (chạy `verify-ios-profiles.sh`, `xcodebuild -list`, `flutter build ipa`, `verify-ios-ipa.sh`, xuất `.ipa` artifact và **không** publish).
- **Bước 2**: Khi `ios-validate` đạt xanh, chạy thủ công **`ios-release`** để xuất IPA và gửi lên TestFlight.

## 5. Checklist kiểm thử trên iPhone thật

1. Cài bản TestFlight, đăng nhập và cấp quyền Thông báo.
2. Thêm widget **LinTin** lên màn hình chính (Small & Medium), đối chiếu thu/chi tháng, số ngày yêu và lịch hôm nay với trong app; tạo giao dịch thử, bật ẩn tiền, chạm widget mở app, đăng xuất và kiểm tra widget tự làm mới.
3. Gửi thử push từ Firebase Console tới FCM token thiết bị, sau đó dùng tài khoản thứ hai nhắn tin thật khi app đang mở, chạy nền và đã tắt hẳn (cold start) để xác nhận chỉ hiện 1 thông báo, chạm mở đúng phòng chat và không nhận tin sau khi đăng xuất.

## 6. Nói để nhập và Gõ nhanh (Quick Entry 2.0)

Hướng dẫn cho người dùng: [HUONG_DAN_NOI_VA_WIDGET.md](quick-entry/HUONG_DAN_NOI_VA_WIDGET.md).

| Mục | Giá trị |
|---|---|
| ID thao tác | `quickVoice`, `quickText`, khai báo trong `widget_actions.dart` và `WidgetActionCode` (Swift). Test so khớp hai bên. |
| URI | `lhtmoney://tx/quick-voice?homeWidget`, `lhtmoney://tx/quick-text?homeWidget`. Chỉ mang tên thao tác. |
| Màn hình khóa | Khóa cấu hình `lockAction`. Thiếu khóa này thì widget giữ hành vi cũ. |
| Từng widget (iOS 17+) | Tham số "Thao tác chính" trong `SelectWidgetConfigIntent`, mặc định "Theo cấu hình" |
| iOS 15.5 và 16 | `StaticConfiguration`, dùng cấu hình mặc định đặt trong app |

**Thứ tự ưu tiên:** quyền và công tắc hiện tại → lựa chọn riêng của widget → cấu hình đã lưu → mặc định an toàn.

**URL không bao giờ tự mở micro.** App khác cũng gọi được `lhtmoney://`, nên app chỉ mở bảng nói và chờ một lần chạm. Extension không dùng micro và không xin thêm quyền.

**Giới hạn:** URL không cho biết lần chạm đến từ màn hình chính hay màn hình khóa. Khi chỉ tắt một trong hai công tắc, nút nói bên đó bị gỡ khỏi widget ở lần làm mới kế tiếp; widget chưa kịp làm mới vẫn mở được bảng nói, nhưng không nghe. Tắt công tắc giọng nói chung thì mọi lối đều bị chặn ngay trong app.

**Kiểm trên iPhone:** cả hai widget A và B ở mục 8 của hướng dẫn; ba kiểu màn hình khóa; app đã tắt hẳn, chạy nền, đang khóa app; đang có nháp; nâng cấp từ bản có widget cũ.
