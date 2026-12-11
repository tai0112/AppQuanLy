# LinTin Android — ký APK, phát hành và cập nhật trong ứng dụng

Áp dụng cho bản Android phân phối APK trực tiếp (ngoài Google Play). Người dùng vào **Cài đặt → Giới thiệu → Cập nhật ứng dụng** để kiểm tra, tải và cài bản mới. Android luôn hỏi người dùng xác nhận trước khi cài.

## 1. Kết quả đối chiếu chữ ký (11/12/2026)

Kiểm tra bằng `apksigner verify --print-certs` và `aapt2 dump badging`:

| APK | versionName | versionCode | Chứng chỉ ký (SHA-256) |
|---|---|---|---|
| `dist/LHT_Money-tat-ca-may.apk` (đã phát) | 1.0.2 | 7 | `3f5cfd76…fbde` |
| `dist/LHT_Money-arm64.apk` (đã phát, split ABI) | 1.0.2 | **2007** | `3f5cfd76…fbde` |
| bản build debug ở `LHT-ios` | 1.0.4 | 9 | `3f5cfd76…fbde` |
| `app-release.apk` gần nhất | 1.0.6 | 12 | `3f5cfd76…fbde` |
| `~/.android/debug.keystore` của máy dev, alias `androiddebugkey` | | | `3f5cfd76…fbde` |

Fingerprint đầy đủ đã duyệt: `3f5cfd7691e2301bf853b86ee715654266612e145c88ffcec4683ae1ef34fbde` (DN `C=US, O=Android, CN=Android Debug`).

**Kết luận**: mọi APK tìm thấy đều ký bằng cùng một khóa, là khóa debug **của máy dev này**. Đây là khóa duy nhất giữ được đường cài đè cho người dùng hiện có, vì vậy nó được chọn làm **khóa release chuẩn**. Bản sao nằm ở `~/.lintin-signing/lintin-release.keystore` (ngoài repo, quyền 600).

**Vấn đề versionCode**: bản arm64 đã phát có versionCode 2007, vì Flutter cộng 2000 khi build `--split-per-abi`. Nếu giữ nguyên, các bản universal sau (13, 14…) sẽ bị Android coi là hạ cấp trên những máy đó. Từ nay Gradle đặt **versionCode Android = 2000 + số build trong pubspec**, ví dụ `1.0.8+14` cho ra 2014. iOS không bị ảnh hưởng. Bản phát dùng APK universal gồm arm + arm64; không build `--split-per-abi`. Bản này bỏ x86_64 để giữ dưới 100 MB, nên chỉ dành cho điện thoại ARM (gần như mọi máy Android thật). Máy x86_64 như Chromebook hay giả lập không dùng được.

### Nhóm thiết bị

| Nhóm | Đang cài | Lên bản 2014 có nút cập nhật |
|---|---|---|
| A | APK universal ký `3f5cfd…` (versionCode 7–13) | Cài đè được: cùng khóa, versionCode cao hơn |
| B | APK arm64 ký `3f5cfd…` (versionCode 2007) | Cài đè được: 2014 > 2007 |
| **C, chờ kiểm tra** | APK **build trên máy khác** (nếu từng có), máy đó tự sinh khóa debug khác | Chưa xác minh. Cần lấy APK, hoặc chạy `adb shell pm path vn.lht.lht_money` rồi `apksigner verify --print-certs base.apk`. Nếu fingerprint khác, nhóm này **không cài đè được**: phải đồng bộ hết dữ liệu, kiểm tra khôi phục trên máy thử rồi mới cài mới một lần. Không dùng luồng cập nhật để gỡ app. |

