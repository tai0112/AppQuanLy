# LinTin — Bàn giao bảo mật (tài liệu chạy, mỗi đợt ghi thêm)

> Theo `LinTin_Security_Plan.md`. Mỗi đợt thêm một mục; không xoá mục cũ. Số liệu là **mặc định đề xuất**, không phải số đo production.

---

## 0. Tóm tắt tương thích (kiểm kê đầu đợt P0.1 + P0.2, 23/12/2026, HEAD 928e26f)

**Phiên bản**: .NET SDK 10.0.116, `net10.0`, ASP.NET Core 10, EF Core 10.0.15 (SQL Server, `EnableRetryOnFailure`), SkiaSharp 2.88.8
(đã có sẵn cho Đi chợ, Windows dùng native Win32 đi kèm, Linux dùng `NativeAssets.Linux.NoDependencies`), xUnit 2.9.3. Không thêm gói NuGet nào.

**Đường ghi tệp (trước đợt này)**

| Luồng | Đường | Ghi gì | Ghi chú |
|---|---|---|---|
| Ảnh mọi module | `POST /api/v1/files` (multipart: `id`, `file`) | `TepTin` + tệp `{Storage:Root}/{user}/{id}{ext}` | Đường ghi ảnh **duy nhất**. Trước: 15 MiB, tin MIME client, không giải mã, không hạn mức |
| Ảnh đại diện / ảnh nhóm | app upload qua `/files` rồi gửi `avatarFileId` | chỉ tham chiếu | |
| Bài viết | `POST/PUT /api/v1/posts` với `photoFileIds` | `AnhDinhKem` (loại 3) | chỉ nhận tệp của chính người gửi |
| Tin nhắn ảnh | `ConversationsController` / `ChatHub` | `TinNhan.NoiDung = fileId` (chuỗi) | |
| Giao dịch, công nợ, lịch, hũ, nhà trọ, đếm ngày yêu | `POST /api/v1/sync/push` | `AnhDinhKem`, `AnhLichTrinh`, cột `*FileId` | app upload ảnh trước, đẩy bản ghi sau |
| Đi chợ (ảnh sản phẩm, quản trị) | `POST /api/v1/grocery/listings/{id}/image` (JSON base64, 4,5 MB) | bảng blob riêng | ngoài phạm vi P0.2, giữ nguyên |
| APK (quản trị) | `POST /api/v1/app-updates/releases/{vc}/upload` (200 MiB) | thư mục releases | ngoài phạm vi, giữ nguyên |

**Hợp đồng phải giữ**
- `ApiResponse {success, data, error{code, message, details}}`, mã cũ `VALIDATION_ERROR / NOT_FOUND / FORBIDDEN / CONFLICT / BUSY / INTERNAL_ERROR`.
- App Flutter hiển thị `details.values.first` làm thông điệp → khoá ĐẦU TIÊN của `details` luôn là `{tên trường: câu báo lỗi}`.
- App coi `408/425/429/5xx`/mất mạng là lỗi tạm (dừng lượt đồng bộ, lượt sau gửi lại cùng Id); 4xx khác là lỗi vĩnh viễn của RIÊNG ảnh đó (đánh dấu lỗi, đi tiếp).
- Id tệp do app sinh (UUID v7) để gắn vào bản ghi khi offline; gửi lại cùng Id phải trả kết quả cũ. Trường `id` được gửi TRƯỚC trường `file`.
- App cũ gán MIME theo đuôi tên / mặc định `image/jpeg` (ảnh HEIC/PNG từ thư viện có thể bị khai `image/jpeg`).
- Ảnh lưu **nguyên bản** (không nén lại) và có chức năng "tải ảnh gốc về máy" (`/files/{id}/download`).
- Web Next.js không gọi upload ảnh.

---

## 1. P0.1 — Hợp đồng giới hạn chung (backend)

- Chính sách theo endpoint: `[RequestPolicy("tên")]` + mục `RequestLimits:Policies:{tên}`. **Không có mức chung cho cả API** — endpoint không gắn chính sách thì không bị áp.
- `RequestLimitMiddleware` chạy sau `UseAuthentication/UseAuthorization`, trước MVC: khoá theo `sub` của phiên đã xác thực (dùng chung mọi thiết bị).
  1. Tần suất: cửa sổ trượt chính xác (lưu mốc từng lượt, theo `TimeProvider`) → `429 RATE_LIMITED` + `Retry-After` = lúc lượt cũ nhất rời cửa sổ. Mọi lượt gửi đều tính (kể cả gửi lại cùng Id).
  2. Đồng thời theo tài khoản → `429 TOO_MANY_CONCURRENT` + `Retry-After: 2`; suất trả trong `finally` (huỷ / lỗi đều trả).
  3. Trần byte body: `Content-Length` lớn hơn → `413` ngay (không đọc body). Body chunked / khai sai → bọc `LimitedReadStream` đếm byte thực, vượt → `413`. `IHttpMaxRequestBodySizeFeature` của Kestrel / IIS in-process đặt = trần + 64 KiB làm lưới an toàn. Lỗi bind form/JSON do body bị cắt cũng được đổi thành 413.
- Ngân sách giải mã ảnh CHUNG tiến trình (`Uploads:Image:MaxConcurrentDecodes`, mặc định 2): hết suất sau `DecodeQueueWaitSeconds` → `503 BUSY` + `Retry-After: 2`. Suất chỉ trả khi bộ giải mã (mã gốc, không huỷ được) thực sự xong.
- Thiếu chỗ đĩa (vùng tạm hoặc kho < `MinFreeDiskBytes`) hoặc **không đo được**, hoặc không đọc / ghi được số dư hạn mức → `503 STORAGE_UNAVAILABLE` + `Retry-After`; đọc ảnh vẫn chạy.
- Cấu hình có kiểu, `ValidateOnStart` (`RequestLimitOptionsValidator`, `UploadOptionsValidator`, `Uploads:TempRoot` không được nằm trong `wwwroot`): sai → API không khởi động.
- Lỗi không bao giờ chứa stack trace / đường dẫn lưu trữ (500 ở Production giữ câu chung như trước).

**Phạm vi bộ đếm**: tần suất / đồng thời / ngân sách giải mã nằm trong RAM **từng tiến trình**. IIS web garden hoặc nhiều máy → mức thực ≤ N × cấu hình; restart xoá bộ đếm tần suất (chấp nhận được: hạn mức ngày / lưu trữ bền trong SQL Server, không phụ thuộc restart). Không dùng Redis.

### Mã lỗi mới (thêm vào `ErrorCodes`, mã cũ giữ nguyên)

| HTTP | Mã | Khi nào | `details` |
|---|---|---|---|
| 413 | `PAYLOAD_TOO_LARGE` | toàn request vượt trần chính sách | `limit` (byte) |
| 413 | `FILE_TOO_LARGE` | một ảnh mới > `MaxImageBytes` (byte thực đọc) | `field=file`, `limit` |
| 415 | `UNSUPPORTED_MEDIA_TYPE` | không phải multipart; MIME khai ngoài danh sách; chữ ký không phải JPG/PNG/WEBP/GIF/HEIC; (tuỳ chọn) MIME khai ≠ định dạng thật | `field` |
| 422 | `FILE_INVALID` | rỗng, hỏng, cụt, chữ ký ≠ bộ giải mã | `field=file` |
| 422 | `IMAGE_TOO_COMPLEX` | vượt cạnh / điểm ảnh / khung / tổng điểm ảnh qua khung / thời gian giải mã | `limit` |
| 422 | `TOO_MANY_FILES` | > `MaxFilesPerRequest` tệp trong một request | `limit` |
| 422 | `STORAGE_QUOTA_EXCEEDED` | hết 5 GiB lưu trữ (giải phóng chỗ mới gửi lại được) | `limit`, `retryable=false` |
| 422 | `VALIDATION_ERROR` (cũ) | `id` sai, quá nhiều trường, trường quá dài, multipart sai cấu trúc | |
| 429 | `RATE_LIMITED` | quá tần suất | `limit`, `unit`, `retryAfterSeconds` |
| 429 | `TOO_MANY_CONCURRENT` | quá số request đang xử lý | |
| 429 | `DAILY_QUOTA_EXCEEDED` | hết 200 ảnh hoặc 300 MiB trong ngày VN | `Retry-After` = tới 0 giờ VN |
| 429 | `UPLOAD_IN_PROGRESS` | cùng Id đang được tải ở request khác | `Retry-After: 2` |
| 403 | `FORBIDDEN` (cũ) | Id tệp đã thuộc người khác | |
| 503 | `STORAGE_UNAVAILABLE` | thiếu / không đo được chỗ đĩa, không xác định được hạn mức, giữ chỗ hết hạn trước khi quyết toán | `Retry-After` |
| 503 | `BUSY` (cũ) | hết ngân sách giải mã của tiến trình | `Retry-After: 2` |

Mọi lỗi giới hạn có `details = {<field|request>: câu báo, field?, limit?, unit?, retryAfterSeconds?, retryable}` (khoá đầu là câu báo → app cũ vẫn hiện đúng).

---

## 2. P0.2 — Upload ảnh

### Ngưỡng và khoá cấu hình

| Khoá | Mặc định | Ghi chú |
|---|---|---|
| `RequestLimits:Policies:files.upload:PermitLimit` / `WindowSeconds` | 20 / 60 | 20 lượt / phút / tài khoản (cửa sổ trượt) |
| `…:ConcurrencyLimit` | 3 | |
| `…:MaxBodyBytes` | 6 291 456 (6 MiB) | cả request multipart |
| `Uploads:MaxImageBytes` | 5 242 880 (5 MiB) | trần GHI ảnh mới; validator buộc ≤ 15 MiB |
| `FileService.LegacyReadMaxBytes` (hằng số) | 15 MiB | trần ĐỌC ảnh cũ (tách khỏi trần ghi) |
| `Uploads:MaxFilesPerRequest` | 1 | |
| `Uploads:MaxFormFields` / `MaxFormFieldLength` | 4 / 256 ký tự | trường phụ của multipart |
| `Uploads:DailyMaxImages` / `DailyMaxBytes` | 200 / 314 572 800 (300 MiB) | ngày Việt Nam (UTC+7, không DST) |
| `Uploads:StoredMaxBytes` | 5 368 709 120 (5 GiB) | byte thực đã lưu + đang giữ chỗ |
| `Uploads:TempRoot` | "" = `{temp hệ thống}/lht-upload-tmp` | ngoài web root (kiểm tra khi khởi động), tên `{guid}.part` |
| `Uploads:MinFreeDiskBytes` | 536 870 912 (512 MiB) | vùng tạm và kho |
| `Uploads:ReservationStaleMinutes` | 30 | giữ chỗ / tệp tạm quá hạn → bảo trì hoàn / xoá |
| `Uploads:MaintenanceIntervalMinutes` | 10 (0 = tắt) | `UploadMaintenanceWorker` |
| `Uploads:RejectMimeMismatch` | false | xem "Lệch kế hoạch" |
| `Uploads:UnusedCandidateAgeHours` | 48 (validator buộc ≥ 48) | |
| `Uploads:Image:MaxWidth` / `MaxHeight` | 20 000 / 20 000 px | |
| `Uploads:Image:MaxPixels` | 64 000 000 | |
| `Uploads:Image:MaxFrames` | 300 | |
| `Uploads:Image:MaxTotalFramePixels` | 200 000 000 | khung × canvas (ước lượng trên) |
| `Uploads:Image:MaxFullDecodePixels` | 25 000 000 | chỉ cho định dạng phải giải mã đủ khung |
| `Uploads:Image:MaxHeifItems` | 2 000 | |
| `Uploads:Image:DecodeTimeoutSeconds` | 10 | |
| `Uploads:Image:MaxConcurrentDecodes` / `DecodeQueueWaitSeconds` | 2 / 5 | ngân sách chung tiến trình |

### Vì sao chọn các trần giải mã

