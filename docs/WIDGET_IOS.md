# Widget iOS LinTin — hướng dẫn cho chủ tài khoản Apple

Target widget đã nằm sẵn trong `app/ios/Runner.xcodeproj`, không cần mở Xcode để thêm.

| Mục | Giá trị |
| --- | --- |
| App chính | `vn.lht.lintin` |
| Widget | `vn.lht.lintin.LHTWidget` |
| App Group | `group.vn.lht.money` |
| Widget kind | `LHTWidget` |
| URL scheme | `lhtmoney` |
| iOS tối thiểu | 15.5 |

## 1. Apple Developer (làm một lần)

1. **Identifiers → App Groups → +**: tạo `group.vn.lht.money`.
2. **Identifiers → App IDs**:
   - Mở `vn.lht.lintin` → bật **App Groups** → *Configure* → chọn `group.vn.lht.money` → Save.
   - Tạo App ID mới `vn.lht.lintin.LHTWidget` → bật **App Groups** → chọn `group.vn.lht.money`.
3. **Profiles**: tạo lại profile *App Store* cho `vn.lht.lintin` (profile cũ không có App Group nên sẽ ký lỗi), và tạo profile *App Store* mới cho `vn.lht.lintin.LHTWidget`. Cả hai dùng cùng chứng chỉ Distribution.

> ⚠️ Chưa làm bước 1–3 mà merge nhánh này vào `main` thì workflow `ios-release` sẽ hỏng ở bước ký.

## 2. Codemagic

1. **Team settings → Code signing identities → iOS provisioning profiles**: tải lên (hoặc *Fetch from Developer Portal*) 2 profile ở trên. Giữ chứng chỉ Distribution như cũ.
2. Chạy workflow **`ios-validate`** trên nhánh `feature/ios-widget-appstore`. Workflow này:
   - kiểm tra cấu trúc project (`ios/scripts/check_widget_project.py`);
   - build IPA đã ký;
   - kiểm tra IPA (`ios/scripts/verify_ipa.sh`): có `LHTWidget.appex`, bundle id, phiên bản khớp app chính, chữ ký, App Group trong entitlements và profile.
   - **Không** đẩy lên TestFlight.
3. `ios-validate` xanh → merge vào `main` → chạy **`ios-release`** để đẩy TestFlight.

## 3. Thử trên iPhone

1. Cài bản TestFlight, mở LinTin và đăng nhập một lần (app ghi dữ liệu cho widget).
2. Giữ màn hình chính → **+** → tìm **"LinTin"** → chọn cỡ nhỏ hoặc vừa.
3. Kiểm tra:
   - Chạm widget nhỏ → mở Trang chủ.
   - Widget vừa: "+ Chi" / "+ Thu" mở form giao dịch đúng loại; chạm phần lịch → mở Lịch trình.
   - Đăng xuất → widget chuyển sang "Đăng nhập LinTin", không còn số liệu cũ.
   - Cài đặt → Quyền riêng tư → bật "Widget: ẩn số tiền" → widget hiện `••••••`.

## Dữ liệu app ghi cho widget

- Khoá chính `lintin_snapshot_v1`: JSON có `schemaVersion`. Mẫu nằm ở `app/test/fixtures/widget_snapshot_v1.json`, test Swift (`RunnerTests/WidgetSnapshotTests.swift`) và Dart dùng chung mẫu này.
- Các khoá rời cũ (`month_expense`, `events`, `important`…) vẫn được ghi để widget Android đọc.
- Việc ghi đi qua `WidgetPublisher` (`lib/data/widget_snapshot.dart`): ghi lần lượt từng bản, không ghi lại khi dữ liệu không đổi, và huỷ bản đang ghi dở khi người dùng đăng xuất.
- Widget tự làm mới lúc nửa đêm và khi sang kỳ tài chính mới.
