# Thời tiết theo vị trí (V1)

Menu → nhóm **Cuộc sống** → **Thời tiết**, đường dẫn `/weather`. Kế hoạch gọi nhóm này là "Tiện ích đời sống", trong repo nhóm tên là `FeatureGroup.life`.

Người dùng có hai cách chọn nơi xem:
- **Dùng vị trí hiện tại**: phải đồng ý trước, rồi mới xin quyền "khi dùng ứng dụng".
- **Chọn địa điểm**: chọn trong 34 tỉnh, thành, không cần quyền vị trí.

Màn hình hiện thời tiết hiện tại, 24 giờ tới và 7 ngày (gồm hôm nay). Có thêm khối **Thời tiết** trên Trang chủ: mặc định tắt, bật hoặc sắp xếp trong Cấu hình trang chủ. Thanh điều hướng dưới vẫn giữ 5 mục.

V1 chỉ chạy khi app đang mở. Ngoài phạm vi V1:
- định vị nền, WeatherKit, widget hệ điều hành;
- thông báo đẩy, AQI, tích hợp lịch trình.

Không cần bảng SQL, cron, port, Tunnel hay service mới.

## 1. Ánh xạ với repo

| Kế hoạch | Thực tế trong repo |
|---|---|
| Dịch vụ dự báo (Application) | `server/src/LHT.Application/Features/Weather/WeatherService.cs`, `WeatherModels.cs`, `WeatherCodes.cs` |
| Adapter Open-Meteo | `server/src/LHT.Api/Services/OpenMeteoWeatherProvider.cs`. Cùng tầng với các adapter thị trường (`GoodsFeedClient`, `FxFeedClient`). Hàm `AddWeather` đăng ký DI |
| Controller | `server/src/LHT.Api/Controllers/WeatherController.cs` (`[Authorize]` qua `BaseApiController`, không có `HasPermission`) |
| Nhật ký API | `ApiLogOptions.AlwaysNoBodyPaths = ["/api/v1/weather"]`: không lưu body, kể cả khi máy chủ tự cấu hình `NoBodyPaths` khác |
| Retry-After | `ExceptionMiddleware` gắn header cho `WeatherException` (429 / 503) |
| Store + model FE | `app/lib/data/weather.dart` (`WeatherStore`, `WeatherPrefs`, `WeatherLocator`) |
| Danh mục địa điểm | `app/lib/data/weather_places.dart` (34 tỉnh, thành) |
| Màn hình, thẻ, hộp đồng ý | `app/lib/features/weather.dart` |
| Menu / Trang chủ / route | `registry.dart` (mục `weather` và `HomeBlockSpec('weather')`), `home.dart`, `app.dart` |
| GPS dùng lại | gói `geolocator` có sẵn. Không dùng `location.dart` của giao dịch, vì hàm đó reverse geocode tọa độ thô. Không ghi địa điểm vào giao dịch |

## 2. Hợp đồng API

`POST /api/v1/weather/forecast`
- Cần JWT như mọi API khác. Mọi tài khoản đã đăng nhập đều dùng được.
- POST để tọa độ không nằm trong URL và nhật ký IIS.
- Đây là truy vấn chỉ đọc, không vào outbox hay hàng đợi đồng bộ.

```json
{"latitude":21.03,"longitude":105.85}
```

**Đầu vào:**
- Chỉ nhận số JSON. Chuỗi, null, NaN hoặc thiếu trường → **400** `VALIDATION_ERROR`.
- Miền giá trị: latitude trong [-90, 90], longitude trong [-180, 180]. Số 0 hợp lệ.
- Máy chủ làm tròn lại về 2 chữ số. Trường lạ (url, provider…) bị bỏ qua.

**Phản hồi:**
- Có header `Cache-Control: private, no-store`.
- `data` theo mẫu trong kế hoạch, cộng thêm `utcOffsetSeconds` (độ lệch giờ của điểm dự báo). App dùng số này để hiển thị giờ địa phương mà không cần cơ sở dữ liệu IANA.