> ⚠️ Khóa chuẩn hiện là khóa debug, mật khẩu mặc định là `android`. Chủ dự án cần:
> 1. Sao lưu `~/.lintin-signing/lintin-release.keystore` vào nơi an toàn (trình quản lý bí mật cùng một bản offline). **Mất file này thì không bao giờ phát được bản cài đè nữa.**
> 2. Đổi mật khẩu trên bản sao: `keytool -storepasswd -keystore ~/.lintin-signing/lintin-release.keystore` và `keytool -keypasswd -alias androiddebugkey -keystore …`, rồi cập nhật `key.properties` và secret của CI. Đổi mật khẩu không đổi chứng chỉ, nên người dùng vẫn cài đè được.
> 3. (Tùy chọn, về sau) Xoay sang khóa riêng của LinTin bằng APK Signature Scheme v3 (`apksigner rotate`). Cách này chỉ hỗ trợ Android 9 trở lên; máy cũ hơn sẽ phải cài mới. Chỉ làm khi đã có quyết định rõ ràng.
> 4. Không xóa `~/.android/debug.keystore` trên máy dev.

## 2. Cấu hình ký trên máy build và CI

`app/android/app/build.gradle.kts` đọc theo thứ tự ưu tiên:

| Biến môi trường (CI) | `app/android/key.properties` (máy dev, đã .gitignore) |
|---|---|
| `LINTIN_KEYSTORE_PATH` | `storeFile` (nên dùng đường dẫn tuyệt đối) |
| `LINTIN_KEYSTORE_PASSWORD` | `storePassword` |
| `LINTIN_KEY_ALIAS` | `keyAlias` (`androiddebugkey`) |
| `LINTIN_KEY_PASSWORD` | `keyPassword` |

- Mẫu: `app/android/key.properties.example`. Mọi máy dùng **cùng một file keystore và alias**; chỉ đường dẫn là khác nhau.
- Thiếu cấu hình hoặc không thấy file thì `flutter build apk --release` / `assembleRelease` / `bundleRelease` **dừng với lỗi rõ ràng**. Bản release không bao giờ tự rơi về khóa debug. Build debug và `compileReleaseKotlin` vẫn chạy bình thường.
- **Codemagic** (workflow `android-release` trong `codemagic.yaml`): tải đúng keystore chuẩn lên mục *Code signing identities → Android keystores* với reference `lintin_release`. Workflow ánh xạ `CM_KEYSTORE_*` sang `LINTIN_*`, build, rồi chạy `publish-android.sh --dry-run` để đối chiếu fingerprint trước khi nhận artifact.
- Không commit keystore, mật khẩu hay `key.properties`. Không đưa private key vào app hoặc server.

## 3. Máy chủ phát hành

- Manifest: `GET /api/v1/app-updates/android/latest`, ẩn danh, `Cache-Control: no-cache`.
  `data` có dạng `{versionCode, versionName, downloadUrl, sizeBytes, sha256, publishedAt, releaseNotes}`. **`data: null` nghĩa là chưa có bản phát.**
- APK: `GET /downloads/android/{versionCode}/LinTin-{versionName}-{versionCode}.apk`. Mỗi versionCode có URL riêng, cache vĩnh viễn và hỗ trợ Range để tải tiếp. Đường dẫn nằm ngoài `/api` để middleware nhật ký không đệm cả tệp vào RAM.
- Lưu trữ: thư mục `AppUpdates:Root` (mặc định `releases/` cạnh API). Cấu trúc gồm `android/latest.json` và `android/{versionCode}/{release.json, *.apk}`. Đặt `AppUpdates:PublicBaseUrl` nếu phục vụ APK qua CDN; khi đó nhớ thêm host vào `UPDATE_HOSTS` của bản build.
- Quyền phát: chức năng **`QUAN_TRI.PHAT_HANH_APP`**, tự tạo khi khởi động. Vai trò ADMIN tự có quyền này; có thể gán cho vai trò khác trong Quản trị.
- Giới hạn: `AppUpdates:MaxApkBytes` mặc định 100 MB, vì Cloudflare gói miễn phí chặn request lớn hơn mức này. APK 1.0.8 nặng 91,9 MB; từ 1.0.9 bản release bỏ thư mục `lib/x86*` và nén thư viện native (`useLegacyPackaging`) nên còn khoảng 37 MB. Nếu API chạy sau IIS, cần tăng `maxAllowedContentLength` trong `web.config` lên khoảng 110 MB cho `PUT …/apk`.
- An toàn khi publish: khai báo (size + SHA-256) → upload (server băm khi ghi, kiểm chữ ký zip, sai thì xóa) → tải thử từ URL công khai → publish (server băm lại file trên đĩa, rồi ghi `latest.json` bằng ghi file tạm + đổi tên nguyên tử). Lỗi ở bất kỳ bước nào thì `latest` cũ được giữ nguyên. Mỗi versionCode bất biến; không publish được bản thấp hơn bản đang phát.