- **Đọc kích thước trước khi giải mã**: `SKCodec.Create` chỉ đọc phần đầu → cạnh, số khung, định dạng; HEIF đọc hộp `ispe`. Chặn trước rồi mới giải mã.
- **20 000 px / 64 MP**: iPhone 48 MP (8064×6048 ≈ 48,8 MP) và ảnh toàn cảnh thường gặp (~16 000×4 000) lọt; ảnh "bom giải nén" 65 535×65 535 bị chặn.
- **Giải mã ít RAM**: JPEG / WebP giải mã thu nhỏ 1/8 ngay trong bộ giải mã (64 MP → ~4 MB RAM) nhưng vẫn đọc hết dữ liệu nén; PNG giải mã theo dòng (một dòng đệm); chỉ khi không được (GIF, PNG interlaced) mới giải mã đủ khung và khi đó trần 25 MP (~100 MB). Với 2 suất giải mã đồng thời, đỉnh RAM do giải mã ≈ 200 MB.
- **GIF / WebP động**: chỉ giải mã khung đầu (chứng minh đọc được); số khung ≤ 300 và khung × canvas ≤ 200 MP từ header. Ảnh động không bị làm phẳng vì lưu nguyên bản.
- **HEIC / HEIF**: SkiaSharp trên Windows / Linux không có bộ giải mã HEVC → kiểm tra CẤU TRÚC bằng `HeifProbe` (ftyp brand HEIF, cây hộp nằm trọn trong tệp, độ sâu ≤ 8, ≤ 20 000 hộp, có `hdlr pict`, `iinf`, `iloc`, `ispe`, dữ liệu `mdat/idat`) + cùng trần kích thước; số mục ≤ 2 000 (ảnh 48 MP dạng lưới ~200 ô); tổng điểm ảnh qua mọi `ispe` ≤ 200 MP. Không giải mã điểm ảnh HEVC (ghi rõ: tệp HEIC có cấu trúc đúng nhưng dữ liệu HEVC hỏng vẫn có thể lọt — chỉ làm ảnh đó không hiển thị được; client giải mã HEIC bằng bộ giải mã của hệ điều hành).
- **Thời gian 10 s**: ảnh 64 MP JPEG thu nhỏ giải mã < 1 s trên máy dev; 10 s đủ rộng cho máy chủ yếu, vẫn chặn ảnh bệnh lý.
- **Đã kiểm thử trên ảnh mẫu** (`server/tests/LHT.Tests/Fixtures/Images`, nguồn trong `SOURCES.txt`): HEIC iPhone thật (`grill_chicken.heic`, lưới HEVC), HEIC nhỏ, GIF động 3 khung, JPEG có EXIF Orientation, WebP; cộng ảnh sinh bằng SkiaSharp (JPEG/PNG/WebP) và GIF viết tay (nhiều khung, canvas lớn).

### Luồng ghi (`ImageUploadService`)

1. `id` đọc trước `file` (multipart đọc **theo luồng**, MVC không được đệm form): Id đã có → kiểm tra chủ → **trả kết quả cũ ngay** (kể cả khi hết hạn mức / tạm dừng ghi / ảnh cũ > 5 MiB); của người khác → 403. Nội dung tệp cũ không bao giờ bị thay.
2. MIME khai báo phải thuộc danh sách (`image/jpg`, `image/heif` được chuẩn hoá) → 415; chỗ trống đĩa → 503.
3. Chép vào vùng tạm, đếm byte thực, > 5 MiB → 413.
4. Giữ chỗ nguyên tử (xem dưới) → 422 / 429.
5. Kiểm tra chữ ký + giải mã có giới hạn; định dạng thật phải = chữ ký = bộ giải mã. Lưu theo định dạng THẬT (đuôi tệp + `KieuFile`).
6. Chép vào kho (tên do server sinh, ghi tệp phụ rồi đổi tên), quyết toán + thêm dòng `TepTin` trong một transaction, rồi mới trả kết quả.
7. Lỗi / huỷ sau bước 4 → hoàn giữ chỗ (token riêng, không dùng token request đã huỷ) + xoá tệp đã chép; tệp tạm luôn bị xoá.

**Metadata / hướng ảnh**: hệ thống hiện **cố ý lưu nguyên bản** (app nén trước khi gửi, có chức năng tải ảnh gốc, HEIC / ảnh động phải giữ) → server KHÔNG giải mã lại, không xoay, không xoá EXIF. Ảnh cũ không bị đụng tới. Xem "Việc còn lại".

### Hạn mức bền — migration `20261223024147_HanMucLuuTruAnh`

Thêm 2 bảng (chỉ thêm, không sửa bảng cũ):
- `HanMucLuuTru` (một dòng / người, `NguoiDungId` duy nhất): `DungLuongDaLuu`, `DungLuongDangGiu`, `SoUploadDangGiu`, `NgayVN` (yyyyMMdd), `SoAnhTrongNgay`, `DungLuongTrongNgay`, `TinhLaiLuc`.
- `GiuChoTaiLen` (khoá chính = Id tệp): `DungLuongGiuCho`, `NgayVN`, `HetHanLuc`.

Nguyên tắc:
- **Giữ chỗ** = trong một transaction: INSERT `GiuChoTaiLen` (trùng Id → `UPLOAD_IN_PROGRESS`) + MỘT lệnh `UPDATE … WHERE đã lưu + đang giữ + mới ≤ trần AND bộ đếm ngày còn chỗ` (bộ đếm ngày tự về 0 khi `NgayVN` khác hôm nay). 0 dòng → rollback → chẩn đoán 422 / 429. Không có "SUM rồi ghi".
- **Quyết toán** (khoá `sp_getapplock quota:{user}`): xoá dòng giữ chỗ (phải xoá được), thêm `TepTin` (byte thực), chuyển byte sang "đã lưu" — một transaction, trước khi trả kết quả.
- **Hoàn**: chỉ lệnh xoá được dòng giữ chỗ mới trừ số dư → gọi lặp an toàn. Upload thất bại hoàn cả bộ đếm ngày (không có gì được lưu).
- **Xoá ảnh**: bộ đếm ngày KHÔNG hoàn. Dung lượng "đã lưu" chỉ hoàn sau khi byte bị xoá thật (đã nối vào `SyncService.CleanOrphanFilesAsync` sau `storage.DeleteAsync`).
- **Backfill**: dòng số dư được tạo lười = SUM byte tệp còn hiệu lực ở lần upload đầu. Tính lại toàn bộ: `POST /api/v1/admin/storage/quota/backfill` (quyền `QUAN_TRI.NHAT_KY`) — gán lại (không cộng dồn), khoá theo người dùng, chạy lại an toàn. **Chưa chạy trên dữ liệu thật.**
- **Tài khoản vượt trần** (dữ liệu cũ > 5 GiB): vẫn đọc / tải / xoá / quản lý; chỉ ảnh MỚI bị 422. Không tự xoá.
- **Restart**: số dư / bộ đếm ngày / giữ chỗ nằm trong SQL Server. Giữ chỗ của tiến trình chết được `UploadMaintenanceWorker` hoàn sau `ReservationStaleMinutes`.

### Đối soát sau sự cố

- `GET /api/v1/admin/storage/reconcile?limit=` (chỉ đọc): số dư ≠ SUM bảng tệp, giữ chỗ quá hạn, tệp trên đĩa không có dòng, dòng còn hiệu lực mất tệp.
- Sửa số dư lệch: chạy backfill. Tệp đĩa không có dòng: chỉ báo cáo (không tự xoá).

### Báo cáo tệp chưa dùng (dry-run, không có chế độ xoá)

`GET /api/v1/admin/storage/unused-files?limit=` — ứng viên = tệp còn hiệu lực, tạo trước 48 giờ, KHÔNG có tham chiếu nào, **kể cả tham chiếu đã xoá mềm**:
đính kèm (giao dịch, bài viết, công nợ, thu/trả nợ, hoá đơn điện, hũ…), ảnh lịch trình, avatar người dùng / nhóm, ảnh bìa lịch trình / kế hoạch / hũ,
đếm ngày yêu (2 ảnh), ảnh công tơ / hoá đơn nhà trọ, tin nhắn ảnh (kể cả đã thu hồi, so khớp không phân biệt hoa thường), giữ chỗ đang tải.
Giới hạn đã biết: ảnh đã upload nhưng bản ghi tham chiếu còn nằm trên máy offline > 48 giờ vẫn có thể xuất hiện → **không được bật xoá tự động**; xoá thật cần cơ chế phối hợp với luồng gắn tệp (P1).

---

## 3. Bảng route cho chủ hạ tầng (NGINX / IIS / Cloudflare — chủ hệ thống tự cấu hình)

| Route | Method | Body tối đa (ứng dụng) | Phản hồi mong đợi | Ghi chú |
|---|---|---|---|---|
| `/api/v1/files` | POST | **6 MiB** toàn request (1 tệp ≤ **5 MiB**) | 200 / 413 / 415 / 422 / 429 / 403 / 503, JSON ApiResponse | đặt trần proxy ≥ 6 MiB + chút dư (vd 7 MiB), **không thấp hơn**; giữ header `Retry-After`; cho phép `Transfer-Encoding: chunked` |
| `/files/{id}` , `/api/v1/files/{id}/download` | GET | — | 200 / 404 | trả tới 15 MiB (ảnh cũ) |
| `/api/v1/admin/storage/*` | GET / POST | nhỏ | 200 / 403 | chỉ quản trị |
| `/api/v1/app-updates/releases/{vc}/upload` | POST | 200 MiB | | giữ nguyên (web.config 110 MB) — tách riêng, không áp trần 6 MiB cho cả API |
| `/api/v1/grocery/listings/{id}/image` | POST | 4,5 MB | | giữ nguyên |
| `/hubs/chat`, `/hubs/notifications` | WebSocket | — | | không đổi trong đợt này |

- Không áp một trần nhỏ cho toàn API. Phân biệt 5 MiB / tệp với 6 MiB / request.
- Nếu proxy trả 413 HTML: app hiện coi là lỗi vĩnh viễn của riêng ảnh đó (P0.4 sẽ xử lý thêm).
- Rate limit theo tài khoản nằm ở ứng dụng; nếu NGINX / Cloudflare thêm giới hạn theo IP, đặt rộng hơn mức ứng dụng (≥ 20 upload / phút / người dùng × số người sau NAT).
- IP tin cậy: ứng dụng KHÔNG dùng IP để khoá người dùng đã đăng nhập (khoá theo `sub`).

---

## 4. Tương thích client cũ

| Tình huống | App cũ (hiện hành) làm gì | Ảnh hưởng |
|---|---|---|
| Ảnh > 5 MiB (trước cho 15 MiB) | 413 → lỗi vĩnh viễn của riêng ảnh, đi tiếp | Ảnh đó dừng ở trạng thái lỗi; người dùng chọn lại ảnh nhỏ hơn. App hiện nén ảnh trước khi gửi nên hiếm. **Kiểm tra bản mobile đang phát hành trước khi hạ trần** (plan §3) |
| HEIC khai `image/jpeg` | nhận (lưu theo định dạng thật) | không đổi |
| 429 / 503 | lỗi tạm: dừng lượt đồng bộ, lượt sau gửi lại cùng Id | hàng đợi không mất; app cũ chưa đọc `Retry-After` cho upload (P0.4) |
| Gửi lại Id đã có | 200 kết quả cũ | không đổi |
| Ảnh cũ > 5 MiB / tài khoản > 5 GiB | đọc bình thường | không đổi |

---

## 5. Thứ tự phát hành và quay lui

1. Sao lưu CSDL. Chạy migration `HanMucLuuTruAnh` trên DB thử, gọi backfill, xem `reconcile` (mismatch = 0). (API tự migrate khi khởi động — đã có từ trước.)
2. Triển khai backend. Nếu muốn an toàn với bản app cũ, có thể tạm đặt `Uploads:MaxImageBytes` cao hơn (≤ 15 MiB) và `RequestLimits:Policies:files.upload:MaxBodyBytes` tương ứng, rồi hạ dần sau khi bản app P0.4 phổ biến. Tần suất / đồng thời / hạn mức vẫn áp.
3. Theo dõi tỷ lệ 413 / 415 / 422 / 429 / 503 theo mã lỗi (ApiLogs), dung lượng vùng tạm, số giữ chỗ quá hạn.
4. **Quay lui**: sửa cấu hình về giá trị hợp lệ trước đó (đọc nóng qua `IOptionsMonitor` cho trần / hạn mức / chính sách request; riêng `MaxConcurrentDecodes` và `TempRoot` cần khởi động lại) hoặc lùi bản backend — 2 bảng mới không bị bản cũ dùng, giữ nguyên dữ liệu. `Down()` của migration chỉ xoá 2 bảng mới (mất số dư → tạo lại bằng backfill).

---

## 6. Kiểm thử (đợt P0.1 + P0.2)

`cd server && set -a && . ./.env && set +a && dotnet test tests/LHT.Tests` (SQL Server test DB tạm theo từng lớp, đồng hồ giả, hạn mức nhỏ).