```json
{
  "timezone": "Asia/Bangkok",
  "utcOffsetSeconds": 25200,
  "fetchedAtUtc": "2026-12-12T08:15:00Z",
  "isStale": false,
  "source": {"name": "Open-Meteo", "url": "https://open-meteo.com/"},
  "current": {"timeUtc": "2026-12-12T08:15:00Z", "temperatureC": 26.4, "feelsLikeC": 28.1, "humidityPct": 75, "windKmh": 11, "precipitationMm": 0.2,
              "condition": "partly_cloudy", "descriptionVi": "Có mây", "isDay": true},
  "hourly": [{"timeUtc": "2026-12-12T09:00:00Z", "temperatureC": 26, "rainChancePct": 65, "condition": "showers", "descriptionVi": "Mưa rào", "isDay": true}],
  "daily": [{"dateLocal": "2026-12-12", "minC": 19, "maxC": 28, "rainChanceMaxPct": 70, "uvMax": 5, "sunriseUtc": "2026-12-11T23:20:00Z",
             "sunsetUtc": "2026-12-12T10:15:00Z", "condition": "showers", "descriptionVi": "Mưa rào"}]
}
```

**Mốc giờ và ngày:**
- `hourly`: 24 mốc giờ tròn kế tiếp, tính tại thời điểm **đọc** (kể cả khi đọc từ cache). Lúc 23:50 thì mốc đầu là 00:00 hôm sau. Giờ nào nguồn thiếu thì bỏ, không kéo mốc khác vào thay.
- `daily`: hôm nay và 6 ngày sau, theo ngày tại điểm dự báo.

**Giá trị thiếu hoặc lạ:**
- Giá trị thiếu trả `null`; app hiện "—".
- Mã WMO lạ trả `unknown` / "Chưa rõ", không bao giờ đoán là trời nắng.

**Lỗi** (mã ổn định, không lộ URL, khoá, tọa độ hay exception):

| HTTP | Mã | Khi nào | App hiển thị |
|---|---|---|---|
| 400 | `VALIDATION_ERROR` | Đầu vào sai | — (app luôn gửi đúng) |
| 401 | `UNAUTHORIZED` | Chưa đăng nhập hoặc token hết hạn | Luồng đăng nhập chung |
| 404 | `NOT_FOUND` | Máy chủ cũ chưa có API | "Máy chủ chưa hỗ trợ thời tiết" |
| 429 | `RATE_LIMITED` (+ `Retry-After`) | Quá `UserMaxRequests` trong `UserWindowMinutes` | "Bạn vừa cập nhật nhiều lần" |
| 503 | `WEATHER_DISABLED` | `Weather:Enabled = false` | "Thời tiết đang tạm tắt" |
| 503 | `WEATHER_UNAVAILABLE` (+ `Retry-After` nếu nguồn báo) | Nguồn lỗi, timeout, 429, sai schema, không có dữ liệu dùng được, và không còn bản cũ hợp lệ | "Chưa tải được thời tiết" + Thử lại |

**Cách máy chủ xử lý một yêu cầu:**
- **Cache:** RAM riêng, mặc định giới hạn 500 ô. Khoá gồm nhà cung cấp, phiên bản schema và tọa độ đã làm tròn; không chứa định danh người dùng.
- **Độ mới:** bản lấy chưa quá 15 phút thì dùng ngay. Quá 15 phút thì lấy lại.
- **Khi nguồn lỗi:** dùng bản cũ của **cùng ô** nếu chưa quá 60 phút và vẫn còn dự báo cho hôm nay. Khi đó trả `isStale: true` và giữ nguyên `fetchedAtUtc`.
- **Gộp yêu cầu:** các yêu cầu đồng thời cùng ô chỉ gọi nguồn một lần.
- **Thời gian chờ:** mỗi lần gọi 5 giây, tổng tối đa 8 giây, thử lại tối đa 1 lần cho lỗi tạm thời (timeout, mạng, 5xx).
- **Khi nguồn trả 429:** không thử lại, ngừng gọi nguồn theo `Retry-After` (mặc định 60 giây).

