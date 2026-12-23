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
