# Bản đồ chi tiêu LinTin: bàn giao (P0–P3, Map V2a, Map V2b, Map V3, Map V4, Map V5, Map V6)

V1 (P0–P3) làm trên nhánh `feature/spending-map` (từ 9493f72), đã gộp vào `main` ở 57f806b. **Map V2a** (mục 9) đã có trên `main` (48c61a0). **Map V2b** (mục 10) đã có trên `main` (e3d1a39). **Map V3** (mục 11) đã có trên `main` (db6665d); V3 **không đổi backend / CSDL**. **Map V4** (mục 12) đã có trên `main` (f4e3892); **Map V5** làm trên nhánh `feature/map-v5` (từ `main` f4e3892), chưa push, chưa merge — xem mục 13; V5 **có đổi backend + CSDL** (4 bảng mới, migration `20261224012431_ChiaSeDiaDiem`, chỉ thêm). **Map V6** (chia sẻ vị trí trực tiếp có thời hạn, tuỳ chọn chạy nền) làm trên nhánh `feature/map-v6` (từ `main` 6c30456), chưa push, chưa merge — xem mục 14; V6 **có đổi backend + CSDL** (2 bảng mới, migration `20261224033741_ChiaSeViTri`, chỉ thêm) và **thêm quyền nền tảng** (Android FGS location, iOS `UIBackgroundModes: location`). V4 **có đổi backend + CSDL** (bảng mới `ChuyenDi`, migration `20261223130018_ChuyenDi`, chỉ thêm). V2b **có đổi backend + CSDL** (bảng mới `NoiQuen`, migration `20261223111022_NoiQuen`, chỉ thêm) và đổi `RecurringRuleWorker`. Web Admin, NGINX, Codemagic, chứng chỉ, số build giữ nguyên.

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
   - Mẫu định kỳ mới chỉ lưu địa điểm khi người dùng bật "Gắn địa điểm này cho các kỳ sau" (mặc định tắt). Từ V2b, kỳ sinh từ mẫu có địa điểm mang đúng địa điểm đó **dù do thiết bị hay máy chủ sinh** (mục 10.4). Giao dịch sinh từ mẫu mà trùng đúng địa điểm của mẫu thì hiện nhãn "Theo mẫu định kỳ". Dữ liệu cũ không bị sửa.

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
- V2b: nơi quen + mẫu ghi nhanh của **tài khoản** đồng bộ lên máy chủ (bảng `NoiQuen`: tên, toạ độ tuỳ chọn, bán kính, biểu tượng, màu, danh mục mặc định, cờ tên nhạy cảm / yêu thích, bí danh, tối đa 3 mẫu số tiền). Đây là luồng dữ liệu mới ra khỏi máy (cùng máy chủ, cùng tài khoản như giao dịch) — xem mục 10.6 về chính sách riêng tư / App Privacy. Hồ sơ khách vẫn chỉ trên máy.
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
- ~~Thiết bị không chép địa điểm mẫu định kỳ, máy chủ có chép~~ — đã thống nhất ở V2b (mục 10.4).
- Bộ đệm tile tồn tại qua lần mở lại app là hành vi của `BuiltInMapCachingProvider` (thư mục cache hệ điều hành); chưa được kiểm trên thiết bị.
- Chưa có remote config để đổi nguồn tile mà không cập nhật app.

## 9. Map V2a — Nơi quen và ghi nhanh

Theo "Lệnh mặc định — Thực hiện V2a" của prompt và plan §3. Ở V2a mọi dữ liệu chỉ lưu trên máy. **Từ V2b (mục 10) nơi quen của tài khoản đồng bộ giữa các máy**; chỉ hồ sơ khách còn chỉ trên máy (giao diện ghi "Hồ sơ khách: chỉ lưu trên máy này…", tài khoản ghi "Đồng bộ theo tài khoản…"). Các mô tả "chỉ trên máy" bên dưới là trạng thái V2a.

### 9.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| Khối "Địa điểm" mặc định hiện | `app/lib/data/report/report_config.dart`, `report_pages.dart`, `report_blocks.dart` | `locations` bật mặc định; khoá mới `chosen` ghi lựa chọn chủ động; bố cục cũ có `locations` trong danh sách ẩn được giữ nguyên (không phân biệt được với tắt chủ động). `spendmap` vẫn ẩn. Màn hẹp / chữ lớn: nút "Xem bản đồ" thành nút icon. |
| Danh bạ nơi quen | `app/lib/data/map/favorite_places.dart` | `FavoritePlace` (ID UUID v7, tên, toạ độ tuỳ chọn, bán kính 20–300 m mặc định 50, icon, màu, danh mục mặc định, tên nhạy cảm, yêu thích, bí danh, tối đa 3 mẫu, xoá mềm, giữ khoá lạ). Lưu ở meta máy `map.places.v1.<userId|guest>`; JSON hỏng → sao lưu `.bak`. Tìm bỏ dấu; lọc Tất cả / Yêu thích / Gần đây / Gần điểm đã chọn. `assignToPlaces` gán mỗi khoản chi vào tối đa một nơi (chi nhánh cùng tên tách bằng bán kính; quán sát nhau không gộp; tên trùng không toạ độ → không đoán). |
| Dịch vụ gợi ý | `app/lib/data/map/place_suggest.dart` | `PlaceSuggestService` thuần Dart: chặn khi tắt "Vị trí giao dịch", sửa giao dịch cũ, lùi ngày, đã chọn tay, đã bỏ địa điểm, GPS yếu (> 100 m) hoặc cũ (> 2 phút). Nhiều nơi đủ điều kiện → cho chọn. Không bao giờ tự áp dụng. `typicalAmount` = trung vị tối đa 10 khoản gần nhất cùng nơi + cùng tiền tệ, cần ≥ 3 mẫu. `mergeTemplate`: người dùng > OCR > mẫu. `recentDuplicate`: cùng số tiền + tài khoản + nơi trong 2 phút. `quickDraft`: bản nháp mới, không mang id / ảnh / ghi chú / liên kết. |
| Ghi nhanh + form | `app/lib/features/map/favorite_places_ui.dart`, `app/lib/features/transactions.dart`, `app/lib/data/location.dart` | "Như lần trước", tối đa 3 mẫu, "Số khác" mở form hiện có bằng bản nháp mới; chỉ ghi khi bấm Lưu, ID giữ qua retry (sẵn có). Hộp thoại trùng có "Xem khoản vừa ghi" / "Vẫn lưu" / "Huỷ". Form mới hôm nay: thẻ "Gợi ý nơi quen" từ vị trí foreground đã lấy (không gọi GPS thêm). `LocationResult` có thêm `accuracy`, `at`. |
| Bản đồ | `app/lib/features/map/spend_map_page.dart`, `location_picker.dart` | Lớp ghim số tiền / icon danh mục / ảnh hoá đơn (chỉ ảnh đã có trên máy, giải mã 96 px, ảnh lỗi → icon); lớp "Nơi quen"; ô tìm kiếm nổi (nơi quen + địa điểm trong kỳ, chỉ dữ liệu máy); nhấn giữ → "Thêm khoản chi tại đây" / "Lưu nơi quen tại đây" (menu ⋮ có mục tương đương tại tâm bản đồ); bảng dưới ba mức (thu gọn / tóm tắt / danh sách, kéo hoặc chạm tay nắm, có nút); chế độ riêng tư = ẩn số tiền (che tiền, nhiệt, ảnh, tên nhạy cảm, nhãn trợ năng). Không tự căn lại camera khi dữ liệu đổi (giữ tâm / zoom khi quay lại từ form). "Chọn địa điểm" tìm cả nơi quen. |
| Định kỳ | `app/test/recurring_location_parity_test.dart`, `server/tests/LHT.Tests/RecurringLocationParityTests.cs` | V2a chỉ ghi nhận sai khác; V2b đã thống nhất (mục 10.4). |

Không thêm gói, không migration, không đổi API / CSDL / Info.plist / AndroidManifest / chính sách riêng tư (không có luồng dữ liệu mới ra khỏi máy).

### 9.2. Cách mở từng tính năng

- **Khối "Địa điểm":** Thống kê → tab Danh mục → "Chi theo địa điểm" (hiện sẵn với người mới / khách / bố cục chưa lưu danh sách ẩn). Bật / tắt ở "Tuỳ chỉnh báo cáo".
- **Bản đồ:** khối trên → "Xem bản đồ" (màn hẹp / chữ lớn: nút icon bản đồ).
- **Lưu nơi quen:** chạm ghim → "Lưu địa điểm"; hoặc nhấn giữ bản đồ → "Lưu nơi quen tại đây"; hoặc ⋮ → "Lưu tâm bản đồ làm nơi quen".
- **Danh bạ nơi quen:** bản đồ → ⋮ → "Nơi quen". Chạm một nơi → bảng nơi quen (tổng tháng, mức thường chi, ghi nhanh, "Ghim lần trước làm mẫu", Sửa, Xoá).
- **Ghi nhanh:** chạm ghim hoặc ghim nơi quen (hình tròn có icon) → "Như lần trước", mẫu, "Số khác" → form → kiểm tra → Lưu.
- **Lớp ghim:** bản đồ → nút lớp (icon chồng lớp) → Số tiền / Biểu tượng danh mục / Ảnh hoá đơn; bật / tắt "Nơi quen".
- **Tìm kiếm:** ô "Tìm địa điểm" góc trên trái bản đồ.
- **Gợi ý trong form:** Cài đặt → "Vị trí giao dịch" bật; thêm khoản chi hôm nay khi đứng trong bán kính một nơi quen → thẻ "Gợi ý nơi quen" dưới dòng Địa điểm. Mất GPS: dòng Địa điểm → gõ tên nơi quen (không dấu cũng được).
- **Chế độ riêng tư:** nút mắt trên thanh tiêu đề bản đồ (cùng cài đặt ẩn số tiền của trang chủ). Đánh dấu "Tên nhạy cảm" trong bảng sửa nơi quen.

### 9.3. Kiểm thử V2a

| Ca | Test |
|---|---|
| Hai chi nhánh trùng tên, hai quán sát nhau, GPS yếu / cũ, lùi ngày, sửa giao dịch cũ, chọn rồi xoá ghim, xoá nơi quen, đổi tài khoản / khách, trung vị, bản nháp không mang dữ liệu riêng, lưu đúp, ưu tiên OCR / người dùng, đối chiếu 300.000 ₫ (bản đồ 250k + chưa ghim 50k; thu / chuyển khoản / đã xoá không cộng; mỗi khoản thuộc tối đa một nơi) | `app/test/map_v2a_data_test.dart` |
| Lưu nơi quen từ ghim, mẫu → form → lưu đúp → "Xem khoản vừa ghi" / "Vẫn lưu", retry dùng một ID, nhấn giữ, lớp icon / ảnh khi ẩn tiền, bảng ba mức, tên nhạy cảm, 320 dp chữ 200% theme tối, đổi tài khoản, tìm nơi quen khi không GPS, gợi ý hai quán sát nhau, GPS yếu, OCR / số đã nhập được giữ, bản nháp có địa điểm không gọi GPS | `app/test/map_v2a_ui_test.dart` |
| Khối Địa điểm mặc định (mới, khách, chỉ sắp xếp, bố cục mới, bố cục cũ, tắt chủ động, mẫu bố cục, theo chủ sở hữu) | `app/test/report_locations_default_test.dart` |
| Sai khác địa điểm mẫu định kỳ thiết bị / máy chủ | `app/test/recurring_location_parity_test.dart`, `server/tests/LHT.Tests/RecurringLocationParityTests.cs` |

### 9.4. Cần xác nhận trước khi phát hành V2a

1. Trên iPhone và Android thật: nhấn giữ bản đồ, kéo tay nắm bảng ba mức, lớp ảnh (ảnh đã tải về máy), gợi ý nơi quen với GPS thật (độ chính xác > 100 m sẽ không gợi ý), VoiceOver / TalkBack trên ghim nơi quen và tay nắm.
2. Chấp nhận phạm vi "chỉ trên máy": đăng xuất xoá nơi quen (giống cấu hình báo cáo); máy khác không thấy; khách đăng nhập không tự chép sang tài khoản.
3. Bố cục báo cáo cũ có `locations` trong danh sách ẩn vẫn ẩn khối Địa điểm — nếu muốn bật cho mọi người cần quyết định riêng (sẽ ghi đè lựa chọn có thể là chủ động).
4. Nhóm báo cáo 100 m của V1 vẫn có thể gộp hai quán sát nhau thành **một ghim chi tiêu**; nơi quen thì tách riêng (ghim tròn). Thống kê theo nơi quen ưu tiên nơi đã xác nhận.
5. Hộp thoại trùng có thêm nút "Xem khoản vừa ghi" cho mọi giao dịch mới (không chỉ ghi nhanh).
6. Chưa nối "thao tác nhanh" của widget màn hình chính với mẫu nơi quen (cần đổi widget native — để V2b / lớp Widget ở V6). "Chọn làm tâm phân tích" khi nhấn giữ và "Vùng riêng tư" thuộc V3 / bản tổng kết chia sẻ, chưa làm. "Chia hoá đơn tại đây" chưa làm (sổ chưa hỗ trợ phân bổ).
7. Build iOS qua **ios-validate** (chưa build được iOS trên máy Linux này).

### 9.5. Quay lui V2a

- Revert các commit của `feature/map-v2a`. Không có migration. Khoá meta `map.places.v1.*` và khoá `chosen` trong `report.config.*` bị bản cũ bỏ qua (ReportConfig giữ khoá lạ). Giao dịch tạo bằng ghi nhanh là giao dịch thường.
- Chỉ cần build lại mobile (và web nếu dùng bản web). Backend không cần build / deploy (chỉ thêm test).

### 9.6. Lệnh tiếp tục

V2b đã làm (mục 10). Lệnh cho các đợt sau xem mục 10.9.

## 10. Map V2b — Đồng bộ nơi quen, thống nhất địa điểm mẫu định kỳ

Theo "Triển khai V2b" của prompt và plan §3.1, §3.3, §8. Nhánh `feature/map-v2b` (từ `main` 48c61a0), các commit đều "Cập nhật", chưa push / merge / deploy.