## 3. Cấu hình

Mục `Weather` trong `appsettings.json`. Production đã được người quản lý **bật** ngày 13/12/2026 (`Enabled: true`); muốn tắt thì đổi về `false`:

```json
"Weather": {
  "Enabled": true,
  "BaseUrl": "https://api.open-meteo.com/v1/forecast",
  "ApiKey": "",
  "TimeoutSeconds": 5,
  "TotalBudgetSeconds": 8,
  "CacheMinutes": 15,
  "StaleMaxMinutes": 60,
  "CacheMaxEntries": 500,
  "UserMaxRequests": 60,
  "UserWindowMinutes": 10
}
```

- `appsettings.Development.json` đặt `Weather:Enabled = true` để thử trên máy phát triển.
- **Bật hoặc tắt production:** sửa `Weather:Enabled` trong `appsettings.json` hay `appsettings.Production.json` trên máy chủ, hoặc đặt biến môi trường `Weather__Enabled=true|false`. Sửa file appsettings thì có hiệu lực ngay, vì cấu hình được đọc nóng. Đổi biến môi trường hoặc `CacheMaxEntries` thì cần khởi động lại app pool. Khi tắt, app hiện "Thời tiết đang tạm tắt", không crash và không gọi GPS thừa.
- **Gói thương mại:** đặt `Weather__BaseUrl` (ví dụ `https://customer-api.open-meteo.com/v1/forecast`) và `Weather__ApiKey` bằng biến môi trường hoặc secret của IIS. **Không commit khoá vào repo.** Khoá chỉ nằm trên máy chủ và không bao giờ được ghi log.
- Tham số gửi cho nguồn cố định trong code: `latitude`, `longitude` (2 chữ số, dấu chấm), `current`, `hourly`, `daily` (danh sách biến theo kế hoạch), `timezone=auto`, `timeformat=unixtime`, `forecast_days=7`, `temperature_unit=celsius`, `wind_speed_unit=kmh`, `precipitation_unit=mm`, và `apikey` nếu có. Client không đổi được các tham số này.

## 4. Quyền riêng tư và nhật ký

**Trên máy người dùng:**
- Không gọi GPS khi mở LinTin, xem Menu hay xem trước bố cục.
- Chỉ lấy vị trí sau khi người dùng đồng ý. Có lưu phiên bản thông báo đồng ý (`weatherConsentVersion`); đổi nội dung thì tăng số này để hỏi lại.
- Chỉ lấy một lần mỗi khi mở màn hoặc thẻ. Mẫu cũ hơn 15 phút, hoặc người dùng bấm cập nhật, thì lấy lại. Không theo dõi liên tục.
- Tọa độ được làm tròn 0,01° trên máy rồi mới gửi.
- Không reverse geocode. Nhãn hiển thị là "Gần <trung tâm tỉnh>" nếu cách trung tâm trong danh mục ≤ 30 km, nếu không thì "Khu vực hiện tại".
- Trên máy chỉ lưu chế độ, mã tỉnh và phiên bản đồng ý (Hive meta `weather.prefs.<userId>`). Không lưu tọa độ. Dự báo chỉ giữ trong RAM.

**Trên máy chủ:**
- Nhật ký API (CSDL) không lưu body của `/api/v1/weather`. Đường dẫn và query không chứa tọa độ.
- HttpClient `weather` đã tắt log mặc định (`RemoveAllLoggers`), vì log đó ghi cả URL có tọa độ và apikey. Log của dịch vụ chỉ ghi mã lỗi.
- Yêu cầu gửi nhà cung cấp không mang JWT, cookie, IP người dùng, userId, tên hay email. Không chuyển hướng, User-Agent chung `LinTin-Server/1.0`.

**Cần người quản lý tự kiểm** (repo không thấy được): log IIS, Cloudflare, APM và crash report trên máy chủ. Mục 7 có quy trình kiểm bằng tọa độ giả.

## 5. Phát hành (BE trước, FE sau)