## 4. Quy trình phát một bản

```bash
# 1. Tăng số build trong app/pubspec.yaml (VD 1.0.8+14 → 1.0.9+15 ⇒ versionCode 2015)
# 2. Build + kiểm tra (không gửi gì):
scripts/publish-android.sh --dry-run
# 3. Phát (hỏi mật khẩu quản trị nếu chưa đặt LINTIN_ADMIN_PASSWORD):
LINTIN_ADMIN_LOGIN=<tài khoản quản trị> scripts/publish-android.sh --notes "Nội dung cập nhật ngắn"
#    hoặc dùng APK có sẵn từ CI: scripts/publish-android.sh --apk LinTin-1.0.9-2015.apk --notes-file notes.txt
```

**Công cụ bấm đúp (Windows):** mở `PhatHanhAndroid.bat` ở thư mục gốc repo. Cửa sổ có các ô máy chủ, tài khoản, mật khẩu, nguồn APK (build mới hoặc chọn file có sẵn) và ghi chú (gõ được tiếng Việt có dấu). Bấm **Phát hành** để chạy `publish-android.ps1` bên dưới; nhật ký hiện ngay trong cửa sổ, dòng lỗi màu đỏ. Ô "Chỉ kiểm tra" tương đương `-DryRun`. Khi build bản mới, `publish-android.ps1` hỏi máy chủ bản đang phát; nếu số trong `pubspec.yaml` không lớn hơn thì tự build với số kế tiếp (`--build-name`/`--build-number`, không sửa `pubspec.yaml`). Công cụ nhớ máy chủ và tài khoản trong `%APPDATA%\LinTin\publish-tool.json`; mật khẩu không được lưu, chỉ truyền cho tiến trình con qua biến môi trường.

**Trên Windows** (VD build ngay trên máy server) dùng bản PowerShell `scripts/publish-android.ps1`. Bản này không cần Git Bash hay `jq` và chạy được trên Windows PowerShell 5.1 lẫn PowerShell 7:

```powershell
cd D:\duong-dan\LHT
powershell -ExecutionPolicy Bypass -File .\scripts\publish-android.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File .\scripts\publish-android.ps1 -NotesFile notes.txt
#   -Apk D:\LinTin-1.0.9-2015.apk  dùng APK có sẵn (chỉ universal) · -NoSplit chỉ universal · -Server https://... máy chủ khác
```

Ghi chú có dấu tiếng Việt phải để trong file UTF-8 (`notes.txt`, lưu bằng Notepad) và truyền qua `-NotesFile`. Gõ thẳng `-Notes "..."` trong cmd làm mất dấu, vì cmd chuyển tham số qua bảng mã ANSI; script phát hiện trường hợp này và dừng.

Máy Windows cần Flutter, Android SDK (đặt `ANDROID_HOME` nếu SDK không nằm ở `%LOCALAPPDATA%\Android\Sdk`), JDK 17 (script tự tìm JDK đi kèm Android Studio; nếu không thấy thì đặt `JAVA_HOME`), cùng **bản sao keystore chuẩn** khai báo trong `app\android\key.properties`. Trong file này, `storeFile` phải dùng dấu `/`, VD `D:/LinTinSigning/lintin-release.keystore`.