### 10.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| Backend + migration | `server/src/LHT.Domain/Entities/Finance/FavoritePlace.cs`, `LHT.Infrastructure/Persistence/Configurations/FavoritePlaceConfig.cs`, `DbNames.cs`, `AppDbContext.cs`, `LHT.Application/Features/Sync/SyncService.cs` + `SyncService.Places.cs`, `AccountDeletion/AccountService.cs`, `Migrations/20261223111022_NoiQuen*.cs` | Bảng `NoiQuen` (cột tiếng Việt không dấu: `Ten`, `ViDo`, `KinhDo`, `BanKinhMet`, `BieuTuong`, `MauSac` bigint ARGB, `DanhMucId`, `TenNhayCam`, `YeuThich`, `TenKhacJson`, `MauGhiNhanhJson`, `PhienBan`, `PhienBanDongBo` rowversion). Entity đồng bộ `favoritePlaces` (sau `categories`). Xoá tài khoản xoá luôn nơi quen. |
| Flutter sync | `app/lib/data/map/favorite_places.dart`, `app/lib/data/local_store.dart`, `app/lib/data/sync.dart`, `app/lib/features/map/favorite_places_ui.dart`, `spend_map_page.dart`, `location_picker.dart` | Tài khoản: mỗi nơi quen = bản ghi `favoritePlaces` trong LocalStore (mẫu nhúng `templatesJson`, bí danh `aliasesJson`, `revision`). Khách: giữ meta `map.places.v1.guest`, không bao giờ đẩy lên. Nhập V2a một lần. Báo xung đột trong danh bạ. Bản đồ tự đọc lại danh bạ khi bảng đổi (kéo từ máy khác). Bỏ chữ "chỉ trên máy này" với tài khoản. |
| Định kỳ | `app/lib/data/logic.dart` (`recurringTemplateLocation`, `matchesTemplateLocation`), `app/lib/features/recurring.dart`, `server/src/LHT.Api/Services/RecurringRuleWorker.cs` (`TemplateLocation`), fixture `server/tests/LHT.Tests/Fixtures/recurring_location_parity.json` | Mục 10.4. |
| Chính sách riêng tư | `app/assets/legal/legal.json` | Thêm mục "Nơi quen" (khách chỉ trên máy; tài khoản đồng bộ lên máy chủ LinTin). |
| Chia hoá đơn | — | **Không làm** — sổ hiện tại không hỗ trợ (mục 10.5). |

### 10.2. Cách mở

- **Đồng bộ nơi quen:** đăng nhập tài khoản → tạo / sửa / xoá nơi quen như V2a (bản đồ → chạm ghim → "Lưu địa điểm"; nhấn giữ; ⋮ → "Nơi quen"). Máy khác cùng tài khoản thấy sau lượt đồng bộ (tự động hoặc nút "Đồng bộ"). Mẫu ghi nhanh ("Ghim lần trước làm mẫu", sửa mẫu trong bảng sửa nơi quen) đi kèm nơi quen.
- **Nhập dữ liệu V2a:** tự động ở lượt đồng bộ đầu tiên (hoặc lần đầu mở danh bạ) sau khi cài V2b, chỉ cho tài khoản đang đăng nhập.
- **Thông báo xung đột:** bản đồ → ⋮ → "Nơi quen" → khung "Đã lấy bản mới hơn từ máy khác cho: …" → "Đã hiểu".
- **Địa điểm cố định của mẫu định kỳ:** tạo giao dịch có "Lặp lại" + bật "Gắn địa điểm này cho các kỳ sau"; sửa quy tắc (Giao dịch định kỳ → chạm quy tắc) có công tắc "Gắn địa điểm này cho các kỳ sau" để giữ / bỏ (trước đây sửa quy tắc làm mất địa điểm mẫu). Mở một kỳ đã sinh → dòng Địa điểm ghi "· Theo mẫu định kỳ".
- **Khách:** danh bạ ghi "Hồ sơ khách: chỉ lưu trên máy này, không tự chép sang tài khoản khi đăng nhập."

### 10.3. Hợp đồng API / đồng bộ (`/sync/push`, `/sync/pull`)

- Entity `"favoritePlaces"`; JSON (camelCase): `id` (UUID v7 do app sinh), `name`, `lat`, `lng` (cả hai hoặc không), `radiusM`, `icon`, `color` (số ARGB, có thể > 2^31), `categoryId`, `sensitive`, `starred`, `aliasesJson` (chuỗi JSON mảng tên), `templatesJson` (chuỗi JSON mảng ≤ 3 `{id, amount, currencyCode, categoryId?, label?}`), `revision`, `createdAt`, `updatedAt`, `deletedAt`. Pull trả thêm `userId`.
- **Chủ sở hữu:** Id đã thuộc người khác → `forbidden` (không ghi gì, kể cả gửi revision lớn). Pull chỉ trả bản ghi của mình. App bỏ bản máy khi bị `forbidden`.
- **Phiên bản:** app gửi `revision` = phiên bản máy chủ nó biết. Nhận → máy chủ đặt `revision = bản lưu + 1`; app tự đặt `revision = gửi + 1` khi được nhận (`LocalStore.acceptRevision`) nên sửa liên tiếp trên cùng máy không tự xung đột. Gửi nhỏ hơn bản lưu → `conflict`; app bỏ bản máy, ghi tên vào meta `map.places.conflicts` (hiện ở danh bạ), đặt `needFullPull` để kéo bản máy chủ. Thiếu `revision` = 0. Gửi lại đúng nội dung đang lưu (mất phản hồi) → nhận, không đổi.
- **Xoá mềm thắng:** lệnh xoá luôn được nhận (bản cũ hơn chỉ đặt `deletedAt`, giữ nội dung mới nhất); sửa bản cũ lên nơi đã xoá → `conflict`; xoá lại → nhận; bỏ xoá chỉ khi đã thấy dấu xoá. Giao dịch không tham chiếu nơi quen nên không bị đụng.
- **Hợp lệ (máy chủ):** tên 1–150; toạ độ trong phạm vi, (0,0) → bỏ toạ độ; bán kính kẹp 20–300; biểu tượng ≤ 50; màu 0…0xFFFFFFFF; danh mục không thuộc mình → bỏ (không từ chối); bí danh ≤ 20 × 150; mẫu ≤ 3, id duy nhất ≤ 64, số tiền > 0, mã tiền 1–10, nhãn ≤ 50. Sai → `invalid` (app thử tối đa 5 lần như bảng khác). Trường vắng mặt giữ giá trị đã lưu.
- **Tương thích:** app cũ không biết bảng → không đẩy; bản kéo về (`changes.favoritePlaces`) được LocalStore cũ cất mà không dùng. App mới gặp **máy chủ cũ** (`unknown_entity`) → giữ bản ghi chờ, không gửi lại trong phiên, không tính vào "còn thay đổi chờ" lúc đăng xuất; phiên sau gửi lại.
- **Đăng xuất / đổi tài khoản:** như mọi bảng — `Session.logout` đẩy nốt rồi `LocalStore.wipe`; đổi tài khoản xoá dữ liệu máy. Bản ghi có `_owner` / `userId`, repo chỉ đọc của chủ đang dùng.
- **Nhập V2a đúng một lần:** `FavoritePlacesRepo.importLegacy` — chỉ khi chủ = `lastUserId`, chỉ đọc meta `map.places.v1.<userId>`, bỏ nơi đã xoá / Id đã có, đặt cờ `map.places.imported.<userId>`; meta V2a giữ nguyên (quay lui về V2a vẫn đọc được). Meta khách không bao giờ được nhập. Hai máy V2a cùng tài khoản → hợp nhất theo Id (tên trùng vẫn là hai nơi, không đoán gộp).
- Không thêm quyền chức năng riêng: giống giao dịch / danh mục, chỉ kiểm chủ sở hữu.

### 10.4. Quy tắc địa điểm mẫu định kỳ (thống nhất)

- Mẫu chỉ có địa điểm khi người dùng chủ động bật "Gắn địa điểm này cho các kỳ sau"; vị trí tự lấy lúc tạo không vào mẫu (giữ từ V2a).
- Kỳ sinh từ mẫu (thiết bị `runDueRecurringRules` / `runRecurringNow` **và** máy chủ `RecurringRuleWorker`) mang đúng địa điểm mẫu: tên cắt khoảng trắng (rỗng → không tên); toạ độ (số hoặc chuỗi số) chỉ khi đủ hai trục, hữu hạn, trong phạm vi và khác (0,0) — sai thì bỏ toạ độ, giữ tên. Thay đổi hành vi: thiết bị nay **có** chép (trước không); máy chủ nay chuẩn hoá (trước chép thô).
- Không suy đoán lại lịch sử: kỳ đã sinh trước giữ nguyên. Mẫu cũ có sẵn địa điểm (không phân biệt được tự lấy hay chủ động) giữ hành vi máy chủ trước đây (chép); người dùng tắt bằng công tắc trong form sửa quy tắc.
- Hai phía đọc chung `server/tests/LHT.Tests/Fixtures/recurring_location_parity.json` (9 ca).

### 10.5. "Chia hoá đơn tại đây" — chưa làm (lý do)

Sổ hiện tại không phân bổ một khoản thanh toán cho nhiều danh mục: `Transaction` có đúng một `CategoryId`, không có dòng chi tiết hay liên kết cha–con. `OperationId` đã dành cho nghiệp vụ hũ và máy chủ chỉ chấp nhận nhóm gồm **đúng một** giao dịch chi + lần rút hũ (`ValidateOperationAsync`). Ảnh chứng từ gắn theo một `OwnerId`. Tách thành nhiều giao dịch rời sẽ mất tính nguyên tử khi sửa / xoá và lặp chứng từ. Cần một đợt riêng thêm mô hình phân bổ (vd bảng dòng chi tiết của giao dịch + báo cáo theo dòng) trước khi làm.

### 10.6. Cần xác nhận trước khi phát hành V2b

1. **Thứ tự deploy: API (kèm migration `NoiQuen`) trước, app sau.** App mới gặp API cũ vẫn chạy (giữ chờ), nhưng nơi quen chưa sang máy khác tới khi API có bảng.
2. Áp migration trên CSDL thật theo quy trình của dự án (chỉ thêm bảng `NoiQuen`; agent chỉ áp trên CSDL test tạm của bộ test).
3. Chính sách riêng tư / App Privacy: nơi quen (tên, toạ độ, mẫu số tiền) nay lưu trên máy chủ theo tài khoản. Đã thêm một mục "Nơi quen" vào `app/assets/legal/legal.json` (mục vị trí). Precise Location đã khai "linked, App Functionality" nên không cần loại dữ liệu mới; chủ dự án tự đánh giá lại và deploy web để `/privacy.html` có nội dung mới.
4. Trên hai máy thật cùng tài khoản: tạo / đổi tên / xoá nơi quen, sửa offline cả hai rồi bật mạng, kiểm tra thông báo xung đột; đăng xuất khi máy chủ cũ.
5. Quy tắc định kỳ: người dùng có mẫu cũ chứa địa điểm sẽ thấy kỳ sinh trên **thiết bị** nay có địa điểm (máy chủ vốn đã chép).
6. Còn từ V2a: nối thao tác nhanh của widget với mẫu nơi quen (cần đổi widget native), "Vùng riêng tư", build iOS qua ios-validate.

### 10.7. Kiểm thử V2b

| Ca | Test |
|---|---|
| Hai máy đổi tên / xoá cùng nơi khi offline, sửa liên tiếp không tự xung đột, máy chủ cũ `unknown_entity`, Id của tài khoản khác, nhập V2a một lần (tài khoản / khách / tài khoản khác), đăng xuất + đổi tài khoản, đối chiếu 300.000 ₫ trên máy thứ hai | `app/test/map_v2b_sync_test.dart` (máy chủ giả theo hợp đồng) |
| Bản ghi đồng bộ giữ khoá lạ, không tự tăng revision; khách vẫn meta | `app/test/map_v2a_data_test.dart` |
| Danh bạ tài khoản: "Đồng bộ theo tài khoản", thông báo xung đột, "Đã hiểu" | `app/test/map_v2a_ui_test.dart` |
| Máy chủ: vòng đẩy / kéo, chủ sở hữu, đổi tên hai máy + retry, xoá thắng / không hồi sinh / khôi phục, bản cũ thiếu revision / thiếu trường, kiểm tra dữ liệu | `server/tests/LHT.Tests/FavoritePlaceSyncTests.cs` (CSDL test tạm) |
| Địa điểm mẫu định kỳ hai phía cùng fixture, chạy ngay, nhãn "Theo mẫu định kỳ", không sửa lịch sử | `app/test/recurring_location_parity_test.dart`, `server/tests/LHT.Tests/RecurringLocationParityTests.cs` |

### 10.8. Quay lui V2b

- **App:** revert các commit Flutter của `feature/map-v2b` và build lại mobile. Bản V2a đọc lại meta `map.places.v1.<userId>` (được giữ nguyên lúc nhập) — nơi tạo / sửa sau khi lên V2b không hiện ở V2a. Bản ghi `favoritePlaces` trên máy bị bản cũ bỏ qua.
- **Định kỳ:** revert commit định kỳ (app + `RecurringRuleWorker`) → về hành vi V2a (thiết bị không chép, máy chủ chép thô). Giao dịch đã sinh không đổi.
- **API / CSDL:** có thể để nguyên bảng `NoiQuen` (app cũ không dùng). Nếu buộc gỡ: deploy API bản trước rồi `dotnet ef database update GioiHanVanHanh` (migration liền trước) chỉ sau khi chắc không cần dữ liệu nơi quen (lệnh Down xoá bảng). Không revert API trước app mới đang dùng — app sẽ chỉ giữ chờ, không mất dữ liệu trên máy.

### 10.9. Lệnh tiếp tục (chưa làm — chạy từng đợt khi người dùng yêu cầu)

Dán kèm `LinTin_Map_V2_V6_Plan.md` và prompt, rồi dùng đúng một lệnh:

- **V2c (tuỳ chọn, còn lại của V2):** "Nối thao tác nhanh widget màn hình chính với mẫu nơi quen (đổi widget native, test iOS / Android) và làm 'Chia hoá đơn' sau khi thêm mô hình phân bổ dòng chi tiết cho giao dịch (tổng các phần bằng hoá đơn, tính tiền một lần)."
- **V3:** "Triển khai V3 theo prompt và plan §4: vùng nhìn / bán kính / đa giác / vùng lưu, lọc từng giao dịch trước khi gom cụm, so sánh cùng kỳ + giải thích biến động (test 110.000 ₫ = 80.000 số khoản + 30.000 bình quân), ngân sách theo vùng, dọn bản đồ có xem trước và hoàn tác, phát lại, khung giờ, nhắc bất thường; chỉ dùng dữ liệu địa giới có nguồn, phiên bản, giấy phép rõ ràng."
- **V4:** "Triển khai V4 theo prompt và plan §5: chuyến đi (liên kết ID giao dịch, không tạo khoản mới), album riêng, ngân sách ngày, bản đồ Việt Nam ('Có giao dịch' khác 'Đã ghé'), thẻ tổng kết đã ẩn thông tin riêng; không dựng đường đi từ ghim rời rạc; xác minh dữ liệu ranh giới và quyền xuất ảnh trước khi bật."
- **V5:** "Triển khai V5 theo prompt và plan §6: ghim tĩnh trong chat, điểm hẹn, bình chọn, check-in gắn bài, bản đồ bạn bè, địa điểm chung — dữ liệu chia sẻ riêng do người dùng chọn, không lấy từ lịch sử tài chính; kiểm quyền ở API, realtime, reconnect; test ba tài khoản (chặn, thu hồi, đổi quyền, rời nhóm); không tự gửi tin thật."
- **V6:** "Triển khai V6 theo prompt và plan §7: chia sẻ vị trí foreground 15 phút / 1 giờ / 8 giờ, server thực thi hạn cuối và quyền nhận, hiện cập nhật / dừng / tạm dừng / mất mạng / thu hồi, không lưu đường đi, test hết hạn khi offline và sau reconnect; tách lớp Đi chợ, Lịch trình, Nhà trọ, Thời tiết, Widget theo dữ liệu thực có; không bật GPS nền."

## 11. Map V3 — Vùng, biến động, ngân sách vùng, dọn bản đồ, phát lại, nhắc bất thường

Theo "Triển khai V3" của prompt và plan §4, §8. Nhánh `feature/map-v3` (từ `main` e3d1a39), các commit đều "Cập nhật", chưa push / merge / deploy. **Chỉ đổi app Flutter** (mobile + web); không đổi API, CSDL, Web Admin, NGINX, Codemagic, chứng chỉ, số build.

### 11.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| Vùng | `app/lib/data/map/regions.dart`, `app/lib/data/report/report_engine.dart` (`locations(..., within:)`, `rootLabel`), `app/lib/features/map/region_ui.dart`, `spend_map_page.dart` | Vùng đang nhìn (khung cố định, xử lý vắt 180°), bán kính 500 m / 1 km / 5 km quanh ghim hoặc tâm bản đồ, đa giác vẽ tay (thêm / dời đỉnh, hoàn tác, đóng, sửa, huỷ; từ chối tự cắt, gai, trùng điểm, không diện tích; hình học trên phép chiếu Web Mercator). Điểm trên biên = trong, tính đúng một lần. Lọc **từng giao dịch theo toạ độ của nó trước khi gom cụm**; khoản không toạ độ nằm mục riêng ("Chưa có toạ độ"). Bảng vùng: tổng, số khoản, bình quân, danh mục nhiều nhất, nơi thường chi, biểu đồ khung giờ (ẩn tiền → hiện số khoản), chứng từ. So sánh hai vùng: chỉ A / chỉ B / phần giao / hợp (mỗi ID một lần). Tối đa 50 vùng lưu. |
| Giải thích biến động | `app/lib/data/map/spend_change.dart`, `ChangeExplanationView` trong `region_ui.dart` | So với kỳ trước cùng độ dài, cùng bộ lọc (dùng `ReportEngine.comparePeriod`); ghi rõ hai khoảng ngày khi số ngày khác (tháng ngắn). Δ = do số khoản `(n1−n0)×bq0` + do bình quân (phần còn lại, làm tròn theo số lẻ tiền gốc). Kỳ trước 0 → "Mới phát sinh"; "Xem N khoản" mở đúng các ID kỳ này. Có câu "không có nghĩa giá tăng". |
| Ngân sách vùng | `app/lib/data/map/region_budget.dart`, `app/lib/features/map/map_form_hints.dart`, `app/lib/features/transactions.dart` | Hạn mức tháng cho một vùng đã lưu (+ lọc danh mục tuỳ chọn). Form chi hiện "còn … tháng này · sau khoản này còn …" **trước khi lưu**. Sau khi lưu nhắc **một lần** ở ngưỡng cảnh báo (mặc định 80%) và 100%, có công tắc tắt; sửa / xoá / đồng bộ tính lại, tụt dưới ngưỡng thì mở lại cờ. Không tạo bản ghi `budgets`, không cộng vào định mức chung. Không geofence, không GPS nền. |
| Dọn bản đồ | `app/lib/data/map/map_cleanup.dart`, `app/lib/features/map/cleanup_ui.dart` | Bốn nhóm: thiếu vị trí, toạ độ đáng ngờ, tên trùng (khác cách viết / lẫn có-không ghim), điểm của mẫu định kỳ. Chọn nhiều → xem trước số khoản + tổng → xác nhận → gắn điểm (điểm đã biết / chọn trên bản đồ / nơi quen) hoặc xoá toạ độ → "Hoàn tác". Chụp `updatedAt` + `revision` + vị trí lúc xem trước; khoản đã đổi (máy khác sửa / đồng bộ) hoặc đã xoá bị bỏ qua và báo — cả khi hoàn tác. Không bao giờ tự sửa lịch sử. |
| Phát lại | `app/lib/data/map/replay.dart`, `app/lib/features/map/replay_ui.dart` | Theo ngày (cả kỳ) hoặc theo giờ (một ngày): phát / dừng / tua / tốc độ, tổng luỹ kế (bước cuối = tổng bản đồ). Camera giữ nguyên (không tự bay → không xin tile liên tục). Nét đứt tuỳ chọn ghi "Thứ tự ghi nhận" — không phải đường đi. Giảm chuyển động tôn trọng cài đặt hệ thống. |
| Nhắc bất thường | `app/lib/data/map/anomaly_hint.dart`, `map_form_hints.dart` | Khoản > hệ số (mặc định 2×; 1,5 / 2 / 3 / 5) × trung vị của ≥ 5 khoản gần nhất cùng nơi (≤ 100 m, hoặc cùng tên khi không toạ độ), cùng danh mục, cùng tiền tệ, trung vị > 0. "Bỏ qua" cho từng khoản, tắt hẳn được. Ghi rõ "chỉ là gợi ý, không phải cảnh báo gian lận". |

### 11.2. Cách mở

- **Phân tích vùng:** Bản đồ chi tiêu → ⋮ → "Phân tích vùng…" (vùng đang nhìn / quanh tâm bản đồ 500 m–5 km / vẽ vùng / vùng đã lưu). Hoặc nhấn giữ bản đồ → "Phân tích quanh điểm này"; hoặc chạm ghim → biểu tượng radar "Phân tích quanh đây". Chip vùng ở phần tổng (× để bỏ). Bảng vùng: "Lưu vùng", "Ngân sách vùng", "So sánh", "Sửa đa giác", "Xoá", "Khung giờ, nơi thường chi, chứng từ".
- **Vì sao thay đổi:** dòng "Vì sao thay đổi so với kỳ trước? ›" dưới tổng (cả màn bản đồ và trong bảng vùng).
- **Ngân sách vùng:** lưu vùng → "Ngân sách vùng" (ví dụ 1.500.000 ₫/tháng ăn trưa quanh công ty). Gợi ý hiện trong form thêm chi khi có địa điểm nằm trong vùng.
- **Dọn bản đồ:** ⋮ → "Dọn bản đồ". **Phát lại:** ⋮ → "Phát lại theo thời gian". **Nhắc bất thường:** ⋮ → "Nhắc khoản cao bất thường" (hoặc nút cài đặt trên thẻ nhắc trong form).

### 11.3. Dữ liệu, migration, deploy

- **Không có migration, không đổi API.** Vùng đã lưu, ngân sách vùng, cờ đã nhắc và cài đặt nhắc bất thường lưu **trên máy, theo hồ sơ** (meta `map.regions.v1.<owner>`, `map.regionBudgets.v1.<owner>`, `map.regionBudgetFired.v1.<owner>`, `map.anomaly.v1.<owner>`; owner = id tài khoản hoặc `guest`). **Không đồng bộ** giữa máy; đăng xuất (wipe meta) thì mất, như cấu hình báo cáo. App ghi rõ điều này cạnh nút lưu vùng. JSON hỏng → chép sang khoá `.bak`, trả rỗng; giữ khoá lạ để bản sau thêm trường.
- **Địa giới tỉnh / phường: không đưa vào.** Chưa có bộ dữ liệu đóng gói kèm app có nguồn, giấy phép, phiên bản và ngày hiệu lực rõ ràng (ranh giới hành chính VN đổi từ 7/2025). Chỉ có vùng người dùng vẽ / chọn. Không geocode lịch sử, không gửi giao dịch / ảnh / token tới dịch vụ bản đồ.
- Mọi tính toán (vùng, biến động, phát lại, bất thường) chạy trên máy từ dữ liệu đã có; gói tile, user-agent, attribution, bộ đệm, kill switch giữ nguyên.
- **Deploy:** chỉ build lại app mobile (và web nếu phát hành web) theo quy trình thường. Không cần thứ tự API → app.

### 11.4. Kiểm thử V3

| Ca | Test |
|---|---|
| Đa giác tự cắt / gai / trùng điểm; điểm trên biên; khung vắt 180°; vùng lưu theo tài khoản / khách, JSON hỏng; hai khoản sát nhau hai phía biên + zoom không đổi tổng; không toạ độ, ngoại tệ, thiếu tỷ giá; vùng chồng lấn; đối chiếu 300.000 ₫; 110.000 ₫ đúng tới đồng; "Mới phát sinh"; tháng ngắn; ngân sách vùng 80% / 100% một lần + sửa / xoá / đồng bộ / tắt / không cộng đôi; dọn bản đồ + xung đột máy khác; phát lại = tổng bản đồ; bất thường (biên, ngưỡng, bỏ qua, tắt) | `app/test/map_v3_data_test.dart` (17) |
| Quanh ghim 500 m → lưu vùng → ngân sách → ẩn tiền → đổi tài khoản; vẽ đa giác (tự cắt bị từ chối, hoàn tác, chạm ghim không mở form); form gợi ý ngân sách + nhắc 80% một lần + "Bỏ qua"; dọn bản đồ + hoàn tác; phát lại không xin thêm tile; giải thích 110.000 + "Xem 6 khoản"; "Mới phát sinh"; 320 dp + chữ 200% + theme tối không tràn | `app/test/map_v3_ui_test.dart` (8) |

### 11.5. Cần xác nhận trước khi phát hành V3

1. Thử trên máy thật (Android + iOS): vẽ đa giác bằng ngón tay, phát lại với "Giảm chuyển động", TalkBack / VoiceOver đọc bảng vùng và thanh phát lại. iOS chưa build được ở môi trường này.
2. Chấp nhận việc vùng / ngân sách vùng **không đồng bộ** và mất khi đăng xuất (nếu cần đồng bộ: làm đợt riêng theo mẫu V2b, migration chỉ thêm).
3. Có muốn thông báo ngân sách vùng dùng kênh thông báo hệ thống (hiện dùng notifier trong app + toast như ngân sách chung) hay không.
4. Nếu sau này cần địa giới: chọn bộ dữ liệu có nguồn, giấy phép, phiên bản, ngày hiệu lực; đóng gói offline, không tải lúc chạy.
5. Màn hình nhỏ: khi bảng mở mức "danh sách", phần đầu (lọc, tổng) thu còn 16% chiều cao và cuộn được.

### 11.6. Quay lui V3

Revert các commit của `feature/map-v3` rồi build lại app. Không có thay đổi máy chủ / CSDL nên không cần làm gì ở API. Các khoá meta V3 bị bản cũ bỏ qua; giao dịch chỉ bị đổi khi người dùng chủ động "Dọn bản đồ" (đổi thường, đã đồng bộ như sửa tay — revert app không hoàn tác những sửa đó).

### 11.7. Lệnh tiếp tục

Dán kèm `LinTin_Map_V2_V6_Plan.md` và prompt, rồi dùng đúng một lệnh (V2c, V5, V6 như mục 10.9):

- **V4:** "Triển khai V4 theo prompt và plan §5: chuyến đi (liên kết ID giao dịch, không tạo khoản mới), album riêng, ngân sách ngày, bản đồ Việt Nam ('Có giao dịch' khác 'Đã ghé'), thẻ tổng kết đã ẩn thông tin riêng; không dựng đường đi từ ghim rời rạc; xác minh dữ liệu ranh giới và quyền xuất ảnh trước khi bật. Tái dùng vùng / phát lại của V3 (mục 11)."

## 12. Map V4 — Chuyến đi, album, ngân sách ngày, bản đồ Việt Nam, thẻ tổng kết

Theo "Triển khai V4" của prompt và plan §5, §8. Nhánh `feature/map-v4` (từ `main` db6665d), các commit đều "Cập nhật", chưa push / merge / deploy. **Có đổi API + CSDL** (một bảng mới, chỉ thêm). Web Admin, NGINX, Codemagic, chứng chỉ, số build, cấu hình phát hành giữ nguyên. Không thêm gói, không thêm plugin chia sẻ, không thêm dịch vụ trả phí / khoá API.