- `RequestLimitTests` (L01–L06): cửa sổ trượt đúng / vượt / ranh giới 59,999 s – 60 s, theo người dùng, theo chính sách; đồng thời + trả suất khi lỗi / huỷ; trần body Content-Length / chunked / khai sai; feature máy chủ; validator; thứ tự `details`.
- `UploadSecurityTests` (U01–U15): mọi định dạng hợp lệ (kể cả HEIC thật, GIF động) lưu nguyên byte; đúng trần / vượt 1 byte; hỏng / sai loại / quá phức tạp; huỷ khi đọc và sau giữ chỗ; 2 upload đồng thời khi hạn mức chỉ đủ 1 (3 vòng); cùng Id đồng thời; gửi lại cùng Id khi đầy + restart + Id của người khác; đổi ngày VN 23:59 → 00:00 và hạn mức byte ngày; xoá không hoàn ngày, hoàn lưu trữ sau khi xoá byte, backfill lặp, đối soát; giữ chỗ quá hạn; ảnh cũ 6 MiB đọc được, tài khoản vượt trần vẫn đọc; không đo được chỗ đĩa → 503; ngân sách giải mã 503 + quá giờ 422; báo cáo tệp chưa dùng với nhiều tham chiếu. Mỗi ca kiểm tra số dòng tệp, byte đã tính, giữ chỗ, bộ đếm ngày, tệp tạm, tệp trên đĩa.
- `UploadHttpTests` (H01–H05): Kestrel thật, multipart theo luồng, chunked, 413 / 415 / 422 / 429 / 503 dạng JSON + `Retry-After`, không lộ đường dẫn.

## 7. Lệch kế hoạch (P0.1 + P0.2) và lý do

- **Không chuẩn hoá hướng / không xoá EXIF**: thiết kế hiện tại lưu nguyên bản có chủ đích (tải ảnh gốc, giữ HEIC / ảnh động; không có bộ mã hoá HEVC phía server). Giải mã lại sẽ phá ảnh động / HEIC và đổi byte ảnh cũ.
- **MIME khai ≠ định dạng thật vẫn nhận** (mặc định `RejectMimeMismatch=false`): app cũ gán `image/jpeg` cho ảnh HEIC / PNG; từ chối sẽ làm hỏng hàng đợi offline. MIME khai vẫn phải thuộc danh sách; chữ ký phải khớp bộ giải mã; lưu theo định dạng thật.
- **HEIC chỉ kiểm tra cấu trúc**, không giải mã điểm ảnh (không có HEVC trên Windows / Linux).
- **Không có chế độ xoá tệp thật** (chỉ báo cáo) — plan yêu cầu không bật xoá trong lần đầu; xoá an toàn cần khoá phối hợp với luồng gắn tệp.
- **Upload thất bại hoàn bộ đếm ngày** (plan chỉ nói xoá không hoàn): không có byte nào được lưu; tần suất vẫn chặn spam.
- **`UPLOAD_IN_PROGRESS` dùng 429** (không phải 409) để app cũ coi là lỗi tạm và giữ Id.
- Test hiện có `DebtSyncIntegrationTests.Photos` / `V5Chat_MessageActionsTests` trước gọi `FileService.UploadAsync` với byte giả: chuyển sang `LegacyFiles.SeedAsync` (giả lập dữ liệu cũ) vì đường ghi mới từ chối byte giả; ý nghĩa test giữ nguyên.

## 8. Việc còn lại

- **P0.3**: áp `[RequestPolicy]` cho tạo / sửa bài (5 / phút, 128 KiB), bình luận, gửi tin (5 / giây + 60 / phút, 32 KiB), chuyển tiếp, cảm xúc, gõ (SignalR — cần bộ lọc hub riêng vì middleware HTTP không thấy từng lời gọi hub); tổng byte ảnh / bài 30 MiB lấy từ `TepTin.DungLuong`; kiểm tra quyền đọc ảnh mọi đường phục vụ (`/files/{id}` khi `Files:RequireAuth=false`).
- **P0.4**: app đọc `Retry-After` + backoff có jitter cho upload, xử lý 413 HTML từ proxy, hiển thị mã lỗi mới, nén ảnh > 5 MiB trước khi gửi, hàng đợi 3 ảnh đồng thời; đồng bộ ngưỡng công khai.
- **P1**: Web Admin cho thống kê dung lượng / số lần từ chối / tạm dừng upload / sửa ngưỡng có lịch sử; cảnh báo đĩa 80/90/95 %; xoá thật tệp chưa dùng với khoá phối hợp; xử lý EXIF GPS phía client; `SyncService.CleanOrphanFilesAsync` chưa xét tham chiếu `RentalReading` / `RentalBill` (báo cáo mới đã xét); giới hạn ảnh Đi chợ / APK theo cùng hợp đồng.

---

## 9. P0.3 — Nội dung và quyền (backend, 23/12/2026)

Dùng lại hạ tầng P0.1 (`RequestLimits:Policies`, `RequestLimitMiddleware`, `LimitException`, `ErrorCodes`) — chỉ thêm chính sách, cửa sổ phụ và một
`RequestLimitGuard` dùng chung cho middleware HTTP, bộ lọc hub SignalR và giới hạn phụ cần đọc body (chuyển tiếp).

### 9.1 Kiểm kê trước khi sửa (HEAD ecefdb7)

| Luồng | Trước P0.3 |
|---|---|
| Đăng / sửa bài | không trần ký tự / ảnh / byte / tần suất; ảnh của người khác / không tồn tại bị **âm thầm bỏ** — bài chỉ có ảnh sai thành **bài rỗng**; sửa lỗi giữa chừng không đổi gì (một SaveChanges) |
| Bình luận | không trần; không có API sửa bình luận (⇒ "sửa" **không áp dụng**, chính sách đã sẵn sàng nếu thêm) |
| Gửi tin | chỉ REST `POST /conversations/{id}/messages` (hub không có phương thức gửi); không trần ký tự / tần suất; chuyển tiếp kiểm tra thành viên phòng nguồn, chưa xét chặn |
| Hub `/hubs/chat` | `Typing` phát cho nhóm phòng **không kiểm tra thành viên**; người bị xoá khỏi nhóm vẫn ở nhóm SignalR của phòng |
| Tìm tin | cắt lặng lẽ 100 ký tự, trang ≤ 50 (tin ≤ 100, media ≤ 50) |
| Nhật ký API | **lưu body** của `/api/v1/posts` (nội dung bài, bình luận); đọc toàn bộ body JSON TRƯỚC khi chính sách giới hạn byte kịp chặn |
| `CleanOrphanFiles` | bỏ sót nhà trọ (công tơ / hoá đơn), tin nhắn ảnh, upload đang giữ chỗ; mọi thay đổi đính kèm (kể cả bị từ chối) đều thành ứng viên xoá |
| Quản trị | `[HasPermission]` đủ trên mọi route admin; nhưng người có `QUAN_TRI.NGUOI_DUNG` đặt lại được mật khẩu / khoá / xoá **tài khoản ADMIN** (chiếm quyền) |

### 9.2 Ngưỡng và khoá cấu hình

Chính sách tần suất / byte (`RequestLimits:Policies:{tên}`, mặc định trong mã `RequestLimitOptions.Defaults`, mẫu trong `appsettings.json`; khoá theo `sub`, dùng chung mọi thiết bị / kết nối):

| Chính sách | PermitLimit / WindowSeconds | BurstLimit / BurstWindowSeconds | ConcurrencyLimit | MaxBodyBytes | Gắn ở |
|---|---|---|---|---|---|
| `posts.write` | 5 / 60 | — | 2 | 131 072 (128 KiB) | `POST /api/v1/posts`, `PUT /api/v1/posts/{id}` (dùng CHUNG) |
| `comments.write` | 20 / 60 | — | 2 | 16 384 (16 KiB) | `POST /api/v1/posts/{id}/comments` (sửa bình luận: chưa có API) |
| `chat.send` | 60 / 60 | **5 / 1** | 4 | 32 768 (32 KiB) | `POST /api/v1/conversations/{id}/messages` (văn bản, ảnh, trả lời, chuyển tiếp) |
| `chat.forward` | 10 / 60 | — | — | 32 768 | trong action gửi khi có `forwardFromMessageId` (lượt đã tính vào `chat.send`) |
| `reactions` | 30 / 60 | — | 2 | 4 096 | `POST/DELETE /api/v1/posts/{id}/reactions`, `PUT …/messages/{mid}/reaction` (dùng CHUNG) |
| `chat.typing` | 2 / 1 | — | — | 4 096 (không dùng) | hub `Typing` — vượt thì **bỏ lặng lẽ** |
| `chat.join` | 60 / 60 | — | — | 4 096 (không dùng) | hub `JoinConversation` — vượt thì `HubException` cho lời gọi đó |

- `BurstLimit` / `BurstWindowSeconds` (mới, 0 = tắt, validator [0, 100000] / [1, 86400]): hai cửa sổ trượt kiểm tra **nguyên tử** — một lượt chỉ được tính khi cả hai còn chỗ (`SlidingWindowLimiter.TryAcquireAll`); `Retry-After` = lâu nhất trong các cửa sổ đang đầy, `details.limit/unit` báo đúng cửa sổ đang chặn.
- Lượt bị 429 không tính; mọi lượt khác (kể cả gửi lại cùng Id) đều tính — như P0.1.

Trần nội dung (`ContentLimits`, mới, đọc nóng qua `IOptionsMonitor`, `ContentLimitOptionsValidator` + `ValidateOnStart`):

| Khoá | Mặc định | Ghi chú |
|---|---|---|
| `ContentLimits:PostMaxChars` | 5 000 | ký tự hiển thị sau trim |
| `ContentLimits:PostMaxPhotos` | 10 | đếm **cả Id trùng** trong request |
| `ContentLimits:PostMaxPhotoBytes` | 31 457 280 (30 MiB) | SUM `TepTin.DungLuong` từ CSDL, không tin client |
| `ContentLimits:PostMaxAudience` | 500 | `audienceIds`, cả Id trùng |
| `ContentLimits:PostMaxTags` | 50 | `tagIds`, cả Id trùng |
| `ContentLimits:PostLocationMaxChars` | 200 | + cột `DiaDiem` nvarchar(500) ⇒ chặn > 500 đơn vị UTF-16 (trước đây là lỗi 500 của CSDL) |
| `ContentLimits:PostFeelingMaxChars` | 50 | + cột `CamXuc` nvarchar(100) ⇒ chặn > 100 đơn vị UTF-16 |
| `ContentLimits:CommentMaxChars` | 1 000 | |
| `ContentLimits:MessageMaxChars` | 4 000 | áp trên nội dung CUỐI (sau khi lấy nguồn chuyển tiếp) |
| `ContentLimits:SearchMaxChars` | 200 | > 200 ⇒ 422; trong trần vẫn **chỉ so khớp 100 ký tự đầu** như trước (giữ mặc định nhỏ hơn) |