Script dừng nếu chứng chỉ khác fingerprint đã duyệt, sai package, versionCode không lớn hơn bản đang phát, APK vượt 100 MB, máy chủ không dùng HTTPS, hoặc tải thử sai SHA-256. Artifact và file `.sha256` được lưu ở `dist/android/`.

**Bản mới bị lỗi**: không công bố lại được bản cũ. Phát ngay bản sửa với versionCode cao hơn; các máy đã cập nhật sẽ nhận bản sửa.

## 5. Ứng dụng

- Máy chủ phát hành được chốt lúc build: mặc định là `AppConfig.prodApiUrl`, có thể ghi đè bằng `--dart-define=UPDATE_URL=…`. Host tin cậy bổ sung khai báo qua `UPDATE_HOSTS=a,b`. Đổi mục *Máy chủ* trong Cài đặt **không** đổi nơi tải APK. Bản release bắt buộc HTTPS, và host được kiểm ở từng chặng redirect. App không gửi token đăng nhập khi tải.
- Tải theo luồng vào thư mục riêng của app (`app_update/`), có tiến độ và nút Huỷ (xóa tệp dở). Mất mạng thì giữ phần đã tải và lần sau tải tiếp bằng Range. App kiểm tra dung lượng trống (khoảng 2 × APK + 50 MB) trước khi tải.
- Trước khi cài, native kiểm tra: SHA-256 và dung lượng khớp manifest, package `vn.lht.lht_money`, versionCode khớp manifest và lớn hơn bản đang cài, chứng chỉ ký chứa chứng chỉ của bản đang cài. Sau đó app mở **PackageInstaller** và Android hiện màn xác nhận.
- Thiếu quyền *cài ứng dụng không rõ nguồn gốc* thì app giải thích và mở đúng màn cài đặt hệ thống. Khi quay lại, app kiểm tra lại quyền. Nếu người dùng huỷ hoặc từ chối, LinTin vẫn chạy bình thường và có thể cài lại sau.
- Lần mở app sau khi cài, app đọc versionCode thực tế để ghi nhận thành công và dọn tệp tải.
- Quyền `REQUEST_INSTALL_PACKAGES` nằm trong manifest chính, vì hiện chỉ có kênh phân phối trực tiếp. Nếu sau này phát qua Google Play, cần bỏ quyền này ở flavor Play và build với `--dart-define=DIRECT_APK=false`.

## 5a. Tải nhanh: APK theo ABI và Cloudflare

**Artifact theo ABI.** Mỗi đợt phát gồm 3 APK cùng một versionCode:

| APK | 1.0.10 (2016) | So với universal |
|---|---|---|
| universal (ARM32 + ARM64) | 36,7 MB | — |
| `arm64-v8a` | 21,4 MB | nhẹ hơn 42% |
| `armeabi-v7a` | 20,7 MB | nhẹ hơn 44% |

- `build.gradle.kts` đặt versionCode của **mọi** output bằng `2000 + số build`. Mặc định `--split-per-abi` của Flutter cộng thêm ABI×1000 (arm64 → 4015, arm32 → 3015). Khi đó, máy đã cài APK ABI sẽ không cài đè được bản universal kế tiếp (2016 < 4015). Đã kiểm tra bằng `aapt2`: cả 3 APK đều mang 2015/2016.
- Manifest `latest` giữ các trường cũ (APK universal, để app 1.0.8–1.0.10 vẫn cập nhật được) và có thêm `artifacts: [{abi, downloadUrl, sizeBytes, sha256}]`.
- App đọc `Build.SUPPORTED_ABIS` rồi chọn ABI đầu tiên có trong `artifacts`. Máy ảo x86_64 có lớp dịch ARM sẽ nhận `arm64-v8a`. Nếu artifact lỗi hoặc không có ABI phù hợp, app dùng universal.
- Máy chủ chỉ công bố khi đã nhận đủ mọi APK đã khai báo và băm lại khớp. Nếu một tệp ABI bị mất trên đĩa, manifest bỏ riêng ABI đó và app dùng universal.
- Script build hai lượt (universal rồi `--split-per-abi`). Lượt build thử đầy đủ mất khoảng 4 phút trên máy dev. Thêm `-NoSplit` / `--no-split` để chỉ phát universal.