### 12.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| Chuyến đi (máy chủ) | `server/src/LHT.Domain/Entities/Finance/Trip.cs`, `.../Configurations/TripConfig.cs`, `DbNames.cs` (`ChuyenDi`, `NganSach`, `NganSachNgay`, `GiaoDichIdsJson`, `BoGoiYIdsJson`, `DatTruocIdsJson`, `DaGheJson`, `VungGoiYJson`), `SyncService.cs` + `SyncService.Trips.cs`, `AccountService.cs`, migration `20261223130018_ChuyenDi` | Thực thể đồng bộ `trips` theo đúng mẫu V2b: kiểm chủ sở hữu (ID của người khác → `forbidden`), `revision` (bản cũ → `conflict`, gửi lại y hệt → noop), xoá mềm thắng + giữ nội dung mới nhất, không hồi sinh, app cũ thiếu trường → giữ giá trị cũ. Kiểm tra: tên 1–150, năm 2000–2100, bắt đầu ≤ kết thúc, ≤ 366 ngày, tiền hợp lệ, ≤ 2000 ID GUID không trùng, ≤ 200 nơi đã ghé (toạ độ hợp lệ, không (0,0)), vùng JSON ≤ 16 KiB. Chỉ lưu **ID** giao dịch — không chép giao dịch; xoá chuyến đi không đụng giao dịch. Xoá tài khoản xoá luôn chuyến đi. |
| Chuyến đi (app) | `app/lib/data/map/trips.dart`, `app/lib/data/local_store.dart` (`E.trips`, `optional`, `deviceRevisioned`, `warnOnLogout`), `sync.dart` (`pendingForLogout`), `session.dart` | Tài khoản → bảng đồng bộ `trips`; khách → meta `map.trips.v1.guest` (không tự chép sang tài khoản). Gợi ý theo khoảng ngày (+ vùng đã lưu của V3, lọc **từng giao dịch theo toạ độ**), khoản bị bỏ chọn không gợi ý lại; thêm khoản đặt trước (120 ngày trước ngày đi, mặc định đánh dấu "Đặt trước / mua online"); gỡ khoản không liên quan. Tổng: mỗi ID tính một lần, khoản đã xoá bỏ qua, quy đổi sang tiền của chuyến (thiếu tỷ giá → báo thiếu, không cộng sai). Xung đột → lấy bản máy chủ + thẻ "Đã lấy bản mới hơn". Máy chủ cũ chưa có `trips` → giữ chờ và **cảnh báo khi đăng xuất** (không mất âm thầm). |
| Album | `tripAlbum` trong `trips.dart`, tab "Album" trong `app/lib/features/map/trips_ui.dart` | Theo ngày → theo nơi (nhóm 100 m / nơi quen / tên), tổng ngày, số khoản, số nơi; nhóm riêng "Đặt trước / mua online". Chỉ dùng ảnh đính kèm **đã có trên máy**, thumbnail giải mã 144 px, `ListView.builder` (chỉ dựng phần đang thấy). Ảnh đã xoá / mất quyền đọc → biểu tượng danh mục và bỏ khỏi bộ đệm ảnh. Ẩn tiền → không hiện ảnh, tên nơi nhạy cảm thành "Nơi riêng tư". |
| Tổng quan + ngân sách ngày | tab "Tổng quan" | Tổng, số địa điểm có giao dịch (không tính đặt trước), TB/ngày, thanh ngân sách cả chuyến và từng ngày (ngân sách ngày đặt riêng hoặc chia đều), danh mục, "Đã ghé" (người dùng tự đánh dấu). Phát lại chuyến đi dùng lại `ReplayModel` / `ReplayPanel` của V3 (khoản đặt trước không có điểm trên bản đồ). |
| Bản đồ Việt Nam | `app/lib/data/map/trip_share.dart` (`vietnamMap`), `app/lib/features/map/vietnam_map_ui.dart` | Hai lớp tách biệt: **"Có giao dịch"** (chấm theo ô ~1 km từ toạ độ đã ghi, "không có nghĩa là đã ghé") và **"Đã ghé"** (cờ, chỉ do người dùng đánh dấu). Khoản đặt trước / mua online **không bao giờ** tô. Lọc "Mọi khoản chi" / "Chỉ trong chuyến đi"; xem bản đồ hoặc danh sách. Không tô theo tỉnh (xem 12.4). |
| Thẻ tổng kết | `trip_share.dart` (`TripCardOptions`, `buildTripCard`, `PrivateZones`, `stripPngMetadata`), `app/lib/features/map/trip_card_ui.dart` | Tạo **trên máy**; xem trước + chọn trường. Mặc định **tắt** số tiền, vị trí chính xác (làm thô ~5 km), tên địa điểm; **không bao giờ** có ảnh hoá đơn. Ẩn tiền → khoá công tắc số tiền. Sơ đồ tự vẽ: chấm rời trên khung tương đối, **không nối thành đường đi, không có nền tile OSM**. Vùng riêng tư tối thiểu (trước đây chưa có): nơi quen đánh dấu "Tên nhạy cảm" (bán kính ≥ 300 m) + vùng đã lưu được tick → điểm / tên trong đó bị loại, hiện số đã loại. Xuất PNG chỉ giữ `IHDR/PLTE/tRNS/IDAT/IEND` (bỏ tEXt / eXIf / tIME…), tên tệp không chứa tên chuyến. Chỉ lưu khi bấm "Lưu ảnh thẻ" (Thư viện ảnh qua `MediaSaver`; bị từ chối → lưu vào Tệp); **không tự chia sẻ**. |
| Lối vào | `spend_map_page.dart` | Không thêm menu cấp cao: Bản đồ chi tiêu → ⋮ → "Chuyến đi". |
| Chính sách riêng tư | `app/assets/legal/legal.json` | Thêm một đoạn về chuyến đi (đồng bộ theo tài khoản, chỉ liên kết ID, thẻ tạo trên máy, ảnh bỏ metadata). |

### 12.2. Cách mở

- **Danh sách / tạo chuyến:** Bản đồ chi tiêu → ⋮ → "Chuyến đi" → "Chuyến đi mới" (tên, khoảng ngày, ngân sách cả chuyến / mỗi ngày, tiền tệ, vùng gợi ý tuỳ chọn) → bảng gợi ý (bỏ chọn khoản không liên quan) → màn chi tiết.
- **Chi tiết:** ba tab "Tổng quan" (ngân sách ngày, danh mục, "Đã ghé" → "Đánh dấu"), "Album", "Khoản chi" ("Gợi ý theo ngày / vùng", "Thêm khoản đặt trước", ⋮ từng khoản: đặt trước / gỡ khỏi chuyến). Nút mắt = ẩn số tiền.
- **Phát lại / Thẻ tổng kết / Bản đồ Việt Nam / Sửa / Xoá:** ⋮ trên màn chi tiết (thẻ và phát lại còn có nút ở Tổng quan). Bản đồ Việt Nam còn mở từ biểu tượng bản đồ ở danh sách chuyến đi.

### 12.3. Migration và thứ tự deploy

- **Migration:** `20261223130018_ChuyenDi` — chỉ `CreateTable ChuyenDi` + 2 chỉ mục (`NguoiDungId, NgayCapNhat`, `NguoiDungId, PhienBanDongBo`). Không sửa bảng cũ. Migration liền trước: `20261223111022_NoiQuen`.
- **Thứ tự:** (1) sao lưu CSDL; (2) deploy API mới (tự áp migration như các bản trước) → kiểm `/sync/pull` trả `trips`; (3) phát hành app mobile / web mới. App mới gặp API cũ: chuyến đi giữ chờ trên máy (lỗi `unknown_entity` được bỏ qua) và đăng xuất sẽ cảnh báo còn dữ liệu chưa đồng bộ. App cũ gặp API mới: không biết `trips`, bỏ qua.

### 12.4. Dữ liệu ranh giới — quyết định

**Không đóng gói bộ ranh giới tỉnh / xã nào.** Chưa có bộ dữ liệu đã xác minh đủ nguồn, giấy phép, phiên bản và ngày hiệu lực (địa giới VN đổi từ 7/2025; nhiều bộ công khai còn theo 63 tỉnh hoặc giấy phép không rõ cho phân phối trong app). Bản đồ Việt Nam vì vậy dùng **chế độ theo điểm**: chỉ chấm ô có giao dịch đã ghi toạ độ và cờ "Đã ghé" do người dùng đánh dấu; không suy ra tỉnh, không gửi lịch sử tới geocoder. Khi có bộ dữ liệu đạt yêu cầu: ghi nguồn / giấy phép / phiên bản / ngày hiệu lực vào tài liệu, đóng gói offline, không tải lúc chạy.

**Quyền xuất ảnh tile:** chưa xác minh được việc đưa ảnh tile OSM vào ảnh xuất (ODbL / chính sách tile yêu cầu ghi "© OpenStreetMap contributors" rõ ràng trên ảnh). Thẻ tổng kết vì vậy **không dùng nền tile**. Nếu sau này dùng, phải in attribution trên ảnh và tuân chính sách tile (không tải hàng loạt để dựng ảnh).

### 12.5. Kiểm thử V4

| Ca | Test |
|---|---|
| Chuyến qua hai tháng + vé đặt trước + ngoại tệ (USD) + ảnh đã xoá: tổng, từng ngày, ngoài ngày, địa điểm, album; gỡ / xoá chuyến giữ giao dịch; mỗi ID một lần + ID đã xoá; gợi ý theo kỳ + vùng; "Có giao dịch" ≠ "Đã ghé", mua online không phải đã đến; thẻ mặc định ẩn, chọn trường, ẩn tiền, vùng riêng tư; PNG bỏ metadata (vẫn giải mã được, dữ liệu hỏng → FormatException); đổi tài khoản / khách; đối chiếu 300.000 ₫; phát lại chuyến | `app/test/map_v4_data_test.dart` (12) |
| Đồng bộ: đẩy / kéo, xung đột hai máy → lấy bản máy chủ + ghi xung đột, xoá mềm, máy chủ cũ `unknown_entity` → giữ chờ + cảnh báo đăng xuất | `app/test/map_v4_sync_test.dart` (4) |
| Menu bản đồ → tạo chuyến → gợi ý (bỏ khoản) → vé đặt trước → album ảnh đã xoá → ẩn tiền → xoá giữ giao dịch; thẻ tổng kết (mặc định, chọn trường, vùng riêng tư, xuất qua `MediaSaver` giả, ảnh không còn tEXt / tIME); bản đồ Việt Nam + đổi tài khoản; 320 dp + chữ 200% + theme tối | `app/test/map_v4_ui_test.dart` (4) |
| Máy chủ: tạo / kéo / cách ly chủ sở hữu / ID người khác bị cấm; hai máy sửa offline → xung đột, gửi lại noop, xoá thắng, không hồi sinh; xoá chuyến giữ giao dịch; app cũ thiếu trường; kiểm tra dữ liệu | `server/tests/LHT.Tests/TripSyncTests.cs` (5) |

### 12.6. Cần xác nhận trước khi phát hành V4

1. Thử trên máy thật Android + iOS: lưu ảnh thẻ vào Thư viện (iOS "chỉ thêm"; từ chối → Tệp), chụp `RepaintBoundary` thật (test dùng ảnh chụp giả), TalkBack / VoiceOver ở album và thẻ. iOS chưa build được ở môi trường này.
2. Chấp nhận chuyến đi của **khách** chỉ lưu trên máy (không chép sang tài khoản khi đăng nhập), giống nơi quen V2b.
3. Vùng riêng tư hiện **chỉ trên máy** (meta `map.privateZones.v1.<owner>`), không đồng bộ — cần đồng bộ thì làm đợt riêng.
4. Có cần thêm nút chia sẻ hệ thống (gói `share_plus`) hay giữ "lưu ảnh rồi tự chia sẻ" như hiện tại.
5. Bộ dữ liệu ranh giới và quyền xuất ảnh tile (12.4) nếu muốn tô theo tỉnh / có nền bản đồ trên thẻ.
6. Máy chủ không kiểm ID giao dịch trong chuyến có thuộc người dùng hay không (chỉ là danh sách ID của chính họ, app chỉ đọc giao dịch của họ) — xác nhận chấp nhận được.

### 12.7. Quay lui V4

- **App:** revert các commit Flutter của `feature/map-v4`, build lại. Bản cũ bỏ qua bản ghi `trips` và các khoá meta V4; giao dịch không bị V4 sửa nên không có gì cần hoàn tác.
- **API / CSDL:** có thể để nguyên bảng `ChuyenDi` (app cũ không dùng). Nếu buộc gỡ: deploy API bản trước rồi `dotnet ef database update NoiQuen` chỉ khi chắc không cần dữ liệu chuyến đi (Down xoá bảng `ChuyenDi`). Không revert API trước khi gỡ app mới — app mới chỉ giữ chờ, không mất dữ liệu trên máy.

### 12.8. Lệnh tiếp tục

Dán kèm `LinTin_Map_V2_V6_Plan.md` và prompt, rồi dùng đúng một lệnh (V2c, V6 như mục 10.9):

- **V5:** "Triển khai V5 theo prompt và plan §6: ghim tĩnh trong chat, điểm hẹn, bình chọn, check-in gắn bài, bản đồ bạn bè, địa điểm chung — dữ liệu chia sẻ riêng do người dùng chọn, không lấy từ lịch sử tài chính (kể cả chuyến đi V4); kiểm quyền ở API, realtime, reconnect; test ba tài khoản (chặn, thu hồi, đổi quyền, rời nhóm); không tự gửi tin thật. Tái dùng vùng riêng tư / bỏ metadata ảnh của V4 (mục 12)."

## 13. Map V5 — Địa điểm chia sẻ: ghim tĩnh, điểm hẹn, bình chọn, check-in, địa điểm chung, bản đồ bạn bè

Theo "Triển khai V5" của prompt và plan §6. Nhánh `feature/map-v5` (từ `main` f4e3892), các commit đều "Cập nhật", chưa push / merge / deploy. **Có đổi API + CSDL** (4 bảng mới, chỉ thêm). Web Admin, NGINX, Codemagic, chứng chỉ, số build, cấu hình phát hành giữ nguyên. Không thêm gói, không dịch vụ trả phí / khoá API, không GPS nền, **không chia sẻ vị trí trực tiếp** (V6).

