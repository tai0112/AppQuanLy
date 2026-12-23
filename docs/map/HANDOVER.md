# Bản đồ chi tiêu LinTin: bàn giao (P0–P3, Map V2a)

V1 (P0–P3) làm trên nhánh `feature/spending-map` (từ 9493f72), đã gộp vào `main` ở 57f806b. **Map V2a** làm trên nhánh `feature/map-v2a` (từ `origin/main` 57f806b), chưa push, chưa merge — xem mục 9. Chỉ app Flutter đổi hành vi; phía server chỉ thêm một test ghi nhận. Backend, CSDL, Web Admin, NGINX, Codemagic, chứng chỉ, số build giữ nguyên.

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
- Thiết bị tạo kỳ định kỳ (`runDueRecurringRules`) vẫn không chép địa điểm của mẫu, trong khi máy chủ (`RecurringRuleWorker`) có chép. Hành vi này có từ trước và giữ nguyên. V2a đã ghi nhận bằng test hai phía (mục 9.1); thống nhất ở V2b.
- Bộ đệm tile tồn tại qua lần mở lại app là hành vi của `BuiltInMapCachingProvider` (thư mục cache hệ điều hành); chưa được kiểm trên thiết bị.
- Chưa có remote config để đổi nguồn tile mà không cập nhật app.

## 9. Map V2a — Nơi quen và ghi nhanh (chỉ trên máy)

Theo "Lệnh mặc định — Thực hiện V2a" của prompt và plan §3. **Mọi dữ liệu V2a chỉ lưu trên máy này cho tới V2b**; giao diện ghi rõ "Chỉ lưu trên máy này… chưa đồng bộ sang máy khác; đăng xuất sẽ xoá" ở bảng sửa, danh bạ và bảng nơi quen.

### 9.1. Đã làm

| Nhóm | File chính | Ghi chú |
|---|---|---|
| Khối "Địa điểm" mặc định hiện | `app/lib/data/report/report_config.dart`, `report_pages.dart`, `report_blocks.dart` | `locations` bật mặc định; khoá mới `chosen` ghi lựa chọn chủ động; bố cục cũ có `locations` trong danh sách ẩn được giữ nguyên (không phân biệt được với tắt chủ động). `spendmap` vẫn ẩn. Màn hẹp / chữ lớn: nút "Xem bản đồ" thành nút icon. |
| Danh bạ nơi quen | `app/lib/data/map/favorite_places.dart` | `FavoritePlace` (ID UUID v7, tên, toạ độ tuỳ chọn, bán kính 20–300 m mặc định 50, icon, màu, danh mục mặc định, tên nhạy cảm, yêu thích, bí danh, tối đa 3 mẫu, xoá mềm, giữ khoá lạ). Lưu ở meta máy `map.places.v1.<userId|guest>`; JSON hỏng → sao lưu `.bak`. Tìm bỏ dấu; lọc Tất cả / Yêu thích / Gần đây / Gần điểm đã chọn. `assignToPlaces` gán mỗi khoản chi vào tối đa một nơi (chi nhánh cùng tên tách bằng bán kính; quán sát nhau không gộp; tên trùng không toạ độ → không đoán). |
| Dịch vụ gợi ý | `app/lib/data/map/place_suggest.dart` | `PlaceSuggestService` thuần Dart: chặn khi tắt "Vị trí giao dịch", sửa giao dịch cũ, lùi ngày, đã chọn tay, đã bỏ địa điểm, GPS yếu (> 100 m) hoặc cũ (> 2 phút). Nhiều nơi đủ điều kiện → cho chọn. Không bao giờ tự áp dụng. `typicalAmount` = trung vị tối đa 10 khoản gần nhất cùng nơi + cùng tiền tệ, cần ≥ 3 mẫu. `mergeTemplate`: người dùng > OCR > mẫu. `recentDuplicate`: cùng số tiền + tài khoản + nơi trong 2 phút. `quickDraft`: bản nháp mới, không mang id / ảnh / ghi chú / liên kết. |
| Ghi nhanh + form | `app/lib/features/map/favorite_places_ui.dart`, `app/lib/features/transactions.dart`, `app/lib/data/location.dart` | "Như lần trước", tối đa 3 mẫu, "Số khác" mở form hiện có bằng bản nháp mới; chỉ ghi khi bấm Lưu, ID giữ qua retry (sẵn có). Hộp thoại trùng có "Xem khoản vừa ghi" / "Vẫn lưu" / "Huỷ". Form mới hôm nay: thẻ "Gợi ý nơi quen" từ vị trí foreground đã lấy (không gọi GPS thêm). `LocationResult` có thêm `accuracy`, `at`. |
| Bản đồ | `app/lib/features/map/spend_map_page.dart`, `location_picker.dart` | Lớp ghim số tiền / icon danh mục / ảnh hoá đơn (chỉ ảnh đã có trên máy, giải mã 96 px, ảnh lỗi → icon); lớp "Nơi quen"; ô tìm kiếm nổi (nơi quen + địa điểm trong kỳ, chỉ dữ liệu máy); nhấn giữ → "Thêm khoản chi tại đây" / "Lưu nơi quen tại đây" (menu ⋮ có mục tương đương tại tâm bản đồ); bảng dưới ba mức (thu gọn / tóm tắt / danh sách, kéo hoặc chạm tay nắm, có nút); chế độ riêng tư = ẩn số tiền (che tiền, nhiệt, ảnh, tên nhạy cảm, nhãn trợ năng). Không tự căn lại camera khi dữ liệu đổi (giữ tâm / zoom khi quay lại từ form). "Chọn địa điểm" tìm cả nơi quen. |
| Định kỳ | `app/test/recurring_location_parity_test.dart`, `server/tests/LHT.Tests/RecurringLocationParityTests.cs` | Chỉ ghi nhận: thiết bị **không** chép địa điểm mẫu, máy chủ **có** chép. Không đổi hành vi. |