**Tải tiếp an toàn.** Tệp tải tên `LinTin-{versionCode}-{16 ký tự đầu SHA-256}.apk(.part)`, nên phần tải dở chỉ được nối tiếp khi cùng đúng tệp. Server trả `206` mà `Content-Range` lệch thì app bỏ phần dở và tải lại từ đầu; trả `200` cũng tải lại từ đầu. Mọi trường hợp đều xác minh SHA-256 sau khi tải xong.

**Cloudflare (đo 11/12/2026 trên `api.lehuutai.xyz`).** `/downloads/android/...` đã được cache: `.apk` nằm trong danh sách đuôi mặc định Cloudflare cache, và API trả `Cache-Control: public, max-age=31536000, immutable`.

| Đo | Kết quả |
|---|---|
| Range `bytes=0-99`, lần 1 / lần 2 | `206`, `Content-Range` đúng, `cf-cache-status` MISS → HIT |
| GET đủ tệp khi cache nóng (curl, máy dev) | 36,7 MB trong khoảng 1,2 giây; TTFB 0,16–0,26 giây; SHA-256 khớp |
| Bản 2015 trước khi tối ưu (80 MB, cache nguội → nóng) | 7,1 giây → 2,1 giây |
| Mã tải của app (Dart, máy dev → CDN) | 36,7 MB trong 1,5–2,8 giây |
| Manifest `latest` | `cf-cache-status: DYNAMIC`, `Cache-Control: no-cache` (bản mới hiện ngay) |

Mỗi URL APK gắn với versionCode và không bao giờ bị ghi đè, nên không cần purge cache khi phát bản mới. Số đo trên là từ mạng có dây của máy dev; **chưa đo** trên Wi-Fi/4G của điện thoại thật.

**Trước / sau (cùng mã nguồn).**

| | Trước (1.0.9, 2015) | Sau |
|---|---|---|
| MB tải trên máy ARM64 | 80,0 MB | 21,4 MB (−73%) |
| Thao tác phát hành | sửa `pubspec.yaml` → chạy lệnh → gõ ghi chú trong cmd (mất dấu) | bấm đúp `PhatHanhAndroid.bat` → gõ mật khẩu + ghi chú → **Phát hành** (tự chọn số phiên bản) |
| Thời gian từ bấm tải đến trình cài | chưa đo (cần máy thật) | chưa đo (cần máy thật) |

## 6. Kiểm thử

### Đã chạy (máy dev, không có thiết bị Android/KVM)