### 13.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| Kho riêng (máy chủ) | `LHT.Domain/Entities/Social/SharedPlace.cs`, `Enums/SharedPlaceEnums.cs`, `Configurations/SharedPlaceConfig.cs`, `DbNames.cs`, migration `20261224012431_ChiaSeDiaDiem` | Bảng `ChiaSeDiaDiem` (loại 1 ghim, 2 điểm hẹn, 3 bình chọn, 4 check-in, 5 địa điểm chung; phòng / bài / tin mang nó; tên ≤ 150, địa chỉ ≤ 300, toạ độ, mức chính xác, ghi chú ≤ 500, `HenLuc`, `DongBinhChonLuc`), `LuaChonBinhChon`, `PhieuBinhChon` (duy nhất mỗi người / bình chọn), `TraLoiDiemHen` (duy nhất mỗi người / điểm hẹn). Chỉ tạo khi người dùng bấm gửi; **không đọc** giao dịch / nơi quen / chuyến đi. |
| Dịch vụ + API | `Features/Social/SharedPlaceService.cs`, `PostAccess.cs`, `LHT.Api/Controllers/SharedPlacesController.cs`, `Dtos/Chat/SharedPlaceDtos.cs` | `api/v1/shared-places`: `POST conversations/{id}/pin|meeting|vote|places`, `GET conversations/{id}?kind=`, `GET {id}`, `PATCH {id}/meeting`, `PUT {id}/rsvp`, `PUT {id}/vote`, `POST {id}/options`, `POST {id}/close`, `DELETE {id}`, `PUT|DELETE posts/{postId}/checkin`, `GET friends-map`. Gửi lại cùng Id → trả bản cũ. Toạ độ: chính xác 5 chữ số, gần đúng 2 chữ số (~1 km), từ chối NaN / ngoài khoảng / (0,0) / thiếu một trục. Bình chọn 2–10 lựa chọn; điểm hẹn từ hôm qua đến +366 ngày; tối đa 200 địa điểm chung / phòng. |
| Tin nhắn | `MessageType.Location = 4`, `MessageDto.SharedPlace`, `ChatService.cs`, `ChatPushDispatcher.cs` | Ghim / điểm hẹn / bình chọn là tin loại 4 có `content` dự phòng **không chứa tên / toạ độ** ("📍 Đã chia sẻ một địa điểm · cập nhật LinTin để xem"…). Thông báo đẩy chỉ "Đã chia sẻ một địa điểm". Tin loại 4 không chuyển tiếp được (422), không tạo thủ công qua `/messages`. Thu hồi tin ↔ thu hồi địa điểm. |
| Check-in | `PostDto.CheckIn`, `PostService.cs` | Chỉ tác giả, một check-in / bài; người xem = đúng quyền xem bài (bạn bè trừ chặn, Tuỳ chỉnh, Riêng tư). Xoá bài → xoá check-in. |
| Xoá tài khoản | `AccountService.cs` | Xoá phiếu, trả lời, lựa chọn và địa điểm chia sẻ của người đó. |
| App — dữ liệu | `app/lib/data/map/shared_places.dart`, `providers.dart` (`sharedPlacesProvider`), `data/realtime.dart` | Kho **chỉ trong RAM** (không ghi Hive). Dọn khi: đổi tài khoản, kết nối lại (`connectionEpoch`), `SharedPlaceRemoved`, tin bị thu hồi, `ConversationRemoved`, `ConversationMembersChanged`, `RelationshipChanged`. App nay đăng ký thêm `ConversationUpdated / ConversationMembersChanged / ConversationRemoved` (trước V5 máy chủ có gửi nhưng app không nhận) và `SharedPlaceUpdated / SharedPlaceRemoved`. Vùng riêng tư V4 kiểm trước khi gửi. |
| App — giao diện | `app/lib/features/map/social_places_ui.dart`, `chat_room.dart`, `chat_actions.dart`, `group_info.dart`, `social.dart`, `map/spend_map_page.dart`, `map/location_picker.dart` (`includeHistory`, `title`) | Màn soạn (người nhận, địa điểm, chính xác / gần đúng, giờ, lựa chọn, ghi chú, xem trước), thẻ trong chat, xem trên bản đồ (gần đúng → vòng ~1 km), "Thêm vào lịch trình" (bản ghi lịch trình của mình, không trùng), danh sách địa điểm chung, bản đồ bạn bè, chip check-in trên bài. Bộ chọn địa điểm khi chia sẻ **không** gợi ý từ lịch sử giao dịch. |

### 13.2. Cách mở

- **Ghim / điểm hẹn / bình chọn:** phòng chat → nút "Chia sẻ địa điểm" (cạnh nút ảnh) → chọn loại → chọn địa điểm (nơi quen, chạm bản đồ, hoặc "vị trí hiện tại" lấy một lần khi bấm) → xem trước → "Gửi". Trên thẻ: bình chọn (chạm lựa chọn; chạm lại để bỏ), "Đề xuất địa điểm", "Đóng bình chọn" (người tạo / Trưởng / Phó nhóm); điểm hẹn: Đi / Chưa chắc / Không đi, "Đổi giờ", "Thêm vào lịch trình"; "Xem bản đồ". Thu hồi = thu hồi tin như thường.
- **Địa điểm chung:** bảng chia sẻ → "Địa điểm chung", hoặc Thông tin nhóm → "Địa điểm".
- **Check-in:** bài của mình → ⋯ → "Gắn check-in" / "Đổi check-in" / "Gỡ check-in".
- **Bản đồ bạn bè:** Bản đồ chi tiêu → ⋮ → "Bản đồ bạn bè", hoặc bảng chia sẻ trong chat → "Bản đồ bạn bè".

### 13.3. Mô hình quyền

- Mọi endpoint và mọi lần đẩy realtime kiểm **tại thời điểm đó** trên CSDL: thành viên hiện tại của phòng (rời / bị xoá → 403, không nhận sự kiện), quan hệ chặn hai chiều (phòng 1-1 có chặn → không gửi được; địa điểm của người bị chặn / đã chặn mình bị ẩn ở danh sách, đọc lẻ, bản đồ bạn bè, trả lời điểm hẹn), quyền xem bài cho check-in.
- Sự kiện realtime dựng **theo từng người nhận** (`canManage`, phiếu của mình, ẩn trả lời của người bị chặn). Phiếu / trả lời chỉ tính thành viên hiện tại.
- Sửa điểm hẹn / đóng bình chọn / gỡ địa điểm của người khác: người tạo, hoặc Trưởng / Phó nhóm (đọc vai trò lúc thao tác — đổi vai trò có hiệu lực ngay). Check-in: chỉ tác giả.
- **Bản đồ bạn bè:** chỉ bạn bè (không chặn); ghim / điểm hẹn / địa điểm chung có toạ độ trong phòng mình đang là thành viên + check-in của bài mình xem được. Không có nguồn nào từ giao dịch, nơi quen, chuyến đi.
- Kết nối lại: app bỏ toàn bộ bản trong RAM, đọc lại qua API (đã kiểm quyền) → không hiện lại thứ đã mất quyền.

### 13.4. Migration và thứ tự deploy

- **Migration:** `20261224012431_ChiaSeDiaDiem` — chỉ `CreateTable` 4 bảng + chỉ mục (lọc `NgayXoa IS NULL`). Không sửa bảng cũ. Migration liền trước: `20261223130018_ChuyenDi`.
- **Thứ tự:** (1) sao lưu CSDL; (2) deploy **API trước** (tự áp migration) → kiểm `GET /api/v1/shared-places/friends-map` trả `[]`; (3) phát hành app mobile / web.
- **App cũ gặp API mới:** tin loại 4 hiện như tin chữ với câu dự phòng (không lộ tên / toạ độ); không nhận / không xử lý sự kiện `SharedPlace*`; không tạo được tin loại 4. **App mới gặp API cũ:** nút chia sẻ báo lỗi (404), không mất dữ liệu.

### 13.5. Kiểm thử V5

| Ca | Test |
|---|---|
| Ba tài khoản A/B/C: ghim realtime + idempotent + làm tròn + câu dự phòng, người ngoài 403, chuyển tiếp / tạo tay loại 4 → 422; kiểm tra dữ liệu; chặn (gửi, đọc, danh sách, trả lời); thu hồi (xoá mềm + thu hồi tin + sự kiện, thu hồi tin → thu hồi địa điểm); đổi vai trò; rời nhóm / bị xoá / đọc lại sau reconnect; bình chọn (một phiếu, đổi, bỏ, đóng → 409, thành viên rời không tính); quyền điểm hẹn; check-in theo quyền xem bài + xoá bài; bản đồ bạn bè (không có giao dịch / nơi quen / chuyến đi, huỷ kết bạn → mất) | `server/tests/LHT.Tests/MapV5SharedPlacesTests.cs` (10) |
| Làm tròn, vùng riêng tư, kho RAM theo sự kiện quyền + kết nối lại + đổi tài khoản, 403/404 → "không còn", gộp yêu cầu, body gửi đi, bản đồ bạn bè, menu / xem trước tin loại 4 và loại lạ | `app/test/map_v5_data_test.dart` (10) |
| Bình chọn / đổi / bỏ trong chat, thu hồi realtime, loại tin lạ (99) + loại 4 thiếu dữ liệu, trả lời điểm hẹn, soạn ghim (vùng riêng tư chặn, gần đúng), bản đồ bạn bè (lọc, chặn, kết nối lại), kết nối lại → hỏi lại máy chủ; 320 dp + chữ 200% + nền tối + giảm chuyển động | `app/test/map_v5_ui_test.dart` (7) |
| Hợp đồng realtime (kể cả hàm bọc `SafeRealtimeAsync` / `SafeChatAsync`) | `app/test/realtime_contract_test.dart` |

### 13.6. Cần xác nhận trước khi phát hành V5

1. Thử trên máy thật Android + iOS với hai–ba tài khoản thật (iOS chưa build được ở đây): bàn phím che nút gửi, TalkBack / VoiceOver ở thẻ bình chọn, "vị trí hiện tại" xin quyền khi bấm.
2. Vùng riêng tư vẫn **chỉ trên máy** (V4) → chỉ app kiểm trước khi gửi; máy chủ không biết vùng riêng tư.
3. Địa điểm chia sẻ không kèm ảnh nên không có bước bỏ metadata ảnh; nếu sau này cho đính kèm ảnh thì dùng lại `stripPngMetadata` / xử lý ảnh của V4.
4. Bản đồ bạn bè gồm ghim trong **nhóm** có bạn bè chung (không chỉ phòng 1-1) — xác nhận phạm vi này.
5. Người nhận đã xem / chụp màn hình trước khi thu hồi thì không thu lại được (ghi rõ trong bảng chia sẻ).
6. Thông báo đẩy chỉ ghi chung "Đã chia sẻ một địa điểm"; RSVP / phiếu bầu không gửi thông báo đẩy.

### 13.7. Quay lui V5

- **App:** revert các commit Flutter của `feature/map-v5`, build lại. App cũ hiện tin loại 4 bằng câu dự phòng; kho V5 chỉ trong RAM nên không có gì cần dọn trên máy. (Lưu ý: revert cũng bỏ việc đăng ký `ConversationUpdated / MembersChanged / Removed`.)
- **API / CSDL:** có thể để nguyên 4 bảng. Nếu buộc gỡ: deploy API bản trước (tin loại 4 còn lại hiện câu dự phòng) rồi `dotnet ef database update ChuyenDi` chỉ khi chắc không cần dữ liệu chia sẻ (Down xoá 4 bảng). Không revert API khi app mới còn đang dùng (nút chia sẻ sẽ báo lỗi, không mất dữ liệu).

### 13.8. Kiểm tra và sửa V5 (M5-01…M5-05, 24/12/2026, trên nền `6c30456`)

| Mã | Lỗi đã tái hiện | Cách sửa |
|---|---|---|
| M5-01 | App tạo Id mới ở mỗi lần bấm gửi → mất phản hồi rồi gửi lại sinh bản thứ hai; chạm đúp gửi hai yêu cầu; dòng lỗi nằm cuối màn soạn nên không thấy | Một Id cho mỗi ý định gửi (`SharePlaceComposePage._sendId`), giữ qua các lần thử lại; khoá gửi khi đang chờ; đã sửa nội dung mà máy chủ trả bản cũ → hỏi "Giữ bản đã gửi" / "Gửi thêm bản mới" (Id mới); lỗi hiện ngay trên nút |
| M5-02 | Phản hồi cũ ghi đè bản mới, xoá dấu thu hồi, lọt sang phiên tài khoản khác; `_inFlight` cũ dọn lượt mới; lượt đầu lỗi thì kết nối lại không tự tải; thẻ chat quay mãi hoặc dùng ảnh chụp cũ | `SharedPlacesStore` đánh số thứ tự yêu cầu / thay đổi; `LivePlaces` chỉ nhận lượt tải mới nhất; thẻ chat có "Thử lại" |
| M5-03 | Bản đồ bạn bè đang mở không nhận ghim, điểm hẹn, check-in mới; thu hẹp người xem / xoá bài có check-in không báo người vừa mất quyền | `FriendMapPlaces`: gom sự kiện 350 ms, tối đa một lượt kế tiếp, thu hồi ẩn ngay, giữ bộ lọc + khung nhìn. API phát `SharedPlaceRemoved` cho đúng người mất quyền (`accessLost: true` khi quyền có thể mở lại) |
| M5-04 | Địa điểm chung đang mở không hiện nơi người khác thêm; chi tiết đang mở không đổi khi bị gỡ | `RoomPlaces` đọc thẳng từ kho theo phòng (một nguồn); `PlaceMapPage` sống theo Id |
| M5-05 | Trần 500 không có khoá phụ → cùng thời điểm thì chỗ cắt không ổn định; không có nhãn | Thêm khoá phụ Id ở cả ba bước sắp xếp; nhãn "Hiển thị tối đa 500 địa điểm gần nhất" |

**Test hồi quy:** `app/test/map_v5_sync_test.dart` (36 ca; bản 35 ca chạy trên mã cũ hỏng 28), `MapV5SharedPlacesTests` S01–S05. Kết quả chạy đầy đủ: máy chủ 543/543 (gộp nhiều lượt trên cùng một bản build, vì phiên chạy bị ngắt); Flutter 1803 đạt, 6 bỏ qua, 12 hỏng: 10 ca hỏng y hệt trên `6c30456` (`lunar_prefs_reactive` ×2, `ui_4_screens` ×3, `savings_goals_ui`, `notify_navigation`, `weather` WW06, `midnight_route_audit` MR00, `v5_chat_messages` M01), 2 ca hỏng khi máy tải nặng nhưng chạy riêng đạt 3/3 (`tx_edit`, `debt_photos`). `flutter analyze`: 83 cảnh báo / gợi ý, không dòng nào ở tệp vừa sửa. iOS chưa build được ở máy này

**Giới hạn còn lại:**