Không thêm gói, không migration, không đổi API / CSDL / Info.plist / AndroidManifest / chính sách riêng tư (không có luồng dữ liệu mới ra khỏi máy).

### 9.2. Cách mở từng tính năng

- **Khối "Địa điểm":** Thống kê → tab Danh mục → "Chi theo địa điểm" (hiện sẵn với người mới / khách / bố cục chưa lưu danh sách ẩn). Bật / tắt ở "Tuỳ chỉnh báo cáo".
- **Bản đồ:** khối trên → "Xem bản đồ" (màn hẹp / chữ lớn: nút icon bản đồ).
- **Lưu nơi quen:** chạm ghim → "Lưu địa điểm"; hoặc nhấn giữ bản đồ → "Lưu nơi quen tại đây"; hoặc ⋮ → "Lưu tâm bản đồ làm nơi quen".
- **Danh bạ nơi quen:** bản đồ → ⋮ → "Nơi quen (chỉ trên máy này)". Chạm một nơi → bảng nơi quen (tổng tháng, mức thường chi, ghi nhanh, "Ghim lần trước làm mẫu", Sửa, Xoá).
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

### 9.6. Lệnh tiếp tục (chưa làm — chạy từng đợt khi người dùng yêu cầu)

Dán kèm `LinTin_Map_V2_V6_Plan.md` và prompt, rồi dùng đúng một lệnh:

- **V2b:** "Triển khai V2b theo prompt và plan §3: đồng bộ nơi quen + mẫu ghi nhanh qua cơ chế sync hiện có (chủ sở hữu, ID ổn định, xoá mềm, xung đột, bản cũ, nhập dữ liệu cục bộ `map.places.v1.<owner>` đúng một lần, không nhập dữ liệu khách vào tài khoản khác). Thống nhất quy tắc địa điểm mẫu định kỳ giữa `runDueRecurringRules` và `RecurringRuleWorker` (xem `RecurringLocationParityTests`), không suy đoán lại lịch sử. Nối thao tác nhanh của widget nếu khả thi. Tách 'Chia hoá đơn' nếu sổ hỗ trợ phân bổ."
- **V3:** "Triển khai V3 theo prompt và plan §4: vùng nhìn / bán kính / đa giác / vùng lưu, lọc từng giao dịch trước khi gom cụm, so sánh cùng kỳ + giải thích biến động (test 110.000 ₫ = 80.000 số khoản + 30.000 bình quân), ngân sách theo vùng, dọn bản đồ có xem trước và hoàn tác, phát lại, khung giờ, nhắc bất thường; chỉ dùng dữ liệu địa giới có nguồn, phiên bản, giấy phép rõ ràng."
- **V4:** "Triển khai V4 theo prompt và plan §5: chuyến đi (liên kết ID giao dịch, không tạo khoản mới), album riêng, ngân sách ngày, bản đồ Việt Nam ('Có giao dịch' khác 'Đã ghé'), thẻ tổng kết đã ẩn thông tin riêng; không dựng đường đi từ ghim rời rạc; xác minh dữ liệu ranh giới và quyền xuất ảnh trước khi bật."
- **V5:** "Triển khai V5 theo prompt và plan §6: ghim tĩnh trong chat, điểm hẹn, bình chọn, check-in gắn bài, bản đồ bạn bè, địa điểm chung — dữ liệu chia sẻ riêng do người dùng chọn, không lấy từ lịch sử tài chính; kiểm quyền ở API, realtime, reconnect; test ba tài khoản (chặn, thu hồi, đổi quyền, rời nhóm); không tự gửi tin thật."
- **V6:** "Triển khai V6 theo prompt và plan §7: chia sẻ vị trí foreground 15 phút / 1 giờ / 8 giờ, server thực thi hạn cuối và quyền nhận, hiện cập nhật / dừng / tạm dừng / mất mạng / thu hồi, không lưu đường đi, test hết hạn khi offline và sau reconnect; tách lớp Đi chợ, Lịch trình, Nhà trọ, Thời tiết, Widget theo dữ liệu thực có; không bật GPS nền."