1. Triển khai BE theo quy trình hiện có (`BuildBE.bat`). Production vẫn đang `Enabled: false`.
2. Người quản lý xác nhận điều kiện dùng nhà cung cấp (mục 8.3). Nếu đạt, bật `Weather:Enabled` (hoặc cấu hình gói trả phí).
3. Smoke test bằng tọa độ mẫu công khai, ví dụ trung tâm Hà Nội. Cần token của một tài khoản thử:
   ```bash
   curl -s -X POST https://<api>/api/v1/weather/forecast -H "Authorization: Bearer <token>" \
        -H "Content-Type: application/json" -d '{"latitude":21.03,"longitude":105.85}'
   ```
   Kỳ vọng `success: true`, đủ 24 `hourly` và 7 `daily`, có header `Cache-Control: private, no-store`. Gửi `{"latitude":"x"}` phải nhận 400.
4. Triển khai FE (web build vào `wwwroot`, Android hoặc iOS theo quy trình riêng). App cũ không bị ảnh hưởng vì không gọi API mới. App mới gặp máy chủ cũ thì hiện "Máy chủ chưa hỗ trợ thời tiết".
5. **Tắt khi có sự cố:** đặt `Weather:Enabled = false`. Không cần rollback dữ liệu vì không có thay đổi SQL.

## 6. Thay đổi cho App Store

| Hạng mục | Thay đổi trong repo |
|---|---|
| `NSLocationWhenInUseUsageDescription` | Nêu đủ ba mục đích: giao dịch, lịch trình, thời tiết; ghi rõ chỉ khi dùng ứng dụng, có đường chọn địa điểm thủ công |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | Giữ khoá cũ (cấu hình dùng chung với plugin), cập nhật cùng nội dung. App **không** xin quyền Always |
| `UIBackgroundModes` | Không đổi: chỉ `remote-notification`, không có `location` |
| `PrivacyInfo.xcprivacy` | Thêm `CoarseLocation`: Linked = false, Tracking = false, App Functionality. Giữ nguyên `PreciseLocation` của giao dịch và lịch trình |
| Bản dịch `InfoPlist.strings` | Repo không có, app chỉ có tiếng Việt |
| Android | Giữ `ACCESS_FINE_LOCATION` và `ACCESS_COARSE_LOCATION` (Android 12+ cho người dùng chọn vị trí gần đúng); không có quyền nền |
| Podfile | Không cần macro quyền cho `geolocator`; không đổi |
| Chính sách quyền riêng tư | `app/assets/legal/legal.json` mục 4 (thời tiết) và mục 5 (ngoại lệ bên thứ ba), cập nhật ngày 12/12/2026. `/privacy.html` đọc cùng file này |
| Ghi nguồn | "Weather data by Open-Meteo" có liên kết trên màn chi tiết; thẻ Trang chủ mở màn chi tiết |

**App Privacy trên App Store Connect:** thêm *Coarse Location*, Not linked, Not tracking, App Functionality. Đồng thời kiểm lại *Precise Location* (Linked, App Functionality) của giao dịch: dòng này trước đây chưa có trong bảng ở `docs/APP_STORE.md`.

**Review Notes** (dán sau khi kiểm đúng hành vi trên bản build và máy chủ production đã bật thời tiết):

> Open Menu → Thời tiết (Weather). Choose "Chọn địa điểm" to view a forecast without granting location access, or "Dùng vị trí hiện tại" for a local forecast. With consent, the app rounds coordinates on the device and requests the forecast through the LinTin backend using Open-Meteo. Location is used only while the app is in use. The optional Home card can be enabled in Home layout settings.