1. Chống gửi trùng chỉ có hiệu lực khi màn soạn còn mở: đóng màn / tắt app là mất Id, mở lại soạn mới = gửi mới (không ghi toạ độ xuống máy).
2. `POST …/options` (thêm lựa chọn bình chọn) chưa có Id phía app → mất phản hồi rồi bấm lại có thể sinh lựa chọn trùng. Muốn sửa phải đổi API.
3. Check-in là PUT theo bài: gửi lại cập nhật bản hiện có. CSDL không có chỉ mục duy nhất theo bài, nên hai yêu cầu ĐẦU TIÊN chạy song song vẫn có thể tạo hai bản (chỉ nhìn qua mã, chưa tái hiện; sửa cần migration mới).
4. Quá 500 điểm: chỉ thấy phần gần nhất. Phân trang / tải theo khung nhìn là đề xuất riêng.

**Deploy:** không có migration mới. (1) build và deploy API; (2) phát hành app. App mới chạy được với API cũ, chỉ thiếu thứ tự ổn định ở trần 500 và việc ẩn ngay check-in khi thu hẹp người xem / xoá bài. App cũ bỏ qua trường `accessLost`. **Quay lui:** deploy lại API bản trước hoặc phát hành lại app bản trước, độc lập với nhau, không đụng CSDL.

### 13.9. Lệnh tiếp tục

Dán kèm `LinTin_Map_V2_V6_Plan.md` và prompt, rồi dùng đúng một lệnh (V2c như mục 10.9):

- **V6:** "Triển khai V6 theo prompt và plan §7: chia sẻ vị trí foreground 15 phút / 1 giờ / 8 giờ, server thực thi hạn cuối và quyền nhận, hiện cập nhật / dừng / tạm dừng / mất mạng / thu hồi, không lưu đường đi, test hết hạn khi offline và sau reconnect; tách lớp Đi chợ, Lịch trình, Nhà trọ, Thời tiết, Widget theo dữ liệu thực có; không bật GPS nền. Tái dùng mô hình quyền / dọn RAM khi reconnect của V5 (mục 13)."

## 14. Map V6 — Chia sẻ vị trí trực tiếp (15 phút / 1 giờ / 8 giờ), tuỳ chọn chạy nền, lớp tuỳ chọn

Theo "Triển khai V6 có chạy nền" + plan §7. Nhánh `feature/map-v6` (từ `main` 6c30456), mọi commit "Cập nhật", chưa push / merge / deploy. Yêu cầu chạy nền của chủ dự án **thay** câu "không bật GPS nền trong V2–V6" của plan, nhưng chỉ trong phạm vi một phiên chia sẻ đã bật công tắc. Phiên bản app, số build, App ID / bundle ID, App Group, ký, Codemagic, CI giữ nguyên.

### 14.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| CSDL | `Entities/Social/LiveShare.cs`, `Enums/LiveShareEnums.cs`, `Configurations/LiveShareConfig.cs`, `DbNames.cs`, migration `20261224033741_ChiaSeViTri` | Bảng `ChiaSeViTri` (một phiên: người nhận là phòng chat **hoặc** danh sách bạn bè, độ chính xác, thời lượng, cờ chạy nền, hạn cuối UTC `HetHan`, **chỉ một điểm mới nhất** + số thứ tự điểm, tạm dừng, lý do dừng) và `NguoiNhanChiaSeViTri`. Không lưu đường đi. |
| Dịch vụ + API | `Features/Social/LiveShareService.cs`, `Dtos/Chat/LiveShareDtos.cs`, `LHT.Api/Controllers/LiveSharesController.cs`, `Services/LiveShareWorker.cs` | `api/v1/live-shares`: `GET config`, `POST` (bắt đầu, idempotent theo `id`, thay phiên đang chạy), `PUT {id}/point`, `POST {id}/pause`, `POST {id}/stop` (idempotent, không giới hạn tần suất), `GET mine`, `GET visible?conversationId`, `GET {id}`. Giới hạn: `live.write` 10/phút, `live.point` 30/phút (3/giây, 4 KiB). Worker 30 giây: kết thúc phiên hết hạn, xoá phiên đã kết thúc > 7 ngày. |
| Móc quyền | `ChatService` (rời / bị xoá / giải tán nhóm), `ModerationService.BlockAsync`, `FriendService.UnfriendAsync`, `AuthService.LogoutAsync`, `AccountService` (xoá mềm / purge) | Dừng hoặc bỏ người nhận ngay, xoá toạ độ khi kết thúc, gửi `LiveShareEnded`. |
| Nhật ký | `ApiLogOptions.AlwaysNoBodyPaths` thêm `/api/v1/live-shares` và `/api/v1/shared-places` (vá thiếu sót V5) | Không ghi body (toạ độ) vào nhật ký API. |
| App — dữ liệu | `app/lib/data/map/live_share.dart`, `providers.dart`, `data/session.dart` (`beforeSignOut`), `data/realtime.dart` | `LiveShareController` (người chia sẻ) + `LiveSharesStore` (người nhận, **chỉ RAM**). `buildLiveLocationSettings` tách riêng để test. |
| App — giao diện | `app/lib/features/map/live_share_ui.dart`, `app.dart` (`LiveShareSenderShell`), `chat_room.dart` (`LiveShareRoomStrip`), `map/social_places_ui.dart` | Bảng bắt đầu, thanh "Đang chia sẻ" mọi màn, dải người nhận trong phòng chat, màn "Vị trí trực tiếp" (lớp bạn bè riêng). |
| Nền tảng | `AndroidManifest.xml`, `ios/Runner/Info.plist`, `assets/legal/legal.json` | Xem 14.5. |
| Lớp tuỳ chọn | `app/lib/data/map/extra_layers.dart`, `map/spend_map_page.dart` | Xem 14.7. |

### 14.2. Cách mở

- **Chia sẻ với phòng chat:** phòng chat → nút "Chia sẻ địa điểm" → "Chia sẻ vị trí trực tiếp" → (người nhận = phòng) chọn Chính xác / Gần đúng (~1 km), 15 phút / 1 giờ / 8 giờ, công tắc "Tiếp tục cập nhật khi thoát app" (tắt mặc định) → "Bắt đầu chia sẻ".
- **Chia sẻ với bạn bè chọn riêng:** Bản đồ chi tiêu → ⋮ → "Bản đồ bạn bè" → ⋮ → "Chia sẻ vị trí trực tiếp với bạn bè…".
- **Người chia sẻ:** thanh trên cùng mọi màn "Đang chia sẻ vị trí · còn X" + nút **Dừng**; khi Dừng lúc mất mạng: "Đã dừng lấy vị trí trên máy / Máy chủ chưa xác nhận dừng…" + "Thử lại".
- **Người nhận:** dải đầu phòng chat ("A đang chia sẻ vị trí" + "Cập nhật lần cuối HH:mm" / "Tạm dừng …") → "Xem"; hoặc Bản đồ bạn bè → nút "Vị trí trực tiếp" (có số đếm). Không có GoRoute mới (mở bằng `Navigator.push`), không thêm menu cấp cao.

### 14.3. Migration và thứ tự deploy

- **Migration:** `20261224033741_ChiaSeViTri` — chỉ `CreateTable` 2 bảng + chỉ mục. Liền trước: `20261224012431_ChiaSeDiaDiem` (V5 — phải deploy V5 trước hoặc cùng lúc).
- **Thứ tự:** (1) sao lưu CSDL; (2) deploy **API** (tự áp migration) → `GET /api/v1/live-shares/config` trả `enabled: true`; (3) phát hành app. Có thể deploy API với `LiveShare:Enabled=false` rồi bật sau khi app đã duyệt.
- **App cũ gặp API mới:** không thấy gì (sự kiện `LiveShare*` bị bỏ qua; thông báo đẩy "đang chia sẻ vị trí trực tiếp với bạn" mở app nhưng không có màn xem). **App mới gặp API cũ:** bảng bắt đầu báo lỗi tải cấu hình, không lấy vị trí.

### 14.4. Mô hình quyền / hạn cuối

- Máy chủ giữ phiên, người nhận và **hạn cuối UTC**; mọi API (`point`, `visible`, `get`) và mọi lần đẩy realtime kiểm lại: phiên chưa dừng, `now < HetHan` (**kể cả khi worker dọn trễ**), công tắc bật, chủ phiên còn là thành viên phòng; người nhận còn là thành viên (phòng) hoặc còn là bạn bè và có dòng người nhận (bạn bè); không chặn hai chiều. Phòng 1-1 có chặn → không bắt đầu được.
- `PUT point`: chỉ chủ phiên (người khác → 404); phiên kết thúc → **410 `LIVE_SHARE_ENDED`** (app dừng ngay); điểm cũ (`ageMs` > 120 giây) → `stale`, số thứ tự / thời điểm không mới hơn → `out_of_order` (cập nhật có điều kiện, chỉ giữ điểm mới nhất). Gần đúng: làm tròn 0,01° trên máy chủ, bỏ sai số.
- Dừng ngay khi: bấm Dừng, hết hạn, thay phiên mới, rời / bị xoá khỏi nhóm / giải tán (phiên của phòng), chặn (cả hai chiều), huỷ kết bạn (phiên bạn bè), đăng xuất, xoá tài khoản, `LiveShare:Enabled=false`. Kết thúc → xoá toạ độ khỏi CSDL, gửi `LiveShareEnded`.
- Kết nối lại: người nhận bỏ toàn bộ RAM và đọc lại `visible` (đã kiểm quyền) → người đã mất quyền không nhận lại. Người chia sẻ hỏi `GET mine`; phiên không còn → dừng.
- **Không có toạ độ** trong thông báo đẩy (`type: liveShare`, `liveShareId`, `conversationId`), URL công khai, nhật ký, analytics (có test N01).
- Mất mạng: app **không xếp hàng toạ độ**; bấm Dừng → ngừng lấy vị trí ngay, lưu `live.pendingStop.v1.<uid>` (Hive meta), gửi `stop` khi có mạng / kết nối lại / mở lại app. App bị tắt khi đang chia sẻ → lần mở sau **không** tự chạy lại mà gửi `stop`.

### 14.5. Chạy nền theo nền tảng

- **Mặc định tắt**, chọn từng phiên. Máy chủ có thể cấm (`LiveShare:BackgroundAllowed=false` → app gửi `background=false`). Web / desktop: công tắc bị khoá.
- **Android:** geolocator `AndroidSettings.foregroundNotificationConfig` → foreground service **loại location** (service đã khai báo trong manifest của plugin `geolocator_android`), thông báo cố định "LinTin đang chia sẻ vị trí · Đến HH:mm · mở LinTin để dừng" (kênh "Chia sẻ vị trí trực tiếp"). Thêm `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_LOCATION`. **Không** xin `ACCESS_BACKGROUND_LOCATION`: service khởi động khi app đang mở nên quyền "khi dùng ứng dụng" là đủ (Android 10+). Không bật nền → thoát app = ngừng lấy vị trí + báo `pause` (người nhận thấy "Tạm dừng (đã thoát ứng dụng)").
- **iOS:** `UIBackgroundModes` thêm `location`; `AppleSettings.allowBackgroundLocationUpdates` / `showBackgroundLocationIndicator` **chỉ bật trong phiên có công tắc** (ngoài ra đặt `false` rõ ràng vì mặc định plugin là `true`). Chỉ xin quyền "Khi dùng ứng dụng". Đã viết lại `NSLocationWhenInUseUsageDescription` và `NSLocationAlwaysAndWhenInUseUsageDescription` (câu cũ "không theo dõi vị trí chạy nền" không còn đúng).
- **Pin:** lọc 50 m (gần đúng 500 m), tối thiểu 15 giây (gần đúng 60 giây), gần đúng dùng độ chính xác thấp; giữ nhịp 2 phút / lần khi đứng yên; chỉ gửi điểm mới nhất.
- **Chế độ thực tế** = người dùng bật **và** nền tảng hỗ trợ **và** `LiveShare:BackgroundAllowed` lúc bắt đầu **và** `background` máy chủ trả về **và** luồng nền đã mở được lúc app đang hiện. Thiếu một điều → chỉ chạy khi mở app, thanh trạng thái ghi "Không chạy nền được…". Tắt `BackgroundAllowed` chỉ áp dụng cho phiên MỚI; phiên nền đang chạy vẫn tiếp tục tới khi dừng / hết hạn (muốn dừng hết: `Enabled=false`).
- **Hạ cấp:** GPS tắt / mất quyền → báo `pause` (lý do), thanh trạng thái nói rõ, tự tiếp tục khi bật lại (nhịp tự động **không** mở hộp xin quyền); hệ thống chặn service (lỗi luồng khi đang chạy nền) → hạ về chỉ cập nhật khi mở app; đang ở nền thì ngừng hẳn + `pause`, mở lại không tự bật nền.
- **Hết hạn:** đồng hồ máy (đã bù lệch theo `serverNow`) dừng luồng / service đúng hạn, độc lập với máy chủ.

### 14.6. Kiểm thử V6

| Ca | Test |
|---|---|
| Bắt đầu / kiểm tra / idempotent / người nhận / push; chỉ điểm mới nhất, stale, out-of-order, gần đúng; ranh giới 15/60/480 không cần worker; hết hạn khi offline → kết nối lại 410, worker báo + dọn; Dừng offline gửi muộn, không backlog; chặn + thu hồi 3 tài khoản; rời / bị xoá / đổi vai trò; bạn bè: huỷ kết bạn, chặn, phòng 1-1; đăng xuất / xoá tài khoản; kill switch, cờ nền, tạm dừng; không toạ độ trong push / log | `server/tests/LHT.Tests/MapV6LiveShareTests.cs` (13, đồng hồ giả) |
| Thiết lập geolocator theo công tắc (Android / iOS / web), nhãn, trạng thái người nhận + lệch đồng hồ, GPS tắt / từ chối quyền, điểm cũ, hết hạn 15/60/480 (service dừng), mất mạng + Dừng + kết nối lại (không gửi bù), mở lại app, 410 / `LiveShareEnded` / kết nối lại, vòng đời app, hạ cấp nền, đăng xuất; kho người nhận; lớp tuỳ chọn | `app/test/map_v6_live_test.dart` (24) |
| Thứ tự bất đồng bộ T01–T12 (14.12) | `app/test/map_v6_sync_test.dart` (54), `map_v6_cancel_test.dart` (2) |
| Bảng bắt đầu, thanh người chia sẻ, Dừng offline, GPS tắt, dải người nhận "Cập nhật lần cuối" / "Tạm dừng"; 320 dp + chữ 200% + nền tối + giảm chuyển động | `app/test/map_v6_ui_test.dart` (4), `map_v2a_ui_test.dart` (lớp Lịch trình), `map_v5_ui_test.dart` U06 (bảng chia sẻ có mục mới) |