| Ca | Kết quả |
|---|---|
| Server: tạo → upload → publish, idempotent, sai hash/size/không phải zip, versionCode thấp hơn, file trên đĩa hỏng, publish đồng thời (`AndroidReleaseTests`, 8 ca) | Đạt |
| Server thật (API cục bộ, CSDL tạm): `publish-android.sh` phát 1.0.8 (2014); phát lại cùng versionCode bị chặn; sai fingerprint bị chặn; 401 khi chưa đăng nhập; upload sai hash trả 422 và latest giữ nguyên; Range 206; tên file lạ hoặc path traversal trả 404 | Đạt |
| App (`test/app_update_test.dart`, 20 ca): đọc manifest, host lạ, http, sai kiểu; xác minh hash, size, package, version, chữ ký (kể cả lịch sử xoay khóa); tải đủ, mất kết nối rồi tải tiếp bằng Range, server không hỗ trợ Range, redirect sang host lạ, 404, sai dung lượng, huỷ, dọn thư mục | Đạt |
| App ↔ server thật (`LINTIN_UPDATE_E2E=… flutter test test/app_update_e2e_test.dart`): manifest, huỷ giữa chừng, tải đủ 87,6 MB, SHA-256 khớp | Đạt |
| Gradle: thiếu cấu hình hoặc sai đường dẫn keystore thì build release dừng với lỗi rõ; build bằng biến môi trường CI chạy được; `compileReleaseKotlin` không bị chặn | Đạt |
| APK N = 1.0.8 (2014) và N+1 = 1.0.9 (2015) build cùng cấu hình: cùng fingerprint `3f5cfd…`, cùng package, versionCode tăng, đều > 2007 | Đạt (xem mục 7) |
| Server theo ABI (`AndroidReleaseTests`, thêm 4 ca): chỉ công bố khi đủ APK ABI; sai hash/ABI lạ/ABI khai báo trùng bị từ chối; chạy lại script cùng tệp hợp lệ, khác tệp bị chặn; tệp ABI mất thì manifest bỏ riêng ABI đó; bản cũ không có artifact vẫn đọc được. Toàn bộ 154 test .NET đạt | Đạt |
| App theo ABI (`app_update_test.dart`, 24 ca): chọn arm64 / arm32 / x86_64→arm64 / universal; artifact lỗi thì dùng universal; `Content-Range` lệch thì tải lại cả tệp; phần dở gắn với SHA, khác SHA không nối tiếp | Đạt |
| API cục bộ, mô phỏng production: phát 2015 chỉ universal, rồi chạy `publish-android.sh` đầy đủ: tự chọn 1.0.10 (2016), không sửa `pubspec.yaml`; 3 APK cùng versionCode 2016 và đúng chữ ký; tải thử cả 3 tệp khớp SHA rồi mới công bố; manifest có 2 artifact | Đạt |
| E2E (mã tải của app) với API cục bộ, giả lập `SUPPORTED_ABIS`: arm64 → 21,4 MB; arm32 → 20,7 MB; x86_64+arm64 → arm64; không rõ ABI → universal 36,7 MB; SHA-256 khớp | Đạt |
| E2E với server thật `api.lehuutai.xyz` (chưa deploy bản có artifact): app dùng universal 2016, 36,7 MB, SHA-256 khớp — tương thích ngược | Đạt |

### Còn chờ thiết bị thật (chưa làm được trên máy này)

1. Máy nhóm A hoặc B đang có dữ liệu: ghi lại số tài khoản, số dư, số giao dịch, mục chờ đồng bộ (*Cài đặt → Dữ liệu & đồng bộ → Đồng bộ*), sau đó cài đè APK 2014 bằng cách phân phối hiện tại. Đối chiếu lại toàn bộ.
2. Trên bản 2014: phát 2015 lên máy chủ **thử nghiệm** rồi dùng nút *Cập nhật ứng dụng* (bản build có `--dart-define=UPDATE_URL=<máy chủ thử>`). Kiểm tra lần lượt: tải → xác nhận → app mở lại ở 2015, có dòng "Đã cập nhật lên…", dữ liệu, đăng nhập, cài đặt và mục chờ đồng bộ còn nguyên.
3. Các ca lỗi trên máy thật: tắt mạng giữa lúc tải rồi tải tiếp; từ chối quyền cài rồi bật lại; bấm Huỷ trong trình cài Android; thử APK ký khóa khác (app phải báo "ký bằng khóa khác" trước khi mở trình cài).
4. Xác định nhóm C (nếu có).
5. Chuyển kiểu APK: máy đang cài universal (2016) cập nhật lên bản có artifact (2017) qua nút → nhận APK ABI và cài đè được; máy đang cài APK ABI cập nhật tiếp lên bản sau. Ghi thời gian từ lúc bấm *Tải* tới lúc trình cài hiện ra, trên Wi-Fi và 4G.
6. Kiểm tra ARM32 thật (nếu còn người dùng máy 32-bit) và máy ảo Android 11+ (APK arm64 chạy qua lớp dịch).