**Checklist TestFlight:**
- [ ] BE production đã bật `Weather:Enabled` và smoke test đạt (mục 5).
- [ ] Cài bản mới lên máy sạch. Mở app, Menu và Trang chủ: **không** có hộp thoại quyền vị trí.
- [ ] Thời tiết → Chọn địa điểm → Hà Nội: có dự báo, không có hộp thoại quyền.
- [ ] Thời tiết → Dùng vị trí hiện tại: hộp giải thích hiện trước. Bấm "Quay lại" thì không có gì xảy ra. Bấm "Đồng ý" thì iOS hiện hộp thoại quyền "khi dùng ứng dụng" (không có Always).
- [ ] Chọn "Vị trí chính xác: tắt" trong hộp thoại iOS: vẫn có dự báo, nhãn "Gần …" hoặc "Khu vực hiện tại".
- [ ] Từ chối quyền, rồi mở lại màn: không hỏi lại, có nút "Mở Cài đặt" và "Chọn địa điểm".
- [ ] Đã cấp quyền vị trí cho giao dịch trước đó, mở Thời tiết lần đầu: vẫn hiện hộp giải thích riêng.
- [ ] Ngừng dùng vị trí: quay về địa điểm chọn tay. Giao dịch mới vẫn tự gắn vị trí như cũ.
- [ ] Bật khối Thời tiết trong Cấu hình trang chủ: thẻ hiện, chạm thì mở chi tiết. Bản xem trước bố cục hiện mẫu tĩnh.
- [ ] Đăng xuất rồi đăng nhập tài khoản khác: không thấy lựa chọn hay dự báo của tài khoản trước.
- [ ] Màn hình nhỏ, chữ lớn (Cài đặt → Trợ năng → cỡ chữ lớn), VoiceOver đọc được nhiệt độ, giờ, ngày.
- [ ] Kiểm thử bằng TestFlight trước, rồi mới tự tay gửi App Review.

## 7. Kiểm log bằng tọa độ giả (trước khi bật production)

1. Bật thời tiết trên máy chủ staging. Gọi API bằng tọa độ giả dễ nhận ra, ví dụ `{"latitude":12.34,"longitude":56.78}`.
2. Tìm chuỗi `12.34` và `56.78` trong: `logs/app-*.log`, `logs/errors-*.log`, bảng nhật ký API (`ApiLogs`), log IIS (`W3SVC*`), Cloudflare (nếu có log body hoặc query), APM và crash report.
3. Kỳ vọng: không thấy ở đâu cả. IIS chỉ thấy `POST /api/v1/weather/forecast`.
4. Nếu có `ApiKey`, tìm cả chuỗi khoá trong các nơi trên.

## 8. Việc người quản lý phải làm ngoài repo

1. **App Store Connect → App Privacy:** thêm Coarse Location (Not linked, App Functionality). Xác nhận Precise Location khớp với `PrivacyInfo.xcprivacy`.
2. **App Store Connect → App Review Information:** dán Review Notes ở mục 6. Bảo đảm tài khoản reviewer đăng nhập được, có quyền thấy Menu, và BE production đang bật thời tiết.
3. **Điều kiện dùng Open-Meteo:** gói miễn phí chỉ dành cho mục đích **phi thương mại** và giới hạn lượt gọi; nhật ký kỹ thuật có thể giữ tọa độ đến 90 ngày.
   - Nếu LinTin có quảng cáo, thuê bao hoặc khai thác thương mại: mua gói phù hợp, hoặc đổi nhà cung cấp, rồi cập nhật thông báo đồng ý, chính sách quyền riêng tư và `weatherConsentVersion` trước khi bật.
   - Đối chiếu lại tại https://open-meteo.com/en/terms và https://open-meteo.com/en/pricing. Repo không kiểm được điều khoản thực tế.
4. **Máy chủ, IIS, Cloudflare:** làm bước kiểm ở mục 7. Bảo đảm không có quy tắc cache công khai cho `/api/v1/weather/*`.
5. **Danh mục địa điểm:** tên 34 tỉnh, thành và trung tâm hành chính lấy theo Nghị quyết 202/2025/QH15. Tọa độ là trung tâm đô thị theo gazetteer công khai, làm tròn 0,01°. Nên đối chiếu lại trước phát hành; sai lệch nhỏ chỉ ảnh hưởng điểm dự báo đại diện.
6. **Build iOS:** qua Codemagic như hiện hành. Giữ App ID, entitlement, profile và chữ ký. Kiểm TestFlight theo checklist, rồi **tự gửi** App Review.