### 14.7. Lớp tuỳ chọn (plan §7): đã làm và còn thiếu

- **Lịch trình (đã làm):** Bản đồ chi tiêu → nút Lớp → "Lịch trình sắp tới (có địa điểm)" (tắt mặc định): lịch **của mình** có toạ độ, chưa kết thúc, trong 30 ngày. Nguồn thật: điểm hẹn V5 → "Thêm vào lịch trình" nay lưu kèm toạ độ (đồng bộ qua cột `Latitude/Longitude` sẵn có của `Event`). Form lịch trình chưa có ô chọn toạ độ; đổi chữ địa điểm không đổi toạ độ cũ.
- **Thời tiết (đã làm):** "Điểm thời tiết đã chọn" — tỉnh / thành chọn thủ công trong mục Thời tiết (toạ độ trung tâm hành chính công khai). Chế độ GPS không lưu toạ độ → không vẽ (không định vị thêm, không gọi mạng).
- **Đi chợ (chưa):** `GroceryStore` không có toạ độ. **Nhà trọ (chưa):** `RentalProperty` không có toạ độ (khi có thì chỉ chủ nhà xem). **Widget (một phần sẵn có):** widget màn hình chính đã có thao tác nhanh + khối số tiền tôn trọng ẩn tiền; mẫu ghi nhanh theo nơi quen trên widget cần làm native (Android / iOS) — chưa làm.
- Lớp bạn bè (ghim V5, vị trí trực tiếp) **không** trộn vào bản đồ chi tiêu.

### 14.8. Hồ sơ cửa hàng (chủ dự án)

1. **Google Play:** khai báo quyền foreground service loại **location** (Play Console → App content → Foreground service permissions): mô tả "chia sẻ vị trí trực tiếp do người dùng bắt đầu, có thời hạn, thông báo cố định" + **video demo** (bắt đầu phiên bật công tắc → thoát app → thông báo → Dừng). Cập nhật **Data safety**: vị trí chính xác + gần đúng, thu thập, chia sẻ với người dùng khác do người dùng chọn, không bắt buộc, mã hoá khi truyền, xoá được.
2. **App Store:** Review notes cho background location: tài khoản demo + bước bật "Tiếp tục cập nhật khi thoát app", chỉ báo xanh, thời hạn tối đa 8 giờ, nút Dừng; kiểm câu Info.plist (14.5). App Privacy: Location (Precise + Coarse) — "App Functionality", **cả hai đều "Linked to the user"**, không tracking (khớp `PrivacyInfo.xcprivacy`; trước đây Coarse khai không gắn danh tính vì chỉ có thời tiết).
3. **Chính sách quyền riêng tư:** `legal.json` mục 4 đã thêm đoạn chia sẻ vị trí trực tiếp / chạy nền (ngày cập nhật 24/12/2026); đồng bộ bản web nếu có.

### 14.9. Thử trên máy thật (chưa làm được ở đây)

- 2 máy (A chia sẻ, B nhận) + 1 tài khoản ngoài (C, không thuộc phòng / không là bạn): C không thấy gì qua API / realtime / push.
- Android: bật nền → thoát app 10 phút, khoá màn hình; Doze (`adb shell dumpsys deviceidle force-idle`) và trình tiết kiệm pin (Samsung / Xiaomi); thông báo cố định biến mất khi Dừng / hết hạn; từ chối quyền thông báo (Android 13+) vẫn chạy.
- iOS: bật nền → về Home, chỉ báo xanh; vuốt tắt app rồi mở lại → phiên cũ được gửi `stop`, không tự chạy lại; không bật nền → về Home → B thấy "Tạm dừng".
- Tắt GPS giữa phiên → B thấy "Tạm dừng (GPS đang tắt)"; bật lại → tiếp tục. Chế độ máy bay → Dừng → bật mạng → phiên dừng trên máy chủ.

### 14.10. Cần xác nhận trước khi phát hành V6

1. iOS chưa build / chạy được ở đây (không có macOS): kiểm `UIBackgroundModes`, câu quyền, chỉ báo xanh.
2. Thông báo FGS Android không tự cập nhật "còn X phút" (giới hạn plugin) → ghi giờ kết thúc "Đến HH:mm".
3. Phạm vi người nhận phòng nhóm = thành viên hiện tại (trừ chặn); người vào nhóm sau khi bắt đầu cũng thấy — xác nhận.
4. Người nhận có thể đã xem / chụp màn hình trước khi Dừng (ghi trong bảng bắt đầu).
5. Thông báo đẩy khi bắt đầu chỉ có tên + thời lượng; chưa có màn mở thẳng từ thông báo (mở app).

### 14.11. Quay lui V6

- **Tắt nhanh không deploy app:** `LiveShare:Enabled=false`: ngay lập tức `visible` / `mine` trả rỗng, bắt đầu → 403, gửi điểm / tạm dừng → 410 (app dừng) và phiên đó được kết thúc; phiên không gửi gì thì worker kết thúc ở lượt quét kế tiếp (mặc định 30 giây, tối đa 500 phiên / lượt), xoá toạ độ, gửi `LiveShareEnded`. Đừng bật lại trước khi quét xong: phiên chưa bị kết thúc sẽ chạy tiếp. Kiểm: `SELECT COUNT(*) FROM ChiaSeViTri WHERE DungLuc IS NULL` = 0 và/hoặc `LiveShare:BackgroundAllowed=false` (phiên mới chỉ chạy khi mở app). Cấu hình nóng (`IOptionsMonitor`).
- **App:** revert các commit Flutter của `feature/map-v6` (gồm manifest / Info.plist / legal.json), build lại. Không có dữ liệu Hive cần dọn ngoài 2 khoá meta `live.*`.
- **API / CSDL:** để nguyên 2 bảng được. Buộc gỡ: deploy API bản trước rồi `dotnet ef database update ChiaSeDiaDiem` (Down xoá `ChiaSeViTri`, `NguoiNhanChiaSeViTri`).

### 14.12. Sửa lỗi thứ tự bất đồng bộ của V6 (24/12/2026, nhánh `fix/map-v6-live`)

Theo "LinTin Map V6 — Sửa chia sẻ vị trí trực tiếp" (V6-01…V6-09). Không đổi hợp đồng API, không migration mới.

**Mô hình ở app (`data/map/live_share.dart`)**

- `_LiveRun` = một phiên (bộ đếm, khoá gửi, điểm chờ, bộ hẹn giờ, `CancelToken` nằm trong phiên). `_lease` = một lượt thu GPS, đổi mỗi lần mở / đóng luồng. Sau mỗi `await`, trong callback, `catch`, `finally` phải qua `_alive(run)` / `_holds(run, lease)`. Thêm tác vụ mới thì giữ đúng quy tắc này.
- `_LiveIntent` = một lần bấm "Bắt đầu". Mã phiên giữ nguyên khi gửi lại cùng nội dung; đổi nội dung / đóng bảng → dừng mã cũ trước. Mã được ghi vào `live.pendingStop.v1.<uid>` TRƯỚC khi gửi, nên app bị tắt giữa chừng vẫn dừng được ở lần mở sau. Khoá này nay có thể chứa nhiều mã, cách nhau bằng dấu phẩy.
- `_PendingStop`: một yêu cầu đang chạy / mã, giãn cách 10 → 60 giây, theo `Retry-After`, thôi gửi khi phiên chắc chắn đã hết hạn. Mã chưa xác nhận của chủ cũ chỉ gửi khi chính họ đăng nhập lại.
- PUT điểm và `pause` chạy tuần tự: điểm mới chờ `pause` đang bay xong (máy chủ không có thứ tự giữa hai lệnh; test `P02`). PUT đang bay bị huỷ khi Dừng / về Home để interceptor 401 không gửi lại toạ độ. Gói đã rời máy thì không rút lại được.
- `LiveSharesStore`: mỗi lần tải / thay đổi có số thứ tự; phiên đã kết thúc được nhớ (tối đa 256 mã); mất quyền (rời phòng, chặn) chỉ hiện lại sau khi `GET /live-shares/{id}` xác nhận. So bản mới / cũ bằng `pointAt`, rồi `pausedAt` (muốn hết "Tạm dừng" phải có điểm mới). Bộ hẹn giờ tự bỏ phiên hết hạn khi không có SignalR.

**Máy chủ:** `LiveShareService.StartAsync` — hai yêu cầu cùng `Id` chạy song song: yêu cầu sau coi phiên vừa tạo là "phiên cũ", dừng nó rồi lỗi 500. Nay loại chính `Id` đó khỏi danh sách bị thay (test `S02`).

**Kiểm thử** — `app/test/map_v6_sync_test.dart` (54 ca, API / GPS / đồng hồ / SignalR giả, `Completer`), `app/test/map_v6_cancel_test.dart` (2 ca, HTTP loopback), `MapV6LiveShareTests.cs` +`S02`, `P02`. "Trước" = cùng bộ test trên `lib` của `efb0a56`, chạy riêng từng ca.

| Ca | Trước (hỏng / tổng) | Sau |
|---|---|---|
| T01 GPS của A không tới B | 3 / 3 | đạt |
| T02 phản hồi HTTP của A không dừng B | 5 / 5 | đạt |
| T03 phiên đã kết thúc không hiện lại (gồm 1 ca bản đồ) | 6 / 6 | đạt |
| T04 thứ tự tải / sự kiện | 4 / 4 | đạt |
| T05 Home khi không bật nền | 4 / 4 | đạt |
| T06 chế độ nền thực tế | 4 / 4 | đạt |
| T07 `accepted` | 1 / 1 | đạt |
| T08 một ý định = một phiên (gồm 1 ca giao diện) | 8 / 8 | đạt |
| T09 giới hạn công việc | 5 / 5 | đạt |
| T10 dừng offline, đổi tài khoản (gồm 1 ca giao diện) | 2 / 3 | đạt |
| T11 hết hạn theo giờ máy chủ | 2 / 8 | đạt |
| T12 phạm vi phòng / bạn bè | 2 / 3 | đạt |

Toàn bộ: Flutter 1890 đạt, 6 bỏ qua, 10 hỏng — đúng 10 ca này cũng hỏng trên `efb0a56` (savings_goals_ui, v5_chat_messages M01, weather WW06, notify_navigation, lunar_prefs_reactive ×2, ui_4_screens ×3, midnight_route_audit). Máy chủ 558 / 558. `flutter analyze` 83 mục, không lỗi, không mục nào ở tệp đã sửa. Ca `UI04` cũ được sửa dữ liệu: hết "Tạm dừng" phải kèm điểm mới hơn, như máy chủ thật.

**Chưa kiểm được ở đây:** build iOS (không có macOS / `xcodebuild`), Android / iPhone thật (không có thiết bị, `adb`).

**Triển khai:** build lại API và app; không migration mới. API trước, app sau; app mới chạy được với API cũ (thiếu bản vá hai yêu cầu cùng mã). Quay lui: 14.11, hoặc đưa lại từng thành phần bản trước — không đụng CSDL.

**Giới hạn còn lại**

1. Android: nếu hệ thống ném lỗi ngay khi khởi động foreground service, `EventChannel` chỉ ghi lỗi chứ không đẩy vào luồng → app không biết để hạ chế độ (nhìn qua mã plugin `geolocator_android` 4.6.2, chưa tái hiện). Phải thử trên máy thật.
2. Đăng xuất khi mất mạng: máy ngừng lấy vị trí ngay, nhưng điểm cuối còn trên máy chủ tới khi chủ đăng nhập lại (app gửi `stop`) hoặc phiên hết hạn. → §15 (MAP-02): nay có cảnh báo sau khi đăng xuất, mã dừng không còn mất khi tài khoản khác đăng nhập.
3. Hai máy cùng một tài khoản bắt đầu hai phiên KHÁC mã đúng cùng lúc: cả hai có thể cùng chạy (không có ràng buộc duy nhất; nhìn qua mã, chưa tái hiện). → §15 (MAP-01): đã tái hiện (30/30 lượt) và sửa bằng transaction + khoá theo chủ + unique filtered index.
4. Gói đã rời máy trước lúc bấm Dừng vẫn có thể tới máy chủ trước lệnh dừng.

## 15. MAP-01 / MAP-02 — Một phiên chia sẻ / người ở CSDL; đăng xuất khi máy chủ chưa xác nhận dừng (24/12/2026, nhánh `fix/map-v6`)

Theo "LinTin Map V6 & Nhập nhanh — kế hoạch sửa" §2, §4, §5 (phần bản đồ). Mốc rà soát `main` 153a83a; commit máy chủ `7f79587`, app + tài liệu ở commit kế tiếp trên cùng nhánh, đều "Cập nhật", chưa push / merge / deploy. **Không đổi hợp đồng API** (request / response / mã lỗi như cũ). Mục 14.12 "Giới hạn còn lại" 2 và 3 được xử lý ở đây.

### 15.1. Bằng chứng, nguyên nhân, kết quả

