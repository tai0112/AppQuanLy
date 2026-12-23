# Bản đồ chi tiêu LinTin: bàn giao (P0–P3)

Nhánh `feature/spending-map` được tạo từ `origin/main` 9493f72 và chưa push. Chỉ app Flutter thay đổi. Backend, CSDL, Web Admin, NGINX, Codemagic và chứng chỉ giữ nguyên.

## 1. Gói và phiên bản

| Gói | Ràng buộc | Bản khoá trong `pubspec.lock` | Giấy phép | Ghi chú |
|---|---|---|---|---|
| flutter_map | ^8.4.0 | 8.4.0 | BSD-3-Clause | Bộ đệm tile có sẵn từ 8.2. Gói thuần Dart, không cần pod hay plugin native. |
| latlong2 | ^0.10.1 | 0.10.1 | Apache-2.0 | Được import trực tiếp nên khai báo trực tiếp. |
| http | ^1.6.0 | 1.6.0 | BSD-3-Clause | Trước đây có sẵn ở dạng phụ thuộc gián tiếp và vẫn giữ bản 1.6.0. Dùng làm client tile riêng. |

Các gói gián tiếp được thêm: dart_earcut, dart_polylabel2, mgrs_dart, proj4dart, simple_sparse_list, unicode, wkt_parser. Không có gói nào khác bị nâng hay hạ phiên bản. Môi trường là Flutter 3.50.1 / Dart 3.14.0, iOS 15.5 (giữ nguyên) và Android minSdk theo Flutter. Không dùng plugin gom ghim hay bản đồ nhiệt: cụm ghim là hàm thuần Dart, lớp nhiệt vẽ bằng `CustomPainter`.

## 2. Luồng người dùng

1. **Thống kê → tab Danh mục → khối "Chi theo địa điểm" → nút "Xem bản đồ".** Khối "Địa điểm" **mặc định hiện** từ 12/2026 (người mới, khách, bố cục chưa lưu danh sách ẩn, bấm "Mặc định"). Bố cục lưu từ trước mà danh sách ẩn có sẵn `locations` thì giữ nguyên, vì bản cũ chép cả danh sách ẩn mặc định nên không phân biệt được "chưa từng chọn" với "đã chủ động tắt"; người dùng tự bật trong "Tuỳ chỉnh báo cáo". Từ bản này lựa chọn chủ động được ghi vào khoá `chosen` của cấu hình. Màn bản đồ dùng bộ lọc hiện tại của Thống kê, gồm kỳ, tài khoản và danh mục, nhưng giữ bản sao riêng nên quay lại Thống kê vẫn giữ bộ lọc cũ.
2. **Lối tắt ở Tổng quan (tuỳ chọn).** Bật khối "Lối tắt bản đồ chi tiêu" trong Tuỳ chỉnh báo cáo. Thẻ này chỉ hiện số liệu và không tải tile. Với bố cục đã lưu từ trước, khối mới vẫn ẩn cho đến khi người dùng bật.
3. **Màn "Bản đồ chi tiêu".**
   - Chip kỳ: Hôm nay, Tuần này, Tháng này, Tuỳ chỉnh. Có thêm lọc tài khoản và danh mục.
   - Hai dòng tổng: "Đã ghim X · N khoản" và "Chưa ghim Y · M khoản ›". Bấm dòng thứ hai để chuyển sang Danh sách.
   - Ba chế độ: Ghim, Nhiệt, Danh sách.
   - Nhiều điểm thì bản đồ tự căn vừa; một điểm thì zoom 16; nút "Xem tất cả" căn lại toàn bộ.
   - Ghim hiện số tiền rút gọn (85k, 1.2tr). Màu VND: dưới 100k xanh lá, dưới 500k xanh dương, dưới 1tr cam, từ 1tr đỏ. Tiền khác dùng màu theme.
   - Khi thu nhỏ, các ghim gộp thành cụm tím hiện "N điểm + tổng". Chạm cụm để phóng to; nếu không tách được thì hiện danh sách các điểm.
   - Chạm ghim mở bảng chi tiết bên dưới bản đồ: tên, tổng, số lần, tỷ trọng và các giao dịch mới nhất trước. Chạm một giao dịch để mở form sửa.
   - Chế độ Danh sách chia nhóm: Có toạ độ, Chỉ có tên, Ngoài vùng bản đồ, Chưa có vị trí. Sắp theo tổng chi hoặc số lần.
   - Ẩn số tiền áp dụng cho ghim (•••), bảng, danh sách và nhãn trợ năng; khi ẩn số tiền thì tắt lớp nhiệt.