**Đếm ký tự** = extended grapheme cluster (`StringInfo.LengthInTextElements`, UAX #29, .NET 5+) — cùng quy ước với package `characters` (Flutter) và `Intl.Segmenter` (web). "ệ" NFC hay NFD, emoji ZWJ (👨‍👩‍👧‍👦), cờ, màu da đều = 1. Không cắt chữ, không tự chia tin. Trần byte JSON độc lập với độ dài hiển thị: 4 000 ký tự tiếng Việt viết `\uXXXX` (≈ 24 KB) lọt 32 KiB; 4 000 emoji viết `\uD83D\uDE00` (≈ 48 KB) bị **413** — client mới gửi UTF-8 thô (Dart `jsonEncode` không escape) ⇒ 4 000 emoji ≈ 16 KB.

**Phân trang**: giữ trần sẵn có (tin 100, tìm 50, media 50, bảng tin / người thả cảm xúc 50) — đều ≤ 100.

**Vì sao chọn trần danh sách** (UI hiện tại: chọn người xem / gắn thẻ từ danh sách bạn bè, không giới hạn; cảm xúc là 8 nhãn cố định dạng `"vui vẻ 😄"` ≤ 12 ký tự; địa điểm = tên địa danh gợi ý / gõ tay):
- 500 người xem: đủ cho danh sách bạn bè lớn (bài cho mọi bạn bè dùng chế độ "Bạn bè", không cần liệt kê); 500 × 39 byte ≈ 20 KB ≪ 128 KiB.
- 50 thẻ: gắn thẻ là thao tác thủ công; 50 đủ cho ảnh nhóm đông.
- Địa điểm 200 / cảm xúc 50 ký tự: gấp nhiều lần dữ liệu UI tạo ra, vẫn dưới độ rộng cột.
- **Chưa đo trên dữ liệu thật** (không được truy cập). Trước khi phát hành chạy trên bản sao CSDL:
  `SELECT MAX(LEN(DiaDiem)), MAX(LEN(CamXuc)) FROM BaiViet;`
  `SELECT TOP 5 BaiVietId, COUNT(*) FROM NguoiXemBaiViet GROUP BY BaiVietId ORDER BY 2 DESC;` (tương tự bảng gắn thẻ) — nếu vượt thì nâng cấu hình, không cần build lại.

### 9.3 Mã lỗi mới (thêm vào `ErrorCodes`, mã cũ giữ nguyên; `details` cùng định dạng P0.1, khoá đầu = `{field: câu báo}`)

| HTTP | Mã | Khi nào | `details` |
|---|---|---|---|
| 422 | `CONTENT_TOO_LONG` | văn bản vượt ký tự hiển thị / độ rộng cột | `field` (`content`/`location`/`feeling`/`q`), `limit`, `unit=chars` (hoặc `utf16` khi chạm độ rộng cột), `retryable=false` |
| 422 | `TOO_MANY_ITEMS` | `audienceIds` / `tagIds` quá số phần tử (cả Id trùng) | `field`, `limit`, `unit=items` |
| 422 | `TOO_MANY_FILES` (P0.2, dùng lại) | `photoFileIds` > 10 (cả Id trùng) | `field=photoFileIds`, `limit` |
| 422 | `ATTACHMENT_INVALID` | ảnh bài viết không tồn tại / của người khác / đã xoá / không phải ảnh; tin ảnh có nội dung không phải Guid, ảnh đã xoá, chuyển tiếp ảnh chưa có trên máy chủ | `field=photoFileIds` hoặc `content` |
| 422 | `ATTACHMENTS_TOO_LARGE` | tổng byte ảnh của bài > 30 MiB | `field=photoFileIds`, `limit` (byte) |
| 429 | `UPLOAD_IN_PROGRESS` (P0.2, dùng lại) | ảnh của bài còn đang tải lên (giữ chỗ của chính người gửi) | `Retry-After: 2` |
| 429 | `RATE_LIMITED` (P0.1) | mọi chính sách ở 9.2 | `limit`, `unit`, `retryAfterSeconds` |
| 413 | `PAYLOAD_TOO_LARGE` (P0.1) | JSON vượt trần byte của chính sách | `limit` |
| 403 | `FORBIDDEN` (cũ) | gửi tin khi không còn là thành viên; chuyển tiếp từ phòng mình không thuộc; tin ảnh dùng tệp của người khác; người quản lý tài khoản thao tác lên tài khoản có quyền quản trị vượt mình | |
| 404 | `NOT_FOUND` (cũ) | nguồn chuyển tiếp không tồn tại / đã ẩn phía mình / người gửi chặn nhau với mình | |
| 422 | `VALIDATION_ERROR` (cũ) | gắn lịch trình / hũ của người khác (`eventId` / `jarId`); bình luận trả lời bình luận của bài khác (`parentId`); bài rỗng | |

Hub: lỗi tần suất của `JoinConversation` là `HubException("RATE_LIMITED: … (thử lại sau N giây)")` — kết nối giữ nguyên.

### 9.4 Quy tắc và quyền đã thực thi

**Bài viết (tạo và sửa dùng chung `PostService.CheckInput` + `CheckPhotosAsync`)**
1. Không truy vấn: trần số phần tử (cả Id trùng) → độ dài nội dung / địa điểm / cảm xúc → bài không rỗng. Chạy TRƯỚC truy vấn đầu tiên (kể cả truy vấn kiểm tra Id đã tồn tại).
2. Ảnh: mọi Id phải là dòng `TepTin` còn hiệu lực, `image/*`, của người gửi (sửa bài: hoặc đang gắn chính bài này). Thiếu một ảnh ⇒ cả request bị từ chối (không âm thầm bỏ, không ra bài thiếu ảnh / rỗng). Ảnh còn giữ chỗ upload ⇒ 429 tạm thời. Tổng byte từ CSDL ≤ 30 MiB.
3. `eventId` đã có trên máy chủ phải là lịch của mình / mình tham gia (chưa từ chối); `jarId` đã có phải là hũ của mình (tránh lộ tiêu đề / địa điểm / ảnh bìa lịch của người khác qua bài). Chưa có (đang chờ đồng bộ) ⇒ giữ như cũ.
4. Sửa: mọi kiểm tra chạy trước khi đổi thực thể; một `SaveChanges` ⇒ lỗi thì bài, ảnh, người xem, thẻ cũ giữ nguyên.

**Bình luận**: ≤ 1 000 ký tự; `parentId` phải là bình luận của cùng bài.

**Tin nhắn**
- Thành viên (dòng thành viên chưa xoá mềm) kiểm tra đầu tiên; mất tư cách ⇒ 403, không ghi tin / hàng đợi push.
- Chuyển tiếp: nguồn tồn tại (404) → mình là thành viên phòng nguồn (403, hợp đồng cũ) → nguồn đọc được (chưa ẩn phía mình, người gửi không chặn nhau với mình — cùng điều kiện danh sách tin; 404) → chưa thu hồi (409) → loại tin hợp lệ → **trần áp trên nội dung cuối** (tin cũ dài hơn 4 000 ⇒ 422, không tự cắt). Ảnh nguồn phải còn trên máy chủ.
- Trả lời: tin gốc cùng phòng, chưa thu hồi (như cũ).
- Tin ảnh: nội dung phải là Guid khác rỗng; tệp đã có ⇒ phải của người gửi (403) và chưa xoá (422). **Ảnh offline chưa tải xong** vẫn nhận (liên kết chờ): `FileService.CanAccessAsync` chỉ mở ảnh qua tin này khi **chủ tệp = người gửi tin** (tin chuyển tiếp chỉ tạo được khi tệp nguồn đã tồn tại) ⇒ Id bị người khác "chiếm" lúc upload không lộ nội dung cho phòng.
- Thu hồi / ẩn phía tôi: không đổi.

**Phục vụ tệp** (kiểm kê mọi đường đọc): `GET /files/{id}` có token ⇒ `CanAccessAsync` (đã thêm ràng buộc liên kết chờ); `GET /api/v1/files/{id}/download` ⇒ `CanAccessAsync`; ảnh giao dịch web cá nhân / quản trị ⇒ `TransactionImageService` (chủ + giao dịch + phiên + quyền); ảnh Đi chợ / APK ⇒ công khai theo thiết kế. **Phạm vi ảnh công khai giữ nguyên**: `/files/{id}` không token vẫn mở khi `Files:RequireAuth=false` (app cũ chưa gửi token), trừ ảnh chỉ thuộc công nợ — xem 9.9.

**Quản trị**: test phản chiếu (`A02`) bảo đảm mọi action có "admin" trong route đều có `[HasPermission]` (trừ `AdminDataController.Capabilities` / `Close` — dịch vụ tự kiểm tra người gọi). Mới: `AdminService.EnsureCanManageAsync` — người không có `QUAN_TRI.VAI_TRO` chỉ đặt lại mật khẩu / khoá / xoá / đổi vai trò được tài khoản mà mọi quyền `QUAN_TRI.*` của tài khoản đó mình cũng có (quyền đọc lại từ CSDL của **người thao tác**, không từ tài khoản được quản lý). Người dùng thường vẫn quản lý được như trước.

**Dọn tệp (`SyncService.CleanOrphanFilesAsync`)** — danh mục tham chiếu chung mới `FileReferences.IsReferencedAsync`: đính kèm, ảnh lịch trình, avatar người dùng / nhóm, ảnh bìa lịch / kế hoạch / hũ, đếm ngày yêu (2), **nhà trọ: ảnh công tơ + ảnh hoá đơn**, **tin nhắn ảnh chưa thu hồi** (so khớp cả chữ hoa), **giữ chỗ upload**. Chỉ lệnh **xoá** (`deletedAt`) đính kèm / ảnh lịch trình mới đưa tệp vào ứng viên — trước đây mọi thay đổi (kể cả bị từ chối) đều đưa vào, nên ảnh vừa tải của bản ghi bị từ chối có thể bị xoá. Test `F01` đối chiếu danh mục với **mọi** thuộc tính `*FileId` của Domain (thêm module mới có cột tệp ⇒ test hỏng cho tới khi cập nhật `FileReferences` và `StorageMaintenanceService.UnusedFilesReportAsync`). Các module tham chiếu tệp đã kiểm kê: Attachment, EventPhoto, User, Conversation, Event, SavingsJar, Plan, LoveCounter, RentalReading, RentalBill, Message (chuỗi), UploadReservation. Xoá tài khoản (`AccountService`) xoá tệp của CHÍNH tài khoản đó — giữ nguyên.

### 9.5 Tác dụng phụ đúng một lần

| Tác dụng | Bảo đảm |
|---|---|
| Bài mới (realtime `PostCreated`, thông báo gắn thẻ, tính lại chuỗi) | idempotent theo Id bài: gửi lại / song song trả bài đã có, **không** phát lại; chuỗi luôn TÍNH LẠI từ bảng bài viết (không cộng dồn) |
| Sửa bài | gửi lại đúng nội dung đã lưu ⇒ không ghi, không `PostUpdated` / tính chuỗi lần hai; chỉ người MỚI được gắn thẻ nhận thông báo |
| Tin nhắn (push, `MessageReceived`) | `PushOutbox` ghi CÙNG giao dịch với tin; gửi lại cùng Id (kể cả song song) trả tin cũ, không thêm outbox / realtime |
| Bình luận | idempotent theo Id; bộ đếm cộng bằng lệnh nguyên tử chỉ khi chèn được |
| Cảm xúc | như cũ (khoá theo bài, một thông báo / người / bài) |
| Lượt bị từ chối (4xx) | không ghi gì, không phát gì (test kiểm tra số dòng, outbox, thông báo, realtime) |

### 9.6 SignalR — ghi chú cho chủ hạ tầng

- `/hubs/chat` CHỈ phát sự kiện (vào / rời nhóm phòng, "đang gõ"). Gửi tin luôn qua REST — hub không có phương thức gửi (test `S03` khoá danh sách phương thức).
- `ChatHubLimitFilter` (`IHubFilter`) chỉ gắn cho `ChatHub` (`AddHubOptions<ChatHub>`); **`/hubs/notifications` không đổi**.
- Trước khi vào nhóm và trước MỖI "đang gõ": kiểm tra thành viên (một truy vấn chỉ mục; ≤ 2 / giây / tài khoản). Không còn là thành viên ⇒ bỏ sự kiện + gỡ kết nối khỏi nhóm phòng. Bị xoá / rời / giải tán ⇒ `ChatConnectionRegistry` gỡ mọi kết nối của người đó khỏi nhóm phòng.
- "Đang gõ" dư bị bỏ lặng lẽ (không lỗi, không log từng phím, không ngắt kết nối). Bộ đếm theo tài khoản (mọi kết nối).
- Giới hạn trong RAM **từng tiến trình**, cũng như nhóm SignalR (không backplane): web garden / nhiều máy ⇒ mức thực ≤ N × cấu hình và việc gỡ khỏi nhóm chỉ chạm kết nối cùng tiến trình (người đã bị xoá có thể còn nhận "đang gõ" — chỉ `userId`/`isTyping`, không có nội dung — cho tới khi kết nối lại; tin nhắn luôn gửi theo danh sách thành viên đọc từ CSDL lúc ghi).
- WebSocket: proxy cần cho phép Upgrade trên `/hubs/chat` và `/hubs/notifications`; kích thước khung mặc định của SignalR (32 KB) không đổi — sự kiện hub đều nhỏ.

### 9.7 Nhật ký

- `/api/v1/posts` và `/api/v1/conversations` vào `AlwaysNoBodyPaths` (không lưu body kể cả khi cấu hình máy chủ ghi đè `NoBodyPaths`); mẫu cấu hình thêm `/api/v1/posts`.
- Đường không lưu body: giá trị tham số `q / query / search / content` của query string bị thay bằng `***` (từ khoá tìm tin).
- Đường còn lưu body: chỉ đọc khi có `Content-Length` ≤ 64 KiB (không đệm cả request trước khi chính sách giới hạn byte chạy).
- Log mới chỉ ghi mã chính sách + Id người dùng; thông điệp lỗi không lặp lại nội dung người dùng.

### 9.8 Bảng route bổ sung cho chủ hạ tầng

| Route | Method | Body tối đa (ứng dụng) | Phản hồi mong đợi | Ghi chú |
|---|---|---|---|---|
| `/api/v1/posts` | POST | **128 KiB** | 200 / 413 / 422 / 429 / 403 | dùng chung 5 / phút với PUT |
| `/api/v1/posts/{id}` | PUT | **128 KiB** | 200 / 404 / 403 / 413 / 422 / 429 | |
| `/api/v1/posts/{id}/comments` | POST | **16 KiB** | 200 / 404 / 413 / 422 / 429 | 20 / phút |
| `/api/v1/posts/{id}/reactions` | POST / DELETE | **4 KiB** | 200 / 404 / 429 | 30 / phút chung với cảm xúc tin |
| `/api/v1/conversations/{id}/messages` | POST | **32 KiB** | 200 / 403 / 404 / 409 / 413 / 422 / 429 | 5 / giây + 60 / phút; chuyển tiếp thêm 10 / phút |
| `/api/v1/conversations/{id}/messages/{mid}/reaction` | PUT | **4 KiB** | 200 / 403 / 404 / 409 / 429 | |
| `/api/v1/conversations/{id}/messages/search?q=` | GET | — (q ≤ 200 ký tự) | 200 / 403 / 422 | query string chứa từ khoá: không log ở proxy nếu được |
| `/hubs/chat` | WebSocket (+ negotiate POST) | khung SignalR mặc định 32 KB | 101 / 401 | Upgrade + giữ kết nối lâu; không đặt rate limit theo IP chặt hơn mức ứng dụng |
| `/hubs/notifications` | WebSocket | như trên | 101 / 401 | không đổi |

Nếu proxy đặt trần body chung: các route trên đều ≤ 128 KiB, **không** được thấp hơn trần ứng dụng (vd ≥ 256 KiB), và upload ảnh vẫn cần ≥ 6 MiB (mục 3). Giữ header `Retry-After`.

### 9.9 Tương thích client cũ, phát hành, quay lui

| Tình huống | App hiện hành | Ảnh hưởng |
|---|---|---|
| Bài có ảnh lỗi / chưa tải (trước: ảnh bị bỏ, bài vẫn đăng) | 422 `ATTACHMENT_INVALID` | hàng đợi giữ bản nháp (có sẵn `PostDrafts` + `pendingId`), người dùng chọn lại ảnh; ảnh còn đang tải ⇒ 429 tạm thời |
| Xếp hàng offline nhiều bài / tin rồi gửi dồn | 429 `RATE_LIMITED` + `Retry-After` | app coi 429 là lỗi tạm, gửi lại cùng Id ở lượt sau ⇒ không mất, không trùng; tin > 5 / giây chậm lại. App chưa đọc `Retry-After` (P0.4) |
| Văn bản quá dài | 422 | app cũ hiện `details` khoá đầu (câu báo tiếng Việt) |
| "Đang gõ" > 2 / giây | bị bỏ | không lỗi, không ngắt kết nối |
| `JoinConversation` > 60 / phút | `HubException` | app gọi khi mở phòng — không chạm trong dùng thường |

Phát hành: không có migration. Backend trước, cấu hình mặc định an toàn với app hiện hành. Quay lui: nâng / tắt từng chính sách trong cấu hình (đọc nóng: `PermitLimit` 0 = tắt tần suất, `BurstLimit` 0 = tắt cửa sổ ngắn) và `ContentLimits:*` (đọc nóng); hoặc lùi bản backend — không đổi schema.
`Files:RequireAuth` vẫn `false` (app cũ); đặt `true` khi mọi bản app đã gửi token cho `/files/{id}` để đóng hẳn đường đọc ẩn danh.

### 9.10 Kiểm thử (P0.3)

`cd server && set -a && . ./.env && set +a && dotnet test tests/LHT.Tests` — SQL Server test DB tạm theo lớp, đồng hồ giả.

Kết quả chạy toàn bộ (2026-12-23): **488 passed, 0 failed** (trước P0.3: 461 / 0), ~5 phút.

- `ContentSecurityTests` (P01–P06, C01, M01–M06): đúng trần / vượt 1 cho bài (5 000), địa điểm, cảm xúc (cả độ rộng cột), người xem / thẻ (đếm Id trùng), ảnh (10 / 11 với Id trùng, 30 MiB / +1 byte từ CSDL), bình luận (1 000), tin (4 000), tìm kiếm (200) — chuỗi trộn "ệ" NFD + NFC + emoji ZWJ + cờ; ảnh của người khác / đã xoá / không tồn tại / đang tải khi tạo và sửa (bài cũ giữ nguyên, không bài rỗng, không realtime / thông báo / streak); lịch trình của người khác; gửi lại cùng Id (song song) không trùng bài / ảnh / thông báo / realtime / streak / outbox; chuyển tiếp không quyền / bị chặn / thu hồi / quá dài / ảnh đã xoá; gửi sau khi bị xoá khỏi nhóm; liên kết ảnh chờ gắn đúng chủ.
- `ContentPolicyHttpTests` (Kestrel thật, chính sách mặc định trong mã): 5 / phút chung tạo + sửa (`Retry-After` 56), 128 KiB đúng biên / +1 byte ⇒ 413, JSON `\uXXXX` của client cũ (5 000 / 5 001), 5 / giây + 60 / phút, 32 KiB đúng biên / +1, 4 000 ký tự escape lọt, chuyển tiếp 10 / phút và vẫn tính vào gửi chung, cảm xúc 30 / phút chung bài + tin, bình luận 20 / phút.
- `RealtimeAndPermissionTests`: "đang gõ" 2 / giây qua 2 kết nối cùng tài khoản, dư bị bỏ không lỗi / không log / không ngắt; người ngoài không vào được nhóm / không phát; người bị xoá bị gỡ khỏi nhóm; join 60 / phút ⇒ HubException; hub không có phương thức gửi; NotificationHub không có chính sách; người quản lý tài khoản không đụng được ADMIN (mật khẩu / khoá / xoá / vai trò — dữ liệu không đổi), admin thì được; mọi route admin có quyền; danh mục tham chiếu tệp phủ mọi `*FileId`; dọn tệp giữ ảnh công tơ / hoá đơn nhà trọ / tin ảnh / ảnh đang tải / ảnh của lượt bị từ chối (đã xác nhận test này **hỏng** trên mã cũ); nhật ký không lưu body bài / tin kể cả khi cấu hình ghi đè, từ khoá bị che.
- Test cũ đổi: `V5SocialTests.Edit_Post_Updates_Content_Photos_Tags_Keeps_Reactions` — trước khẳng định ảnh của người khác bị bỏ qua lặng lẽ; nay khẳng định 422 + bài cũ giữ nguyên rồi mới sửa hợp lệ (đúng yêu cầu kế hoạch).

### 9.11 Lệch kế hoạch (P0.3) và lý do

- **Sửa bình luận**: không có API ⇒ không áp dụng; chính sách `comments.write` sẵn sàng để gắn.
- **`/files/{id}` ẩn danh** vẫn mở khi `Files:RequireAuth=false` (giữ phạm vi ảnh công khai hiện có cho app cũ không gửi token); có token thì luôn kiểm tra quyền. Đề nghị bật `RequireAuth` sau khi app P0.4 phổ biến.
- **Tìm kiếm**: trần 200 ký tự (422) nhưng vẫn chỉ so khớp 100 ký tự đầu như cũ (yêu cầu giữ mặc định nhỏ hơn).
- **Chuyển tiếp không thuộc phòng nguồn trả 403** (hợp đồng / test cũ), nguồn bị chặn / ẩn trả 404.
- **`chat.forward` kiểm tra trong action** (sau khi bind body, cần biết có `forwardFromMessageId`) — trần byte / tần suất chung vẫn chặn trước khi đọc body.
- **Quyền quản trị**: so khớp theo quyền `QUAN_TRI.*` (không phải mọi quyền) — nếu so toàn bộ thì người quản lý tài khoản không còn quản lý được người dùng thường.
- **Dọn tệp**: chưa có khoá phối hợp giữa kiểm tra tham chiếu và luồng gắn tệp đồng thời (cửa sổ rất nhỏ trong cùng lượt đồng bộ) — ghi vào P1 cùng chế độ xoá thật.
- **Đếm ký tự**: StringInfo của .NET theo bảng Unicode của runtime; khác biệt rất nhỏ có thể có với Flutter / trình duyệt ở emoji mới nhất — P0.4 cần test đồng bộ cùng bộ chuỗi mẫu ở 9.10.

### 9.12 Việc còn lại

- **P0.4 (Flutter / Next.js)**: bộ đếm ký tự hiển thị cạnh ô nhập (bài 5 000, bình luận 1 000, tin 4 000, địa điểm 200, tìm 200), chặn 10 ảnh / 30 MiB trước khi đăng; hiển thị `CONTENT_TOO_LONG / TOO_MANY_* / ATTACHMENT_INVALID / ATTACHMENTS_TOO_LARGE`; hàng đợi đọc `Retry-After`, backoff + jitter, giới hạn số lần, không chặn cả hàng vì một mục; gửi tin offline giãn ≤ 5 / giây; giữ bản nháp khi 4xx; xử lý 413 / 429 không phải JSON từ proxy; "đang gõ" phía client tự giãn (≤ 1 / giây); xác minh app đang phát hành với các trần mới trước khi bật.
- **P1**: sửa bình luận (nếu thêm) dùng `comments.write`; khoá phối hợp dọn tệp ↔ gắn tệp + chế độ xoá thật; bật `Files:RequireAuth`; giới hạn hồ sơ / bạn bè / nhóm (tên nhóm đã ≤ 100, thêm thành viên mỗi lần), đăng nhập / khôi phục; Web Admin xem số lần 413 / 422 / 429 theo mã và sửa ngưỡng có lịch sử; nếu chạy nhiều tiến trình cần backplane SignalR / bộ đếm chung (hiện chưa yêu cầu).

---

## 10. P0.4 — Client (Flutter + Next.js), 23/12/2026

### 10.1 Bản app đang phát hành làm gì (kiểm kê trước khi sửa)

Bản phát hành gần nhất: **1.1.4+28** (commit `92c0a46`, 19/12/2026). `app/lib/data/sync.dart`, `api.dart`, `local_store.dart` **không đổi** từ đó tới đầu đợt này ⇒ hành vi dưới đây là của bản người dùng đang chạy.

| Luồng | Hành vi bản 1.1.4+28 | Rủi ro với trần mới |
|---|---|---|
| Hàng đợi bài / tin (outbox) | Lỗi tạm thời (408/425/429/5xx, mất mạng) ⇒ giữ mục, hẹn lại 2 s → 5 phút, **không giới hạn số lần** ⇒ **thử lại vô hạn** (mỗi 60 s / khi có mạng). Retry-After bị chặn ở 5 phút. Một mục kẹt **chặn cả hàng** (mọi phòng chat lẫn bài viết phía sau) | 429 `RATE_LIMITED` khi xả hàng offline: chậm nhưng không mất. 429 ngày / 503 kéo dài: thử mãi mỗi ≤ 5 phút |
| Upload ảnh | Tuần tự. 4xx (kể cả 413 HTML của proxy) ⇒ lỗi riêng ảnh, đi tiếp (đúng). **Lỗi tạm thời ⇒ `rethrow` làm dừng CẢ lượt đồng bộ** (không push / gửi bài / pull), không đọc Retry-After, thử lại mỗi 60 s **vô hạn** | `DAILY_QUOTA_EXCEEDED` (429 tới 0 giờ VN) hoặc `STORAGE_UNAVAILABLE` (503) ⇒ **toàn bộ đồng bộ dữ liệu của máy đó dừng** tới khi hết lỗi |
| Chọn ảnh | `image_picker` thu nhỏ 1600 px, JPEG q80 (ảnh thường < 1 MB; HEIC → JPEG, GIF động mất chuyển động trên một số nền tảng) | Trần 5 MiB hiếm khi chạm (ảnh từ trình chọn tệp / nhập Money Manager có thể chạm ⇒ 413 riêng ảnh) |
| Phản hồi không phải JSON | 413 HTML ⇒ "Lỗi máy chủ (413)" (vĩnh viễn); 200 HTML (cổng wifi) ⇒ `TypeError` | |
| Văn bản dài | Không đếm, không chặn ⇒ 422 từ máy chủ, app hiện câu báo `details` khoá đầu; tin nhắn ⇒ "message_failed" (Gửi lại / Hủy), bài ⇒ bản nháp giữ lại | không mất |
| "Đang gõ" | Chỉ gửi khi đổi trạng thái, không giãn | máy chủ bỏ phần dư, không lỗi |

### 10.2 Thứ tự phát hành (bắt buộc)

1. **Backend** P0.1–P0.3 + `GET /api/v1/limits`, với cấu hình chuyển tiếp: `Uploads:MaxImageBytes` = 15 728 640 (15 MiB) và `RequestLimits:Policies:files.upload:MaxBodyBytes` ≈ 16 MiB (proxy ≥ 17 MiB). Giữ tần suất / đồng thời / hạn mức. Lưu ý: với app cũ, `DAILY_QUOTA_EXCEEDED` / `STORAGE_UNAVAILABLE` làm dừng cả lượt đồng bộ (10.1) — ảnh app cũ đã nén ~< 1 MB nên 200 ảnh / 300 MiB / ngày khó chạm; theo dõi số 429 theo mã + `Devices.AppVersion`.
2. **App P0.4** (bản sau 1.1.4+28) lên Android + TestFlight: hàng đợi có giới hạn, không chặn chéo, đọc Retry-After, nén ảnh > 5 MiB.
3. Khi phần lớn thiết bị đã lên bản P0.4: **mới hạ** `Uploads:MaxImageBytes` = 5 MiB, `files.upload:MaxBodyBytes` = 6 MiB (đọc nóng, không cần khởi động lại). App cũ còn lại chỉ bị 413 riêng ảnh lớn (không kẹt hàng).
4. Sau đó mới cân nhắc `Files:RequireAuth=true` (9.9).
Quay lui: app P0.4 tương thích máy chủ chưa có `/limits` (404 ⇒ dùng mặc định cài sẵn); nâng lại trần cấu hình nếu chặn nhầm.

### 10.3 Giới hạn công khai dùng chung

- Hợp đồng: `docs/security/public-limits.json` (`version`, `post.maxChars/maxPhotos/maxPhotoBytes/locationMaxChars`, `comment.maxChars`, `message.maxChars`, `search.maxChars`, `upload.maxImageBytes`). Chỉ số người dùng thấy — **không** có tần suất, hạn mức ngày / lưu trữ, trần giải mã, đường dẫn.
- Backend: `GET /api/v1/limits` (`LimitsController`, cần đăng nhập, đọc nóng từ `ContentLimits` + `Uploads:MaxImageBytes`). Test `PublicLimitsTests`: mặc định trong mã == hợp đồng; payload không lộ khoá vận hành.
- Flutter: `PublicLimits.defaults` (`app/lib/data/limits.dart`), lấy bản máy chủ một lần / phiên sau lượt đồng bộ đầu, lưu meta `publicLimits` (mở app offline vẫn đúng số). Test `p04_limits_queue_test.dart` so với cùng tệp JSON.
- Web: `PUBLIC_LIMITS` (`web/src/lib/limits.ts`), test `tests/unit/limits.test.ts` so với cùng tệp JSON.
- Ngưỡng chỉ ở client (không công khai): `ClientLimits` — 3 ảnh tải song song, 5 tin / giây, 2 "đang gõ" / giây, tối đa 8 lần thử lại / mục.

### 10.4 Flutter — đã làm

- **Bộ đếm** `LimitCounter` (đếm grapheme bằng package `characters`, nay là phụ thuộc trực tiếp): soạn / sửa bài 5 000 (luôn hiện) + dòng "n/10 ảnh · x/30 MB"; địa điểm 200; bình luận 1 000 và tìm tin trong nhóm 200 (hiện khi có chữ); chat 4 000 (ô chật ⇒ hiện từ 80 %). Vượt trần ⇒ chữ đỏ, bấm gửi ⇒ câu báo, **không cắt, không tự chia, ô nhập giữ nguyên chữ**. Chọn ảnh bài viết giới hạn theo số ảnh còn lại; 30 MiB tính trên byte sẽ tải lên của ảnh mới (ảnh đã lên máy chủ do máy chủ cộng).
- **Ảnh**: bỏ thu nhỏ / nén của `image_picker` (tránh nén hai lần). `addPreparedPhoto` → `prepareImageForUpload`: ≤ 5 MiB giữ nguyên byte + định dạng thật theo chữ ký (HEIC / GIF / PNG / WebP); > 5 MiB ⇒ giải mã bằng bộ giải mã nền tảng (đọc được HEIC trên iOS / Android), thu nhỏ cạnh dài 4096 → 1600, JPEG trong isolate — **một lần** lúc chọn; bản nén lưu riêng `{id}_up` và dùng cho mọi lần gửi lại, ảnh gốc là bản xem trên máy; tải xong thì xoá bản nén. Không nén được ≤ 5 MiB ⇒ không thêm, báo người dùng. ⚠ Hệ quả: ảnh ≤ 5 MiB nay lên nguyên bản (thường 1–4 MB thay vì < 1 MB) ⇒ dung lượng / hạn mức ngày dùng nhanh hơn — quyết định sản phẩm nếu muốn giữ thu nhỏ mặc định.
- **Upload**: hàng đợi tối đa 3 ảnh song song (cả đồng bộ lẫn trước khi đăng bài); tiến độ / lỗi / đang chờ từng ảnh (`UploadStatusBadge` trên dải ảnh soạn bài; chạm ảnh lỗi ⇒ xem lý do + thử lại nếu không phải bị từ chối hẳn). Lỗi tạm thời ⇒ hẹn lại RIÊNG ảnh đó (Retry-After / backoff + jitter), tối đa 8 lần rồi đánh dấu lỗi; vĩnh viễn ⇒ lỗi riêng ảnh; mất mạng ⇒ dừng, không tính lần. **Không còn dừng cả lượt đồng bộ** vì một ảnh.
- **Phân loại lỗi** `ApiException.kind`: offline / canceled / temporary (408, 425, 429, 5xx, phản hồi không đọc được) / permanent (413, 415, 422, 403, 404, 4xx khác). Trang lỗi không phải JSON ⇒ `nonJsonError` với mã ổn định (`PAYLOAD_TOO_LARGE`, `UNSUPPORTED_MEDIA_TYPE`, `RATE_LIMITED`, `BUSY`) và câu báo tiếng Việt; 200 HTML ⇒ `BAD_RESPONSE` (tạm thời). Retry-After: giây hoặc HTTP-date, thiếu header ⇒ `details.retryAfterSeconds`.
- **Hàng đợi bài / tin**: trạng thái thử lại theo TỪNG mục (meta `outboxRetry` = `{items:{id:{n,at,error}}}`; định dạng cũ một mốc chung bị bỏ khi nâng cấp — chỉ là lịch, không mất mục). Lỗi tạm thời chỉ giữ chân các tin sau nó **cùng phòng** (giữ thứ tự); phòng khác, bài viết vẫn gửi. Backoff 2 s → 5 phút ± 20 %, Retry-After tôn trọng đúng (≤ 24 giờ). Sau 8 lần ⇒ tin thành `message_failed` (Gửi lại / Hủy, cùng Id), bài bỏ khỏi hàng gửi nhưng **bản nháp còn** (`PostDrafts.failed` ⇒ mở Soạn bài là khôi phục) + bảng tin báo lý do. Thẻ "Đang chờ đăng" hiện giờ thử lại + nút huỷ (giữ bản nháp). Bài có ảnh bị từ chối hẳn ⇒ không đăng bài thiếu ảnh.
- **Giãn tốc độ**: gửi tin (hàng đợi + chuyển tiếp nhiều phòng) qua `RateGate` 5 / giây; "đang gõ" 2 / giây, phần dư gộp — luôn gửi trạng thái cuối.
- Tìm tin trong nhóm: trước đây nuốt lỗi; nay báo lỗi (offline / 422).

### 10.5 Next.js

Web chỉ có màn tài chính (giao dịch, tài khoản, ngân sách, hũ, danh mục, phân tích, lịch sử), quản trị và đăng nhập — **không có** soạn bài, bình luận, chat, tìm tin, upload ảnh (ảnh giao dịch chỉ xem). ⇒ Không thêm bộ đếm nào (ô tìm giao dịch `q` có trần riêng 100 ở `FinanceQueryService`, không thuộc `search.maxChars`). Đã làm: `web/src/lib/http-errors.ts` (phân loại như app, mã ổn định cho 413/415/429/502/503/504 không phải JSON, Retry-After giây / HTTP-date), BFF `upstream.ts` đổi trang HTML / rỗng của proxy sang ApiResponse chuẩn và chuyển tiếp `Retry-After` (cả `/bff/auth/login`); truy vấn đọc (react-query) thử lại ≤ 2 lần chỉ với lỗi tạm thời, backoff + jitter, tôn trọng Retry-After, bỏ nếu Retry-After > 30 s; thao tác ghi không tự thử lại. Form tạo người dùng (quản trị) trước đây `reset()` khi lỗi ⇒ mất nhập liệu — đã bỏ; form tài chính vốn giữ dữ liệu khi lỗi.

### 10.6 Không áp dụng / lệch kế hoạch

- Web: bộ đếm bài / bình luận / chat / tìm tin, kiểm tra 10 ảnh / 30 MiB, nén ảnh, hàng đợi upload, giãn chat / "đang gõ" — **không có màn tương ứng**.
- Sửa bình luận: không có API / UI (9.11).
- Huỷ upload đang bay: không thêm nút riêng; huỷ = bỏ ảnh khỏi bài / xoá bản ghi (`cancelPendingUpload`, có từ trước), ảnh hết lượt thử chờ người dùng.
- Ảnh hết lượt thử của các module khác (giao dịch, công nợ…) hiện trạng thái lỗi qua màn sẵn có (công nợ có `DebtPhotoState.error`; màn "Trạng thái đồng bộ" liệt kê ảnh chờ); bấm "Đồng bộ" thủ công thử lại ảnh hết lượt (không thử lại ảnh bị từ chối hẳn).
- Huy hiệu tiến độ từng ảnh chỉ gắn ở dải ảnh soạn bài (UI đổi tối thiểu); nơi khác dùng chỉ báo sẵn có.

### 10.7 Kiểm thử (P0.4, 23/12/2026)

- Backend: `cd server && set -a && . ./.env && set +a && dotnet test tests/LHT.Tests` ⇒ **489 passed, 1 failed** / 490: lỗi là `UploadSecurityTests.U07_SameIdConcurrent_SingleWrite` (PK `TepTin` trùng khi cùng Id upload song song) — **chập chờn**, chạy riêng 3 lần đều đạt; không liên quan `/limits` nhưng là dấu hiệu tranh chấp thật ở P0.2 (xem 10.8). `PublicLimitsTests` 2/2.
- Flutter: `flutter analyze` ⇒ 83 issues (= mốc, không thêm). `flutter test` ⇒ **+1575 ~3 −12**: 12 lỗi đều có sẵn trước P0.4 (10 đã biết + `widget_editor_test` / `widget_v3_more_test` — chạy lại trên commit `c0b1f97` cũng hỏng). Mới: `test/p04_limits_queue_test.dart` 26/26 — hợp đồng JSON, grapheme (NFC / NFD / ZWJ / cờ / màu da, 5 000 / 5 001), bộ đếm widget (đỏ khi vượt, không cắt chữ), phân loại lỗi (413 HTML, 502 / 503 HTML + Retry-After, 429 HTTP-date / `details.retryAfterSeconds`, 200 HTML qua ApiClient thật), trần backoff + jitter, RateGate 5 / giây, "đang gõ" 2 / giây gộp, bản nháp giữ khi 413 / 422 / 429, mục lỗi không chặn phòng khác / bài viết, trần 8 lần (tin + ảnh), huỷ bài giữ nháp, 10 ảnh ≤ 3 song song, ảnh 413 / 503 không chặn ảnh khác, bài có ảnh bị từ chối không đăng thiếu ảnh, nén đúng một lần + gửi lại dùng bản nén + ảnh gốc còn, HEIC / GIF ≤ 5 MiB giữ nguyên byte. Test cũ đổi theo hành vi mới: `sync_outbox_cursor_test` (định dạng `outboxRetry` theo mục, Retry-After 1 giờ không còn bị cắt còn 5 phút, bài viết không bị tin lỗi giữ chân), `v5_social_test` P13/P15 (cuộn tới nút xoá địa điểm vì có thêm bộ đếm), 3 FakeApi thêm tham số `onProgress`.
- Web (`cd web`): `npm run lint` 0 lỗi; `npm run typecheck` đạt; `npm test` 77 / 80 — 3 lỗi `buildNav` (`plan.test.ts`, `v4.test.ts`) có sẵn ở commit `c0b1f97`; `npm run build` đạt. E2E không chạy (không đổi luồng người dùng ngoài giữ dữ liệu form quản trị khi lỗi).
- Bản web Flutter release đã build lại và chép vào `server/src/LHT.Api/wwwroot` (như `run.sh`). Không build APK.

### 10.8 Việc còn lại (P1)

- Tranh chấp `U07`: hai upload cùng Id song song đôi khi chèn trùng `TepTin` (500 thay vì kết quả cũ / 429) — cần bắt lỗi khoá trùng trong quyết toán và trả kết quả đã có.
- Đo tỷ lệ thiết bị đã lên bản P0.4 (`Devices.AppVersion`) trước khi hạ trần 5 MiB; Web Admin hiển thị 413 / 422 / 429 theo mã và phiên bản app.
- Quyết định sản phẩm: giữ ảnh nguyên bản ≤ 5 MiB (hiện tại, đúng yêu cầu P0.4) hay thu nhỏ mặc định để tiết kiệm dung lượng / hạn mức.
- Nút huỷ riêng cho ảnh đang tải ở các module khác; hiển thị tiến độ từng ảnh ngoài màn soạn bài.
- Khi có màn mạng xã hội / chat trên web: dùng `PUBLIC_LIMITS` + `countGraphemes` sẵn có.
- Phần P1 còn lại theo 8 và 9.12 (đăng nhập / khôi phục, hồ sơ / bạn bè / nhóm, `Files:RequireAuth`, xoá thật tệp chưa dùng).

---

## 11. P1 — Giới hạn còn lại, vận hành, nhật ký (23/12/2026)

Phạm vi: kế hoạch §4 (P1) + sửa 3 nhóm lỗi tồn đọng (U07, 2 test widget Flutter, 3 test `buildNav` web — commit `cdebdb8`).

### 11.0 Sửa lỗi tồn đọng (commit đầu tiên của đợt)

- **U07 (hai upload cùng Id song song)**: nguyên nhân thật — B giữ chỗ SAU khi A đã quyết toán, ghi đè tệp của A (`File.Move` overwrite), chèn trùng `TepTin` rồi xoá tệp A đã công bố. Sửa: (1) giữ chỗ kiểm tra `TepTin` cùng Id trong giao dịch → `AlreadyPublished`; (2) `SettleAsync` trả `bool` (dưới applock `quota:{user}`: dòng đã có → false; bắt `DbUpdateException` khoá trùng → false); (3) `finally` chỉ xoá tệp tạm / đích khi đường dẫn CHƯA được công bố. Test: `U07b` (20 vòng × 6 request song song, không rò, byte khớp) + `U07c` (tái hiện tất định ở mức dịch vụ). Chạy lặp 20 lần ⇒ 20/20 đạt.
- `widget_editor_test` / `widget_v3_more_test`: hành vi đổi CÓ CHỦ ĐÍCH ở commit `de7e3bc` (danh sách lười + bỏ nút tìm kiếm) → sửa test (cuộn tới phần tử, bấm `we-btn-1`), không sửa code.
- 3 test `buildNav`: commit `578a499` cố ý chỉ cho quản trị thấy "Lịch sử truy cập" → sửa kỳ vọng.

### 11.1 Ngưỡng và khoá cấu hình (mặc định trong mã; `appsettings.json` có mẫu)

| Khoá | Mặc định | Ghi chú |
|---|---|---|
| `RequestLimits:Policies:auth.login` | 60 / 60 s / **IP**, 10 đồng thời, body 8 KiB | ẩn danh → khoá theo IP thật (xem 11.7) |
| `RequestLimits:Policies:auth.register` | 20 / giờ + 5 / phút / IP, 3 đồng thời, 8 KiB | |
| `RequestLimits:Policies:auth.session` | 300 / phút, 20 đồng thời, 4 KiB | refresh / logout |
| `AuthLimits:FailuresPerLoginIp` / `LoginIpWindowSeconds` | **5 / 60 s** | tên đăng nhập + IP; đúng mật khẩu xoá đếm của cặp |
| `AuthLimits:FailuresPerLogin` / `LoginWindowSeconds` | 20 / 900 s | theo tài khoản (mọi IP) |
| `AuthLimits:FailuresPerIp` / `IpWindowSeconds` | 50 / 300 s | theo IP (mọi tài khoản) |
| `RequestLimits:Policies:profile.write` | 20 / phút, 2 đồng thời, 16 KiB | PUT /me, đổi mật khẩu, xoá TK |
| `RequestLimits:Policies:social.invite` | 20 / phút, 2, 4 KiB | lời mời kết bạn / cặp đôi |
| `RequestLimits:Policies:groups.write` | 20 / phút, 2, 32 KiB | tạo / sửa nhóm, thêm thành viên |
| `RequestLimits:Policies:sync.push` / `sync.pull` | 120 / phút, 2, **8 MiB** / 60 / phút, 2, 4 KiB | |
| `RequestLimits:Policies:reports.read` | 120 / phút, 4 đồng thời | summary / trends / breakdown / danh sách GD |
| `RequestLimits:Policies:finance.write` | 60 / phút, 2, 64 KiB | GD + kế hoạch qua REST |
| `ContentLimits:DisplayNameMaxChars` / `BioMaxChars` / `GroupNameMaxChars` | 50 / 500 / 100 ký tự hiển thị | + trần cột (100 / 500 / 100 đơn vị UTF-16) |
| `ContentLimits:GroupMaxMembersPerRequest` | 50 | tạo nhóm + thêm thành viên |
| `ContentLimits:FriendInvitesPerDay` / `GroupsPerDay` | 30 / 10 / ngày VN / người | đếm bền trong CSDL (kể cả lời mời đã thu hồi / nhóm đã giải tán) |
| `ContentLimits:TransactionNoteMaxChars` / `EventDescriptionMaxChars` | 2 000 / 5 000 | REST + đồng bộ |
| Số tiền (đồng bộ GD) | > 0, ≤ 999 999 999 999 999, làm tròn 4 chữ số | `ToAmount` (chuyển khoản) cùng luật; quy tắc hoàn tiền / chuyển khoản giữ nguyên |
| `SyncLimits:MaxChangesPerPush` / `MaxRecordBytes` | 500 / 256 KiB | |
| `SyncLimits:PullPageMax` / `QueryTimeoutSeconds` | 5 000 / 60 s | pull chia trang chỉ khi client gửi `limit` |
| Báo cáo (summary / trends / breakdown / list) | timeout lệnh SQL 60 s | khoảng ngày / số dòng đã có trần từ trước (FinanceQueryService) |
| `Uploads:PausedUntil` | trống | do Web Admin đặt; 503 `UPLOADS_PAUSED` + Retry-After |
| `Uploads:RealDeleteEnabled` / `RealDeleteMaxPerRun` / `RealDeleteGraceHours` | **false** / 100 / 24 | xoá thật tệp chưa dùng (11.5) |
| `Network:TrustedProxies` / `TrustedNetworks` | loopback (mặc định) | IP / CIDR được tin `X-Forwarded-For` |

Tất cả có validator khi khởi động (`ValidateOnStart`) và đọc nóng (`IOptionsMonitor`).

### 11.2 Mã lỗi mới (mã cũ giữ nguyên; `details` cùng định dạng P0.1)

`AMOUNT_INVALID` (dự phòng REST), `DAILY_LIMIT_EXCEEDED` (429 + Retry-After tới 00:00 giờ VN), `UPLOADS_PAUSED` (503 + Retry-After), `DEPENDENCY_UNAVAILABLE` (cầu dao dịch vụ ngoài), `SETTING_INVALID` (422, Web Admin). Đồng bộ dùng lý do từ chối theo bản ghi: `too_long`, `invalid_amount`, `too_large`; lô > 500 → 422 `TOO_MANY_ITEMS`. Đăng nhập sai: luôn 401 `UNAUTHORIZED` "Sai tên đăng nhập hoặc mật khẩu" (không còn phân biệt "không có tài khoản"), vượt ngưỡng → 429 `RATE_LIMITED`, `details.login`.

### 11.3 Đã thực thi theo nhóm

- **Đăng nhập**: chính sách ẩn danh riêng (login / register / session); giãn sau 5 lần sai / phút (không khoá vĩnh viễn — hết cửa sổ là thử lại được); băm giả khi không có tài khoản để thời gian phản hồi như nhau. BFF Next.js gửi `X-Forwarded-For` (IP đã kiểm tra) khi gọi `/auth/login`.
- **Khôi phục mật khẩu: N/A** — hệ thống không có API khôi phục / quên mật khẩu (không có email gửi đi). Khi thêm: 3 / 15 phút / tài khoản + IP, phản hồi chung. **Lệch kế hoạch**: vì không có luồng khôi phục, đăng ký vẫn trả 409 khi email / tên đăng nhập trùng (cần để người dùng biết chọn tên khác); trần `auth.register` 20 / giờ / IP hạn chế dò hàng loạt.
- **Hồ sơ / bạn bè / nhóm**: ký tự hiển thị (tiếng Việt, emoji ZWJ đếm 1). Chỉ kiểm tra khi giá trị ĐỔI — hồ sơ / nhóm cũ dài hơn vẫn sửa được trường khác. Hạn mức ngày khoá `sp_getapplock` (`invites:{user}`, `groups:{user}`) → song song không vượt.
- **Giao dịch / lịch trình**: ghi chú 2 000, mô tả 5 000 (REST + đồng bộ), số tiền dương, trần, 4 chữ số thập phân (chỉ khi số tiền đổi / bản ghi mới; xoá luôn được).
- **Đồng bộ / báo cáo**: trần lô + byte bản ghi; pull theo trang (`?limit=`, `hasMore`) — client lưu cursor sau MỖI trang, tắt app giữa chừng lượt sau tiếp tục đúng chỗ; app cũ không gửi `limit` → một lượt như trước. Timeout SQL 60 s.
- **Dịch vụ ngoài**: thời tiết / FX / giá vàng đã có cache + gộp request + timeout + backoff lưu CSDL (giữ nguyên). Thêm `CircuitBreaker` (5 lỗi liên tiếp → mở 60 s, gấp đôi tới 15 phút, nửa mở một lượt thử) cho thời tiết và FCM push; FCM timeout 20 s. Push khi cầu dao mở: đánh dấu lỗi tạm (hàng đợi outbox thử lại), không gọi FCM.
- **Khoá gắn tệp ↔ dọn tệp**: `files:{chủ tệp}` — đồng bộ gắn tệp giữ khoá CHIA SẺ, dọn tệp mồ côi / xoá thật giữ khoá ĐỘC QUYỀN và kiểm tra lại tham chiếu trong khoá.

### 11.4 Web Admin (`/admin/storage`, Next.js) + API `/api/v1/admin/ops/*`

- Xem (quyền `QUAN_TRI.NHAT_KY`): thống kê lưu trữ (số tệp / byte, giữ chỗ, vùng tạm, top người dùng, ổ đĩa % + mức cảnh báo 80 / 90 / 95 hoặc "không đo được"), số yêu cầu bị từ chối theo ngày × mã HTTP × mã lỗi × nhóm, danh sách ngưỡng (giá trị hiện hành, biên, đã ghi đè chưa), lịch sử thay đổi.
- Sửa (quyền MỚI `QUAN_TRI.GIOI_HAN`, nằm trong `Perm.NotAutoGranted` — **ADMIN không tự có**, người sở hữu hệ thống gán qua vai trò; cần kèm `QUAN_TRI.NHAT_KY` để xem trang): đặt / trả về mặc định ngưỡng trong danh mục cho phép (`LimitSettingCatalog`, vd ảnh 1–15 MiB), tạm dừng upload 1–10 080 phút, mở lại. Bắt buộc lý do (≤ 300). Kiểm tra: biên của danh mục + chính validator khởi động + ràng buộc chéo (`files.upload.MaxBodyBytes` > `Uploads.MaxImageBytes`). Mỗi thay đổi ghi `NhatKyGioiHan` (khoá, trước, sau, người sửa, lý do). Máy chủ kiểm quyền trên từng request (BFF kiểm thêm).
- Xoá thật tệp: `POST /api/v1/admin/ops/files/real-delete` (QUAN_TRI.GIOI_HAN) — KHÔNG mở qua BFF / web (chỉ gọi API trực tiếp khi đã quyết định).
- Không sửa được lúc chạy: `TempRoot`, trần giải mã, `MaxConcurrentDecodes`, `RealDeleteEnabled`, `Network:*` (cần sửa cấu hình + khởi động lại).

### 11.5 Xoá thật tệp chưa dùng (mặc định TẮT)

Bật: `Uploads:RealDeleteEnabled=true` (khởi động lại). Mỗi lượt gọi: (1) bước thu hồi cho tệp đã đánh dấu ≥ `RealDeleteGraceHours`: kiểm tra lại trong khoá độc quyền — có tham chiếu → **khôi phục**; còn dấu xoá mềm trỏ tới → giữ; không → xoá dòng, commit, xoá byte, hoàn "đã lưu"; (2) bước đánh dấu ứng viên mới của báo cáo dry-run (≥ 48 giờ, không tham chiếu kể cả dấu xoá mềm) → xoá mềm dòng `TepTin` (API gắn tệp không còn thấy; byte còn nguyên). Tối đa `RealDeleteMaxPerRun` / bước. Mọi tệp ghi nhật ký `Files.RealDelete.Stage/Done/Restore` kèm người gọi. Trước khi bật ở production: sao lưu CSDL + thư mục ảnh, chạy báo cáo `unused-files`, chạy `reconcile` sau đó.

### 11.6 Nhật ký

- Mã tương quan: nhận `X-Correlation-Id` hợp lệ (`[A-Za-z0-9._-]{1,64}`) hoặc sinh mới; trả ở header phản hồi; gắn scope log (`CorrelationId`) + cột `NhatKyApi.MaTuongQuan`.
- Dòng log dạng mã sự kiện + Id / kích thước / lý do (`limit.rate_limited`, `upload.same_id_settled_elsewhere`, `ops.limit_changed`, `ops.disk_alert`, `files.real_delete`, `push.*`). Dòng lặp (429 / 413 cùng nguồn, lỗi push, đĩa) gộp tối đa 1 dòng / phút (đĩa: 1 / giờ / mức) kèm `log.suppressed count=`.
- Không bao giờ lưu body: thêm `/api/v1/auth`, `/me`, `/sync`, `/devices`, `/files`, `/events`, `/reminders`, `/friends`, `/notifications` vào danh sách CỐ ĐỊNH (`AlwaysNoBodyPaths`, cấu hình không mở lại được). FCM log không còn tiêu đề / thông điệp exception.
- Test quét log (`P1OpsTests.L01`): mật khẩu, token, ghi chú, số tiền gửi qua login / giao dịch / đường dẫn có lưu body → không xuất hiện trong bất kỳ dòng log hay bản ghi `NhatKyApi` nào.

### 11.7 Nhiều tiến trình / máy

- Tần suất / đồng thời / đếm đăng nhập sai / cầu dao: trong RAM TỪNG tiến trình → N tiến trình ≈ N × ngưỡng. Chạy 1 tiến trình (hiện tại) hoặc chia ngưỡng cho N.
- Hạn mức ngày (ảnh, lời mời, nhóm), lưu trữ, khoá tệp: bền trong SQL Server (`sp_getapplock`) → đúng với mọi số tiến trình.
- Ngưỡng ghi đè: tiến trình sửa áp ngay; tiến trình khác nạp lại ≤ 30 giây (`OpsWorker`). Bộ ghi đè không hợp lệ (vd bản cũ / dòng hỏng) → giữ bản trước + cảnh báo.
- Đếm từ chối: cộng dồn vào cùng dòng (`ExecuteUpdate` nguyên tử) mỗi 30 giây; dừng dịch vụ cố ghi nốt. Tối đa mất ≤ 30 giây số đếm khi tiến trình chết đột ngột.

### 11.8 Migration `20261223044512_GioiHanVanHanh`

Chỉ THÊM: cột `NhatKyApi.MaTuongQuan nvarchar(64) NULL`; bảng `CauHinhGioiHan` (unique `KhoaCauHinh`), `NhatKyGioiHan`, `ThongKeTuChoi` (unique ngày × mã HTTP × mã lỗi × nhóm). Thứ tự trên DB thử: sao lưu → `HanMucLuuTruAnh` (P0.2, nếu chưa) → `GioiHanVanHanh` (API tự migrate khi khởi động, hoặc `dotnet ef database update -p LHT.Infrastructure -s LHT.Api` với chuỗi kết nối DB thử) → khởi động API → `GET /admin/ops/limits` + `/admin/storage/reconcile`. Quay lui: `dotnet ef database update HanMucLuuTruAnh` (Down xoá 3 bảng + cột; mất ngưỡng ghi đè / nhật ký sửa / thống kê từ chối — không đụng dữ liệu người dùng) hoặc giữ bảng và lùi bản backend (bản cũ bỏ qua bảng mới). Đối soát hạn mức: không đổi so với P0.2 (`reconcile` → `quota/backfill`); sau khi xoá thật, chạy `reconcile`.

### 11.9 Tương thích client cũ + thứ tự phát hành

| Tình huống | App cũ | App mới (đợt này) |
|---|---|---|
| Tên hiển thị / nhóm / tiểu sử dài hơn trần | 422 khi ĐỔI giá trị; giá trị cũ giữ nguyên | như cũ |
| Ghi chú > 2 000 / số tiền ≤ 0 qua đồng bộ | bản ghi bị từ chối (`too_long` / `invalid_amount`) — app cũ hiện lỗi đồng bộ của bản ghi | như cũ (chưa có bộ đếm ký tự ở form, xem 11.12) |
| Lô đồng bộ > 500 bản ghi | app (cũ và mới) đã chia lô 200 bản ghi + nhóm liên quan (`sync.dart` `_push`) → không chạm trần | như cũ |
| Pull | không gửi `limit` → một lượt | chia trang 2 000 / trang |
| Tạm dừng upload | 503 + Retry-After → lỗi tạm, thử lại | như cũ |
| 429 lời mời / nhóm / ngày | lỗi tạm 429 | như cũ, thông báo theo `message` |

Phát hành: (1) sao lưu CSDL; (2) backend (migration tự chạy) với cấu hình mặc định; (3) web Next.js (BFF gửi IP thật + trang `/admin/storage`); (4) Flutter (pull chia trang). Backend tương thích ngược nên thứ tự 3–4 tuỳ ý. Gán `QUAN_TRI.GIOI_HAN` cho vai trò vận hành SAU khi backend chạy (seed tạo mã, không gán).

### 11.10 Chỉ số cần theo dõi

`ThongKeTuChoi` (413 / 415 / 422 / 429 / 503 theo mã + nhóm — đặc biệt `RATE_LIMITED` ở `auth.login`, `DAILY_LIMIT_EXCEEDED`, `UPLOADS_PAUSED`), log `ops.disk_alert level=80|90|95`, `ops.disk_unmeasurable`, `log.suppressed`, `ops.settings_invalid`, `files.real_delete`, cầu dao (`TimesOpened`, log `CIRCUIT_OPEN` thời tiết / push), thời gian `/sync/pull` + `/me/finance/*` (timeout 60 s), số giữ chỗ quá hạn, dung lượng vùng tạm.

### 11.11 Bảng route bổ sung cho chủ hạ tầng

| Route | Method | Body tối đa (ứng dụng) | Phản hồi | IP tin cậy / ghi chú |
|---|---|---|---|---|
| `/api/v1/auth/login` | POST | 8 KiB | 200 / 401 / 429 + Retry-After | **khoá theo IP** → proxy PHẢI đặt `X-Forwarded-For` = IP thật (sau Cloudflare: từ `CF-Connecting-IP`), và IP của proxy phải nằm trong `Network:TrustedProxies` / `TrustedNetworks` (mặc định chỉ loopback). Không cấu hình → mọi người dùng chung một IP proxy và cùng bị giới hạn |
| `/api/v1/auth/register` | POST | 8 KiB | 200 / 409 / 422 / 429 | như trên |
| `/api/v1/auth/refresh`, `/logout` | POST | 4 KiB | 200 / 401 / 429 | như trên |
| `/api/v1/sync/push` | POST | **8 MiB** | 200 / 413 / 422 / 429 | trần proxy ≥ 8 MiB + dư |
| `/api/v1/sync/pull` | GET | — | 200 / 429 | phản hồi có thể lớn (tới 5 000 bản ghi / trang); timeout proxy ≥ 90 s |
| `/api/v1/me/finance/*`, `/api/v1/me/transactions` | GET | — | 200 / 429 / 504 | timeout proxy ≥ 90 s |
| `/api/v1/admin/ops/*` | GET / PUT / POST | nhỏ | 200 / 403 / 422 | chỉ quản trị |
| `/api/v1/files` | POST | **6 MiB** request / 5 MiB tệp (giữ như §3) | + 503 `UPLOADS_PAUSED` | không đổi |
| `/hubs/chat`, `/hubs/notifications` | WebSocket | — | | không đổi |

- Next.js BFF (cùng máy, loopback) đã được tin mặc định. Nếu BFF chạy máy khác: thêm IP BFF vào `Network:TrustedProxies`.
- Không đổi NGINX / IIS / Cloudflare / NSSM trong đợt này — chủ hệ thống tự cấu hình theo bảng.

### 11.12 Không áp dụng / lệch kế hoạch / việc còn lại

- N/A: khôi phục mật khẩu (không có API); xuất báo cáo (không có endpoint export — trần dòng xuất N/A, danh sách GD đã phân trang); "khoá vĩnh viễn" (cố ý không làm).
- Lệch: đăng ký vẫn báo trùng (11.3); thời tiết / FX / vàng giữ cơ chế backoff sẵn có, chỉ thêm cầu dao cho thời tiết + push (FX / vàng đã có backoff lưu CSDL + trạng thái nguồn — tương đương); xoá thật chỉ qua API (không có nút web).
- Còn lại: bộ đếm ký tự cho ghi chú GD / mô tả lịch trình ở Flutter; `Files:RequireAuth`; số liệu từ chối theo phiên bản app; giới hạn dùng chung nhiều tiến trình (cần kho chung — ngoài phạm vi, không dùng Redis).

### 11.13 Cần build lại

| Ứng dụng | Cần? | Lý do |
|---|---|---|
| API .NET | **Có** | toàn bộ P1 + migration |
| Web Next.js | **Có** | BFF gửi IP thật, route `/admin/ops/*`, trang `/admin/storage`, menu |
| Flutter web (wwwroot) | **Có** (đã build lại vào `server/src/LHT.Api/wwwroot`, không commit — thư mục bị gitignore) | pull chia trang |
| Flutter Android / iOS | Nên | pull chia trang (không bắt buộc — backend tương thích ngược) |

### 11.14 Kiểm thử (P1, 23/12/2026) + ma trận §5

- Backend: `cd server && set -a && . ./.env && set +a && dotnet test tests/LHT.Tests` chạy **2 lần ⇒ 512/512 đạt cả hai** (8 m 4 s; 5 m 20 s). U07 lặp 20 lần ⇒ 20/20. Mới: `P1LimitsTests` (9) + `P1OpsTests` (11).
- Flutter: `flutter analyze` ⇒ 83 issues (= mốc). `flutter test` ⇒ **+1580 ~3 −10** (10 lỗi đã biết: lunar_prefs_reactive ×2, midnight_route_audit MR00, notify_navigation, savings_goals_ui, ui_4_screens ×3, v5_chat_messages, weather WW06). Mới `test/p1_sync_paged_pull_test.dart` 3/3; `sync_outbox_cursor_test` cập nhật kỳ vọng (`limit`).
- Web: `npm run lint` / `typecheck` đạt; `npm test` 83/83 (mới `tests/unit/ops.test.ts`); `npm run build` đạt; **E2E 51 đạt / 5 bỏ qua (cần `E2E_ADMIN_WRITE`)** sau khi sửa test theo thay đổi có chủ đích từ trước: nhãn "Mật khẩu" trùng nút "Hiện mật khẩu" (`exact: true`), lịch sử truy cập chỉ cho quản trị (578a499); thêm `/admin/storage` vào `admin-pages`. Tên hiển thị trong `bootstrap.mjs` rút còn ≤ 50 ký tự. API thử cần nới `auth.register` / `auth.login` theo IP: dùng `env "RequestLimits__Policies__auth.register__PermitLimit=1000" "RequestLimits__Policies__auth.register__BurstLimit=1000" "RequestLimits__Policies__auth.login__PermitLimit=1000" dotnet run …` (tên biến có dấu chấm → phải qua `env`), `Storage__Root` / `Uploads__TempRoot` trỏ thư mục tạm.
- Kiểm tra tay trên API thử: ADMIN gọi `GET /admin/ops/limits` 200, `PUT /admin/ops/limits` 403, `POST /admin/ops/uploads/pause` 403 (quyền mới không tự cấp); `X-Correlation-Id` được trả lại; 7 lần đăng nhập sai liên tiếp ⇒ `401 ×5, 429 ×2`.

| §5 | Test |
|---|---|
| Đúng trần / vượt một, tiếng Việt + emoji | S01 (tên 50 / 51, tiểu sử 500 / 501), S02 (tên nhóm 100 / 101, 51 thành viên), F01 (ghi chú 2 000 emoji / 2 001), F02 (500 / 501 bản ghi) |
| Song song khi hạn mức chỉ đủ một | U07b / U07c, S02 / S03 (applock theo người dùng) |
| Gửi lại cùng Id, khởi động lại, qua ngày VN | S03 (gửi lại lời mời cũ), F03 (context mới mỗi trang = mở lại app), S02 (23:30 → 00:01 VN) |
| Offline / 413 không JSON / 429 / 503 | p1_sync_paged_pull (mất mạng giữa trang), A02 (429 + Retry-After), O02 (503 `UPLOADS_PAUSED`), P0.4 test sẵn có |
| Tệp cũ > 5 MiB, nhiều tham chiếu | O05 (xoá thật kiểm tra lại tham chiếu, khôi phục), test P0.2 sẵn có |
| Người dùng thường vs quản trị, không lộ nội dung trong log | O01 (người sửa + trước / sau), O06 (quyền không tự cấp), L01 (quét log), E2E admin-pages |
| Ảnh hợp lệ / hỏng / huỷ, bài viết / chuyển tiếp / mất tư cách nhóm | test P0.2 / P0.3 sẵn có (chạy trong 512) — không đổi ở P1 |