| Mã | Bằng chứng trên 153a83a | Nguyên nhân | Sửa |
|---|---|---|---|
| MAP-01 (P1) | `M01` (hai DbContext / hai kết nối độc lập, cùng chủ, hai mã, chạy song song 30 lượt): **15/15 lượt khi chưa có phiên và 15/15 lượt khi đã có phiên** còn 2 phiên chưa dừng. `M04` (lỗi giữa dừng và tạo): phiên cũ đã bị dừng + đã phát `LiveShareEnded` dù phiên mới không tạo được. `M05`: phiên quá hạn chưa dọn bị ghi lý do "thay phiên" thay vì "hết hạn". `M06`, `M07`: CSDL không có ràng buộc nào. | `StartAsync` đọc "phiên đang chạy" rồi dừng từng phiên (`EndAsync` = `SaveChanges` + phát sự kiện riêng) rồi mới thêm phiên mới — không transaction, không khoá, không ràng buộc duy nhất. | Một transaction + `sp_getapplock` theo chủ (`live-share:{userId}`, có hiệu lực giữa nhiều tiến trình API): kiểm lại mã → đóng mọi phiên chưa dừng của chủ (quá hạn → "hết hạn" tại `HetHanLuc`; còn lại → "thay phiên mới") → lưu → thêm phiên + người nhận → commit. Sự kiện / push chỉ phát sau commit. Unique filtered index `UX_ChiaSeViTri_NguoiDungId_DangChay` (`NguoiDungId` WHERE `DungLuc IS NULL AND NgayXoa IS NULL`) làm chốt chặn; trùng chủ (2601) → làm lại trong khoá (tối đa 3 lần, rồi 503 thử lại được); trùng `PK_ChiaSeViTri` → xử lý như gửi lại cùng mã; lỗi CSDL khác ném nguyên. |
| MAP-02 (P2) | `S04`: A đăng xuất khi mất mạng → B đăng nhập (`_afterAuth` xoá kho) → **mã dừng của A mất**, A đăng nhập lại không gửi `stop`. `S10`: yêu cầu dừng của A nhận 401 sau khi B đăng nhập → interceptor **làm mới token bằng phiên của B và gửi lại**. `S05`: hạn cuối không được lưu (đoán 24 giờ) → vẫn gửi `stop` cho phiên đã hết hạn. `S09`: sau đăng xuất không có cảnh báo nào. | Mã chờ chỉ lưu trong Hive meta (bị xoá khi đăng nhập tài khoản khác); `ApiClient` làm mới / gửi lại bằng token hiện hành, không biết lượt đăng nhập đã đổi; `_onSession` xoá trạng thái nên thanh trạng thái biến mất. | `LiveShareController` giữ mã chờ của chủ không đăng nhập trong RAM (`_parked`) + khoá `live.pendingStopUntil.v1` (chủ → mã → hạn cuối máy chủ đã bù lệch, cờ im lặng), ghi lại sau mỗi lần đổi phiên đăng nhập (sau khi kho bị xoá). Chỉ gửi khi đúng chủ đăng nhập lại; bỏ khi máy chủ xác nhận (200 / 404 / 410, kể cả phản hồi tới muộn sau khi đã đăng xuất) hoặc quá hạn cuối. `ApiClient`: số lượt đăng nhập (`_loginEpoch`) — 401 của yêu cầu thuộc lượt cũ không làm mới / gửi lại; kết quả làm mới về muộn của lượt cũ bị bỏ. Thanh cảnh báo ngoài Navigator: "Máy này đã ngừng gửi vị trí." / "Máy chủ chưa xác nhận dừng chia sẻ. Người nhận có thể vẫn thấy vị trí cuối đến khi phiên hết hạn." + "Đóng"; lưu được qua lần mở lại app khi chưa đăng nhập; tự ẩn khi có xác nhận / hết hạn / có người đăng nhập. Đăng xuất chờ xác nhận tối đa 8 giây (như cũ, nay cấu hình được để test). |

Đã đúng sẵn (giữ làm test hồi quy): gửi lại cùng mã (`S02`, `M02`), mã cũ gửi lại sau khi bị thay → 409, không hồi sinh, không dừng phiên mới (`M02`), hai chủ độc lập (`M03`); app: GPS dừng ngay khi đăng xuất (`S01`), mất phản hồi dù máy chủ đã dừng (`S03`), đăng xuất có mạng (`S06`).

**Thứ tự sự kiện:** điểm đã ghi (cập nhật có điều kiện `DungLuc IS NULL AND HetHanLuc > now`) trước lúc commit thay phiên vẫn có thể phát `LiveShareUpdated` SAU `LiveShareEnded` (phát ngoài khoá). App người nhận nhớ phiên đã kết thúc (tối đa 256 mã, T03 ở 14.12) nên không hiện lại; sau commit mọi `PUT point` vào phiên cũ → 410.

### 15.2. Lệnh và kết quả (máy này)

| Lệnh | Trước (153a83a) | Sau |
|---|---|---|
| `cd server && set -a && . <server/.env> && set +a && dotnet test tests/LHT.Tests` (SQL Server 2022 trong Docker `lht-sqlserver`, mỗi lớp test tạo CSDL riêng `LHT_<Tên>_<guid>` bằng `MigrateAsync` rồi `EnsureDeletedAsync`) | 558 đạt / 558 | 568 đạt / 568 (+10 ca mới) |
| Riêng MAP-01 mới (`M01`–`M07`) trên mã 153a83a | 5 hỏng / 7 (`M02`, `M03` đạt) | 7 / 7, chạy lại 3 lần đều đạt |
| Migration (`M10`–`M12`, lớp `MapV6LiveShareMigrationTests`) | — (chưa có migration) | 3 / 3 |
| `flutter test test/map_v6_signout_test.dart test/map_v6_signout_http_test.dart` | 4 hỏng / 7 ca không cần API mới (`S04`, `S05`, `S09`, `S10`) | 11 / 11 (thêm `S02`, `S07` ×2, `S08` dùng API mới của controller) |
| `flutter test` (toàn bộ, `TMPDIR` ngoài `/tmp` — xem 15.7.8) | không chạy toàn bộ trên 153a83a | 2021 đạt, 6 bỏ qua, 0 hỏng (gồm 11 ca mới) |
| `flutter analyze` | 83 mục, không mục nào ở tệp đã sửa | 83 mục (như trước), không mục nào ở tệp mới / đã sửa |

### 15.3. Migration `20261224082041_ChiaSeViTriMotPhien` — hướng dẫn

Chỉ THÊM index. Trước index có bước dữ liệu (một transaction, khoá `TABLOCKX` bảng `ChiaSeViTri` tới hết migration để không có lệnh ghi xen): chỉ chạm các chủ có > 1 phiên chưa dừng, chưa xoá — phiên đã quá hạn → `LyDoDung = 2`, `DungLuc = HetHanLuc`; còn lại giữ phiên `NgayTao` mới nhất (giờ máy chủ; bằng nhau thì `Id` lớn hơn theo thứ tự SQL Server), phiên khác → `LyDoDung = 3`, `DungLuc` = lúc chạy; xoá toạ độ / tạm dừng như khi dừng bình thường. Không xoá dòng nào (giữ lịch sử; worker xoá sau 7 ngày như cũ). Còn nhóm trùng sau bước này → `THROW 51001` có thông báo, rollback, không tạo index.

1. **Sao lưu** CSDL (full, `COPY_ONLY`), khôi phục ra **bản sao**.
2. Trên bản sao: chạy `database/KiemTra_20261224_ChiaSeViTri_Trung.sql` (chỉ đọc) — (1) nhóm trùng, (2) dự kiến giữ / dừng từng dòng.
3. Trên bản sao: áp migration (khởi động API trỏ vào bản sao — API tự migrate; hoặc `dotnet ef database update -p src/LHT.Infrastructure -s src/LHT.Api` với chuỗi kết nối bản sao; hoặc `database/CapNhat_20261224_ChiaSeViTriMotPhien.sql`, idempotent, `SET XACT_ABORT ON`). Chạy lại phần (3) của tệp kiểm tra: phải rỗng + có index.
4. Thật: giờ thấp điểm, sao lưu lại, rồi deploy API (tự migrate). Bước khoá bảng chỉ kéo dài bằng thời gian quét bảng `ChiaSeViTri` (nhỏ: một dòng / phiên).
5. Kiểm tra: phần (3) của tệp kiểm tra; `GET /api/v1/live-shares/config`.

Không chạy migration này trên CSDL thật trong nhiệm vụ này — chỉ trên CSDL thử của test (đã kiểm: DB rỗng; DB có trùng / đã xoá / quá hạn / đã dừng / trùng `NgayTao`; Down; chạy lại Up; ba tệp SQL).

### 15.4. Thứ tự triển khai

1. Sao lưu → migration + **API trước** (bản này) → kiểm tra 15.3.5.
2. Sau đó mới phát hành **app** (bản này). App mới với API cũ: chạy được (chỉ thiếu khoá + index); app cũ với API mới: không đổi gì (hợp đồng giữ nguyên, cùng 409 khi gửi lại mã đã bị thay).
3. Nhiều tiến trình API: khoá là `sp_getapplock` trong CSDL nên có hiệu lực giữa các tiến trình; trong lúc cuốn chiếu, tiến trình bản cũ không lấy khoá nhưng index vẫn chặn trùng (yêu cầu của bản cũ khi trùng nhận 500, không tạo phiên thứ hai).

### 15.5. Quay lui

- **App:** đưa lại bản trước (revert commit app của §15). Mã chờ ở khoá `live.pendingStop.v1.<uid>` vẫn cùng định dạng nên bản cũ đọc được; khoá mới `live.pendingStopUntil.v1`, `live.signedOutUnconfirmed.v1` bị bỏ qua.
- **API:** đưa lại bản API trước — chạy được với index còn nguyên (bản cũ dừng phiên cũ rồi mới thêm; chỉ khi hai yêu cầu trùng lúc thì yêu cầu sau lỗi 500 thay vì tạo phiên thứ hai). **Không cần** gỡ index.
- **CSDL (chỉ khi buộc phải):** `dotnet ef database update ChiaSeViTri -p src/LHT.Infrastructure -s src/LHT.Api` hoặc `database/QuayLui_20261224_ChiaSeViTriMotPhien.sql`. Down chỉ `DROP INDEX`; các phiên đã bị đánh dấu dừng vẫn dừng (test `M11`, `M12`), không có gì được "hồi sinh". Gỡ index thì quay về nguy cơ hai phiên cùng lúc của 14.12.

### 15.6. Thử trên máy thật (chưa làm được ở đây: không có thiết bị / `adb` / macOS)

Hai máy cùng tài khoản A (A1 Android, A2 iPhone) + một tài khoản nhận B (máy thứ ba), cùng một nhóm; API + CSDL thử đã áp migration.

**Trước TestFlight / bản nội bộ Android**

1. A1 và A2 cùng bấm "Bắt đầu chia sẻ" (đếm 3-2-1), lặp 5 lần, cả khi đang có phiên và khi chưa: B chỉ thấy **một** "A đang chia sẻ"; máy thua hiện "Phiên này đã được thay bằng phiên mới.", tắt GPS (Android: thông báo cố định biến mất; iOS: chỉ báo xanh tắt). CSDL thử: phần (3) tệp kiểm tra rỗng.
2. A1 đang chia sẻ, A2 bắt đầu phiên khác: A1 dừng ngay; B chuyển sang phiên của A2, không nhấp nháy phiên cũ.
3. A1 bật chế độ máy bay → Cài đặt → Đăng xuất (đồng ý bỏ thay đổi nếu hỏi): đăng xuất xong trong ≤ ~10 giây; màn đăng nhập có thanh đỏ "Máy này đã ngừng gửi vị trí." ; B vẫn thấy điểm cuối (đúng như cảnh báo). Tắt / mở lại app khi chưa đăng nhập: thanh vẫn còn.
4. Tiếp: bật mạng, đăng nhập tài khoản B trên A1: thanh biến mất, **không** có lệnh dừng nào bằng tài khoản B (nhật ký API); đăng xuất B, đăng nhập lại A: phiên cũ của A dừng trên máy chủ, B thấy dải biến mất.
5. Đăng xuất có mạng: không có thanh cảnh báo; B thấy dừng ngay.
6. Đóng hẳn app (vuốt tắt) khi đang chia sẻ rồi mở lại (Android và iPhone): không tự chạy lại, gửi `stop`.

**Trước phát hành rộng**

1. Chạy 15.3 bước 1–3 trên bản sao CSDL thật; ghi lại số nhóm trùng.
2. Lặp mục 1–6 ở trên với bản phát hành (TestFlight / Play nội bộ), thêm: mạng chập chờn (3G / Wi-Fi yếu) khi đăng xuất; phiên 8 giờ bị thay giữa chừng; Doze / tiết kiệm pin Android (Samsung / Xiaomi) với chạy nền.
3. Nhiều tiến trình API (nếu có cân bằng tải): lặp mục 1 khi hai máy vào hai tiến trình khác nhau.
4. Kiểm nhật ký API / app: không có toạ độ, không có token.

### 15.7. Rủi ro còn lại

1. Ràng buộc CSDL đã kiểm trên SQL Server 2022 (Docker) của máy này với CSDL thử; **chưa** chạy trên bản sao CSDL thật — số nhóm trùng thực tế chưa biết.
2. Bước "không xác định được phiên hợp lệ" (`THROW 51001`) chỉ là chốt an toàn: với `NgayTao` bắt buộc và `Id` là khoá chính thì luôn xác định được, nên nhánh này chưa có test kích hoạt.
3. `LiveShareUpdated` của một điểm đã ghi trước lúc thay phiên có thể tới người nhận sau `LiveShareEnded` — app hiện tại bỏ qua (nhớ 256 mã đã kết thúc); app khác / bản rất cũ không có bảo đảm này.
4. Đăng xuất khi mất mạng: người nhận vẫn thấy điểm cuối tới khi chủ đăng nhập lại trên máy đó (app gửi `stop`), đăng nhập ở máy khác rồi tự dừng / bắt đầu phiên mới, hoặc phiên hết hạn. Cảnh báo chỉ nằm trên máy đã đăng xuất.
5. Gỡ app / xoá dữ liệu app khi đang có mã chờ: mã mất, phiên tự hết hạn theo UTC.
6. Chưa thử trên Android / iPhone thật, chưa build iOS (không có macOS).
7. Đăng xuất không bị chặn vô hạn nhưng có thể chậm khi mạng treo (không phải mất hẳn): chờ dừng tối đa 8 giây (+ tối đa 6 giây nếu lệnh bắt đầu còn bay), rồi `POST /auth/logout` theo thời gian chờ mặc định của `ApiClient` (kết nối 8 giây, nhận 20 giây). GPS đã dừng ngay từ đầu.
8. Máy dựng / test: `/tmp` là tmpfs có hạn mức theo người dùng; khi đầy, `flutter test` treo im lặng sau lỗi "Disk quota exceeded" lúc dịch tệp test. Chạy với `TMPDIR=<thư mục trên ổ đĩa>`.