4. **Thêm hoặc sửa giao dịch.**
   - Dòng "Địa điểm" mở màn "Chọn địa điểm". Ở đó người dùng chạm bản đồ để đặt ghim, kéo ghim, nhập tên, tìm trong tên địa điểm đã lưu trên máy (bỏ dấu), dùng "Vị trí hiện tại" (chỉ lúc này mới xin GPS) hoặc bấm "Bỏ ghim". Xác nhận bằng "Dùng địa điểm này". Huỷ thì giữ nguyên địa điểm cũ.
   - Nút X bỏ vị trí: xoá cả ba trường `location`, `latitude`, `longitude`.
   - Chỉ tự gắn GPS cho giao dịch mới có ngày hôm nay, khi công tắc Cài đặt → "Vị trí giao dịch" đang bật. Đổi sang ngày khác thì điểm tự gắn bị bỏ và lượt GPS đang chờ bị huỷ; điểm chọn tay vẫn giữ. GPS hoặc tra địa chỉ về muộn không ghi đè lựa chọn tay.
   - Mẫu định kỳ mới chỉ lưu địa điểm khi người dùng bật "Gắn địa điểm này cho các kỳ sau" (mặc định tắt). Giao dịch sinh từ mẫu mà trùng đúng địa điểm của mẫu thì hiện nhãn "Theo mẫu định kỳ". Dữ liệu cũ không bị sửa.

**Gợi ý ghi chú cho App Review** (đường dẫn giao diện cuối cùng):
> Open "Thống kê" → tab "Danh mục" → card "Chi theo địa điểm" (shown by default; re-enable it via "Tuỳ chỉnh báo cáo" if it was turned off) → tap "Xem bản đồ". The map displays expenses with previously saved coordinates. Viewing history and placing a pin manually ("Thêm/Sửa giao dịch" → "Địa điểm" → tap the map) do not require location access. The "Vị trí hiện tại" action uses foreground location only. The expense list remains available without location permission.

Tài khoản review cần dữ liệu mẫu, không dùng lịch sử cá nhân thật.

## 3. Cấu hình và kill switch

- Mọi cấu hình tile nằm ở `app/lib/data/map/map_tiles.dart` (`MapTileConfig`):
  - URL mặc định: `https://tile.openstreetmap.org/{z}/{x}/{y}.png`. Có thể đổi lúc build bằng `--dart-define=LHT_MAP_TILE_URL=…`, kèm `LHT_MAP_ATTRIBUTION` và `LHT_MAP_COPYRIGHT_URL`.
  - `maxNativeZoom` 19, zoom bản đồ 2–18.
  - `panBuffer` 1, không dùng retina mô phỏng.
- **Kill switch khi phát hành:** build với `--dart-define=LHT_MAP_TILES=off`. App không tạo tile layer và không gọi máy chủ tile. Báo cáo, danh sách và ghim trên nền trống vẫn hoạt động. Cách này không cần đổi backend.
- **Công tắc người dùng:** trên màn bản đồ, menu ⋮ → "Tải nền bản đồ (OpenStreetMap)". Giá trị lưu ở meta máy `mapTiles = off`.
- Nếu OSM trả 403 hoặc 429, ngắt mạch tự bật (mục 4).
- Mã nguồn chưa có công tắc từ xa (remote config) để đổi nguồn tile mà không cập nhật app, vì việc đó cần API mới. Nếu sau này cần, nên thêm khoá cấu hình phía server.

## 4. Ghi chú tuân thủ OSM (đã đọc 23/12/2026)

Nguồn đã đọc: OSM Tile Usage Policy, Nominatim Usage Policy, docs.fleaflet.dev ("Using OpenStreetMap (direct)" và "Caching"). Ngoài ra đã đọc mã nguồn flutter_map 8.4.0 để xác minh tham số API.

| Yêu cầu | Cách đáp ứng |
|---|---|
| Một URL HTTPS, không subdomain | URL như trên, không có `{s}`. Test `map_tiles_test` kiểm tra. |
| User-Agent riêng, không dùng mặc định của thư viện | `userAgentPackageName` lấy application ID thật: Android `vn.lht.lht_money`, iOS `vn.lht.lintin`. Header gửi đi là `LinTin/1 (<id>)`, không chứa ID người dùng. Trên web, trình duyệt tự đặt User-Agent và không đổi được. |
| Không gửi Referer từ app native | `TileClient` xoá `Referer`, `Authorization`, `Cookie`. |
| Ghi công luôn hiển thị | `OsmAttribution` ("© OpenStreetMap contributors", liên kết tới https://www.openstreetmap.org/copyright) được vẽ sau cùng ở góc dưới phải vùng bản đồ. Bảng chi tiết và nút bấm nằm ngoài vùng bản đồ nên không che. Có test ở màn 320 dp với chữ 200%. |
| Cache theo Cache-Control / Expires / ETag, tối thiểu 7 ngày | Dùng `BuiltInMapCachingProvider` của flutter_map (giới hạn 100 MB, thư mục cache của hệ điều hành). Bộ đệm đọc các header trên, gửi `If-None-Match`, và mặc định giữ 7 ngày khi thiếu header. Không ép no-cache. Trên web, trình duyệt tự đệm. |
| Không bulk download, không prefetch, không offline | Chỉ tải tile của vùng đang xem. Không có chức năng tải trước hay lưu bản đồ offline. |
| 403 / 429 | `TileClient` ngắt mạch: không gửi thêm yêu cầu, chờ theo Retry-After (tối thiểu 60 giây), hiện banner kèm nút "Danh sách" và "Thử lại". "Thử lại" chỉ mở lại khi đã hết thời gian chờ. Client không bọc `RetryClient`, nên không tự thử lại. |
| Client riêng, không dùng JWT | `TileClient.shared` là `http.Client` riêng, không dùng Dio/ApiClient. Không gửi tên, số tiền, ghi chú hay danh sách toạ độ. |
| Nominatim | Không dùng. Ô tìm kiếm chỉ tìm trong tên địa điểm đã lưu trên máy. Tra địa chỉ dùng `geocoding` sẵn có (dịch vụ của hệ điều hành), không phải Nominatim. |
| Test | Mọi test dùng `MockClient`. Không test nào gọi OSM thật. |

Nếu lưu lượng lớn hoặc bị hạn chế, tắt nền bằng kill switch rồi đánh giá nhà cung cấp khác trước khi mở rộng. Không tự chuyển sang dịch vụ trả phí.

## 5. Dữ liệu, đồng bộ, riêng tư

- Toạ độ được chuẩn hoá ở lớp đọc (`lib/data/map/coords.dart`). Giá trị thiếu, chuỗi lỗi, NaN hoặc ngoài phạm vi không bao giờ thành 0. (0,0) bị coi là giá trị mặc định lỗi; nếu chỉ một trục bằng 0 thì vẫn hợp lệ. Điểm vượt ±85,0511° được liệt kê ở "Ngoài vùng bản đồ" và không bị dịch ghim.
- Tổng trên bản đồ cộng phần chưa ghim luôn bằng tổng chi đủ điều kiện của `ReportEngine.locations`. Khoản thiếu tỷ giá bị loại và hiện cảnh báo "Chưa đầy đủ".
- Đồng bộ: đã có test (`map_location_sync_test.dart`) cho trường hợp sửa rồi xoá vị trí khi offline, sau đó kéo về và đăng nhập máy khác. Không phát hiện mất toạ độ nên không sửa đường đồng bộ hay server.
- Đã cập nhật `app/assets/legal/legal.json`; `app/web/privacy.html` đọc cùng tệp này và có thêm `<noscript>`. Nội dung mới bỏ cam kết tuyệt đối "không chia sẻ bên thứ ba" và tách riêng các luồng: đồng bộ giao dịch, ảnh nền OSM, tra địa chỉ của hệ điều hành, thời tiết, thông báo đẩy.
- Info.plist: chỉ sửa câu chữ của mô tả vị trí. Không thêm Background Location hay Maps Capability, khoá Always giữ nguyên.
- PrivacyInfo.xcprivacy: không đổi. PreciseLocation (linked, App Functionality) đã được khai báo.
- AndroidManifest: release đã có INTERNET và quyền vị trí foreground, không có quyền vị trí nền. Không đổi.

## 6. Việc thủ công trước TestFlight (chủ dự án)

1. Merge nhánh theo quy trình của dự án; agent không push hay merge.
2. Chạy workflow **ios-validate** trên Codemagic và kiểm tra:
   - pod install với iOS 15.5;
   - ký Runner và Widget;
   - push entitlement;
   - `verify-ios-ipa.sh`.
3. Mở App Store Connect và xem số build mới nhất của 1.1.4. Đặt biến **`IOS_BUILD_NUMBER`** (biến này ghi đè `+28` trong pubspec) thành số lớn hơn build đã tải lên, rồi mới chạy **ios-release** (workflow này gửi TestFlight).
4. Trong **App Privacy** trên App Store Connect:
   - Precise Location: giữ "linked to user, App Functionality, no tracking", vì toạ độ giao dịch được đồng bộ theo tài khoản.
   - Không cần khai báo thêm loại dữ liệu cho tile OSM: app không gửi toạ độ giao dịch, chỉ IP và ô bản đồ đang xem như khi tải ảnh. Chủ dự án vẫn nên tự đánh giá lại.
   - Cập nhật Privacy Policy URL nếu trang web chưa nhận bản `legal.json` mới. Phải deploy web để `/privacy.html` hiển thị nội dung mới; việc này chưa làm.
5. Dán ghi chú App Review ở mục 2 và chuẩn bị tài khoản review có dữ liệu mẫu đã có toạ độ.
6. Trên máy thật (iPhone và Android release), kiểm tra:
   - bản đồ tải được và liên kết bản quyền mở được;
   - từ chối quyền vị trí, và chỉ cho phép vị trí gần đúng;
   - giao dịch thường, lịch, thời tiết, đồng bộ.

## 7. Quay lui

- **Nhanh, không cần build lại:** người dùng tắt "Tải nền bản đồ".
- **Build lại mobile:** build với `--dart-define=LHT_MAP_TILES=off` để báo cáo và danh sách vẫn chạy.
- **Gỡ hẳn:** revert các commit của nhánh. Dữ liệu được giữ nguyên vì không có migration và không đổi định dạng: `location`/`latitude`/`longitude` vẫn là các trường cũ. Meta `mapTiles` và khoá bố cục `spendmap` bị bản cũ bỏ qua; `ReportConfig` của bản cũ giữ id lạ trong JSON nhưng không hiển thị.
- Backend không cần build lại hay deploy. Chỉ cần build và phát hành mobile, kèm deploy web nếu muốn `/privacy.html` có nội dung mới.

## 8. Giới hạn còn lại

- iOS chưa được build hay chạy vì không có macOS. Chưa có ảnh chụp màn hình trên thiết bị thật.
- Kéo ghim trong màn chọn dùng `GestureDetector` trên marker. Thao tác chạm-đặt đã có test; thao tác kéo trên thiết bị thật chưa được thử.
- Thiết bị tạo kỳ định kỳ (`runDueRecurringRules`) vẫn không chép địa điểm của mẫu, trong khi máy chủ (`RecurringRuleWorker`) có chép. Hành vi này có từ trước và giữ nguyên.
- Bộ đệm tile tồn tại qua lần mở lại app là hành vi của `BuiltInMapCachingProvider` (thư mục cache hệ điều hành); chưa được kiểm trên thiết bị.
- Chưa có remote config để đổi nguồn tile mà không cập nhật app.
